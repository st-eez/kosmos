/// Pure concealment state machine planning whole-app hiding (`NSRunningApplication.hide/unhide`)
/// and split-app window minimization (`kAXMinimizedAttribute`) for regular apps (docs/hiding.md).
public struct ConcealLedger: Equatable, Sendable {
    public struct AppDemand: Equatable, Sendable {
        /// Managed, non-parked windows that must be visible now (shown workspaces plus any active peek).
        public var wantedVisible: Set<WindowID>
        /// Managed, non-parked windows that must be concealed now (hidden workspaces minus any active peek).
        public var wantedHidden: Set<WindowID>
        /// True when whole-app hide would conceal something it must not (such as a native fullscreen
        /// window, a dragged window, or an unmanaged visible window on screen).
        public var blocksWholeAppHide: Bool

        public init(wantedVisible: Set<WindowID> = [], wantedHidden: Set<WindowID> = [],
                    blocksWholeAppHide: Bool = false) {
            self.wantedVisible = wantedVisible
            self.wantedHidden = wantedHidden
            self.blocksWholeAppHide = blocksWholeAppHide
        }
    }

    /// Operations executed BEFORE focus switches to the incoming workspace.
    public struct RevealStep: Equatable, Sendable {
        /// Windows of a currently-hidden app transitioning to split mode: minimized while the app
        /// is still hidden so they never flash on screen when the app unhides.
        public var minimizeBeforeUnhide: [Int32: [WindowID]] = [:]
        /// Apps to unhide via `NSRunningApplication.unhide()`.
        public var unhideApps: [Int32] = []
        /// Kosmos-minimized windows to restore via `kAXMinimizedAttribute = false`.
        public var unminimizeWindows: [Int32: [WindowID]] = [:]

        public var isEmpty: Bool {
            minimizeBeforeUnhide.isEmpty && unhideApps.isEmpty && unminimizeWindows.isEmpty
        }
    }

    /// Operations executed AFTER focus leaves outgoing apps.
    public struct ConcealStep: Equatable, Sendable {
        /// Apps to hide whole via `NSRunningApplication.hide()`.
        public var hideApps: [Int32] = []
        /// Windows of unhidden apps to minimize via `kAXMinimizedAttribute = true`.
        public var minimizeWindows: [Int32: [WindowID]] = [:]

        public var isEmpty: Bool {
            hideApps.isEmpty && minimizeWindows.isEmpty
        }
    }

    public struct Plan: Equatable, Sendable {
        public var reveal = RevealStep()
        public var conceal = ConcealStep()

        public var isEmpty: Bool { reveal.isEmpty && conceal.isEmpty }
    }

    /// Apps Kosmos currently holds hidden via `NSRunningApplication.hide()`.
    public private(set) var hiddenApps: Set<Int32> = []
    /// Windows Kosmos currently holds minimized via `kAXMinimizedAttribute = true`, mapped to their owning pid.
    public private(set) var minimizedOwners: [WindowID: Int32] = [:]

    public init(hiddenApps: Set<Int32> = [], minimizedOwners: [WindowID: Int32] = [:]) {
        self.hiddenApps = hiddenApps
        self.minimizedOwners = minimizedOwners
    }

    public func isAppHidden(_ pid: Int32) -> Bool { hiddenApps.contains(pid) }

    public func isWindowMinimized(_ id: WindowID) -> Bool { minimizedOwners[id] != nil }

    public func isConcealed(_ id: WindowID, pid: Int32?) -> Bool {
        minimizedOwners[id] != nil || pid.map(hiddenApps.contains) == true
    }

    /// Computes ordered reveal and conceal steps from the current ledger state to `demands`.
    /// When `canConceal` is false, all Kosmos-concealed apps and windows are revealed and nothing
    /// new is concealed. `holdingApps` and `holdingWindows` preserve adopted entries whose
    /// windows have not been admitted yet during startup handover.
    public func plan(demands: [Int32: AppDemand], canConceal: Bool = true,
                     holdingApps: Set<Int32> = [], holdingWindows: [WindowID: Int32] = [:]) -> Plan {
        var minimizedByPID: [Int32: Set<WindowID>] = [:]
        for (window, pid) in minimizedOwners {
            minimizedByPID[pid, default: []].insert(window)
        }
        var heldWindowsByPID: [Int32: Set<WindowID>] = [:]
        for (window, pid) in holdingWindows {
            heldWindowsByPID[pid, default: []].insert(window)
        }

        let allPIDs = Set(demands.keys).union(hiddenApps).union(minimizedByPID.keys).sorted()
        var plan = Plan()

        for pid in allPIDs {
            var demand = demands[pid] ?? AppDemand()
            demand.wantedHidden.subtract(demand.wantedVisible)
            let wasHidden = hiddenApps.contains(pid)
            let currentlyMinimized = minimizedByPID[pid] ?? []
            let heldWindows = heldWindowsByPID[pid] ?? []

            // Case 0: cannot conceal -> reveal everything Kosmos holds.
            if !canConceal {
                if wasHidden { plan.reveal.unhideApps.append(pid) }
                if !currentlyMinimized.isEmpty {
                    plan.reveal.unminimizeWindows[pid] = currentlyMinimized.sorted()
                }
                continue
            }

            // Case 1: nothing wanted hidden yet -> reveal everything not held by startup adoption.
            if demand.wantedHidden.isEmpty {
                if wasHidden, !holdingApps.contains(pid) {
                    plan.reveal.unhideApps.append(pid)
                }
                let unmin = currentlyMinimized.subtracting(heldWindows.subtracting(demand.wantedVisible)).sorted()
                if !unmin.isEmpty {
                    plan.reveal.unminimizeWindows[pid] = unmin
                }
                continue
            }

            let effectiveHidden = demand.wantedHidden.union(heldWindows.subtracting(demand.wantedVisible))

            // Whole-app hidden: only hidden windows, nothing blocking whole-app hide.
            if demand.wantedVisible.isEmpty && !demand.blocksWholeAppHide {
                if !wasHidden { plan.conceal.hideApps.append(pid) }
                let staleMinimized = currentlyMinimized.subtracting(effectiveHidden)
                if !staleMinimized.isEmpty {
                    plan.reveal.unminimizeWindows[pid] = staleMinimized.sorted()
                }
                continue
            }

            // Split-app minimized: some visible or blocked, some wanted hidden.
            let toMinimize = effectiveHidden.subtracting(currentlyMinimized).sorted()
            let toUnminimize = currentlyMinimized.subtracting(effectiveHidden).sorted()

            if wasHidden {
                // Zero-flash transition: minimize hidden windows while the app is still hidden,
                // then unhide the app, then unminimize any previously-minimized visible windows.
                if !toMinimize.isEmpty { plan.reveal.minimizeBeforeUnhide[pid] = toMinimize }
                plan.reveal.unhideApps.append(pid)
                if !toUnminimize.isEmpty { plan.reveal.unminimizeWindows[pid] = toUnminimize }
            } else {
                if !toUnminimize.isEmpty { plan.reveal.unminimizeWindows[pid] = toUnminimize }
                if !toMinimize.isEmpty { plan.conceal.minimizeWindows[pid] = toMinimize }
            }
        }

        return plan
    }

    /// Commits only the reveal operations that actually confirmed on macOS.
    public mutating func commitReveal(minimizedBeforeUnhide: [WindowID: Int32] = [:], unhiddenApps: Set<Int32> = [],
                                      unminimizedWindows: Set<WindowID> = []) {
        for (id, pid) in minimizedBeforeUnhide { minimizedOwners[id] = pid }
        hiddenApps.subtract(unhiddenApps)
        for id in unminimizedWindows { minimizedOwners[id] = nil }
    }

    /// Commits only the conceal operations that actually confirmed on macOS.
    public mutating func commitConceal(hiddenApps newlyHidden: Set<Int32> = [],
                                       minimizedWindows newlyMinimized: [WindowID: Int32] = [:]) {
        hiddenApps.formUnion(newlyHidden)
        for (id, pid) in newlyMinimized { minimizedOwners[id] = pid }
    }

    /// Removes `pid` from hidden tracking (external unhide via Cmd-Tab, Dock, or app self-unhide).
    @discardableResult
    public mutating func removeHiddenApp(_ pid: Int32) -> Bool {
        hiddenApps.remove(pid) != nil
    }

    /// Removes `id` from minimized tracking (external unminimize, window close, or tab replace).
    @discardableResult
    public mutating func removeMinimized(_ id: WindowID) -> Bool {
        minimizedOwners.removeValue(forKey: id) != nil
    }

    /// Drops an exited app and all of its minimized windows.
    public mutating func forget(app pid: Int32) {
        hiddenApps.remove(pid)
        minimizedOwners = minimizedOwners.filter { $0.value != pid }
    }
}
