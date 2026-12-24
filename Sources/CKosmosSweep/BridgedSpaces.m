// Legacy bridged Space operations for kosmos-probe only.
// WindowManager.app disabled SLSBridged*Operation for unentitled processes in macOS 27.3.
// They follow WindowKit's WindowStash (https://github.com/ejbills/WindowKit), used under this
// license:
//
// Copyright 2026 ejbills
//
// Permission is hereby granted, free of charge, to any person obtaining a copy of this
// software and associated documentation files (the "Software"), to deal in the Software
// without restriction, including without limitation the rights to use, copy, modify, merge,
// publish, distribute, sublicense, and/or sell copies of the Software, and to permit persons
// to whom the Software is furnished to do so, subject to the following conditions:
//
// The above copyright notice and this permission notice shall be included in all copies or
// substantial portions of the Software.
//
// THE SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND, EXPRESS OR IMPLIED,
// INCLUDING BUT NOT LIMITED TO THE WARRANTIES OF MERCHANTABILITY, FITNESS FOR A PARTICULAR
// PURPOSE AND NONINFRINGEMENT. IN NO EVENT SHALL THE AUTHORS OR COPYRIGHT HOLDERS BE LIABLE
// FOR ANY CLAIM, DAMAGES OR OTHER LIABILITY, WHETHER IN AN ACTION OF CONTRACT, TORT OR
// OTHERWISE, ARISING FROM, OUT OF OR IN CONNECTION WITH THE SOFTWARE OR THE USE OR OTHER
// DEALINGS IN THE SOFTWARE.

#import "BridgedSpaces.h"
#import <Foundation/Foundation.h>
#import <objc/message.h>
#import <objc/runtime.h>

@interface NSObject (KosmosProbeBridgedOperations)
- (instancetype)initWithOptions:(uint32_t)options values:(NSDictionary *)values;
- (instancetype)initWithSpaceID:(uint64_t)space;
- (instancetype)initWithSpaceID:(uint64_t)space level:(int32_t)level;
- (instancetype)initWithSpaceID:(uint64_t)space alpha:(float)alpha;
- (instancetype)initWithSpaces:(NSArray *)spaces;
- (instancetype)initWithWindows:(NSArray *)windows spaces:(NSArray *)spaces;
- (instancetype)initWithSpaceID:(uint64_t)space transform:(CGAffineTransform)transform options:(uint32_t)options;
- (instancetype)initWithSpaceID:(uint64_t)space windows:(NSArray *)windows options:(uint32_t)options;
- (CGAffineTransform)affineTransform;
- (uint64_t)spaceID;
@end

static SEL bridgeSelector(void) { return sel_registerName("performWithWMBridgeDelegate"); }

static Class operationClass(NSString *name, SEL initializer) {
    Class cls = NSClassFromString(name);
    return cls && class_getInstanceMethod(cls, initializer) && class_respondsToSelector(cls, bridgeSelector()) ? cls : Nil;
}

static id perform(id operation) {
    if (!operation) return nil;
    return ((id (*)(id, SEL))objc_msgSend)(operation, bridgeSelector()) ?: operation;
}

static bool submit(id operation) {
    if (!operation) return false;
    ((id (*)(id, SEL))objc_msgSend)(operation, bridgeSelector());
    return true;
}

static NSArray *windowNumbers(const uint32_t *windows, size_t count) {
    NSMutableArray *numbers = [NSMutableArray arrayWithCapacity:count];
    for (size_t i = 0; i < count; i++) [numbers addObject:@(windows[i])];
    return numbers;
}

void kosmos_space_destroy(uint64_t space) {
    @try {
        Class cls = operationClass(@"SLSBridgedSpaceDestroyOperation", @selector(initWithSpaceID:));
        submit([[cls alloc] initWithSpaceID:space]);
    } @catch (NSException *exception) {}
}

static bool setAlpha(uint64_t space, float alpha) {
    Class cls = operationClass(@"SLSBridgedSpaceSetAlphaOperation", @selector(initWithSpaceID:alpha:));
    return submit([[cls alloc] initWithSpaceID:space alpha:alpha]);
}

static id readAlpha(uint64_t space) {
    Class cls = operationClass(@"SLSBridgedSpaceGetAlphaOperation", @selector(initWithSpaceID:));
    return perform([[cls alloc] initWithSpaceID:space]);
}

static bool setTransform(uint64_t space, CGAffineTransform transform) {
    Class cls = operationClass(@"SLSBridgedSpaceSetTransformOperation", @selector(initWithSpaceID:transform:options:));
    return submit([[cls alloc] initWithSpaceID:space transform:transform options:0]);
}

static bool readTransform(uint64_t space, CGAffineTransform *transform) {
    Class cls = operationClass(@"SLSBridgedSpaceGetTransformOperation", @selector(initWithSpaceID:));
    id result = perform([[cls alloc] initWithSpaceID:space]);
    if (![result respondsToSelector:@selector(affineTransform)]) return false;
    *transform = [result affineTransform];
    return true;
}

static uint64_t createSpace(int32_t absoluteLevel, CGAffineTransform wanted, float wantedAlpha) {
    uint64_t space = 0;
    @try {
        Class create = operationClass(@"SLSBridgedSpaceCreateOperation", @selector(initWithOptions:values:));
        id result = perform([[create alloc] initWithOptions:1 values:@{}]);
        if (![result respondsToSelector:@selector(spaceID)] || !(space = [result spaceID])) return 0;

        Class level = operationClass(@"SLSBridgedSpaceSetAbsoluteLevelOperation", @selector(initWithSpaceID:level:));
        if (!submit([[level alloc] initWithSpaceID:space level:absoluteLevel])) goto fail;

        CGAffineTransform actual;
        if (!setTransform(space, wanted) || !readTransform(space, &actual)
            || !CGAffineTransformEqualToTransform(actual, wanted)) goto fail;

        if (!setAlpha(space, wantedAlpha)) goto fail;
        id alpha = readAlpha(space);
        if (![alpha respondsToSelector:@selector(floatValue)] || [alpha floatValue] != wantedAlpha) goto fail;

        Class show = operationClass(@"SLSBridgedShowSpacesOperation", @selector(initWithSpaces:));
        if (!submit([[show alloc] initWithSpaces:@[@(space)]])) goto fail;
        return space;
    } @catch (NSException *exception) {}
fail:
    if (space) kosmos_space_destroy(space);
    return 0;
}

uint64_t kosmos_holding_create(void) {
    return createSpace(400, CGAffineTransformMakeTranslation(100000, 100000), 0);
}

uint64_t kosmos_float_space_create(int32_t level) {
    return createSpace(level, CGAffineTransformIdentity, 1);
}

bool kosmos_space_level(uint64_t space, int32_t *level) {
    @try {
        Class cls = operationClass(@"SLSBridgedSpaceGetAbsoluteLevelOperation", @selector(initWithSpaceID:));
        id result = perform([[cls alloc] initWithSpaceID:space]);
        SEL value = sel_registerName("int32Value");
        if (![result respondsToSelector:value]) return false;
        *level = ((int32_t (*)(id, SEL))objc_msgSend)(result, value);
        return true;
    } @catch (NSException *exception) { return false; }
}

void kosmos_space_set_transform(uint64_t space, CGAffineTransform transform) {
    @try { setTransform(space, transform); } @catch (NSException *exception) {}
}

void kosmos_space_set_alpha(uint64_t space, float alpha) {
    @try { setAlpha(space, alpha); } @catch (NSException *exception) {}
}

void kosmos_add_windows(uint64_t space, const uint32_t *windows, size_t count, bool exclusive) {
    if (!count) return;
    @try {
        Class cls = operationClass(@"SLSBridgedSpaceAddWindowsAndRemoveFromSpacesOperation",
                                   @selector(initWithSpaceID:windows:options:));
        submit([[cls alloc] initWithSpaceID:space windows:windowNumbers(windows, count) options:exclusive ? 7 : 0]);
    } @catch (NSException *exception) {}
}

void kosmos_remove_windows(uint64_t space, const uint32_t *windows, size_t count) {
    if (!count) return;
    @try {
        Class cls = operationClass(@"SLSBridgedRemoveWindowsFromSpacesOperation", @selector(initWithWindows:spaces:));
        submit([[cls alloc] initWithWindows:windowNumbers(windows, count) spaces:@[@(space)]]);
    } @catch (NSException *exception) {}
}

bool kosmos_barrier(uint64_t space) {
    @try {
        return [readAlpha(space) respondsToSelector:@selector(floatValue)];
    } @catch (NSException *exception) { return false; }
}

bool kosmos_space_read(uint64_t space, CGAffineTransform *transform, float *alpha) {
    @try {
        if (!readTransform(space, transform)) return false;
        id value = readAlpha(space);
        if (![value respondsToSelector:@selector(floatValue)]) return false;
        *alpha = [value floatValue];
        return true;
    } @catch (NSException *exception) { return false; }
}
