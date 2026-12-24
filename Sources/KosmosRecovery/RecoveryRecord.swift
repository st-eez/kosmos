import Foundation

/// A process, identified across pid reuse by its start time.
public struct ProcessIdentity: Hashable, Codable, Sendable {
    public let pid: Int32
    /// Microseconds since 1970.
    public let start: UInt64

    public init(pid: Int32, start: UInt64) {
        self.pid = pid
        self.start = start
    }

    /// sysctl reads another user's process, such as WindowServer; proc_pidinfo does not.
    public static func of(_ pid: Int32) -> ProcessIdentity? {
        var mib = [CTL_KERN, KERN_PROC, KERN_PROC_PID, pid]
        var info = kinfo_proc()
        var size = MemoryLayout<kinfo_proc>.size
        guard sysctl(&mib, 4, &info, &size, nil, 0) == 0, size > 0 else { return nil }
        return identity(info)
    }

    public static var current: ProcessIdentity { of(getpid())! }

    /// A record written under another WindowServer names apps and windows from an earlier session.
    public static func windowServer() -> ProcessIdentity? {
        var mib = [CTL_KERN, KERN_PROC, KERN_PROC_ALL, 0]
        var size = 0
        guard sysctl(&mib, 4, nil, &size, nil, 0) == 0 else { return nil }
        var processes = [kinfo_proc](repeating: kinfo_proc(), count: size / MemoryLayout<kinfo_proc>.size + 16)
        size = processes.count * MemoryLayout<kinfo_proc>.size
        guard sysctl(&mib, 4, &processes, &size, nil, 0) == 0 else { return nil }
        let windowServer = processes.prefix(size / MemoryLayout<kinfo_proc>.size).first { info in
            withUnsafeBytes(of: info.kp_proc.p_comm) { String(decoding: $0.prefix { $0 != 0 }, as: UTF8.self) } == "WindowServer"
        }
        return windowServer.map(identity)
    }

    private static func identity(_ info: kinfo_proc) -> ProcessIdentity {
        let start = info.kp_proc.p_un.__p_starttime
        return ProcessIdentity(pid: info.kp_proc.p_pid,
                               start: UInt64(start.tv_sec) * 1_000_000 + UInt64(start.tv_usec))
    }
}

/// What recovery needs to restore every app and split-app window Kosmos concealed (docs/hiding.md).
public struct RecoveryRecord: Equatable, Sendable {
    public struct MinimizedWindow: Equatable, Hashable, Sendable {
        public let id: UInt32
        public let owner: ProcessIdentity

        public init(id: UInt32, owner: ProcessIdentity) {
            self.id = id
            self.owner = owner
        }
    }

    public var windowServer: ProcessIdentity
    /// Regular apps Kosmos hid via `NSRunningApplication.hide()`.
    public var hiddenApps: [ProcessIdentity]
    /// Split-app windows Kosmos minimized via `kAXMinimizedAttribute`.
    public var minimizedWindows: [MinimizedWindow]

    public var isEmpty: Bool { hiddenApps.isEmpty && minimizedWindows.isEmpty }

    public init(windowServer: ProcessIdentity, hiddenApps: [ProcessIdentity] = [],
                minimizedWindows: [MinimizedWindow] = []) {
        self.windowServer = windowServer
        self.hiddenApps = hiddenApps
        self.minimizedWindows = minimizedWindows
    }

    static let magic: UInt32 = 0x4b4f534d   // "KOSM"
    /// script/bundle.sh copies this line's value into Info.plist as KosmosRecordVersion. A
    /// Kosmos hands the record over only to a build that reads this version (`kosmos handover`).
    public static let version: UInt32 = 2

    /// Decoder bounds; `RecordFile.capacity` (4080 bytes) also limits total encoded length.
    static let maxApps = 256
    static let maxWindows = 256

    func encoded() -> [UInt8]? {
        guard hiddenApps.count <= Self.maxApps, minimizedWindows.count <= Self.maxWindows else { return nil }
        var bytes: [UInt8] = []
        func put<T: FixedWidthInteger>(_ value: T) { withUnsafeBytes(of: value.littleEndian) { bytes += $0 } }
        put(Self.magic); put(Self.version)
        put(windowServer.pid); put(windowServer.start)
        put(UInt32(hiddenApps.count))
        for app in hiddenApps { put(app.pid); put(app.start) }
        put(UInt32(minimizedWindows.count))
        for window in minimizedWindows { put(window.id); put(window.owner.pid); put(window.owner.start) }
        return bytes
    }

    init?(decoding bytes: some Collection<UInt8>) {
        var bytes = bytes[...]
        func take<T: FixedWidthInteger>(_: T.Type = T.self) -> T? {
            let size = MemoryLayout<T>.size
            guard bytes.count >= size else { return nil }
            var value = T.zero
            withUnsafeMutableBytes(of: &value) { $0.copyBytes(from: bytes.prefix(size)) }
            bytes = bytes.dropFirst(size)
            return T(littleEndian: value)
        }
        guard take(UInt32.self) == Self.magic, take(UInt32.self) == Self.version,
              let wsPid: Int32 = take(), let wsStart: UInt64 = take(),
              let appCount: UInt32 = take(), appCount <= Self.maxApps else { return nil }
        var hiddenApps: [ProcessIdentity] = []
        for _ in 0..<appCount {
            guard let pid: Int32 = take(), let start: UInt64 = take() else { return nil }
            hiddenApps.append(ProcessIdentity(pid: pid, start: start))
        }
        guard let windowCount: UInt32 = take(), windowCount <= Self.maxWindows else { return nil }
        var minimizedWindows: [MinimizedWindow] = []
        for _ in 0..<windowCount {
            guard let id: UInt32 = take(), let pid: Int32 = take(), let start: UInt64 = take() else { return nil }
            minimizedWindows.append(MinimizedWindow(id: id, owner: ProcessIdentity(pid: pid, start: start)))
        }
        guard bytes.isEmpty else { return nil }
        self.init(windowServer: ProcessIdentity(pid: wsPid, start: wsStart),
                  hiddenApps: hiddenApps, minimizedWindows: minimizedWindows)
    }
}
