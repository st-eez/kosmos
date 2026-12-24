import Foundation
import Testing
@testable import KosmosRecovery

private func temporaryFile() -> URL {
    FileManager.default.temporaryDirectory.appending(path: "kosmos-record-\(UUID().uuidString)")
}

private let wsIdentity = ProcessIdentity(pid: 42, start: 1_790_000_000_000_000)

private func record(apps: Int = 0, windows: Int = 0) -> RecoveryRecord {
    RecoveryRecord(
        windowServer: wsIdentity,
        hiddenApps: (0..<apps).map { ProcessIdentity(pid: Int32(100 + $0), start: UInt64(1000 + $0)) },
        minimizedWindows: (0..<windows).map {
            .init(id: UInt32(500 + $0), owner: ProcessIdentity(pid: Int32(200 + $0), start: UInt64(2000 + $0)))
        }
    )
}

@Test func crc32MatchesTheStandardCheckValue() {
    let crc = Array("123456789".utf8).withUnsafeBytes { RecordFile.crc32($0) }
    #expect(crc == 0xCBF4_3926)
    #expect(Array("12345".utf8).withUnsafeBytes { head in Array("6789".utf8).withUnsafeBytes { RecordFile.crc32(head, $0) } } == crc)
}

@Test func emptyFileHasNoRecord() throws {
    let url = temporaryFile()
    defer { try? FileManager.default.removeItem(at: url) }
    #expect(try RecordFile(url: url).read() == nil)
}

@Test func newestPublishWinsAndSurvivesReopening() throws {
    let url = temporaryFile()
    defer { try? FileManager.default.removeItem(at: url) }
    let file = try RecordFile(url: url)
    file.publish(record(apps: 1))
    file.publish(record(apps: 2, windows: 3))
    file.publish(record(apps: 1, windows: 1))
    #expect(try RecordFile(url: url).read() == record(apps: 1, windows: 1))
    #expect(RecordFile.peek(url) == record(apps: 1, windows: 1))
    #expect(RecordFile.peek(temporaryFile()) == nil)
}

@Test func tornSlotFallsBackToTheOlderRecord() throws {
    let url = temporaryFile()
    defer { try? FileManager.default.removeItem(at: url) }
    let file = try RecordFile(url: url)
    file.publish(record(apps: 1))            // slot 0
    file.publish(record(apps: 2, windows: 2)) // slot 1
    let handle = try FileHandle(forUpdating: url)
    try handle.seek(toOffset: UInt64(RecordFile.slotSize + RecordFile.headerSize + 20))
    try handle.write(contentsOf: Data([0xAB]))
    try handle.close()
    #expect(try RecordFile(url: url).read() == record(apps: 1))
}

@Test func recordThatDoesNotFitIsRefused() throws {
    let url = temporaryFile()
    defer { try? FileManager.default.removeItem(at: url) }
    let file = try RecordFile(url: url)
    #expect(file.publish(record(apps: 100, windows: 100)))
    #expect(!file.publish(record(apps: 200, windows: 200)))
    #expect(file.read()?.hiddenApps.count == 100)
}

@Test func clearRemovesTheRecord() throws {
    let url = temporaryFile()
    defer { try? FileManager.default.removeItem(at: url) }
    let file = try RecordFile(url: url)
    file.publish(record(apps: 1))
    file.clear()
    #expect(file.read() == nil)
}

@Test func identitiesComeFromTheKernel() throws {
    let me = try #require(ProcessIdentity.of(getpid()))
    #expect(me.start > 1_700_000_000_000_000)
    #expect(ProcessIdentity.windowServer() != nil)
}

@Test func recordV2BytesAreStableAndRejectV1() throws {
    let written = RecoveryRecord(
        windowServer: ProcessIdentity(pid: 1, start: 2),
        hiddenApps: [ProcessIdentity(pid: 3, start: 4)],
        minimizedWindows: [.init(id: 6, owner: ProcessIdentity(pid: 7, start: 8))]
    )
    let expected: [UInt8] = [
        0x4d, 0x53, 0x4f, 0x4b, 2, 0, 0, 0,           // magic "KOSM", version 2
        1, 0, 0, 0, 2, 0, 0, 0, 0, 0, 0, 0,           // WindowServer pid, start
        1, 0, 0, 0,                                   // 1 hidden app:
        3, 0, 0, 0, 4, 0, 0, 0, 0, 0, 0, 0,           // pid, start
        1, 0, 0, 0,                                   // 1 minimized window:
        6, 0, 0, 0, 7, 0, 0, 0, 8, 0, 0, 0, 0, 0, 0, 0, // id, owner pid, start
    ]
    #expect(written.encoded() == expected)
    #expect(RecoveryRecord(decoding: expected) == written)
    // Truncated or trailing bytes are rejected.
    #expect(RecoveryRecord(decoding: expected.dropLast()) == nil)
    #expect(RecoveryRecord(decoding: expected + [0]) == nil)
    // Version 1 bytes are rejected cleanly.
    var v1 = expected
    v1[4] = 1
    #expect(RecoveryRecord(decoding: v1) == nil)
}

@Test func theLockFileNamesItsHolder() throws {
    let url = temporaryFile()
    defer { try? FileManager.default.removeItem(at: url) }
    let lock = try #require(try FileLock(url))
    #expect(FileLock.holder(url) == nil)
    lock.name(wsIdentity)
    #expect(FileLock.holder(url) == wsIdentity)
    lock.name(ProcessIdentity(pid: 7, start: 9))
    #expect(FileLock.holder(url) == ProcessIdentity(pid: 7, start: 9))
    try Data("7".utf8).write(to: url)
    #expect(FileLock.holder(url) == nil)
}

@Test func theSuccessorIsALiveProcessNamedOtherThanTheOneThatExited() throws {
    let url = temporaryFile()
    defer { try? FileManager.default.removeItem(at: url) }
    let lock = try #require(try FileLock(url))
    let live = ProcessIdentity.current
    lock.name(live)
    #expect(FileLock.successor(at: url, excluding: nil) == live)
    #expect(FileLock.successor(at: url, excluding: live.pid + 1) == live)
    #expect(FileLock.successor(at: url, excluding: live.pid) == nil)
    lock.name(ProcessIdentity(pid: live.pid, start: live.start + 1))
    #expect(FileLock.successor(at: url, excluding: nil) == nil)
}

@Test func recordBeyondDecoderLimitsIsRefused() throws {
    let url = temporaryFile()
    defer { try? FileManager.default.removeItem(at: url) }
    let file = try RecordFile(url: url)
    #expect(file.publish(record(apps: 256)))
    #expect(!file.publish(record(apps: 257)))
    #expect(file.read()?.hiddenApps.count == 256)
}
