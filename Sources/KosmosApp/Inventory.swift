import AppKit
import KosmosCore
import KosmosPolicyWatch
import KosmosSkyLight
import os

private let inventoryLog = Logger(subsystem: "io.github.st-eez.kosmos", category: "inventory")

/// Every window of a regular app, tracked from WindowServer events. Only WindowServer
/// evidence or app exit removes a window, and one that stops being a candidate, or whose app
/// stops being regular, stays (docs/inventory.md).
@MainActor
final class Inventory {
    private(set) var windows: [WindowID: WindowRow] = [:]
    private var ax: [WindowID: AXWindowInfo] = [:]
    private(set) var focused: WindowID?
    private var focusReporter: pid_t?
    private(set) var fullscreen: Set<WindowID> = []
    /// Outlasts macOS's report of the next key window after a minimize, 0.73 s (docs/focus-paths.md).
    static let departureBound: Duration = .seconds(1)
    private var departures = DepartureLog(bound: departureBound)
    /// A window leaving fullscreen leaves its Space before it joins the desktop's, and its
    /// return dates from the first of those changes (docs/tree-lifecycle.md).
    private var spaceChangedAt: [WindowID: ContinuousClock.Instant] = [:]
    private let spaceQueue = DispatchQueue(label: "kosmos.spaces", qos: .userInitiated)
    private lazy var apps = Apps { [weak self] report in self?.handle(report) }
    enum Event {
        case managedChange(window: WindowID, pid: pid_t, managed: Bool)
        /// Each worker report, after the inventory has applied it.
        case report(AXReport)
        /// Sent after the inventory recorded the departure or return of the app's windows.
        case appHidden(pid: pid_t, hidden: Bool, received: ContinuousClock.Instant)
        /// A managed window still ordered out at its look for none of the reasons with their
        /// own reports, as a closed NSWindowController window its app keeps (docs/tree-lifecycle.md).
        case keptOrderedOut(window: WindowID, orderedOut: ContinuousClock.Instant)
        /// A destroyed candidate window counts as ordered out. Native tab switches are made of
        /// these (docs/tree-lifecycle.md).
        case orderChange(window: WindowID, pid: pid_t, orderedIn: Bool, frame: CGRect, at: ContinuousClock.Instant)
        case fullscreenChange(window: WindowID, entered: Bool, spaceChangeBegan: ContinuousClock.Instant)
        /// A managed window's level left 0 or returned to it (docs/tree.md).
        case levelChange(window: WindowID, raised: Bool)
        /// `changedAt` is nil for a frame read for a creation, a sweep, or a Space change such
        /// as a reveal.
        case frameChange(window: WindowID, old: CGRect, new: CGRect, changedAt: ContinuousClock.Instant?)
        /// Its app raising a managed window leaves the window's border below it (docs/borders.md).
        case reordered(window: WindowID)
        /// WindowServer holds a managed window to another minimum size (docs/geometry.md).
        case minimumChange(window: WindowID, minimum: CGSize)
        case styleChange
    }
    var onEvent: (@MainActor (Event) -> Void)?
    /// True while Kosmos conceals or is concealing `(window, pid)`, preventing departure
    /// poisoning and false `.closedByApp` parking during Kosmos hides and minimizes.
    var isKosmosConcealed: ((WindowID, pid_t) -> Bool)?
    /// True for a window Kosmos already knows is a managed standard window while concealed by
    /// Kosmos (adopted from handover or already in Session), because macOS AppKit reports
    /// `AXDialog` as `kAXSubroleAttribute` while a window is minimized or its app is hidden.
    var isKnownStandardWhileConcealed: ((WindowID, pid_t) -> Bool)?
    /// Called when a regular app exits so Hiding can drop any concealed state for its pid.
    var onAppExited: (@MainActor (pid_t) -> Void)?
    /// While locked, no window is admitted or removed, no sweep runs, and order changes wait
    /// for the unlock (docs/inventory.md).
    var sessionLocked = false {
        didSet {
            guard oldValue, !sessionLocked else { return }
            for change in heldOrder.unlocked() {
                onEvent?(.orderChange(window: change.window, pid: change.app, orderedIn: change.orderedIn, frame: change.frame,
                                      at: change.at))
            }
            awaitingUnlockSweep = true
        }
    }
    private var heldOrder = HeldOrder()
    private var arrivedWhileLocked: [WindowID: WindowRow] = [:]
    private var removedWhileLocked: Set<WindowID> = []
    private var awaitingUnlockSweep = false
    private var spacesChangedSinceSweep = false
    /// A native fullscreen transition creates Spaces around its order-out (docs/tree-lifecycle.md).
    private(set) var spacesChangedAt: ContinuousClock.Instant?

    func worker(_ pid: pid_t) -> AppWorker? { apps.worker(pid) }

    func prepareForShutdown() async { await apps.prepareForShutdown() }

    func appIdentity(_ pid: pid_t) -> (bundleID: String?, name: String?) {
        if let identity = apps.identity(pid) { return identity }
        let app = NSRunningApplication(processIdentifier: pid)
        return (app?.bundleIdentifier, app?.localizedName)
    }
    private var watchPending = false
    private var sweeps = Sweeps()
    /// Read once for each process, as each read is a synchronous LaunchServices call, then
    /// followed by key-value observing, and dropped by its exit source (docs/inventory.md).
    private var regularApps = RegularApps()
    private var policyWatches: [pid_t: PolicyWatch] = [:]
    private var exitSources: [pid_t: any DispatchSourceProcess] = [:]
    /// Apps that became regular, whose windows the sweep that follows admits.
    private var becameRegular: Set<pid_t> = []
    private enum FollowUp: Sendable {
        case none
        case readIfUnknown
        case spaceMembership
        case changed
    }
    /// `at`: when WindowServer's event came, or the read was asked for. An order change carries
    /// it, so a job on the main actor between two reads does not part a tab switch's halves
    /// (docs/tree-lifecycle.md).
    private enum PendingEvent: Sendable {
        case read(WindowID, FollowUp, at: ContinuousClock.Instant)
        case destroyed(WindowID, at: ContinuousClock.Instant)
        case appExited(pid_t)
    }
    private var pending: [PendingEvent] = []
    /// Sweeps read here too, so every result reaches the main actor in read order
    /// (docs/inventory.md).
    private let reads = DispatchQueue(label: "kosmos.inventory.reads", qos: .userInitiated)
    private var looks = ClosedAndKept.Looks()
    private var managed = ManagedWindows()

    func start() {
        SkyLight.subscribe { [weak self] event, stamp in self?.handle(event, at: stamp) }
        // NSRunningApplication(processIdentifier:) returned nil for a running app at startup
        // (docs/inventory.md).
        for app in NSWorkspace.shared.runningApplications {
            remember(app.processIdentifier, app)
        }
        let center = NSWorkspace.shared.notificationCenter
        // NSWorkspace posts the launch of a regular app only (docs/inventory.md).
        center.addObserver(forName: NSWorkspace.didLaunchApplicationNotification, object: nil, queue: .main) { [weak self] note in
            guard let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication else { return }
            MainActor.assumeIsolated { self?.remember(app.processIdentifier, app) }
        }
        center.addObserver(forName: NSWorkspace.didTerminateApplicationNotification, object: nil, queue: .main) { [weak self] note in
            guard let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication else { return }
            let pid = app.processIdentifier
            MainActor.assumeIsolated { self?.enqueue(.appExited(pid)) }
        }
        for (name, hidden) in [(NSWorkspace.didHideApplicationNotification, true), (NSWorkspace.didUnhideApplicationNotification, false)] {
            center.addObserver(forName: name, object: nil, queue: .main) { [weak self] note in
                guard let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication else { return }
                let pid = app.processIdentifier
                let received = ContinuousClock.now
                MainActor.assumeIsolated { self?.appHidden(pid, hidden, at: received) }
            }
        }
        sweep()
    }

    /// Needs the Accessibility grant.
    func startAccessibility() {
        apps.start()
    }

    /// Reported managed. One its app raised off level 0 stays so (docs/inventory.md).
    func isManaged(_ id: WindowID) -> Bool { managed.contains(id) }

    func wasThereAtLaunch(_ id: WindowID) -> Bool { sweeps.atLaunch.contains(id) }

    func isMinimized(_ id: WindowID) -> Bool { ax[id]?.minimized == true }

    func axIdentifier(_ id: WindowID) -> String? { ax[id]?.identifier }

    func zoomButtonEnabled(_ id: WindowID) -> Bool? { ax[id]?.zoomButtonEnabled }

    func title(_ id: WindowID) -> String? { ax[id]?.title }

    /// The key window report for Kosmos's own window, which no worker sends.
    func ownWindowKeyed(at stamp: ContinuousClock.Instant) {
        handle(AXReport(pid: getpid(), kind: .focusedWindowChanged(nil), received: stamp))
    }

    private func handle(_ report: AXReport) {
        switch report.kind {
        case .windowCreated(let id):
            // WindowServer can report the window before its app's worker knows it.
            enqueue(.read(id, .readIfUnknown, at: report.received))
        case .answering:
            readIfUnknown(windows.filter { $0.value.pid == report.pid }.keys)
        case .windowDestroyed(let id):
            // AX alone never removes a window (docs/inventory.md).
            enqueue(.read(id, .none, at: report.received))
        case .focusedWindowChanged(let id):
            // The worker knows a window its app reports focused.
            if let id { readIfUnknown([id]) }
            // Repeats still go to the controller, which counts echoes.
            if id != focused || (id == nil && report.pid != focusReporter) {
                focused = id
                focusReporter = report.pid
                let name = appName(report.pid)
                if let id {
                    inventoryLog.info("focus \(id) \(name, privacy: .public) managed \(self.isManaged(id))")
                } else {
                    inventoryLog.info("focus none \(name, privacy: .public)")
                }
            }
        case .minimized(let id, let minimized):
            inventoryLog.info("\(id) \(minimized ? "minimized" : "restored", privacy: .public)")
            ax[id]?.minimized = minimized
            if minimized, windows[id]?.orderedIn == true, isKosmosConcealed?(id, report.pid) != true {
                departures.left(id, at: .now)
            } else if !minimized {
                departures.returned(id)
            }
            // A minimized window can report another subrole (Activity Monitor says AXDialog),
            // so its role is judged again only once it is back.
            if !minimized, let row = windows[id] { readAX([id], pid: row.pid) }
        case .backgroundFocus(let id):
            if let id { readIfUnknown([id]) }
        case .titleChanged(let id, let title):
            ax[id]?.title = title
        case .frameApplied, .framesDropped:
            break
        }
        onEvent?(.report(report))
    }

    private func readAX(_ ids: [WindowID], pid: pid_t) {
        guard let worker = apps.worker(pid) else { return }
        Task {
            let infos = await worker.info(ids)
            for id in ids {
                // Known before the window is managed, so a window that is already fullscreen
                // is parked at once and never tiled.
                setFullscreen(id, await fullscreenState(id))
                setAX(id, infos[id])
            }
        }
    }

    private func readIfUnknown(_ ids: some Sequence<WindowID>) {
        var unknown: [pid_t: [WindowID]] = [:]
        for id in ids {
            guard ax[id] == nil, let row = windows[id], isCandidate(row) else { continue }
            unknown[row.pid, default: []].append(id)
        }
        for (pid, ids) in unknown { readAX(ids, pid: pid) }
    }

    /// Accessibility has no notification for native fullscreen, which SkyLight reports as a
    /// Space membership change (docs/tree-lifecycle.md).
    private func fullscreenState(_ id: WindowID) async -> Bool? {
        await withCheckedContinuation { continuation in
            spaceQueue.async { continuation.resume(returning: Displays.isFullscreen(id)) }
        }
    }

    private func setFullscreen(_ id: WindowID, _ state: Bool?) {
        guard let state, windows[id] != nil else { return }
        let since = spaceChangedAt.removeValue(forKey: id) ?? .now
        let changed = state ? fullscreen.insert(id).inserted : fullscreen.remove(id) != nil
        guard changed, isManaged(id) else { return }
        inventoryLog.info("\(id) \(state ? "entered" : "left", privacy: .public) native fullscreen")
        onEvent?(.fullscreenChange(window: id, entered: state, spaceChangeBegan: since))
    }

    /// Within the departure bound. A window ordered out in an event not handled yet counts
    /// as leaving now.
    func leftScreen(_ id: WindowID) -> Bool {
        if let left = departures.justLeft(id, at: .now) { return left }
        guard windows[id]?.orderedIn == true else { return false }
        // Unread, it is as the inventory has it.
        guard let rows = SkyLight.rows([id]) else { return false }
        return rows.first?.orderedIn != true
    }

    private func readApplied() {
        for (id, orderedOut) in looks.readApplied(eventsWaiting: !pending.isEmpty) where isKeptOrderedOut(id) {
            onEvent?(.keptOrderedOut(window: id, orderedOut: orderedOut))
        }
    }

    /// None counts until the sweep after an unlock: whether the lock screen orders windows out
    /// is unmeasured (docs/tree-lifecycle.md).
    func isKeptOrderedOut(_ id: WindowID) -> Bool {
        guard !sessionLocked, !awaitingUnlockSweep, let row = windows[id], !row.orderedIn, isManaged(id), !isMinimized(id)
        else { return false }
        return NSRunningApplication(processIdentifier: row.pid)?.isHidden != true && !fullscreen.contains(id)
    }

    func hasOrderedOutWindows(_ pid: pid_t, besides window: WindowID) -> Bool {
        windows.values.contains { $0.pid == pid && $0.id != window && !$0.orderedIn && isCandidate($0) }
    }

    func hasOrderedInWindow(_ pid: pid_t, at frame: CGRect, besides window: WindowID) -> Bool {
        windows.values.contains { $0.pid == pid && $0.id != window && $0.orderedIn && $0.frame == frame && isCandidate($0) }
    }

    func otherWindows(of pid: pid_t, besides window: WindowID) -> [DepartureFocus.OtherWindow] {
        windows.values.filter { $0.pid == pid && $0.id != window && isCandidate($0) }
            .map { DepartureFocus.OtherWindow(orderedIn: $0.orderedIn, minimized: isMinimized($0.id)) }
    }

    func clearDepartures(_ ids: some Sequence<WindowID>) {
        for id in ids { departures.returned(id) }
    }

    /// True when `pid` has a visible, non-minimized, non-hidden-tab unmanaged window that
    /// Accessibility knows about (e.g. a dialog, panel, or Preferences window), which makes
    /// whole-app `hide()` unsafe. Invisible zero-alpha helper windows without AX entries do not
    /// block whole-app hide.
    func hasUnmanagedVisibleAXWindow(of pid: pid_t, excluding hiddenTabs: Set<WindowID>) -> Bool {
        windows.values.contains { row in
            row.pid == pid && row.orderedIn && !isManaged(row.id) && !hiddenTabs.contains(row.id)
                && ax[row.id] != nil && ax[row.id]?.minimized != true
        }
    }

    private func appHidden(_ pid: pid_t, _ hidden: Bool, at received: ContinuousClock.Instant) {
        inventoryLog.info("\(self.appName(pid), privacy: .public) \(hidden ? "hid" : "unhid", privacy: .public)")
        for (id, row) in windows where row.pid == pid {
            if !hidden {
                departures.returned(id)
            } else if row.orderedIn, isKosmosConcealed?(id, pid) != true {
                departures.left(id, at: .now)
            }
        }
        if !hidden {
            // A window of a hidden app can report AXDialog while hidden, so re-read any unmanaged
            // candidates once the app unhides (same as unminimize).
            let unmanaged = windows.values.filter { $0.pid == pid && !isManaged($0.id) && isCandidate($0) }.map(\.id)
            if !unmanaged.isEmpty { readAX(unmanaged, pid: pid) }
        }
        onEvent?(.appHidden(pid: pid, hidden: hidden, received: received))
    }

    /// Nil info means the app did not answer, and what was known stays (docs/inventory.md).
    private func setAX(_ id: WindowID, _ info: AXWindowInfo?) {
        guard let info, let row = windows[id] else { return }
        ax[id] = info
        let standard = info.subrole == kAXStandardWindowSubrole
            || (isKnownStandardWhileConcealed?(id, row.pid) == true)
        if let nowManaged = managed.read(id, standard: standard, candidate: isCandidate(row)) {
            onEvent?(.managedChange(window: id, pid: row.pid, managed: nowManaged))
            inventoryLog.info("""
                \(id) \(nowManaged ? "managed" : "not managed", privacy: .public): \
                \(self.appName(row.pid), privacy: .public) \
                subrole \(info.subrole ?? "-", privacy: .public) \
                identifier \(info.identifier ?? "-", privacy: .public) \
                zoom button \(info.zoomButtonEnabled.map { $0 ? "enabled" : "disabled" } ?? "-", privacy: .public)
                """)
        }
    }

    private func handle(_ event: WindowServerEvent, at stamp: ContinuousClock.Instant) {
        inventoryLog.debug("event \(String(describing: event), privacy: .public)")
        switch event {
        case .created(let id):
            enqueue(.read(id, .none, at: stamp))
        case .changed(let id):
            enqueue(.read(id, .changed, at: stamp))
        case .reordered(let id):
            enqueue(.read(id, .changed, at: stamp))
            if isManaged(id) { onEvent?(.reordered(window: id)) }
        case .spaceMembership(let id):
            enqueue(.read(id, .spaceMembership, at: stamp))
        case .destroyed(let id):
            enqueue(.destroyed(id, at: stamp))
        case .spacesChanged:
            spacesChangedSinceSweep = true
            spacesChangedAt = .now
            sweep()
        }
    }

    /// The windows the event names count as changed during a running sweep from now, as the
    /// sweep's snapshot may predate the change.
    private func enqueue(_ event: PendingEvent) {
        switch event {
        case .read(let id, _, _), .destroyed(let id, _): sweeps.touch([id])
        case .appExited(let pid): sweeps.touch(windows.filter { $0.value.pid == pid }.keys)
        }
        if pending.isEmpty {
            // Queued after the events already on the main queue, such as the rest of
            // SkyLight's batch, so one read covers them.
            onMain { self.flushReads() }
        }
        pending.append(event)
    }

    private func flushReads() {
        guard !pending.isEmpty else { return }
        let events = pending
        pending = []
        let ids = Set(events.compactMap { event -> WindowID? in
            guard case .read(let id, _, _) = event else { return nil }
            return id
        })
        looks.readAsked()
        reads.async {
            let rows = SkyLight.rows(Array(ids), cornerRadii: true, minimums: true)
            onMain { self.applyReads(events, rows) }
        }
    }

    private func applyReads(_ events: [PendingEvent], _ read: [WindowRow]?) {
        defer { readApplied() }
        if read == nil { inventoryLog.notice("the rows for \(events.count) window events did not read; their windows stay as they were") }
        let rows = Dictionary((read ?? []).map { ($0.id, $0) }) { first, _ in first }
        for event in events {
            switch event {
            case .read(let id, let followUp, let at):
                if let row = rows[id] {
                    if case .changed = followUp { apply(row, changedAt: at, at: at) } else { apply(row, at: at) }
                } else if read != nil {
                    remove(id, reason: "gone", at: at)
                }
                follow(followUp, id, at: at)
            case .destroyed(let id, let at):
                remove(id, reason: "destroyed", at: at)
            case .appExited(let pid):
                appExited(pid)
            }
        }
    }

    private func follow(_ followUp: FollowUp, _ id: WindowID, at changed: ContinuousClock.Instant) {
        switch followUp {
        case .none, .changed:
            break
        case .readIfUnknown:
            readIfUnknown([id])
        case .spaceMembership:
            // It may join the shown Space, where Accessibility lists it.
            readIfUnknown([id])
            if let row = windows[id], isCandidate(row) {
                if spaceChangedAt[id] == nil { spaceChangedAt[id] = changed }
                Task { setFullscreen(id, await fullscreenState(id)) }
            }
        }
    }

    /// `at`: when the change came, which order changes carry.
    private func apply(_ row: WindowRow, changedAt: ContinuousClock.Instant? = nil, at stamp: ContinuousClock.Instant = .now) {
        sweeps.touch([row.id])
        // A window admitted stays when its app stops being regular (docs/inventory.md).
        guard windows[row.id] != nil || ownedByRegularApp(row) else { return }
        guard !sessionLocked || windows[row.id] != nil else {
            if arrivedWhileLocked.updateValue(row, forKey: row.id) == nil { scheduleWatch() }
            if isCandidate(row) {
                _ = heldOrder.ordered(row.id, app: row.pid, in: row.orderedIn, was: nil, frame: row.frame,
                                      at: stamp, locked: true)
            }
            return
        }
        let old = windows.updateValue(row, forKey: row.id)
        if old == nil { scheduleWatch() }
        if !(old?.orderedIn == true && !row.orderedIn && isKosmosConcealed?(row.id, row.pid) == true) {
            departures.ordered(row.id, in: row.orderedIn, was: old?.orderedIn, at: .now)
        }
        // Before its frame change, which would otherwise count as its tile's.
        if let old, (old.level == 0) != (row.level == 0), isManaged(row.id) {
            onEvent?(.levelChange(window: row.id, raised: row.level != 0))
        }
        // A new tab can be seen first already ordered in.
        if isCandidate(row) || isManaged(row.id),
           heldOrder.ordered(row.id, app: row.pid, in: row.orderedIn, was: old?.orderedIn, frame: row.frame,
                             at: stamp, locked: sessionLocked) {
            onEvent?(.orderChange(window: row.id, pid: row.pid, orderedIn: row.orderedIn, frame: row.frame, at: stamp))
        }
        // Perhaps closed and kept: a conceal leaves a window ordered in, and a minimize, a hide
        // and native fullscreen have their own reports (docs/tree-lifecycle.md).
        if old?.orderedIn == true, !row.orderedIn, isManaged(row.id) { looks.orderedOut(row.id, at: .now) }
        // An app launched hidden restores its second window with no report (docs/inventory.md).
        if old?.orderedIn == false, row.orderedIn { readIfUnknown([row.id]) }
        if let old, old.frame != row.frame, isManaged(row.id) {
            onEvent?(.frameChange(window: row.id, old: old.frame, new: row.frame, changedAt: changedAt))
        }
        if let old, old.level != row.level || old.cornerRadius != row.cornerRadius, isManaged(row.id) { onEvent?(.styleChange) }
        if let old, old.minimum != row.minimum, isManaged(row.id) { onEvent?(.minimumChange(window: row.id, minimum: row.minimum)) }
        if old.map(isCandidate) != isCandidate(row) {
            if isCandidate(row) { readAX([row.id], pid: row.pid) }
            inventoryLog.info("""
                \(row.id) \(self.isCandidate(row) ? "is" : "is not", privacy: .public) a candidate: pid \(row.pid) \
                \(self.appName(row.pid), privacy: .public) level \(row.level) parent \(row.parent)
                """)
        } else if old != row {
            inventoryLog.debug("changed \(row.id) orderedIn \(row.orderedIn) frame \(String(describing: row.frame), privacy: .public)")
        }
    }

    private func remove(_ id: WindowID, reason: StaticString, at stamp: ContinuousClock.Instant = .now) {
        guard !sessionLocked else {
            if windows[id] != nil { removedWhileLocked.insert(id) }
            if let row = windows[id], isCandidate(row) || isManaged(id) {
                _ = heldOrder.removed(id, app: row.pid, orderedIn: row.orderedIn, frame: row.frame, at: stamp, locked: true)
            } else if let row = arrivedWhileLocked.removeValue(forKey: id) {
                _ = heldOrder.removed(id, app: row.pid, orderedIn: false, frame: row.frame, at: stamp, locked: true)
            }
            return
        }
        sweeps.touch([id])
        guard let row = windows.removeValue(forKey: id) else { return }
        ax[id] = nil
        fullscreen.remove(id)
        spaceChangedAt[id] = nil
        if row.orderedIn { departures.left(id, at: .now) }
        // Before the removal, so a tab that replaces this one takes its place.
        if isCandidate(row) || isManaged(id),
           heldOrder.removed(id, app: row.pid, orderedIn: row.orderedIn, frame: row.frame, at: stamp, locked: false) {
            onEvent?(.orderChange(window: id, pid: row.pid, orderedIn: false, frame: row.frame, at: stamp))
        }
        if managed.removed(id) { onEvent?(.managedChange(window: id, pid: row.pid, managed: false)) }
        inventoryLog.info("removed \(id): \(reason, privacy: .public)")
        scheduleWatch()
    }

    private func appExited(_ pid: pid_t) {
        for (id, row) in windows where row.pid == pid { remove(id, reason: "app exited") }
        onAppExited?(pid)
    }

    private func ownedByRegularApp(_ row: WindowRow) -> Bool {
        if let regular = regularApps[row.pid] { return regular }
        remember(row.pid, NSRunningApplication(processIdentifier: row.pid))
        return regularApps[row.pid] == true
    }

    /// Records the process's activation policy and follows it until the process exits. `app` is
    /// nil for a process LaunchServices does not know, which is not regular (docs/inventory.md).
    ///
    /// Ceiling: such a process is not observed, so only a launch notification can say it became
    /// regular. Observing NSWorkspace's list would follow it.
    private func remember(_ pid: pid_t, _ app: NSRunningApplication?) {
        // WindowServer names pid 0 as the owner of some windows, and dispatch aborts on a
        // process source for pid 0 or less. Such a pid's false stays cached.
        if pid > 0 { observe(pid, app) }
        let regular = app?.activationPolicy == .regular
        // NSWorkspace posts no launch of an app that became regular after it launched. Apps
        // skips an app it has a worker for.
        if regular, let app { apps.add(app) }
        switch regularApps.record(pid, regular: regular) {
        case .none:
            break
        case .becameRegular:
            inventoryLog.info("\(self.appName(pid), privacy: .public) became a regular app; sweeping for its windows")
            becameRegular.insert(pid)
            sweep()
        case .leftRegular:
            inventoryLog.info("\(self.appName(pid), privacy: .public) is no longer a regular app; its windows stay")
        }
    }

    /// A process that exited before its source started reports its exit at once (macOS 27).
    private func observe(_ pid: pid_t, _ app: NSRunningApplication?) {
        if let app, policyWatches[pid] == nil {
            // It came on the main thread 1 to 6 ms after each change (`kosmos-probe policy`), which
            // the API does not promise.
            policyWatches[pid] = PolicyWatch(app) { [weak self] in onMain { self?.policyChanged(pid) } }
        }
        guard exitSources[pid] == nil else { return }
        let source = DispatchSource.makeProcessSource(identifier: pid, eventMask: .exit, queue: .main)
        source.setEventHandler { [weak self] in
            MainActor.assumeIsolated { self?.exited(pid) }
        }
        exitSources[pid] = source
        source.resume()
    }

    private func policyChanged(_ pid: pid_t) {
        guard let app = policyWatches[pid]?.app else { return }   // exited since
        remember(pid, app)
    }

    private func exited(_ pid: pid_t) {
        regularApps.forget(pid)
        exitSources.removeValue(forKey: pid)?.cancel()
        policyWatches[pid] = nil
        // NSWorkspace posts no exit of an app that is not regular as it exits.
        apps.remove(pid)
    }

    private func isCandidate(_ row: WindowRow) -> Bool {
        row.parent == 0 && row.level == 0
    }

    private func appName(_ pid: pid_t) -> String {
        appIdentity(pid).name ?? "?"
    }

    private func scheduleWatch() {
        guard !watchPending else { return }
        watchPending = true
        onMain {
            self.watchPending = false
            SkyLight.watch(Array(Set(self.windows.keys).union(self.arrivedWhileLocked.keys)))
        }
    }

    /// The Space list omits windows on no Space, so tracked windows missing from it are read
    /// directly. The reads can block during a Space transition (docs/inventory.md).
    func sweep() {
        guard !sessionLocked, sweeps.start() else { return }
        flushReads()
        let tracked = Array(windows.keys) + arrivedWhileLocked.keys
        looks.readAsked()
        reads.async {
            let rows = SkyLight.allWindowIDs().flatMap { listed in
                SkyLight.rows(listed + Set(tracked).subtracting(listed), cornerRadii: true, minimums: true)
            }
            onMain { self.finishSweep(rows) }
        }
    }

    /// Ceiling: an event handled after this for a change the snapshot already had came late,
    /// and its window is still logged as missed: 28 of the 32 windows logged so from September
    /// 24 to 26, 2026 had a late event (docs/inventory.md).
    private func finishSweep(_ read: [WindowRow]?) {
        let snapshot = sweeps.finish(read: sessionLocked ? nil : read?.map(\.id), tracked: windows.keys)
        defer { if sweeps.takeAgain() { sweep() } }
        defer { readApplied() }
        guard !sessionLocked else { return }   // taken before the lock; the unlock sweeps again
        // Read as every window gone, a failed read would take every window out of the tree.
        guard let read, let snapshot else { return inventoryLog.notice("sweep read failed; every window stays as it was") }
        let rows = read.filter { snapshot.seen.contains($0.id) }
        for row in rows where windows[row.id] == nil && ownedByRegularApp(row) {
            let reported = arrivedWhileLocked[row.id] != nil || becameRegular.contains(row.pid)
            if !snapshot.first, !reported { inventoryLog.notice("sweep found \(row.id), missed by events") }
            apply(row)
        }
        for id in snapshot.lost {
            if !removedWhileLocked.contains(id) { inventoryLog.notice("sweep lost \(id), missed by events") }
            remove(id, reason: "absent from sweep")
        }
        for row in rows {
            guard let old = windows[row.id] else { continue }
            apply(row)
            guard let new = windows[row.id], new.orderedIn != old.orderedIn || isCandidate(new) != isCandidate(old) else { continue }
            inventoryLog.notice("""
                sweep corrected \(row.id), missed by events: \(self.appName(row.pid), privacy: .public) \
                ordered in \(old.orderedIn) to \(new.orderedIn), level \(old.level) to \(new.level), \
                parent \(old.parent) to \(new.parent)
                """)
        }
        // Accessibility lists no window on a Space that is not shown, so only the last sweep of
        // a Space change asks again, for the windows ordered in (docs/inventory.md).
        if spacesChangedSinceSweep, !sweeps.again {
            spacesChangedSinceSweep = false
            readIfUnknown(windows.filter { $0.value.orderedIn }.keys)
        }
        // A sweep that follows was asked for after this snapshot, and may find the late windows.
        if !sweeps.again { becameRegular = [] }
        if awaitingUnlockSweep {
            awaitingUnlockSweep = false
            arrivedWhileLocked = [:]
            removedWhileLocked = []
            heldOrder.swept()
            // None counted as closed and kept while locked. The held tab switches have paired now.
            for (id, row) in windows where !row.orderedIn && isManaged(id) { looks.orderedOut(id, at: .now) }
        }
    }
}
