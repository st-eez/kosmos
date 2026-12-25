import AppKit
import CKosmos
import KosmosCore
import KosmosRecovery
import KosmosSkyLight
import os

let controllerLog = Logger(subsystem: "io.github.st-eez.kosmos", category: "controller")
private let signposter = OSSignposter(subsystem: "io.github.st-eez.kosmos", category: .pointsOfInterest)

/// Turns commands, the inventory's window events and key window reports, mouse presses,
/// modifier drags and pointer movement into Session changes. Carries out the Session's plans
/// through the app workers, Hiding and the focus queue, and publishes each change to the bar
/// and the borders (docs/overview.md, section 4.3; tla/Kosmos.tla).
@MainActor
final class Controller {
    var session: Session
    var ledger = FrameLedger()
    var reports = FocusReports()
    var misses = FocusMisses()
    let inventory: Inventory
    let hiding: Hiding
    /// One for each display, made again when it is off its display's corner (docs/focus-paths.md).
    private var emptyWorkspaces: [DisplayID: EmptyWorkspaceWindow] = [:]
    private let focusQueue = FocusQueue()
    private let bar = BarPush()
    /// Batches wait here for their windows' writes, and writes for their windows' conceals
    /// (docs/hiding.md).
    var order = BatchOrder()
    private var switches: [Int: Switch] = [:]
    /// A focus request a done switch left to the newest one, and whether a command asked it.
    private var focusOwed: Bool?
    private var recheckAt: ContinuousClock.Instant?
    var owner: [WindowID: pid_t] = [:]
    /// Newest last.
    var recent: [WindowID] = []
    var tabSwitches = TabSwitches()
    var tabs = TabGroups()
    var intake = KeyReportIntake(ownApp: getpid())
    var key: KeyWindow? { intake.key }
    /// A Date, to compare with app launch dates.
    var emptyWorkspaceKeyed = Date.distantPast
    var needsResync = false
    /// Tiled windows the left button moved or resized without lifting them, which go back
    /// to their tiles at its mouse up. A resize by the edges never lifts (docs/geometry.md).
    var mouseMoved: [WindowID: (before: CGRect, resized: Bool)] = [:]
    /// The target each 100 ms retry writes again, until the log names how it went
    /// (docs/geometry.md).
    var retries: [WindowID: CGRect] = [:]
    var tileRewrites = TileRewrites()
    /// Each floating window's frame at the left button's press, as its first change in the press
    /// found it, which a drag out of fullscreen counts from (docs/tree.md).
    var floatingAtPress: [WindowID: CGRect] = [:]
    var leftButton = LeftButton()
    var clickedWindow = 0
    /// The left button's press landed on the desktop of a display other than the focused one.
    var pressedOnDesktop = false
    /// False while another tiling window manager runs: Kosmos then only observes.
    let managing: Bool
    var rules: [WindowRule] = []
    var titleWatch = TitleWatch()
    var mouseFollowsFocus = false
    /// The `focus-follows-mouse` command changes `enabled` until the next config load.
    var focusFollowsMouse = FocusFollowsMouse() {
        didSet { updatePointerTap() }
    }
    var pointer: PointerTap?
    /// Nil without Input Monitoring, and every window change then counts as the user's
    /// (docs/focus.md).
    var inputTap: InputTap?
    /// A tap made without Input Monitoring may hear nothing (docs/focus-follows-mouse.md).
    var pointerListens = false
    var wantsPointer: Bool { focusFollowsMouse.enabled && managing }
    var onInputMonitoringMissing: (@MainActor () -> Void)?
    var mouseModifier: KeyCombo.Modifiers? {
        didSet { updateDragTap() }
    }
    var dragTap: DragTap?
    var modifierDrag: ModifierDrag?
    var dragging: Bool { !session.lifted.isEmpty || modifierDrag != nil }
    private(set) var profile: String?
    private var barDisplays: [DisplayID: BarSnapshot.Display]
    var onFocusProblem: (@MainActor (String?) -> Void)?
    /// While locked, Kosmos writes no frames, hides nothing, requests no focus and takes no
    /// command; resync catches up (docs/inventory.md).
    var sessionLocked: Bool { inventory.sessionLocked }
    var borders: BorderSettings? = BorderSettings() {
        didSet { if borders != oldValue { updateBorders() } }
    }
    let borderWindows = Borders()
    /// Windows whose app refused their tile, with the flashes of each under way
    /// (docs/borders.md).
    private var flashes: [WindowID: Int] = [:]
    /// Each tile where the last plan left it, so a window whose tile moves under a frame it
    /// keeps flashes too (docs/borders.md).
    private var tiles: [WindowID: CGRect] = [:]
    /// Nil while observing only, as the layout is another window manager's, or when the
    /// WindowServer is unread (docs/tree-lifecycle.md).
    private let windowServer: ProcessIdentity?
    private var layoutWritePending = false
    /// The windows taken over concealed at launch until their admission (docs/hiding.md).
    var adoption = Adoption()
    var peeking = PeekBook()
    /// Apps an agent opens with `kosmos open`, by bundle id.
    var agentClaims: [String: AgentClaim] = [:]

    init(inventory: Inventory, hiding: Hiding, setup: Setup, barDisplays: [DisplayID: BarSnapshot.Display], managing: Bool) {
        self.inventory = inventory
        self.hiding = hiding
        self.managing = managing
        session = Session(names: setup.workspaces, monitors: setup.monitors, assigned: setup.workspaceDisplays)
        windowServer = managing ? ProcessIdentity.windowServer() : nil
        rules = setup.rules
        profile = setup.profile
        self.barDisplays = barDisplays
        inventory.onEvent = { [weak self] event in self?.handle(event) }
        inventory.isKosmosConcealed = { [weak self] id, pid in
            self?.hiding.isConcealedOrConcealing(id, pid: pid) == true
        }
        inventory.isKnownStandardWhileConcealed = { [weak self] id, pid in
            guard let self else { return false }
            if self.hiding.isWindowMinimized(id) { return true }
            guard self.hiding.isAppConcealed(pid) else { return false }
            return self.session.workspace(of: id) != nil || self.session.savedWorkspace(of: id) != nil
        }
        inventory.onAppExited = { [weak self] pid in self?.hiding.forgetExited(pid) }
        hiding.environment = Hiding.Environment(
            demands: { [weak self] in self?.concealDemands() ?? ([:], [], [:]) },
            waitingShow: { [weak self] in self?.order.waitingShow ?? [] },
            waitingHide: { [weak self] in self?.order.waitingHide ?? [] },
            worker: { [inventory] in inventory.worker($0) },
            windowsOfApp: { [weak self] in self?.windowsOfApp($0) ?? [] },
            onRevealed: { [inventory] in inventory.clearDepartures($0) }
        )
        borderWindows.onAccentChange = { [weak self] in self?.updateBorders() }
        watchLeftButton()
        makeInputTap()
        for monitor in session.monitors { _ = emptyWorkspace(on: monitor) }
        restoreLayout()
    }

    /// Before the inventory admits any window (docs/tree-lifecycle.md).
    private func restoreLayout() {
        guard let windowServer, var saved = LayoutFile.load(under: windowServer) else { return }
        let count = saved.windows.count
        // A failed read keeps every window.
        if let open = Self.openRows(saved.windows.map(\.window)) {
            saved.prune(open: open.mapValues(\.orderedIn))
        } else {
            controllerLog.error("saved windows not read from WindowServer; each waits for its admission")
        }
        session.restore(saved)
        let shown = session.monitors.map { "\($0.id): \(session.workspace(shownOn: $0.id) ?? "none")" }
        controllerLog.notice("""
            saved layout restored: \(saved.windows.count) of its \(count) windows open, workspace on each display \
            \(shown.joined(separator: ", "), privacy: .public), focused \(self.session.focusedWorkspace, privacy: .public)
            """)
    }

    /// Takes over the record the Kosmos before this one left, before the inventory admits any
    /// window, so the windows of hidden workspaces stay concealed across the restart
    /// (docs/hiding.md).
    func adopt() {
        let (outcome, adoption) = hiding.adopt()
        self.adoption = adoption
        controllerLog.notice("startup: \(String(describing: outcome), privacy: .public)")
        if !adoption.isEmpty { after(Self.admissionBound) { $0.revealUnadmitted() } }
    }

    /// Every window was back 68 ms after the start at the launch of September 26, 2026, 02:08:38
    /// (live log), and an Accessibility call to an app that does not answer times out in 1 s.
    private static let admissionBound: Duration = .seconds(5)

    /// An adopted hidden app or minimized window that no admission placed, as one whose app
    /// never answered, would stay concealed with no workspace to show it, so release the
    /// adoption hold and reconcile through the normal Hiding queue.
    private func revealUnadmitted() {
        let (apps, windows) = adoption.reveal(isAppConcealed: hiding.isAppConcealed,
                                              isWindowMinimized: hiding.isWindowMinimized)
        adoption = Adoption()
        guard !apps.isEmpty || !windows.isEmpty else { return }
        controllerLog.notice("taken over and never admitted, so revealed: apps \(apps, privacy: .public), windows \(windows, privacy: .public)")
        reconcileHiding()
    }

    /// `cause`: why, which ends every peek, as the resync lays out the workspaces again.
    func apply(_ setup: Setup, barDisplays: [DisplayID: BarSnapshot.Display], cause: Peeks.Outcome) {
        peekGiveWay(nil, cause)
        peeking.displaysChanging = false
        rules = setup.rules
        profile = setup.profile
        self.barDisplays = barDisplays
        let displaysBefore = session.monitors
        session.reconfigure(names: setup.workspaces, monitors: setup.monitors, assigned: setup.workspaceDisplays,
                            merge: setup.mergeWorkspaces)
        pointer?.setMonitors(session.monitors)
        dragTap?.setMonitors(session.monitors)
        for monitor in session.monitors { _ = emptyWorkspace(on: monitor) }
        let shown = session.monitors.map { "\($0.id): \(session.workspace(shownOn: $0.id) ?? "none")" }
        controllerLog.notice("""
            profile \(setup.profile ?? "base", privacy: .public), workspace on each display \
            \(shown.joined(separator: ", "), privacy: .public), focused \(self.session.focusedWorkspace, privacy: .public)
            """)
        // macOS can move windows while locked or asleep, and moves a leaving display's, so
        // every frame is written again.
        ledger = FrameLedger()
        writeOwedPeekFrames()
        resync(displaysChanged: session.monitors != displaysBefore)
    }

    var hasFocusedWindow: Bool { session.focused != nil }

    func refocus() {
        requestFocus(session.intent)
    }

    var focusProblem: String? {
        switch focusQueue.killSwitch.offReason {
        case .crashed?: "Private focus is off after a crash inside it, until kosmos reload-config"
        case .wrongWindows?: "Private focus is off after \(FocusMisses.limit) wrong windows in a row, until kosmos reload-config"
        case nil: nil
        }
    }

    func turnOnPrivateFocus() {
        guard focusQueue.killSwitch.offReason != nil else { return }
        focusQueue.killSwitch.turnOn()
        misses = FocusMisses()
        controllerLog.notice("private focus is on again")
        onFocusProblem?(nil)
    }

    /// Nil when the command ran, or else why it did not.
    func run(_ command: Command, received: ContinuousClock.Instant, from source: CommandSource) -> String? {
        if source == .hotkey { inputTap?.markOwnHotkey(at: received) }
        guard !sessionLocked else { return "the session is locked" }
        if case .focusFollowsMouse(let change) = command {
            focusFollowsMouse.enabled = switch change {
            case .on: true
            case .off: false
            case .toggle: !focusFollowsMouse.enabled
            }
            if focusFollowsMouse.enabled, pointer == nil {
                return """
                    focus follows mouse gets no pointer movement: macOS refused Kosmos's event tap. \
                    Allow Kosmos in System Settings, Privacy & Security, Input Monitoring, then run \
                    kosmos focus-follows-mouse on
                    """
            }
            return nil
        }
        if let missing = session.missingWorkspace(in: command) {
            return "no workspace \(missing); the workspaces are \(session.names.joined(separator: " "))"
        }
        reports.commandExecuted(receivedAt: received)
        let focused = session.focused
        if let plan = session.perform(command, from: source, frame: { knownFrame($0) }) {
            titleWatch.ran(command, focused: focused)
            execute(plan, since: received, fromCommand: true, movePointer: movesPointer(after: .command(command, from: source)))
        }
        return nil
    }

    /// A floating window's frame as the inventory last heard it, so nothing waits on
    /// WindowServer, or where a write the inventory has yet to hear puts it.
    func knownFrame(_ id: WindowID) -> CGRect? {
        ledger.newestWrite(of: id, at: .now) ?? inventory.windows[id]?.frame
    }

    private func resync(displaysChanged: Bool) {
        forgetPresses()
        guard managing else { return publishState() }
        // Reports before now are older than the focus asked for again, and an echo in flight
        // at the lock was dropped with the reports while locked.
        reports.forgetRequests()
        reports.commandExecuted(receivedAt: .now)
        // A concealed window left on a display that is gone would come back off screen from
        // recovery, so after a display change hidden workspaces are laid out on theirs now.
        var plan = session.resyncPlan(layingOutHidden: displaysChanged)
        plan.focus = session.intent
        execute(plan)
    }

    func after(_ delay: Duration, _ body: @escaping @MainActor (Controller) -> Void) {
        Task { [weak self] in
            try? await Task.sleep(for: delay)
            if let self { body(self) }
        }
    }

    // MARK: Plans

    private var inFullscreenSpace: Bool {
        let keyWindow: WindowID? = if case .window(let id)? = key { id } else { nil }
        return showsFullscreenSpace(key: key, keyManaged: keyWindow.map { session.workspace(of: $0) != nil } ?? false,
                                    keyApp: keyWindow.flatMap { owner[$0] ?? inventory.windows[$0]?.pid },
                                    fullscreen: Dictionary(uniqueKeysWithValues: session.parked(because: .fullscreen).compactMap { id in owner[id].map { (id, $0) } }))
    }

    /// `floatingCheck` runs the floating check for an empty plan too, as a floating window
    /// admitted to a workspace with no tiles plans nothing.
    func execute(_ plan: Session.Plan, since received: ContinuousClock.Instant = .now, fromCommand: Bool = false,
                 movePointer: Bool = false, floatingCheck: Bool = false) {
        guard managing, !sessionLocked, !plan.isEmpty || floatingCheck else { return publishState() }
        let resyncs = needsResync && !(plan.show.isEmpty && plan.hide.isEmpty)
        let windows = resyncs ? session.resyncPlan(layingOutHidden: false) : plan
        let (show, hide) = (windows.show, windows.hide)
        if resyncs { needsResync = false }
        // Ended first, so their batches go ahead of this plan's (docs/hiding.md).
        if !peeking.peeks.isEmpty { peeksGiveWay(show: show, hide: hide, resync: resyncs) }
        // Before the writes, which wait for the batches that conceal their windows.
        let added = (show.isEmpty && hide.isEmpty) ? [] : [order.add(show: show, hide: hide).number]
        // One that shows nothing and asks for no focus, as the conceal of a window an agent
        // opened, keys nothing, so a user's key in a window Kosmos does not focus, as Finder's
        // desktop, stays (docs/focus-paths.md).
        let focuses = plan.focus != nil || !show.isEmpty
        for number in added { switches[number] = Switch(received: received, fromCommand: fromCommand, focuses: focuses) }
        if !(show.isEmpty && hide.isEmpty) { intake.forgetPlacedHidden(show) }   // their workspace is shown
        // A size refused while hidden is no limit of the app's: the write that shows the
        // window is a first attempt, retried until the reveal lands (docs/geometry.md).
        for id in plan.show { ledger.forgetLargerReadBack(id) }
        // Nor is a size kept smaller than the tile while hidden, which the ledger took for
        // rounding.
        for id in plan.show where plan.frames[id] != nil {
            if let frame = knownFrame(id) { _ = rewritesTile(id, seen: frame) }
        }
        let written = writeFrames(plan.frames)
        flashSpills(plan.frames, written: written)
        if movePointer { centerPointer() }
        if show.isEmpty && hide.isEmpty {
            if plan.focus != nil { requestFocus(session.intent, fromCommand: fromCommand) }
            bringFloatingHome()
        }
        sendReadyBatches()
        for number in added where switches[number] != nil { switches[number]!.held = .now }
        publishState()
    }

    private struct Switch {
        let received: ContinuousClock.Instant
        let fromCommand: Bool
        let focuses: Bool
        /// When the batch first waited for writes; nil for one sent in its command's turn.
        var held: ContinuousClock.Instant?
    }

    func pid(of window: WindowID) -> pid_t? {
        owner[window] ?? inventory.windows[window]?.pid
    }

    func isConcealed(_ window: WindowID) -> Bool {
        hiding.isConcealed(window, pid: pid(of: window))
    }

    func isConcealedOrConcealing(_ window: WindowID) -> Bool {
        hiding.isConcealedOrConcealing(window, pid: pid(of: window))
    }

    /// Computes per-app visible/hidden demands from the current session, active peek, fullscreen
    /// windows, dragged windows, unmanaged visible AX windows, and startup adoption holds.
    func concealDemands() -> (demands: [pid_t: ConcealLedger.AppDemand],
                              holdingApps: Set<pid_t>, holdingWindows: [WindowID: pid_t]) {
        var byPID: [pid_t: ConcealLedger.AppDemand] = [:]
        let peeked = peeking.revealedWindow
        for name in session.names {
            let shown = session.isShown(name)
            for id in session.windows(of: name) {
                guard let pid = pid(of: id) else { continue }
                var demand = byPID[pid] ?? ConcealLedger.AppDemand()
                if shown || id == peeked {
                    demand.wantedVisible.insert(id)
                } else {
                    demand.wantedHidden.insert(id)
                }
                byPID[pid] = demand
            }
        }
        for reason in [ParkReason.appHidden, .minimized, .closedByApp, .fullscreen] {
            for id in session.parked(because: reason) {
                guard let pid = pid(of: id) else { continue }
                var demand = byPID[pid] ?? ConcealLedger.AppDemand()
                demand.parked.insert(id)
                if reason == .fullscreen { demand.blocksWholeAppHide = true }
                byPID[pid] = demand
            }
        }
        for id in session.lifted {
            guard let pid = pid(of: id) else { continue }
            var demand = byPID[pid] ?? ConcealLedger.AppDemand()
            demand.blocksWholeAppHide = true
            byPID[pid] = demand
        }
        for pid in byPID.keys where inventory.hasUnmanagedVisibleAXWindow(of: pid, excluding: tabs.hidden) {
            byPID[pid]!.blocksWholeAppHide = true
        }
        return (byPID, adoption.unadmittedApps, adoption.unadmittedWindows)
    }

    func windowsOfApp(_ pid: pid_t) -> [WindowID] {
        owner.filter { $0.value == pid }.map(\.key)
    }

    /// Re-runs concealment after an unprompted app self-unhide or unminimize on a Kosmos-concealed
    /// target, or at the adoption bound. Pass `focusFirst: true` so focus leaves the self-unhidden
    /// app before Phase 3 re-conceals it.
    func reconcileHiding(focusFirst: Bool = false) {
        guard managing, !sessionLocked else { return }
        hiding.apply(
            beforeConceal: { [weak self] resume in
                guard let self, focusFirst else { return resume(true) }
                self.requestFocus(self.session.intent) { resume(true) }
            },
            done: { [weak self] _, _ in self?.updateBorders() }
        )
    }

    /// A batch whose revealed windows' writes are still landing waits, with every batch after
    /// it, until a row shows each write or the Accessibility timeout after it.
    func sendReadyBatches() {
        guard !sessionLocked, order.isWaiting else { return }
        let now = ContinuousClock.now
        func landing(_ id: WindowID) -> Bool {
            // A backed off app's write waits for the app to answer again.
            ledger.isLanding(id, at: now) && isConcealedOrConcealing(id)
                && owner[id].flatMap(inventory.worker)?.answers != false
        }
        order.ready(landing: landing).forEach(send)
        // Checked again when the first write holding the batch times out.
        guard let end = order.recheck(landing: landing, ends: ledger.landingEnds), recheckAt.map({ end < $0 }) ?? true
        else { return }
        recheckAt = end
        after(end - now) { controller in
            if controller.recheckAt == end { controller.recheckAt = nil }
            controller.sendReadyBatches()
        }
    }

    private func send(_ batch: BatchOrder.Batch) {
        let (show, hide) = (batch.show, batch.hide)
        let context = switches.removeValue(forKey: batch.number)!
        let interval = signposter.beginInterval("switch", id: signposter.makeSignpostID())
        let submitted = ContinuousClock.now
        hiding.apply(
            beforeConceal: { [weak self] resume in
                guard let self else { return resume(true) }
                // A newer switch focuses for itself (tla/Kosmos.tla, Resume), and for an older one
                // whose focus it took over when it asks for none.
                if context.focuses { self.focusOwed = (self.focusOwed ?? false) || context.fromCommand }
                guard batch.number == self.order.lastNumber else { return resume(false) }
                guard let fromCommand = self.focusOwed else { return resume(true) }
                self.focusOwed = nil
                self.requestFocus(self.session.intent, fromCommand: fromCommand) { resume(true) }
            },
            done: { [weak self] outcome, timing in
                guard let self else { return }
                self.intake.forgetPlacedHidden(hide)
                self.sendWrites(self.order.done(batch.number))
                self.sendReadyBatches()
                // Last, as a border's AppKit calls wait on WindowServer while it applies the batch and
                // would hold up the focus request (docs/borders.md).
                defer { self.updateBorders() }
                signposter.endInterval("switch", interval)
                let total = ContinuousClock.now - context.received
                controllerLog.notice("""
                    switch to \(self.session.focusedWorkspace, privacy: .public): \(show.count) shown, \(hide.count) hidden, \
                    before hiding \(((context.held ?? submitted) - context.received).milliseconds, format: .fixed(precision: 3)) ms, \
                    \(context.held.map { String(format: "held %.3f ms, ", (submitted - $0).milliseconds) } ?? "", privacy: .public)\
                    reveal \(timing.revealed.milliseconds, format: .fixed(precision: 3)) ms \
                    (\(timing.unhiddenApps) unhid, \(timing.unminimizedWindows) unmin), \
                    focus \(timing.focused.milliseconds, format: .fixed(precision: 3)) ms, \
                    conceal \(timing.concealed.milliseconds, format: .fixed(precision: 3)) ms \
                    (\(timing.hiddenApps) hid, \(timing.minimizedWindows) min), \
                    total \(total.milliseconds, format: .fixed(precision: 3)) ms, \(String(describing: outcome), privacy: .public)
                    """)
                switch outcome {
                case .confirmed:
                    break
                case .revealedOnly:
                    controllerLog.error("guardian not ready: windows were revealed but not concealed")
                    self.needsResync = true
                case .partial:
                    controllerLog.notice("switch hiding partially unconfirmed; next switch reconciles")
                    self.needsResync = true
                case .cancelled:
                    controllerLog.notice("switch hiding cancelled by full recovery")
                    self.needsResync = true
                }
                // Only after the focus request. A stale switch's reveal is checked by the switch
                // that replaced it.
                if batch.number == self.order.lastNumber {
                    // Hiding the outgoing regular app while switching to an empty workspace causes
                    // macOS to activate another regular app (e.g. Finder or another display's app).
                    // Re-key Kosmos's empty workspace window unless user input after the conceal
                    // began chose the front app.
                    if self.session.intent == .noWindow,
                       let concealStart = timing.concealStarted,
                       (timing.hiddenApps > 0 || timing.minimizedWindows > 0) {
                        let front = kosmos_front_pid()
                        let now = ContinuousClock.now
                        let userChoseFront = front != getpid()
                            && self.userCause(of: front, at: now)?.isUserPressAfter(concealStart, at: now) == true
                        if front != getpid(), !userChoseFront {
                            self.requestFocus(.noWindow)
                        }
                    }
                    self.bringFloatingHome()
                }
            }
        )
    }

    /// The read waits on WindowServer, so it runs only with a floating window shown, and
    /// never before a switch's focus request. A concealed window's row gives its own frame,
    /// so it goes home as a revealed one would (docs/displays.md). A window the modifier drags
    /// goes where the drag puts it. One with a write no row shows yet needs no read, and the
    /// pointer centers from the same frame.
    private func bringFloatingHome() {
        let start = ContinuousClock.now
        let dragged = modifierDrag?.grab.window
        func written(_ id: WindowID) -> CGRect? { id == dragged ? nil : ledger.newestWrite(of: id, at: start) }
        let windows = session.shownFloatingWindows.filter { $0 != dragged }
        guard !windows.isEmpty else { return }
        let reading = windows.filter { written($0) == nil }
        var frames: [WindowID: CGRect] = [:]
        if !reading.isEmpty {
            guard let rows = SkyLight.rows(reading) else {
                return controllerLog.notice("floating check: the rows of \(reading.count) windows did not read")
            }
            frames = Dictionary(rows.map { ($0.id, $0.frame) }) { first, _ in first }
        }
        let targets = session.floatingFrames(at: frames, written: written)
        controllerLog.info("floating check: \(reading.count) windows read in \((ContinuousClock.now - start).milliseconds, format: .fixed(precision: 3)) ms, \(targets.count) moved")
        writeFrames(targets)
    }

    /// The targets written, with those already in place left out. A window out for a peek,
    /// which a write would show at its target, takes it at the peek's end (docs/hiding.md).
    @discardableResult
    func writeFrames(_ targets: [WindowID: CGRect], ownPeek: Bool = false) -> [WindowID: CGRect] {
        guard !sessionLocked else { return [:] }
        let targets = ownPeek ? targets : holdingPeeked(targets)
        let entries = ledger.writes(for: targets).reduce(into: [WindowID: BatchOrder.Write]()) { entries, write in
            entries[write.key] = (write.value, targets[write.key]!)
        }
        sendWrites(order.write(entries))
        return entries.mapValues(\.target)
    }

    /// A write that goes to no worker, or comes while locked, is forgotten, so its target is
    /// not left pending.
    func sendWrites(_ writes: [WindowID: BatchOrder.Write]) {
        let now = ContinuousClock.now
        // Only here does a write reach its app, so only here is a peek's write back no longer
        // owed (PeekFrames.handed).
        peeking.frames.handed(writes.keys.filter { owner[$0].flatMap(inventory.worker) != nil }, locked: sessionLocked)
        for (pid, group) in Dictionary(grouping: writes, by: { owner[$0.key] }) {
            guard !sessionLocked, let worker = pid.flatMap(inventory.worker) else {
                for (id, _) in group { ledger.forget(id) }
                continue
            }
            for (id, entry) in group { ledger.sent(id, target: entry.target, at: now) }
            worker.enqueueFrames(Dictionary(uniqueKeysWithValues: group.map { id, entry in
                // From where WindowServer last had the window (docs/geometry.md).
                (id, (entry.write, entry.target, session.movesDisplay(from: inventory.windows[id]?.frame, to: entry.target)))
            }))
        }
    }

    /// A border ordered in before its Space move would draw over a fullscreen app.
    var fullscreenDisplays: Set<DisplayID> {
        func display(of id: WindowID) -> DisplayID? { inventory.windows[id].flatMap { session.display(under: $0.frame) } }
        let displays = Set(session.parked(because: .fullscreen).compactMap(display))
        guard !displays.isEmpty, case .window(let id)? = key, !inFullscreenSpace, let desktop = display(of: id)
        else { return displays }
        return displays.subtracting([desktop])
    }

    /// `retry`: it follows a miss, which the kill switch then counts once. `done`, when given,
    /// runs after the focus call finishes (or is skipped) so Phase 3 hiding runs strictly after
    /// focus leaves outgoing apps.
    func requestFocus(_ target: KeyWindow, fromCommand: Bool = false, retry: Bool = false,
                      done: (@MainActor () -> Void)? = nil) {
        guard managing, !sessionLocked else { done?(); return }
        // Focusing a desktop window takes the user out of a fullscreen Space, which only a
        // command may do.
        guard fromCommand || !inFullscreenSpace else { done?(); return }
        // A window that just left the screen, before Kosmos heard: fronting it would
        // unminimize it or unhide its app. Its departure focuses.
        if case .window(let id) = target, inventory.leftScreen(id) { done?(); return }
        let pid: pid_t?
        let privately: Bool
        var emptyWorkspace: EmptyWorkspaceWindow.Target?
        switch target {
        case .window(let id):
            pid = owner[id]
            privately = focusQueue.killSwitch.isOn
            touch(id)
        case .noWindow:
            // Only the private path keys Kosmos's own window, and only a crash inside it keeps
            // the path from this window (docs/focus-paths.md).
            pid = getpid()
            privately = focusQueue.killSwitch.offReason != .crashed
            emptyWorkspace = self.emptyWorkspace(on: session.monitor(of: session.focusedWorkspace))?.target
        }
        guard let pid else { done?(); return }
        let concealed = if case .window(let id) = target { isConcealed(id) } else { false }
        let underFloating = if case .window(let id) = target { session.floatingOverlaps(id, frame: knownFrame) } else { false }
        focusQueue.request(target, pid: pid, worker: inventory.worker(pid), privately: privately, concealed: concealed,
                           underFloating: underFloating, emptyWorkspace: emptyWorkspace,
                           performing: { [weak self] stamp, path in
                               self?.performing(target, pid: pid, path: path, retry: retry, at: stamp)
                           },
                           forgetRecord: { [weak self] stamp in
                               self?.reports.requestDropped(target, at: stamp)
                               self?.misses.requestDropped(at: stamp)
                           },
                           done: done)
    }

    /// A window whose display moved is made again at its corner, never moved (docs/focus-paths.md).
    private func emptyWorkspace(on monitor: Monitor) -> EmptyWorkspaceWindow? {
        guard !NSScreen.screens.isEmpty else { return nil }
        if let window = emptyWorkspaces[monitor.id], window.isPlaced(on: monitor.frame) { return window }
        emptyWorkspaces[monitor.id]?.close()
        let window = EmptyWorkspaceWindow(display: monitor.frame)
        window.onKey = { [weak inventory] stamp in inventory?.ownWindowKeyed(at: stamp) }
        emptyWorkspaces[monitor.id] = window
        return window
    }

    /// Runs just before a call that changes the key window, so the echo is recorded before
    /// its report can come (docs/focus-paths.md).
    private func performing(_ target: KeyWindow, pid: pid_t, path: FocusPath, retry: Bool,
                            at stamp: ContinuousClock.Instant) {
        reports.focusRequested(target, app: pid, at: stamp, publicly: path == .activation, keyRecord: path == .keyRecord)
        guard path == .keyRecord, focusQueue.killSwitch.isOn, case .window(let id) = target,
              misses.willRequest(id, pid: pid, at: stamp, retry: retry) else { return }
        focusQueue.killSwitch.turnOff(.wrongWindows)
        controllerLog.fault("private focus keyed another window \(FocusMisses.limit) times in a row; focus uses the public path")
        onFocusProblem?(focusProblem)
    }

    func touch(_ window: WindowID) {
        recent.removeAll { $0 == window }
        recent.append(window)
    }

    func mostRecent(_ windows: [WindowID]) -> WindowID? {
        windows.max { (recent.lastIndex(of: $0) ?? -1) < (recent.lastIndex(of: $1) ?? -1) }
    }

    /// Every change of the model ends here, so the drag tap's windows, the borders and the saved
    /// layout follow it.
    func publishState() {
        bar.publish(stateJSON())
        dragTap?.setWindows(draggable)
        updateBorders()
        writeLayoutSoon()
    }

    /// One write a second at most, a second after the first change since the last write, so
    /// a crash loses at most that second, and a switch at most sets the timer. The write drops
    /// the pending windows that closed first (docs/tree-lifecycle.md).
    private func writeLayoutSoon() {
        guard windowServer != nil, !layoutWritePending else { return }
        layoutWritePending = true
        after(.seconds(1)) { controller in
            controller.dropClosedPending()
            controller.writeLayout()
        }
    }

    /// A saved window that closed before Kosmos admitted it gives its tile up.
    private func dropClosedPending() {
        let pending = session.pendingWindows
        guard !pending.isEmpty, let open = Self.openRows(pending) else { return }
        let plan = session.forgetPending { open[$0] == nil }
        if !plan.isEmpty { execute(plan) }
    }

    /// The rows of the windows still open, leaving out one ordered out on no Space, as a window
    /// its app closed and kept, which opens as a new window. Nil when the query fails, which
    /// must not read as every window closed (docs/tree-lifecycle.md).
    private static func openRows(_ windows: [WindowID]) -> [WindowID: WindowRow]? {
        guard let rows = SkyLight.rows(windows) else { return nil }
        let open = rows.filter { $0.orderedIn || SkyLight.spaces(of: $0.id).map { !$0.isEmpty } ?? true }
        return Dictionary(open.map { ($0.id, $0) }) { first, _ in first }
    }

    func writeLayout(wait: Bool = false) {
        layoutWritePending = false
        guard let windowServer else { return }
        LayoutFile.write(session.savedLayout(), under: windowServer, wait: wait)
    }

    /// A locked session keeps its borders until the resync after the unlock (docs/borders.md).
    func updateBorders() {
        guard !sessionLocked else { return }
        guard managing, let borders else { return borderWindows.show([:]) }
        let shown = session.borders(borders, accent: borderWindows.accent, red: borderWindows.red,
                                    flashing: Set(flashes.keys)) { id in
            guard !isConcealed(id), !order.conceals(id),
                  let row = inventory.windows[id], row.orderedIn else { return nil }
            return (row.frame, row.cornerRadius)
        }
        borderWindows.show(shown.reduce(into: [:]) { result, entry in
            result[entry.key] = ShownBorder(border: entry.value, level: inventory.windows[entry.key]?.level ?? 0)
        }, fullscreen: fullscreenDisplays)
    }

    /// Only plans come here, so the 100 ms retry never flashes, and a drag's plans record their
    /// tiles and flash nothing (docs/borders.md).
    func flashSpills(_ targets: [WindowID: CGRect], written: [WindowID: CGRect]) {
        let spilling = session.spilling(targets, written: Set(written.keys), tiles: &tiles) { [inventory] in
            inventory.windows[$0]?.frame
        }
        if !dragging { flash(spilling) }
    }

    /// Each border takes the warning color for 0.3 s, until the window's latest flash ends.
    private func flash(_ windows: Set<WindowID>) {
        guard !windows.isEmpty, borders != nil else { return }
        for id in windows { flashes[id, default: 0] += 1 }
        updateBorders()
        after(.milliseconds(300)) { controller in
            for id in windows { controller.flashes[id] = controller.flashes[id].flatMap { $0 > 1 ? $0 - 1 : nil } }
            controller.updateBorders()
        }
    }

    func appName(_ window: WindowID) -> String? {
        owner[window].flatMap { inventory.appIdentity($0).name }
    }

    func stateJSON() -> Data {
        let snapshot = session.barSnapshot(profile: profile, displays: barDisplays, app: appName,
                                           frame: { [inventory] id in inventory.windows[id]?.frame })
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        return (try? encoder.encode(snapshot)) ?? Data("{}".utf8)
    }
}
