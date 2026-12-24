import Foundation
import os
import Synchronization

private let switchLog = Logger(subsystem: "io.github.st-eez.kosmos", category: "focus")

/// Turns the private focus path off (docs/focus-paths.md). Two bytes in a file mapped shared outlive
/// the process: the first is set during a private call, so a crash inside one is found at the
/// next launch, and the second holds why the path is off, on the main actor only.
final class FocusKillSwitch: @unchecked Sendable {
    enum Reason: UInt8 {
        case crashed = 1
        case wrongWindows = 2
    }

    private let bytes: UnsafeMutablePointer<UInt8>
    /// The private calls running now.
    private let inside = Mutex(0)

    init(url: URL) {
        let size = 2
        let fd = open(url.path, O_RDWR | O_CREAT | O_CLOEXEC | O_NOFOLLOW, 0o600)
        defer { if fd >= 0 { close(fd) } }
        let mapped = fd >= 0 && ftruncate(fd, off_t(size)) == 0
            ? mmap(nil, size, PROT_READ | PROT_WRITE, MAP_SHARED, fd, 0) : MAP_FAILED
        if let mapped, mapped != MAP_FAILED {
            bytes = mapped.bindMemory(to: UInt8.self, capacity: size)
        } else {
            switchLog.error("\(url.path, privacy: .public) not mapped (\(errno)); a crash in private focus will not be remembered")
            bytes = .allocate(capacity: size)
            bytes.initialize(repeating: 0, count: size)
        }
        if bytes[0] != 0 {
            bytes[0] = 0
            bytes[1] = Reason.crashed.rawValue
            switchLog.fault("the last run stopped inside a private focus call; focus uses the public path")
        }
        if let reason = Reason(rawValue: bytes[1]) {
            switchLog.notice("private focus is off (\(String(describing: reason), privacy: .public)) until a config reload")
        } else {
            bytes[1] = 0
        }
    }

    /// Main actor only, like `offReason`, `turnOff` and `turnOn`.
    var isOn: Bool { bytes[1] == 0 }

    var offReason: Reason? { Reason(rawValue: bytes[1]) }

    /// The focus queue's calls and an app worker's can overlap, so the byte stays set until the
    /// last one returns: about 5 ns a call uncontended (docs/focus-paths.md).
    func guarded(_ call: () -> Bool) -> Bool {
        inside.withLock { count in
            count += 1
            bytes[0] = 1
        }
        defer {
            inside.withLock { count in
                count -= 1
                if count == 0 { bytes[0] = 0 }
            }
        }
        return call()
    }

    func turnOff(_ reason: Reason) {
        bytes[1] = reason.rawValue
    }

    func turnOn() {
        bytes[1] = 0
    }
}
