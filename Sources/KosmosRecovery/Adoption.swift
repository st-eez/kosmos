/// What a Kosmos that takes over the recovery record keeps concealed across a handover until
/// the inventory admits each app's windows (docs/hiding.md).
public struct Adoption: Equatable, Sendable {
    /// Hidden apps adopted at launch that have not yet had a window admitted.
    public private(set) var unadmittedApps: Set<Int32> = []
    /// Minimized windows adopted at launch that have not yet been admitted.
    public private(set) var unadmittedWindows: [UInt32: Int32] = [:]

    public var isEmpty: Bool { unadmittedApps.isEmpty && unadmittedWindows.isEmpty }

    public init(hiddenApps: Set<Int32> = [], minimizedOwners: [UInt32: Int32] = [:]) {
        unadmittedApps = hiddenApps
        unadmittedWindows = minimizedOwners
    }

    /// Once a window is admitted into the session, its workspace controls its concealment and
    /// its app is known to the session.
    public mutating func admitted(_ window: UInt32, pid: Int32) {
        unadmittedApps.remove(pid)
        unadmittedWindows[window] = nil
    }

    /// What the admission bound reveals: adopted apps and minimized windows that were never
    /// admitted and are still concealed by Kosmos.
    public func reveal(isAppConcealed: (Int32) -> Bool, isWindowMinimized: (UInt32) -> Bool)
        -> (apps: [Int32], windows: [UInt32]) {
        let apps = unadmittedApps.filter(isAppConcealed).sorted()
        let windows = unadmittedWindows.keys.filter(isWindowMinimized).sorted()
        return (apps, windows)
    }
}
