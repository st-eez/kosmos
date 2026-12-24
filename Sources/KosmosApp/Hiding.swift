import AppKit
import CKosmos
import KosmosCore
import KosmosRecovery
import KosmosSkyLight
import os

private let hidingLog = Logger(subsystem: "io.github.st-eez.kosmos", category: "hiding")

/// Conceals hidden workspaces using public macOS APIs: whole-app `NSRunningApplication.hide()` /
/// `.unhide()` when an app has no visible windows, and `kAXMinimizedAttribute` for split apps
/// with windows on both shown and hidden workspaces (docs/hiding.md).
///
/// All state lives on the main actor so notification ownership checks never race with AppKit or
/// Accessibility reports, while per-app AX minimize/unminimize calls run concurrently on each
/// app's `AppWorker`.
@MainActor
final class Hiding {
    struct Environment {
        let demands: @MainActor () -> (demands: [pid_t: ConcealLedger.AppDemand],
                                       holdingApps: Set<pid_t>, holdingWindows: [WindowID: pid_t])
        let waitingShow: @MainActor () -> Set<WindowID>
        let waitingHide: @MainActor () -> Set<WindowID>
        let worker: @MainActor (pid_t) -> AppWorker?
        let windowsOfApp: @MainActor (pid_t) -> [WindowID]
        let onRevealed: @MainActor ([WindowID]) -> Void
    }

    struct Timing: Sendable {
        var revealed = Duration.zero
        var focused = Duration.zero
        var concealed = Duration.zero
        var unhiddenApps = 0
        var hiddenApps = 0
        var unminimizedWindows = 0
        var minimizedWindows = 0
    }

    enum Outcome: Sendable {
        case confirmed
        /// Guardian was not ready, so only reveals ran and nothing new was concealed.
        case revealedOnly
        /// One or more hide/minimize or reveal calls did not confirm; pending conceals stay owned and recorded.
        case partial
        /// The queued job was cancelled by a full recovery.
        case cancelled
    }

    private struct Job {
        let beforeConceal: @MainActor (@escaping @MainActor (Bool) -> Void) -> Void
        let done: @MainActor (Outcome, Timing) -> Void
    }

    private static let notificationGrace: Duration = .milliseconds(500)
    private static let concealFallbackGrace: Duration = .milliseconds(200)

    private let record: RecordFile
    private let guardian: Guardian
    private var windowServer: ProcessIdentity? = ProcessIdentity.windowServer()
    private var ledger = ConcealLedger()
    private var history = ConcealHistory()
    var environment: Environment?

    private var inFlightHide: Set<pid_t> = []
    private var inFlightUnhide: Set<pid_t> = []
    private var inFlightMinimize: [WindowID: pid_t] = [:]
    private var inFlightUnminimize: Set<WindowID> = []
    private var observedHides: Set<pid_t> = []
    private var observedUnhides: Set<pid_t> = []
    private var lastConcealWindow: (start: ContinuousClock.Instant, end: ContinuousClock.Instant?)?
    private var recentUnhides: [pid_t: ContinuousClock.Instant] = [:]
    private var recentUnminimizes: [WindowID: ContinuousClock.Instant] = [:]
    private var recentTransitions: [WindowID: ContinuousClock.Instant] = [:]

    private var queue: [Job] = []
    private var running = false
    private var recoveryGeneration = 0

    /// A description while concealed apps or windows could not all be restored, nil once clear.
    var onProblem: (@MainActor (String?) -> Void)?

    init(record: RecordFile, guardian: Guardian) {
        self.record = record
        self.guardian = guardian
        guardian.onUnavailable = { [weak self] in self?.restoreAll() }
    }

    var canConceal: Bool { guardian.isReady }

    func isAppConcealed(_ pid: pid_t) -> Bool { ledger.isAppHidden(pid) }

    func isWindowMinimized(_ id: WindowID) -> Bool { ledger.isWindowMinimized(id) }

    func isConcealed(_ window: WindowID, pid: pid_t?) -> Bool {
        ledger.isConcealed(window, pid: pid)
    }

    func isConcealedOrConcealing(_ window: WindowID, pid: pid_t?) -> Bool {
        ledger.isConcealed(window, pid: pid)
            || inFlightMinimize[window] != nil
            || pid.map(inFlightHide.contains) == true
    }

    func wasConcealed(_ window: WindowID, at stamp: ContinuousClock.Instant, pid: pid_t?) -> Bool {
        history.wasConcealed(window, at: stamp, now: ledger.isConcealed(window, pid: pid))
    }

    /// True while Kosmos is sending hides/minimizes or within a brief settle window after, when
    /// macOS automatically activates another regular app in Z-order.
    func isConcealFallback(at stamp: ContinuousClock.Instant) -> Bool {
        if !inFlightHide.isEmpty || !inFlightMinimize.isEmpty { return true }
        guard let window = lastConcealWindow, stamp >= window.start else { return false }
        guard let end = window.end else { return true }
        return stamp - end <= Self.concealFallbackGrace
    }

    // MARK: Notification & Order-Change Ownership

    /// True while Kosmos is hiding, holds hidden, or sent a still-pending hide for `pid`.
    /// Promotes a pending hide to confirmed when the notification arrives late, suppressing Cmd-H parking.
    func ownsHideEvent(_ pid: pid_t) -> Bool {
        if inFlightHide.contains(pid) {
            observedHides.insert(pid)
            return true
        }
        return ledger.noteObservedHidden(app: pid)
    }

    /// True if an unhide notification for `pid` belongs to Kosmos's own `unhide()`.
    func consumeUnhideEvent(_ pid: pid_t, at now: ContinuousClock.Instant = .now) -> Bool {
        if inFlightUnhide.contains(pid) {
            observedUnhides.insert(pid)
            return true
        }
        if let stamp = recentUnhides[pid], now - stamp <= Self.notificationGrace {
            recentUnhides[pid] = nil
            return true
        }
        recentUnhides[pid] = nil
        return false
    }

    func clearRecentUnhide(_ pid: pid_t) { recentUnhides[pid] = nil }

    /// True while Kosmos is minimizing, holds minimized, or sent a still-pending minimize for `id`.
    /// Promotes a pending minimize to confirmed when the report arrives late, suppressing Cmd-M parking.
    func ownsMinimizeEvent(_ id: WindowID) -> Bool {
        if inFlightMinimize[id] != nil { return true }
        return ledger.noteObservedMinimized(window: id)
    }

    /// True if a deminiaturize notification for `id` belongs to Kosmos's own unminimize.
    func consumeUnminimizeEvent(_ id: WindowID, at now: ContinuousClock.Instant = .now) -> Bool {
        if inFlightUnminimize.contains(id) { return true }
        if let stamp = recentUnminimizes[id], now - stamp <= Self.notificationGrace {
            recentUnminimizes[id] = nil
            return true
        }
        recentUnminimizes[id] = nil
        return false
    }

    func clearRecentUnminimize(_ id: WindowID) { recentUnminimizes[id] = nil }

    /// True when an order-in/out event for `id` (`pid`) was caused by Kosmos concealing or
    /// revealing it, so native tab-switch pairing ignores it.
    func ownsOrderChange(_ id: WindowID, pid: pid_t, at stamp: ContinuousClock.Instant) -> Bool {
        if isConcealedOrConcealing(id, pid: pid) || inFlightUnhide.contains(pid) || inFlightUnminimize.contains(id) {
            return true
        }
        if let t = recentTransitions[id], abs(stamp.duration(to: t)) <= Self.notificationGrace { return true }
        if let t = recentUnhides[pid], abs(stamp.duration(to: t)) <= Self.notificationGrace { return true }
        if let t = recentUnminimizes[id], abs(stamp.duration(to: t)) <= Self.notificationGrace { return true }
        return false
    }

    func markUserUnhid(_ pid: pid_t) {
        guard ledger.removeHiddenApp(pid) else { return }
        _ = publishCurrentRecord()
    }

    func markUserUnminimized(_ id: WindowID) {
        guard ledger.removeMinimized(id) else { return }
        _ = publishCurrentRecord()
    }

    func forgetClosed(_ window: WindowID) {
        history.forget(window)
        recentUnminimizes[window] = nil
        recentTransitions[window] = nil
        guard ledger.removeMinimized(window) else { return }
        _ = publishCurrentRecord()
    }

    func forgetExited(_ pid: pid_t) {
        recentUnhides[pid] = nil
        let hadState = ledger.isAppHidden(pid) || ledger.recordMinimizedOwners.values.contains(pid)
        ledger.forget(app: pid)
        if hadState { _ = publishCurrentRecord() }
    }

    // MARK: Serialized Reveal -> Focus -> Conceal

    /// `beforeConceal`: runs between Phase 1 (reveal) and Phase 3 (conceal). Pass `false` to its
    /// continuation when focus was deferred to a newer batch so Phase 3 does not conceal the
    /// currently frontmost app before focus leaves it.
    func apply(
        beforeConceal: @escaping @MainActor (@escaping @MainActor (Bool) -> Void) -> Void = { $0(true) },
        done: @escaping @MainActor (Outcome, Timing) -> Void
    ) {
        queue.append(Job(beforeConceal: beforeConceal, done: done))
        if !running { drainQueue() }
    }

    private func drainQueue() {
        guard !running, !queue.isEmpty else { return }
        running = true
        let job = queue.removeFirst()
        Task { [weak self] in
            guard let self else { return }
            let (outcome, timing) = await self.execute(job)
            job.done(outcome, timing)
            self.running = false
            self.drainQueue()
        }
    }

    private func currentPlan(deferFrontmost: Bool = false) -> ConcealLedger.Plan? {
        guard let env = environment else { return nil }
        let state = env.demands()
        let deferFront: pid_t? = deferFrontmost ? kosmos_front_pid() : nil
        return ledger.plan(demands: state.demands, canConceal: canConceal,
                           holdingApps: state.holdingApps, holdingWindows: state.holdingWindows,
                           deferReveal: env.waitingShow(), deferConceal: env.waitingHide(),
                           deferFrontmostPID: deferFront)
    }

    private func execute(_ job: Job) async -> (Outcome, Timing) {
        let gen = recoveryGeneration
        var timing = Timing()
        let revealOnly = !canConceal
        var hadPartialFailure = false

        // Phase 1: Reveal (minimizeBeforeUnhide -> unhideApps -> unminimizeWindows).
        let tReveal = ContinuousClock.now
        if let revealPlan = currentPlan()?.reveal, !revealPlan.isEmpty {
            let (revealedIDs, ok) = await runReveal(revealPlan, generation: gen, timing: &timing)
            guard recoveryGeneration == gen else { return (.cancelled, timing) }
            if !ok { hadPartialFailure = true }
            if !revealedIDs.isEmpty { environment?.onRevealed(revealedIDs) }
            _ = publishCurrentRecord()
        }
        timing.revealed = ContinuousClock.now - tReveal

        // Phase 2: Focus (switches frontmost app away from outgoing apps before hiding them).
        let tFocus = ContinuousClock.now
        let mayHideFrontmost = await withCheckedContinuation { (continuation: CheckedContinuation<Bool, Never>) in
            job.beforeConceal { continuation.resume(returning: $0) }
        }
        guard recoveryGeneration == gen else { return (.cancelled, timing) }
        timing.focused = ContinuousClock.now - tFocus

        // Phase 3: Conceal (recomputed from live demands, respecting waiting batches and deferred focus).
        let tConceal = ContinuousClock.now
        if let concealPlan = currentPlan(deferFrontmost: !mayHideFrontmost)?.conceal,
           !concealPlan.isEmpty {
            let ok = await runConceal(concealPlan, generation: gen, timing: &timing)
            guard recoveryGeneration == gen else { return (.cancelled, timing) }
            if !ok { hadPartialFailure = true }
            _ = publishCurrentRecord()
        }
        timing.concealed = ContinuousClock.now - tConceal

        pruneRecent()
        let outcome: Outcome = hadPartialFailure ? .partial : (revealOnly ? .revealedOnly : .confirmed)
        return (outcome, timing)
    }

    private func runReveal(_ reveal: ConcealLedger.RevealStep, generation: Int, timing: inout Timing) async -> (revealed: [WindowID], allConfirmed: Bool) {
        var allConfirmed = true
        var revealedWindows: [WindowID] = []

        // 1a. Minimize hidden siblings BEFORE unhiding an app transitioning hidden -> split (zero flash).
        if !reveal.minimizeBeforeUnhide.isEmpty {
            var upcomingMin: [WindowID: pid_t] = [:]
            for (pid, ids) in reveal.minimizeBeforeUnhide {
                for id in ids { upcomingMin[id] = pid }
            }
            let allIDs = Array(upcomingMin.keys)
            inFlightMinimize.merge(upcomingMin) { _, new in new }
            if publishCurrentRecord() {
                stampTransition(allIDs)
                history.changed(allIDs, concealed: true, at: .now)
                let confirmed = await setMinimizedConcurrently(reveal.minimizeBeforeUnhide, minimized: true)
                guard recoveryGeneration == generation else { return (revealedWindows, false) }
                for id in allIDs { inFlightMinimize[id] = nil }
                let unconfirmed = upcomingMin.filter { id, pid in
                    confirmed[id] == nil && !Self.isProcessGone(pid)
                }
                if !unconfirmed.isEmpty { allConfirmed = false }
                ledger.commitReveal(minimizedBeforeUnhide: confirmed, pendingMinimizedBeforeUnhide: unconfirmed)
                timing.minimizedWindows += confirmed.count
            } else {
                for id in allIDs { inFlightMinimize[id] = nil }
                hidingLog.error("recovery record full; skipping pre-unhide minimize")
                allConfirmed = false
            }
        }

        // 1b. Unhide apps.
        if !reveal.unhideApps.isEmpty {
            let unhidePIDs = reveal.unhideApps
            observedUnhides.subtract(unhidePIDs)
            inFlightUnhide.formUnion(unhidePIDs)
            var unhiddenWinIDs: [WindowID] = []
            for pid in unhidePIDs {
                let wins = (environment?.windowsOfApp(pid) ?? []).filter { !ledger.isWindowMinimized($0) }
                unhiddenWinIDs += wins
                _ = Self.runningApp(pid)?.unhide()
            }
            stampTransition(unhiddenWinIDs)
            history.changed(unhiddenWinIDs, concealed: false, at: .now)
            let confirmedApps = await waitForHiddenState(unhidePIDs, hidden: false)
            guard recoveryGeneration == generation else { return (revealedWindows, false) }
            let now = ContinuousClock.now
            for pid in unhidePIDs {
                inFlightUnhide.remove(pid)
                observedUnhides.remove(pid)
                if confirmedApps.contains(pid) { recentUnhides[pid] = now }
            }
            if confirmedApps.count < unhidePIDs.count { allConfirmed = false }
            ledger.commitReveal(unhiddenApps: confirmedApps)
            timing.unhiddenApps += confirmedApps.count
            revealedWindows += unhiddenWinIDs
        }

        // 1c. Unminimize split windows.
        if !reveal.unminimizeWindows.isEmpty {
            let allIDs = Array(reveal.unminimizeWindows.values.joined())
            inFlightUnminimize.formUnion(allIDs)
            stampTransition(allIDs)
            history.changed(allIDs, concealed: false, at: .now)
            let confirmed = await setMinimizedConcurrently(reveal.unminimizeWindows, minimized: false)
            guard recoveryGeneration == generation else { return (revealedWindows, false) }
            let now = ContinuousClock.now
            for id in allIDs {
                inFlightUnminimize.remove(id)
                if confirmed[id] != nil { recentUnminimizes[id] = now }
            }
            if confirmed.count < allIDs.count { allConfirmed = false }
            ledger.commitReveal(unminimizedWindows: Set(confirmed.keys))
            timing.unminimizedWindows += confirmed.count
            revealedWindows += confirmed.keys
        }

        return (revealedWindows, allConfirmed)
    }

    private func runConceal(_ conceal: ConcealLedger.ConcealStep, generation: Int, timing: inout Timing) async -> Bool {
        let hidePIDs = conceal.hideApps
        var minOwners: [WindowID: pid_t] = [:]
        for (pid, ids) in conceal.minimizeWindows {
            for id in ids { minOwners[id] = pid }
        }
        let minIDs = Array(minOwners.keys)

        // Mark in-flight and publish the record BEFORE sending any OS hide or minimize so a crash
        // or handover mid-switch never drops an in-flight conceal from the record.
        observedHides.subtract(hidePIDs)
        inFlightHide.formUnion(hidePIDs)
        inFlightMinimize.merge(minOwners) { _, new in new }
        guard publishCurrentRecord() else {
            inFlightHide.subtract(hidePIDs)
            for id in minIDs { inFlightMinimize[id] = nil }
            hidingLog.error("recovery record could not be published; not concealing")
            return false
        }

        var allConcealingWindows = minIDs
        for pid in hidePIDs { allConcealingWindows += environment?.windowsOfApp(pid) ?? [] }
        stampTransition(allConcealingWindows)
        history.changed(allConcealingWindows, concealed: true, at: .now)
        lastConcealWindow = (start: .now, end: nil)

        for pid in hidePIDs { _ = Self.runningApp(pid)?.hide() }

        async let confirmedApps = hidePIDs.isEmpty ? Set<pid_t>() : waitForHiddenState(hidePIDs, hidden: true)
        async let confirmedMin = conceal.minimizeWindows.isEmpty
            ? [WindowID: pid_t]()
            : setMinimizedConcurrently(conceal.minimizeWindows, minimized: true)

        let (appsDone, minDone) = await (confirmedApps, confirmedMin)
        guard recoveryGeneration == generation else { return false }
        lastConcealWindow?.end = .now
        inFlightHide.subtract(hidePIDs)
        observedHides.subtract(hidePIDs)
        for id in minIDs { inFlightMinimize[id] = nil }

        // Keep sent-but-unconfirmed hides and minimizes pending in the ledger so Kosmos still
        // owns them when a stalled app catches up, and keeps them in the recovery record.
        let failedApps = Set(hidePIDs).subtracting(appsDone).filter { !Self.isProcessGone($0) }
        let failedMinOwners = minOwners.filter { id, pid in
            minDone[id] == nil && !Self.isProcessGone(pid)
        }
        ledger.commitConceal(hiddenApps: appsDone, minimizedWindows: minDone,
                             pendingHiddenApps: failedApps, pendingMinimizedWindows: failedMinOwners)
        timing.hiddenApps += appsDone.count
        timing.minimizedWindows += minDone.count

        if !failedApps.isEmpty {
            hidingLog.notice("hide pending (unconfirmed in 500 ms) for pids \(failedApps.sorted(), privacy: .public)")
        }
        if !failedMinOwners.isEmpty {
            hidingLog.notice("minimize pending (unconfirmed in 600 ms) for windows \(failedMinOwners.keys.sorted(), privacy: .public)")
        }
        return failedApps.isEmpty && failedMinOwners.isEmpty
    }

    private func setMinimizedConcurrently(_ byPID: [pid_t: [WindowID]], minimized: Bool) async -> [WindowID: pid_t] {
        guard let workerLookup = environment?.worker else { return [:] }
        var resolved: [(pid: pid_t, worker: AppWorker, ids: [WindowID])] = []
        for (pid, ids) in byPID {
            guard !ids.isEmpty, let appWorker = workerLookup(pid) else { continue }
            resolved.append((pid, appWorker, ids))
        }
        guard !resolved.isEmpty else { return [:] }
        return await withTaskGroup(of: (pid_t, Set<WindowID>).self, returning: [WindowID: pid_t].self) { group in
            for item in resolved {
                group.addTask {
                    let ok = await item.worker.setMinimized(item.ids, minimized: minimized)
                    return (item.pid, ok)
                }
            }
            var confirmed: [WindowID: pid_t] = [:]
            for await (pid, ids) in group {
                for id in ids { confirmed[id] = pid }
            }
            return confirmed
        }
    }

    /// `NSRunningApplication(processIdentifier:)` can transiently return nil for a live app
    /// (docs/inventory.md), so fall back to `NSWorkspace.shared.runningApplications`.
    private static func runningApp(_ pid: pid_t) -> NSRunningApplication? {
        NSRunningApplication(processIdentifier: pid)
            ?? NSWorkspace.shared.runningApplications.first { $0.processIdentifier == pid }
    }

    /// True only when the app is confirmed terminated or the kernel reports ESRCH, so a
    /// transient LaunchServices nil never drops a live app from hide ownership or the record.
    private static func isProcessGone(_ pid: pid_t) -> Bool {
        if let app = runningApp(pid) { return app.isTerminated }
        return kill(pid, 0) != 0 && errno == ESRCH
    }

    private func waitForHiddenState(_ pids: [pid_t], hidden: Bool) async -> Set<pid_t> {
        var pending = Set(pids)
        var confirmed: Set<pid_t> = []
        let start = ContinuousClock.now
        let deadline = start + .milliseconds(500)
        var retried = false
        while !pending.isEmpty {
            for pid in Array(pending) {
                if Self.isProcessGone(pid) {
                    pending.remove(pid)
                    if !hidden { confirmed.insert(pid) }
                    continue
                }
                let notified = hidden ? observedHides.contains(pid) : observedUnhides.contains(pid)
                if notified || Self.runningApp(pid)?.isHidden == hidden {
                    pending.remove(pid)
                    confirmed.insert(pid)
                }
            }
            if pending.isEmpty || ContinuousClock.now >= deadline { break }
            if !hidden, !retried, ContinuousClock.now - start >= .milliseconds(200) {
                retried = true
                for pid in pending { _ = Self.runningApp(pid)?.unhide() }
            }
            try? await Task.sleep(for: .milliseconds(5))
        }
        return confirmed
    }

    // MARK: Recovery, Handover, Adoption

    func restoreAll() {
        let outcome = recoverNow()
        report(outcome)
    }

    @discardableResult
    func recoverNow() -> Recovery.Outcome {
        recoveryGeneration += 1
        let dropped = queue
        queue.removeAll()
        let outcome = Recovery.run(file: record)
        hidingLog.notice("recovery: \(String(describing: outcome), privacy: .public)")
        history.forgetAll()
        inFlightHide.removeAll()
        inFlightUnhide.removeAll()
        inFlightMinimize.removeAll()
        inFlightUnminimize.removeAll()
        observedHides.removeAll()
        observedUnhides.removeAll()
        lastConcealWindow = nil
        reloadLedgerFromRecord()
        for job in dropped { job.done(.cancelled, Timing()) }
        return outcome
    }

    /// Adopts live hidden apps and minimized split windows left by the previous Kosmos across
    /// `kosmos handover` before inventory admission begins. Reloads the ledger from the record
    /// afterwards so any item recovery could not restore stays tracked.
    func adopt() -> (Recovery.Outcome, Adoption) {
        let outcome = Recovery.run(file: record) { liveApps, liveWindows in
            var keepApps: Set<ProcessIdentity> = []
            for identity in liveApps where Self.runningApp(identity.pid)?.isHidden == true {
                keepApps.insert(identity)
            }
            var keepWindows: Set<RecoveryRecord.MinimizedWindow> = []
            let rows = SkyLight.rows(liveWindows.map(\.id))
            let rowByID = Dictionary((rows ?? []).map { ($0.id, $0) }) { first, _ in first }
            for window in liveWindows {
                if let row = rowByID[window.id], !row.orderedIn {
                    keepWindows.insert(window)
                }
            }
            return Recovery.Spared(apps: keepApps, windows: keepWindows)
        }
        reloadLedgerFromRecord()
        report(outcome)
        return (outcome, Adoption(hiddenApps: ledger.hiddenApps, minimizedOwners: ledger.minimizedOwners))
    }

    /// Stops new queued work and leaves the current record (including any in-flight conceals)
    /// intact for the Kosmos that starts next.
    func handOver() {
        queue.removeAll()
    }

    // MARK: Record Publishing & Helpers

    private func reloadLedgerFromRecord() {
        guard let onFile = record.read() else {
            ledger = ConcealLedger()
            return
        }
        let apps = Set(onFile.hiddenApps.map(\.pid))
        let mins = Dictionary(uniqueKeysWithValues: onFile.minimizedWindows.map { ($0.id, $0.owner.pid) })
        ledger = ConcealLedger(hiddenApps: apps, minimizedOwners: mins)
    }

    /// Single owner for computing and publishing the recovery record: always includes confirmed,
    /// pending unconfirmed, and in-flight hides and minimizes.
    private func publishCurrentRecord() -> Bool {
        if windowServer == nil { windowServer = ProcessIdentity.windowServer() }
        guard let ws = windowServer else { return false }
        let hiddenApps = ledger.recordHiddenApps.union(inFlightHide)
        let minimizedOwners = ledger.recordMinimizedOwners.merging(inFlightMinimize) { _, inFlight in inFlight }
        let apps = hiddenApps.sorted().compactMap { ProcessIdentity.of($0) }
        let wins = minimizedOwners.sorted(by: { $0.key < $1.key }).compactMap { id, pid in
            ProcessIdentity.of(pid).map { RecoveryRecord.MinimizedWindow(id: id, owner: $0) }
        }
        let next = RecoveryRecord(windowServer: ws, hiddenApps: apps, minimizedWindows: wins)
        if next.isEmpty {
            record.clear()
            return true
        }
        return record.publish(next)
    }

    private func report(_ outcome: Recovery.Outcome) {
        if case .incomplete(let remaining) = outcome {
            onProblem?("\(remaining) hidden apps or windows could not be restored; quitting Kosmos tries again")
        } else {
            onProblem?(nil)
        }
    }

    private func stampTransition(_ ids: [WindowID]) {
        let now = ContinuousClock.now
        for id in ids { recentTransitions[id] = now }
    }

    private func pruneRecent() {
        let now = ContinuousClock.now
        recentUnhides = recentUnhides.filter { now - $0.value <= Self.notificationGrace }
        recentUnminimizes = recentUnminimizes.filter { now - $0.value <= Self.notificationGrace }
        recentTransitions = recentTransitions.filter { now - $0.value <= Self.notificationGrace }
    }
}

private func abs(_ duration: Duration) -> Duration {
    duration < .zero ? .zero - duration : duration
}
