/// Pure concealment state machine planning whole-app hiding (`NSRunningApplication.hide/unhide`)
/// and split-app window minimization (`kAXMinimizedAttribute`) for regular apps (docs/hiding.md).
public struct ConcealLedger: Equatable, Sendable {
    public struct AppDemand: Equatable, Sendable {
        /// Managed, non-parked windows that must be visible now (shown workspaces plus any active peek).
        public var wantedVisible: Set<WindowID>
        /// Managed, non-parked windows that must be concealed now (hidden workspaces minus any active peek).
        public var wantedHidden: Set<WindowID>
        /// Parked managed windows (user Cmd-H, user Cmd-M, native fullscreen, closed-and-kept).
        /// Kosmos never unminimizes a parked window while it remains parked.
        public var parked: Set<WindowID>
        /// True when whole-app hide would conceal something it must not (such as a native fullscreen
        /// window, a dragged window, or an unmanaged visible window on screen).
        public var blocksWholeAppHide: Bool

        public init(wantedVisible: Set<WindowID> = [], wantedHidden: Set<WindowID> = [],
                    parked: Set<WindowID> = [], blocksWholeAppHide: Bool = false) {
            self.wantedVisible = wantedVisible
            self.wantedHidden = wantedHidden
            self.parked = parked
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

    /// Apps Kosmos confirmed hidden via `NSRunningApplication.hide()`.
    public private(set) var hiddenApps: Set<Int32> = []
    /// Apps to which Kosmos sent `hide()` that did not confirm within the wait window; they stay
    /// owned and recorded until observed hidden, revealed, or exited.
    public private(set) var pendingHideApps: Set<Int32> = []
    /// Windows Kosmos confirmed minimized via `kAXMinimizedAttribute = true`, mapped to their owning pid.
    public private(set) var minimizedOwners: [WindowID: Int32] = [:]
    /// Windows to which Kosmos sent minimize that did not confirm within the wait window; they stay
    /// owned and recorded until observed minimized, revealed, closed, or exited.
    public private(set) var pendingMinimizedOwners: [WindowID: Int32] = [:]

    /// All apps that must stay in the recovery record (confirmed plus pending unconfirmed hides).
    public var recordHiddenApps: Set<Int32> { hiddenApps.union(pendingHideApps) }

    /// All minimized windows that must stay in the recovery record (confirmed plus pending).
    public var recordMinimizedOwners: [WindowID: Int32] {
        minimizedOwners.merging(pendingMinimizedOwners) { confirmed, _ in confirmed }
    }

    public init(hiddenApps: Set<Int32> = [], minimizedOwners: [WindowID: Int32] = [:]) {
        self.hiddenApps = hiddenApps
        self.minimizedOwners = minimizedOwners
    }

    public func isAppHidden(_ pid: Int32) -> Bool {
        hiddenApps.contains(pid) || pendingHideApps.contains(pid)
    }

    public func isWindowMinimized(_ id: WindowID) -> Bool {
        minimizedOwners[id] != nil || pendingMinimizedOwners[id] != nil
    }

    public func isConcealed(_ id: WindowID, pid: Int32?) -> Bool {
        isWindowMinimized(id) || pid.map(isAppHidden) == true
    }

    /// Computes ordered reveal and conceal steps from the current ledger state to `demands`.
    /// - `canConceal`: when false, all Kosmos-concealed apps and windows are revealed and nothing new is concealed.
    /// - `holdingApps`/`holdingWindows`: preserve adopted entries whose windows have not been admitted yet.
    /// - `deferReveal`: windows whose reveal belongs to a later waiting `BatchOrder` batch (frame writes still landing).
    /// - `deferConceal`: windows whose conceal belongs only to a later waiting `BatchOrder` batch.
    /// - `deferFrontmostPID`: when focus was deferred to a newer batch, avoids concealing the currently frontmost app early.
    public func plan(demands: [Int32: AppDemand], canConceal: Bool = true,
                     holdingApps: Set<Int32> = [], holdingWindows: [WindowID: Int32] = [:],
                     deferReveal: Set<WindowID> = [], deferConceal: Set<WindowID> = [],
                     deferFrontmostPID: Int32? = nil) -> Plan {
        let allHidden = recordHiddenApps
        let allMinimized = recordMinimizedOwners

        var confirmedMinByPID: [Int32: Set<WindowID>] = [:]
        for (window, pid) in minimizedOwners { confirmedMinByPID[pid, default: []].insert(window) }
        var allMinByPID: [Int32: Set<WindowID>] = [:]
        for (window, pid) in allMinimized { allMinByPID[pid, default: []].insert(window) }
        var heldWindowsByPID: [Int32: Set<WindowID>] = [:]
        for (window, pid) in holdingWindows { heldWindowsByPID[pid, default: []].insert(window) }

        let allPIDs = Set(demands.keys).union(allHidden).union(allMinByPID.keys).sorted()
        var plan = Plan()

        for pid in allPIDs {
            var demand = demands[pid] ?? AppDemand()
            demand.wantedHidden.subtract(demand.wantedVisible)
            // Keep windows whose reveal is waiting for landing frame writes concealed for now.
            if !deferReveal.isEmpty {
                let deferred = demand.wantedVisible.filter { deferReveal.contains($0) && isConcealed($0, pid: pid) }
                if !deferred.isEmpty {
                    demand.wantedVisible.subtract(deferred)
                    demand.wantedHidden.formUnion(deferred)
                }
            }

            let confirmedHidden = hiddenApps.contains(pid)
            let ownedHidden = allHidden.contains(pid)
            let confirmedMinimized = confirmedMinByPID[pid] ?? []
            let ownedMinimized = allMinByPID[pid] ?? []
            let heldWindows = heldWindowsByPID[pid] ?? []

            // Case 0: cannot conceal -> reveal everything Kosmos holds (confirmed or pending).
            if !canConceal {
                if ownedHidden { plan.reveal.unhideApps.append(pid) }
                let toUnmin = ownedMinimized.subtracting(demand.parked).sorted()
                if !toUnmin.isEmpty { plan.reveal.unminimizeWindows[pid] = toUnmin }
                continue
            }

            // Windows we must not unminimize: parked by user/app (e.g. Cmd-H on a split app) or held for adoption.
            let protectedMinimized = ownedMinimized.intersection(
                demand.parked.union(heldWindows.subtracting(demand.wantedVisible))
            )

            // Case 1: nothing wanted hidden -> reveal un-held hidden apps and un-protected minimized windows.
            if demand.wantedHidden.isEmpty {
                if ownedHidden, !holdingApps.contains(pid) {
                    plan.reveal.unhideApps.append(pid)
                }
                let unmin = ownedMinimized.subtracting(protectedMinimized).sorted()
                if !unmin.isEmpty { plan.reveal.unminimizeWindows[pid] = unmin }
                continue
            }

            let effectiveHidden = demand.wantedHidden.union(protectedMinimized)

            // Case 2: whole-app hidden (only hidden windows, nothing blocking whole-app hide).
            if demand.wantedVisible.isEmpty && !demand.blocksWholeAppHide {
                let unconcealed = demand.wantedHidden.subtracting(ownedMinimized)
                let deferred = !deferConceal.isEmpty && !unconcealed.isDisjoint(with: deferConceal)
                if !confirmedHidden, !deferred, pid != deferFrontmostPID {
                    plan.conceal.hideApps.append(pid)
                }
                let staleMinimized = ownedMinimized.subtracting(effectiveHidden).sorted()
                if !staleMinimized.isEmpty { plan.reveal.unminimizeWindows[pid] = staleMinimized }
                continue
            }

            // Case 3: split-app minimized (some visible or blocked, some wanted hidden).
            let rawToMinimize = effectiveHidden.subtracting(confirmedMinimized)
            let toUnminimize = ownedMinimized.subtracting(effectiveHidden).sorted()

            if ownedHidden {
                // Zero-flash transition: minimize hidden windows while the app is still hidden,
                // then unhide the app, then unminimize any previously-minimized visible windows.
                let preMin = rawToMinimize.sorted()
                if !preMin.isEmpty { plan.reveal.minimizeBeforeUnhide[pid] = preMin }
                plan.reveal.unhideApps.append(pid)
                if !toUnminimize.isEmpty { plan.reveal.unminimizeWindows[pid] = toUnminimize }
            } else {
                if !toUnminimize.isEmpty { plan.reveal.unminimizeWindows[pid] = toUnminimize }
                if pid != deferFrontmostPID {
                    let toMin = rawToMinimize.subtracting(deferConceal).sorted()
                    if !toMin.isEmpty { plan.conceal.minimizeWindows[pid] = toMin }
                }
            }
        }

        return plan
    }

    /// Commits only the reveal operations that actually confirmed on macOS.
    public mutating func commitReveal(minimizedBeforeUnhide: [WindowID: Int32] = [:],
                                      pendingMinimizedBeforeUnhide: [WindowID: Int32] = [:],
                                      unhiddenApps: Set<Int32> = [],
                                      unminimizedWindows: Set<WindowID> = []) {
        for (id, pid) in minimizedBeforeUnhide {
            pendingMinimizedOwners[id] = nil
            minimizedOwners[id] = pid
        }
        for (id, pid) in pendingMinimizedBeforeUnhide where minimizedOwners[id] == nil {
            pendingMinimizedOwners[id] = pid
        }
        hiddenApps.subtract(unhiddenApps)
        pendingHideApps.subtract(unhiddenApps)
        for id in unminimizedWindows {
            minimizedOwners[id] = nil
            pendingMinimizedOwners[id] = nil
        }
    }

    /// Commits confirmed conceals and records unconfirmed sends as pending so they remain owned
    /// and recorded until observed hidden/minimized, revealed, closed, or exited.
    public mutating func commitConceal(hiddenApps newlyHidden: Set<Int32> = [],
                                       minimizedWindows newlyMinimized: [WindowID: Int32] = [:],
                                       pendingHiddenApps newlyPendingHidden: Set<Int32> = [],
                                       pendingMinimizedWindows newlyPendingMinimized: [WindowID: Int32] = [:]) {
        hiddenApps.formUnion(newlyHidden)
        pendingHideApps.subtract(newlyHidden)
        pendingHideApps.formUnion(newlyPendingHidden.subtracting(hiddenApps))
        for (id, pid) in newlyMinimized {
            pendingMinimizedOwners[id] = nil
            minimizedOwners[id] = pid
        }
        for (id, pid) in newlyPendingMinimized where minimizedOwners[id] == nil {
            pendingMinimizedOwners[id] = pid
        }
    }

    /// Promotes a pending hide to confirmed when `didHideApplicationNotification` arrives late.
    /// Returns true if Kosmos owned the hide (confirmed or pending).
    @discardableResult
    public mutating func noteObservedHidden(app pid: Int32) -> Bool {
        if pendingHideApps.remove(pid) != nil {
            hiddenApps.insert(pid)
            return true
        }
        return hiddenApps.contains(pid)
    }

    /// Promotes a pending minimize to confirmed when `AXReport.minimized(id, true)` arrives late.
    /// Returns true if Kosmos owned the minimize (confirmed or pending).
    @discardableResult
    public mutating func noteObservedMinimized(window id: WindowID) -> Bool {
        if let pid = pendingMinimizedOwners.removeValue(forKey: id) {
            minimizedOwners[id] = pid
            return true
        }
        return minimizedOwners[id] != nil
    }

    /// Removes `pid` from hidden tracking (external unhide via Cmd-Tab, Dock, or app self-unhide).
    @discardableResult
    public mutating func removeHiddenApp(_ pid: Int32) -> Bool {
        let removedConfirmed = hiddenApps.remove(pid) != nil
        let removedPending = pendingHideApps.remove(pid) != nil
        return removedConfirmed || removedPending
    }

    /// Removes `id` from minimized tracking (external unminimize, window close, or tab replace).
    @discardableResult
    public mutating func removeMinimized(_ id: WindowID) -> Bool {
        let removedConfirmed = minimizedOwners.removeValue(forKey: id) != nil
        let removedPending = pendingMinimizedOwners.removeValue(forKey: id) != nil
        return removedConfirmed || removedPending
    }

    /// Drops an exited app and all of its minimized windows (confirmed and pending).
    public mutating func forget(app pid: Int32) {
        hiddenApps.remove(pid)
        pendingHideApps.remove(pid)
        minimizedOwners = minimizedOwners.filter { $0.value != pid }
        pendingMinimizedOwners = pendingMinimizedOwners.filter { $0.value != pid }
    }
}
