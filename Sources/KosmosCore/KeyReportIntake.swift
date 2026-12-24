/// Decides what each key window report does and whether the pointer comes (docs/focus.md;
/// tla/Kosmos.tla, Adopt and Hold). The Controller gathers the facts and runs the action.
public struct KeyReportIntake: Sendable {
    public struct Report: Equatable, Sendable {
        public let key: KeyWindow
        public let received: ContinuousClock.Instant
        public let reporter: Int32
        /// The key window before it, when that was another window.
        public let previous: WindowID?
        /// At the report's stamp.
        var concealed: Bool
        let miss: Miss
        /// Its app keyed it as Kosmos admitted it after launch, so following or adopting it
        /// brings the pointer (docs/focus-follows-mouse.md).
        var admitted = false
        /// The app's activation read, not its focused window notification (docs/focus.md).
        var activationRead = false

        /// The app whose activation read it is.
        var activationOf: Int32? { activationRead ? reporter : nil }
    }

    public enum Action: Equatable, Sendable {
        case none
        /// Request the focus intent again. `retry`: after a miss, which the kill switch counts
        /// once.
        case requestFocus(retry: Bool)
        case adopt(WindowID, bringsPointer: Bool)
        case follow(WindowID, bringsPointer: Bool)
        /// Call `expire` with the number when the grace ends.
        case hold(Int)
        /// The app is front with no key window on an empty workspace.
        case keyEmptyWorkspaceAgain(app: Int32)
    }

    /// What the log says of a report.
    public enum Note: Equatable, Sendable {
        case missed(KeyWindow, Miss)
        case verdict(KeyWindow, ReportVerdict, activationRead: Bool)
        /// A report of a window ended the held one.
        case replaced(held: Report, by: KeyWindow)
        /// At the grace's end the held report's window had no place or was parked.
        case heldWindowLeft(Report)
        /// At the grace's end the session was locked.
        case heldWhileLocked(Report)
        /// At the grace's end, whether the key window before the held report left. `at`: the
        /// grace's end, before the read of whether it left.
        case heldDecided(Report, previous: WindowID, left: Bool, at: ContinuousClock.Instant)
        /// Kosmos follows the report, by this input of the user's.
        case followed(Report, OwnInput.Cause)
        /// No input of the user's came before a report Kosmos would follow, so its workspace
        /// stays hidden and Kosmos requests its intent again (docs/focus.md).
        case notTheUsers(Report)
    }

    /// What the Controller knows as it decides. The closures run only when a decision needs
    /// them.
    public struct Facts {
        public var workspace: (WindowID) -> String?
        public var isShown: (String) -> Bool
        public var isParked: (WindowID) -> Bool
        /// Parked as closed and kept by its app (docs/tree-lifecycle.md).
        public var closedByApp: (WindowID) -> Bool
        /// Whether Hiding held the window concealed at the stamp (docs/focus.md).
        public var wasConcealed: (WindowID, ContinuousClock.Instant) -> Bool
        /// Reads WindowServer, which can wait on a switch's Space transaction.
        public var leftScreen: (WindowID) -> Bool
        public var app: (WindowID) -> Int32?
        public var intent: KeyWindow
        public var locked: Bool
        /// After a failed batch, recovery showed the windows of hidden workspaces, so a click
        /// reaches them (docs/focus.md).
        public var recovered: Bool
        public var mouseFollowsFocus: Bool
        public var pointer: PointerReadings
        /// A key or mouse button went down within the last second.
        public var userPressedJustBefore: () -> Bool
        /// The app launched after the empty workspace's window last became key.
        public var launchedSinceEmptyWorkspaceKeyed: (Int32) -> Bool
        /// Whether the window's workspace is on the currently focused display (docs/focus.md).
        public var onFocusedDisplay: (WindowID) -> Bool
        /// Start instant of the active or recently ended conceal window covering `stamp`, or nil
        /// outside it. During this window, macOS can auto-activate another regular app in Z-order.
        public var concealFallbackStart: (ContinuousClock.Instant) -> ContinuousClock.Instant?
        /// What makes a change the given app made at the given stamp the user's, or nil when no
        /// input of his could have (OwnInput).
        public var userCause: (Int32, ContinuousClock.Instant) -> OwnInput.Cause?
        public var note: (Note) -> Void

        public init(workspace: @escaping (WindowID) -> String?, isShown: @escaping (String) -> Bool,
                    isParked: @escaping (WindowID) -> Bool, closedByApp: @escaping (WindowID) -> Bool,
                    wasConcealed: @escaping (WindowID, ContinuousClock.Instant) -> Bool,
                    leftScreen: @escaping (WindowID) -> Bool, app: @escaping (WindowID) -> Int32?,
                    intent: KeyWindow, locked: Bool, recovered: Bool, mouseFollowsFocus: Bool,
                    pointer: PointerReadings,
                    userPressedJustBefore: @escaping () -> Bool,
                    launchedSinceEmptyWorkspaceKeyed: @escaping (Int32) -> Bool,
                    onFocusedDisplay: @escaping (WindowID) -> Bool = { _ in true },
                    concealFallbackStart: @escaping (ContinuousClock.Instant) -> ContinuousClock.Instant? = { _ in nil },
                    userCause: @escaping (Int32, ContinuousClock.Instant) -> OwnInput.Cause?,
                    note: @escaping (Note) -> Void) {
            self.workspace = workspace
            self.isShown = isShown
            self.isParked = isParked
            self.closedByApp = closedByApp
            self.wasConcealed = wasConcealed
            self.leftScreen = leftScreen
            self.app = app
            self.intent = intent
            self.locked = locked
            self.recovered = recovered
            self.mouseFollowsFocus = mouseFollowsFocus
            self.pointer = pointer
            self.userPressedJustBefore = userPressedJustBefore
            self.launchedSinceEmptyWorkspaceKeyed = launchedSinceEmptyWorkspaceKeyed
            self.onFocusedDisplay = onFocusedDisplay
            self.concealFallbackStart = concealFallbackStart
            self.userCause = userCause
            self.note = note
        }
    }

    /// How long a report waits to learn whether the key window before it left: WindowServer
    /// ordered a hidden app's window out 17 ms after the hide (docs/tree-lifecycle.md), and the live
    /// log's departures came 2 to 70 ms after the held report (docs/focus.md). Every follow
    /// of a Command-Tab waits this long.
    public static let grace: Duration = .milliseconds(100)

    private static let keyAfterAdmission: Duration = .seconds(ActivationInput.maxAge)

    private let ownApp: Int32
    private var keyHistory = KeyHistory()
    /// The last key report of a window with no place, or parked as closed and kept, decided
    /// when the window takes a place. A report that would end a held one ends it too, as
    /// does another app's report that is not Kosmos's echo (docs/focus.md).
    private var unplaced: Report?
    /// Admitted on a shown workspace before their apps keyed them (AdmissionFocus.awaitKey).
    /// A report within `keyAfterAdmission` brings the pointer (docs/focus-follows-mouse.md).
    private var admittedUnkeyed: [WindowID: ContinuousClock.Instant] = [:]
    /// Windows admitted to a hidden workspace, and tabs a switch placed on one, until their
    /// conceal lands. macOS keyed such a window by the user's or the app's choice, so its
    /// report is followed (docs/focus.md).
    private var placedHidden: [WindowID: Placed] = [:]
    private enum Placed { case admitted, tab }
    private var held = HeldReport<Report>()
    /// A departure waiting for macOS's report of the next key window (DepartureFocus).
    private var awaitingKey: (window: WindowID, number: Int)?
    private var departureNumber = 0

    /// `ownApp`: Kosmos's process, whose report of no key window is its empty workspace's.
    public init(ownApp: Int32) {
        self.ownApp = ownApp
    }

    /// The key window Kosmos last heard of. Too old to skip a focus request against; the focus
    /// queue checks as the request runs.
    public var key: KeyWindow? { keyHistory.key }

    /// A report from an app that is not the front process consumes an echo it matches and is
    /// otherwise ignored (docs/focus.md). `activationRead`: the app's activation read.
    public func heardInBackground(_ reported: KeyWindow, from reporter: Int32, receivedAt stamp: ContinuousClock.Instant,
                                  activationRead: Bool, intent: KeyWindow, reports: inout FocusReports) -> Action {
        let echo = reports.consumeEcho(reported, activationOf: activationRead ? reporter : nil, receivedAt: stamp)
        return Self.afterEcho(echo, of: reported, read: activationRead, intent: intent)
    }

    /// A read that consumed its key record, or the named window's report after a read that
    /// waited, can land after a newer intent, as a busy app's late raise does: the intent is
    /// requested again (tla/Kosmos.tla, ObserveSplit).
    private static func afterEcho(_ echo: Echo, of key: KeyWindow, read: Bool, intent: KeyWindow) -> Action {
        guard case .named(let waited) = echo, read || waited, key != intent else { return .none }
        return .requestFocus(retry: false)
    }

    /// A report of the front app's key window. `activationRead`: the app's activation read.
    public mutating func heard(_ reported: KeyWindow, from reporter: Int32, receivedAt stamp: ContinuousClock.Instant,
                               activationRead: Bool, facts: Facts, reports: inout FocusReports,
                               misses: inout FocusMisses) -> Action {
        let reader = activationRead ? reporter : nil
        let id: WindowID? = if case .window(let window) = reported { window } else { nil }
        let repeated = key == reported
        let previous: WindowID? = if case .window(let window)? = keyHistory.heard(reported), window != id { window } else { nil }
        guard !facts.locked else { return .none }   // resync requests the intent again
        // Another app's report that is not Kosmos's echo is the user's later choice, as a
        // Command-Tab to an app with no windows or an unminimize (docs/focus.md).
        if let waiting = unplaced, waiting.reporter != reporter,
           !reports.isEcho(reported, activationOf: reader, receivedAt: stamp) {
            unplaced = nil
        }
        admittedUnkeyed = admittedUnkeyed.filter { stamp - $0.value < Self.keyAfterAdmission }
        let keyedAfterAdmission = id.flatMap { admittedUnkeyed.removeValue(forKey: $0) } != nil
        // The report a departure waited for, unless it is Kosmos's echo: a window keyed
        // during a minimize's animation leaves macOS nothing to key when it ends.
        if let previous, awaitingKey?.window == previous, !reports.isEcho(reported, activationOf: reader, receivedAt: stamp) {
            awaitingKey = nil
        }
        let miss = reports.miss(reported, app: id.flatMap(facts.app), repeated: repeated, activationOf: reader,
                                receivedAt: stamp)
        if miss != .none { facts.note(.missed(reported, miss)) }
        // An unmanaged window's focus is its own, and a parked one is key in its fullscreen
        // Space or just before it returns. A window with no place, or closed and kept, is
        // decided when it takes one.
        if let id, facts.workspace(id) == nil || facts.isParked(id) {
            if facts.workspace(id) == nil || facts.closedByApp(id) {
                unplaced = Report(key: reported, received: stamp, reporter: reporter, previous: previous, concealed: false,
                                  miss: miss, activationRead: activationRead)
            }
            // Kosmos keyed a native fullscreen window, as for hover focus: this is its echo.
            if facts.isParked(id) {
                let named = reports.isEcho(reported, receivedAt: stamp)
                if reports.consumeEcho(reported, activationOf: reader, receivedAt: stamp) != .none {
                    misses.reported(reported, pid: reporter, receivedAt: stamp, echo: named)
                }
            }
            return .none
        }
        // A repeat of the held window still consumes its echo, so the named window's report
        // after a key record's first key is held is no echo, and ends the hold (docs/focus.md).
        if held.holds(reported, repeated: repeated) {
            _ = reports.consumeEcho(reported, activationOf: reader, receivedAt: stamp)
            return .none
        }
        // Whether the key window before this report just left the screen is read only when
        // the verdict needs it, as the read can wait on a switch's Space transaction.
        // Concealment is judged at the stamp (docs/focus.md; tla/README.md, change 22).
        let placed = id.flatMap { placedHidden.removeValue(forKey: $0) }
        let report = Report(key: reported, received: stamp, reporter: reporter, previous: previous,
                            concealed: placed != nil || id.map { facts.wasConcealed($0, stamp) } ?? false,
                            miss: miss, admitted: keyedAfterAdmission || placed == .admitted, activationRead: activationRead)
        return decidePlaced(report,
                            keyLeft: placed != nil ? .stayed : previous.map { facts.leftScreen($0) ? .left : .unknown } ?? .stayed,
                            facts: facts, reports: &reports, misses: &misses)
    }

    /// Admits `window`. The report its app keyed it by before it had a place waits for
    /// `placed` when Kosmos follows it to a hidden workspace or refuses a non-user activation on
    /// another display, and is dropped otherwise.
    public mutating func admit(_ window: WindowID, atLaunch: Bool, at now: ContinuousClock.Instant,
                               facts: Facts, reports: FocusReports) -> (focus: AdmissionFocus, bringsPointer: Bool) {
        let keyedBy = unplaced.flatMap { $0.key == .window(window) && !reports.isStale($0.received) ? $0 : nil }
        let decided = AdmissionFocus.decide(keyed: keyedBy != nil,
                                            shown: facts.workspace(window).map(facts.isShown) == true,
                                            parked: facts.isParked(window), atLaunch: atLaunch, locked: facts.locked)
        let userOpened = decided == .adopt && !atLaunch ? keyedBy.map { facts.userCause($0.reporter, $0.received) != nil } : nil
        let blockedOtherDisplay = decided == .adopt && !atLaunch && !facts.onFocusedDisplay(window) && userOpened == false
        let focus: AdmissionFocus = blockedOtherDisplay ? .none : decided
        switch focus {
        case .awaitKey: admittedUnkeyed[window] = now
        case .placedHidden: placedHidden[window] = .admitted
        case .adopt, .none: break
        }
        if unplaced?.key == .window(window) {
            if focus == .placedHidden {
                unplaced?.concealed = true
                unplaced?.admitted = true
            } else if !blockedOtherDisplay {
                unplaced = nil
            }
        }
        // A new window its app keyed brings the pointer on any display, when the user's input
        // opened it (docs/focus-follows-mouse.md).
        return (focus, FocusChange.admission(focus, atLaunch: atLaunch)
            .movesPointer(mouseFollowsFocus: facts.mouseFollowsFocus, reading: facts.pointer)
            && (userOpened ?? true))
    }

    /// `new` takes the deselected tab's place (docs/tree-lifecycle.md), before the replace's plan runs.
    /// `concealing`: the plan conceals it.
    public mutating func tabReplaced(_ old: WindowID, with new: WindowID, concealing: Bool) {
        placedHidden[old] = nil
        if concealing { placedHidden[new] = .tab }
        if key == .window(old) { keyHistory.key = .window(new) }
    }

    /// Decides the report `window`'s app keyed it by before it had a place, as one whose key
    /// window before it stayed (docs/focus.md).
    public mutating func placed(_ window: WindowID, facts: Facts, reports: inout FocusReports,
                                misses: inout FocusMisses) -> Action {
        guard var report = unplaced, report.key == .window(window), !facts.isParked(window) else { return .none }
        unplaced = nil
        placedHidden[window] = nil
        report.concealed = report.concealed || facts.workspace(window).map { !facts.isShown($0) } ?? false
        return decidePlaced(report, keyLeft: .stayed, facts: facts, reports: &reports, misses: &misses)
    }

    /// The grace of hold `number` ended. Every outcome is noted, to tell whether any report
    /// came before the first word of its departure.
    public mutating func expire(_ number: Int, facts: Facts, reports: inout FocusReports) -> Action {
        guard let report = held.expire(number) else { return .none }
        // The resync after the unlock requests the intent again.
        if facts.locked {
            facts.note(.heldWhileLocked(report))
            return .none
        }
        if case .window(let id) = report.key, facts.workspace(id) == nil || facts.isParked(id) {
            facts.note(.heldWindowLeft(report))
            return .none
        }
        guard let previous = report.previous else { return .none }
        let now = ContinuousClock.now
        let left = facts.leftScreen(previous)
        facts.note(.heldDecided(report, previous: previous, left: left, at: now))
        return decide(report, keyLeft: left ? .left : .stayed, facts: facts, reports: &reports)
    }

    /// Their workspace is shown, or the conceal that placed them hidden is done, or they closed.
    public mutating func forgetPlacedHidden(_ windows: [WindowID]) {
        for window in windows { placedHidden[window] = nil }
    }

    /// A departure waits for macOS's report of the key window after `window` (DepartureFocus).
    /// Returns the number of the wait's bound.
    public mutating func awaitNextKey(after window: WindowID) -> Int {
        departureNumber += 1
        awaitingKey = (window, departureNumber)
        return departureNumber
    }

    /// Whether bound `number` ends a wait no report ended, so the departure focuses.
    public mutating func boundEnds(_ number: Int) -> Bool {
        guard awaitingKey?.number == number else { return false }
        awaitingKey = nil
        return true
    }

    private mutating func decidePlaced(_ report: Report, keyLeft: @autoclosure () -> Departure, facts: Facts,
                                       reports: inout FocusReports, misses: inout FocusMisses) -> Action {
        // A read of another window than its key record named leaves the kill switch waiting
        // for that window's report.
        misses.reported(report.key, pid: report.reporter, receivedAt: report.received,
                        echo: reports.isEcho(report.key, receivedAt: report.received))
        if !reports.isEcho(report.key, activationOf: report.activationOf, receivedAt: report.received) {
            reports.answered(by: report.reporter, receivedAt: report.received)
        }
        return decide(report, keyLeft: keyLeft(), facts: facts, reports: &reports)
    }

    /// A report whose verdict waits on a departure is held until it arrives or the grace ends
    /// (tla/Kosmos.tla, Adopt and Hold).
    private mutating func decide(_ report: Report, keyLeft: @autoclosure () -> Departure, facts: Facts,
                                 reports: inout FocusReports) -> Action {
        let id: WindowID? = if case .window(let window) = report.key { window } else { nil }
        let echo = reports.consumeEcho(report.key, activationOf: report.activationOf, receivedAt: report.received)
        let verdict = echo != .none ? .echo
            : reports.verdict(report.key, receivedAt: report.received,
                              onShownWorkspace: id.flatMap(facts.workspace).map(facts.isShown) ?? false,
                              concealed: report.concealed, recovered: facts.recovered, miss: report.miss,
                              keyLeft: keyLeft())
        facts.note(.verdict(report.key, verdict, activationRead: report.activationRead))
        if id != nil, verdict != .echo {
            unplaced = nil
            if let ended = held.end() { facts.note(.replaced(held: ended, by: report.key)) }
        }
        switch verdict {
        case .echo:
            return Self.afterEcho(echo, of: report.key, read: report.activationRead, intent: facts.intent)
        case .ignore:
            // macOS or an app fronted an app with no key window on an empty workspace: the
            // empty workspace keys its window again, so Cmd-Q reaches no app. After a click, a
            // Command-Tab or an app's launch it is the user's choice, unless this activation is
            // macOS's hide fallback with no user press after the conceal began (docs/focus-paths.md).
            let hideFallback = facts.concealFallbackStart(report.received).map { start in
                facts.userCause(report.reporter, report.received)?.isUserPressAfter(start, at: report.received) != true
            } == true
            guard report.key == .noWindow, report.reporter != ownApp, facts.intent == .noWindow,
                  hideFallback
                      || (!facts.userPressedJustBefore() && !facts.launchedSinceEmptyWorkspaceKeyed(report.reporter))
            else { return .none }
            return .keyEmptyWorkspaceAgain(app: report.reporter)
        case .undecided:
            return .hold(held.hold(report, of: report.key))
        case .reassert:
            return .requestFocus(retry: report.miss == .retry)
        case .adopt(let window):
            // While Kosmos hides an outgoing app (especially when switching to an empty workspace
            // where Kosmos's accessory EmptyWorkspaceWindow is key), macOS automatically activates
            // the next regular app in Z-order. Reject that fallback unless a user press occurred
            // after the conceal began.
            if let concealStart = facts.concealFallbackStart(report.received), report.key != facts.intent,
               facts.intent == .noWindow || !facts.onFocusedDisplay(window),
               facts.userCause(report.reporter, report.received)?.isUserPressAfter(concealStart, at: report.received) != true {
                if report.miss == .accept { return .none }
                facts.note(.notTheUsers(report))
                return .requestFocus(retry: false)
            }
            // A window on another display keyed with no input of the user's does not pull focus
            // off the user's active display (docs/focus.md). On Miss.accept the retry already
            // missed twice, so stop instead of looping into the kill switch.
            if !facts.onFocusedDisplay(window), facts.userCause(report.reporter, report.received) == nil {
                if report.miss == .accept { return .none }
                facts.note(.notTheUsers(report))
                return .requestFocus(retry: false)
            }
            return .adopt(window, bringsPointer: bringsPointer(report, facts))
        case .follow(let window):
            // A window an agent, a script or `open -a` keyed shows no hidden workspace, and its
            // concealed window gets no keys (docs/focus.md).
            guard let cause = facts.userCause(report.reporter, report.received) else {
                facts.note(.notTheUsers(report))
                return .requestFocus(retry: false)
            }
            facts.note(.followed(report, cause))
            return .follow(window, bringsPointer: bringsPointer(report, facts, cause: cause))
        }
    }

    /// Command-Tab, a launcher or a Dock click brings the pointer, on the window's own display
    /// too, and a click on the window leaves it. A change no input of the user's made leaves it
    /// (docs/focus-follows-mouse.md).
    private func bringsPointer(_ report: Report, _ facts: Facts, cause: OwnInput.Cause? = nil) -> Bool {
        FocusChange.keyReport(admitted: report.admitted)
            .movesPointer(mouseFollowsFocus: facts.mouseFollowsFocus, reading: facts.pointer)
            && (cause ?? facts.userCause(report.reporter, report.received)) != nil
    }
}
