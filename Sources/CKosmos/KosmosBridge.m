#import "KosmosBridge.h"
#import "CKosmos.h"
#import <Carbon/Carbon.h>
#import <Foundation/Foundation.h>

CFArrayRef kosmos_space_windows(uint64_t space) {
    uint64_t setTags = 0, clearTags = 0;
    return SLSCopyWindowsWithOptionsAndTags(SLSMainConnectionID(), 0, (__bridge CFArrayRef)@[@(space)], 7,
                                            &setTags, &clearTags);
}

extern CFArrayRef SLSCopySpacesForWindows(SLSConnectionID cid, int selector, CFArrayRef windows);

CFArrayRef kosmos_window_spaces(uint32_t window) {
    return SLSCopySpacesForWindows(SLSMainConnectionID(), 7, (__bridge CFArrayRef)@[@(window)]);
}

// The same front-process call as yabai and Amethyst.
extern CGError _SLPSSetFrontProcessWithOptions(ProcessSerialNumber *psn, uint32_t window, uint32_t mode);
extern CGError SLPSPostEventRecordTo(ProcessSerialNumber *psn, uint8_t *bytes);
extern CGError _SLPSGetFrontProcess(ProcessSerialNumber *psn);
// The second argument receives one byte of the reply, 1 in every read so far; its meaning
// is not known.
extern CGError SLPSGetKeyFocusProcess(ProcessSerialNumber *psn, uint8_t *unknown);
static const uint32_t kCPSUserGenerated = 0x200;
static const uint32_t kCPSNoWindows = 0x400;

static bool processForPID(pid_t pid, ProcessSerialNumber *psn) {
#pragma clang diagnostic push
#pragma clang diagnostic ignored "-Wdeprecated-declarations" // the documented way to get a PSN
    return GetProcessForPID(pid, psn) == noErr;
#pragma clang diagnostic pop
}

bool kosmos_make_key(pid_t pid, uint32_t window) {
    ProcessSerialNumber psn;
    if (!processForPID(pid, &psn)) return false;
    if (_SLPSSetFrontProcessWithOptions(&psn, window, kCPSUserGenerated) != kCGErrorSuccess) return false;
    // One left mouse down keys the window, as alt-tab and Loop post it, far past every
    // display: a NaN location quits Chromium web apps (yabai #2816), and one near the frame
    // lands in the resize region on macOS 27 (alt-tab #5900). A buffer under 0x100 bytes
    // crashed the encoder (yabai #1961).
    uint8_t bytes[0x100] = {0};
    bytes[0x04] = 0xf8;
    bytes[0x08] = 0x01; // kCGEventLeftMouseDown
    CGPoint location = {300000, 300000};
    memcpy(bytes + 0x20, &location, sizeof(location));
    bytes[0x3a] = 0x10;
    memcpy(bytes + 0x3c, &window, sizeof(uint32_t));
    return SLPSPostEventRecordTo(&psn, bytes) == kCGErrorSuccess;
}

// yabai's window_manager_focus_window_without_raise, which AutoRaise carries under
// FOCUS_FIRST (AutoRaise.mm:204): AppKit-defined records (type 0x0d), 0x8a = 0x02 to the key
// window and, 10 ms later, 0x8a = 0x01 to the target, then the key record.
bool kosmos_make_key_in_place(pid_t pid, uint32_t window, uint32_t keyWindow) {
    ProcessSerialNumber psn;
    if (!processForPID(pid, &psn)) return false;
    uint8_t bytes[0x100] = {0};
    bytes[0x04] = 0xf8;
    bytes[0x08] = 0x0d;
    bytes[0x8a] = 0x02;
    memcpy(bytes + 0x3c, &keyWindow, sizeof(uint32_t));
    if (SLPSPostEventRecordTo(&psn, bytes) != kCGErrorSuccess) return false;
    // yabai: some apps are confused by the two records at once.
    usleep(10000);
    bytes[0x8a] = 0x01;
    memcpy(bytes + 0x3c, &window, sizeof(uint32_t));
    if (SLPSPostEventRecordTo(&psn, bytes) != kCGErrorSuccess) return false;
    return kosmos_make_key(pid, window);
}

pid_t kosmos_front_pid(void) {
    ProcessSerialNumber psn = {0};
    pid_t pid = 0;
    if (_SLPSGetFrontProcess(&psn) != kCGErrorSuccess) return 0;
#pragma clang diagnostic push
#pragma clang diagnostic ignored "-Wdeprecated-declarations" // the pid of a PSN
    return GetProcessPID(&psn, &pid) == noErr ? pid : 0;
#pragma clang diagnostic pop
}

pid_t kosmos_key_focus_pid(void) {
    ProcessSerialNumber psn = {0};
    uint8_t unknown = 0;
    pid_t pid = 0;
    if (SLPSGetKeyFocusProcess(&psn, &unknown) != kCGErrorSuccess) return 0;
#pragma clang diagnostic push
#pragma clang diagnostic ignored "-Wdeprecated-declarations" // the pid of a PSN
    return GetProcessPID(&psn, &pid) == noErr ? pid : 0;
#pragma clang diagnostic pop
}

bool kosmos_front_without_windows(pid_t pid) {
    ProcessSerialNumber psn;
    if (!processForPID(pid, &psn)) return false;
    return _SLPSSetFrontProcessWithOptions(&psn, 0, kCPSNoWindows) == kCGErrorSuccess;
}
