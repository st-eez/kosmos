import Testing
@testable import KosmosCore

// Each test replays the key window reports behind a design change in tla/README.md or a live
// case in docs/focus.md and docs/focus-follows-mouse.md, through the intake as the Controller
// drives it. Replay stands in for the Controller: where the windows are, the requests the
// focus queue records, and the reports and misses the Controller shares with them.

private let kosmos: Int32 = 1
private let ghostty: Int32 = 100
private let preview: Int32 = 200
private let helium: Int32 = 300
private let finder: Int32 = 400
private let chrome: Int32 = 500
private let activityMonitor: Int32 = 600
private let moonlight: Int32 = 700
private let claude: Int32 = 800
private let teams: Int32 = 900

private func ms(_ milliseconds: Int) -> ContinuousClock.Instant { t0 + .milliseconds(milliseconds) }

private let commandTab = ActivationInput(key: 0.2, leftClick: 3600, rightClick: 3600, moved: 4)
/// In a window.
private let click = ActivationInput(key: 30, leftClick: 0.3, rightClick: 3600, moved: 0.05)

private final class Log {
    var notes: [KeyReportIntake.Note] = []
    /// Reads of whether a window left the screen, which can wait on WindowServer.
    var departureReads = 0

    var missed: [KeyWindow] {
        notes.compactMap { note -> KeyWindow? in if case .missed(let key, _) = note { key } else { nil } }
    }
}

private struct Replay {
    var intake = KeyReportIntake(ownApp: kosmos)
    var reports = FocusReports()
    var misses = FocusMisses()
    /// Each placed window's workspace and app.
    var windows: [WindowID: (workspace: String, app: Int32)]
    var shown: Set<String> = ["1"]
    var parked: Set<WindowID> = []
    var closedByApp: Set<WindowID> = []
    /// Concealed now. `conceals` has the changes whose stamps a report is judged against.
    var concealed: Set<WindowID> = []
    var conceals = ConcealHistory()
    var left: Set<WindowID> = []
    var intent: KeyWindow = .noWindow
    var locked = false
    var mouseFollowsFocus = true
    var leftButtonDown = false
    /// Command-Tab or a Dock click picked the window.
    var pickedAway = false
    var pressedJustBefore = false
    var launchedSinceEmptyWorkspaceKeyed: Set<Int32> = []
    /// Workspaces on another display than the focused display.
    var otherDisplayWorkspaces: Set<String> = []
    /// Apps whose changes no input of the user's made, as an agent's `open -a` (OwnInput).
    var openedByAgents: Set<Int32> = []
    /// Custom userCause override per app when testing specific OwnInput.Cause timestamps.
    var customCause: [Int32: OwnInput.Cause] = [:]
    /// Start instant of an active/recent conceal window, or nil outside conceal fallback.
    var concealFallbackStart: ContinuousClock.Instant?
    let log = Log()

    var facts: KeyReportIntake.Facts {
        let windows = windows, shown = shown, parked = parked, closedByApp = closedByApp, concealed = concealed
        let conceals = conceals, left = left, log = log, leftButtonDown = leftButtonDown, pickedAway = pickedAway
        let pressedJustBefore = pressedJustBefore, launched = launchedSinceEmptyWorkspaceKeyed
        let otherDisplay = otherDisplayWorkspaces, openedByAgents = openedByAgents
        let customCause = customCause, concealFallbackStart = concealFallbackStart
        return KeyReportIntake.Facts(
            workspace: { windows[$0]?.workspace }, isShown: { shown.contains($0) }, isParked: { parked.contains($0) },
            closedByApp: { closedByApp.contains($0) },
            wasConcealed: { conceals.wasConcealed($0, at: $1, now: concealed.contains($0)) },
            leftScreen: { log.departureReads += 1; return left.contains($0) }, app: { windows[$0]?.app },
            intent: intent, locked: locked, recovered: false, mouseFollowsFocus: mouseFollowsFocus,
            pointer: PointerReadings(focusOnAnotherDisplay: { false }, leftButtonDown: { leftButtonDown },
                                     activation: { (pickedAway ? commandTab : click, onDock: false) }),
            userPressedJustBefore: { pressedJustBefore }, launchedSinceEmptyWorkspaceKeyed: { launched.contains($0) },
            onFocusedDisplay: { windows[$0].map { !otherDisplay.contains($0.workspace) } ?? true },
            concealFallbackStart: { _ in concealFallbackStart },
            userCause: { app, _ in
                if let cause = customCause[app] { return cause }
                if openedByAgents.contains(app) { return nil }
                return .opener(.key(target: 0), ago: .zero, beforeLaunch: false)
            },
            note: { log.notes.append($0) })
    }

    /// `read`: the app's activation read.
    mutating func heard(_ key: KeyWindow, from app: Int32, at milliseconds: Int, read: Bool = false) -> KeyReportIntake.Action {
        taken(intake.heard(key, from: app, receivedAt: ms(milliseconds), activationRead: read, facts: facts,
                           reports: &reports, misses: &misses))
    }

    /// A report from an app that is not the front process.
    mutating func heardInBackground(_ key: KeyWindow, from app: Int32, at milliseconds: Int, read: Bool = false)
        -> KeyReportIntake.Action {
        intake.heardInBackground(key, from: app, receivedAt: ms(milliseconds), activationRead: read, intent: intent,
                                 reports: &reports)
    }

    mutating func expire(_ number: Int) -> KeyReportIntake.Action {
        taken(intake.expire(number, facts: facts, reports: &reports))
    }

    /// A window adopted or followed becomes the intent, as in the Controller.
    private mutating func taken(_ action: KeyReportIntake.Action) -> KeyReportIntake.Action {
        switch action {
        case .adopt(let window, _), .follow(let window, _): intent = .window(window)
        default: break
        }
        return action
    }

    mutating func admit(_ window: WindowID, atLaunch: Bool = false, at milliseconds: Int)
        -> (focus: AdmissionFocus, bringsPointer: Bool) {
        let facts = facts
        return intake.admit(window, atLaunch: atLaunch, at: ms(milliseconds), facts: facts, reports: reports)
    }

    mutating func placed(_ window: WindowID) -> KeyReportIntake.Action {
        taken(intake.placed(window, facts: facts, reports: &reports, misses: &misses))
    }

    mutating func tabReplaced(_ old: WindowID, with new: WindowID, concealing: Bool) -> KeyReportIntake.Action {
        intake.tabReplaced(old, with: new, concealing: concealing)
        return placed(new)
    }

    /// As the focus queue records a request just before its call. A key record, which activates
    /// a background app, also goes to the kill switch's count, and `retry` follows a miss.
    mutating func requested(_ key: KeyWindow, app: Int32, at milliseconds: Int, keyRecord: Bool = false, retry: Bool = false) {
        intent = key
        reports.focusRequested(key, app: app, at: ms(milliseconds), keyRecord: keyRecord)
        if keyRecord, case .window(let window) = key {
            _ = misses.willRequest(window, pid: app, at: ms(milliseconds), retry: retry)
        }
    }

    /// A hotkey, a socket command or a hover focus.
    mutating func command(at milliseconds: Int) {
        reports.commandExecuted(receivedAt: ms(milliseconds))
    }
}

// MARK: Live cases

@Test func hoverOntoABackgroundAppsSecondWindowKeysIt() {
    // Live on 2026-09-24 at 23:56: with Activity Monitor front, the pointer entered Preview's
    // window 100924, and Preview reported 99816, 100924 and 99816 within about 40 ms. Its
    // activation read found its main window before it keyed the hovered one, and Kosmos
    // adopted the main window and keyed it. The read is the key record's echo, which then
    // waits for the hovered window's report (docs/focus.md).
    var replay = Replay(windows: [50: ("1", activityMonitor), 99816: ("1", preview), 100924: ("1", preview)])
    #expect(replay.heard(.window(50), from: activityMonitor, at: -100) == .adopt(50, bringsPointer: false))
    replay.command(at: 0)
    replay.requested(.window(100924), app: preview, at: 2, keyRecord: true)
    #expect(replay.heard(.window(99816), from: preview, at: 10, read: true) == .none)
    #expect(replay.heard(.window(100924), from: preview, at: 20) == .none)
    #expect(!replay.reports.isEcho(.window(100924), receivedAt: ms(21)))
    #expect(replay.log.notes.contains(.verdict(.window(99816), .echo, activationRead: true)))
    #expect(replay.log.missed.isEmpty)
    #expect(replay.log.departureReads == 0)
    // The kill switch counts no wrong window.
    replay.requested(.window(50), app: activityMonitor, at: 30, keyRecord: true)
    #expect(replay.misses.inARow == 0)
}

@Test func aKeyRecordsAppKeyingItsLastKeyWindowFirstIsNotFollowed() {
    // Live on 2026-09-25: from workspace 6, alt-1 key-recorded Ghostty's window on workspace 1.
    // Ghostty's activation read found its last key window, concealed on workspace 5, before
    // Ghostty keyed the requested one, and the grace followed the read to workspace 5
    // (docs/focus.md).
    var replay = Replay(windows: [60: ("6", helium), 11: ("1", ghostty), 15: ("5", ghostty)], shown: ["1", "6"],
                        concealed: [15])
    _ = replay.heard(.window(60), from: helium, at: -100)
    replay.command(at: 0)
    replay.requested(.window(11), app: ghostty, at: 5, keyRecord: true)
    #expect(replay.heard(.window(15), from: ghostty, at: 10, read: true) == .none)
    #expect(replay.heard(.window(11), from: ghostty, at: 20) == .none)
    #expect(replay.log.departureReads == 0)
}

@Test func aKeyRecordsAppNotifyingItsLastKeyWindowFirstEndsOnTheNamedOne() {
    // As above, with Ghostty's focused window another than its last key window, so it
    // notifies the first key. That report is held, and the named window's report ends the
    // hold, whichever of the read and its notification comes first (docs/focus-paths.md, Deferred).
    for readFirst in [true, false] {
        var replay = Replay(windows: [60: ("6", helium), 11: ("1", ghostty), 15: ("5", ghostty)], shown: ["1", "6"],
                            concealed: [15])
        _ = replay.heard(.window(60), from: helium, at: -100)
        replay.command(at: 0)
        replay.requested(.window(11), app: ghostty, at: 5, keyRecord: true)
        #expect(replay.heard(.window(15), from: ghostty, at: 10) == .hold(1))
        if readFirst {
            #expect(replay.heard(.window(15), from: ghostty, at: 12, read: true) == .none)
            #expect(replay.heard(.window(11), from: ghostty, at: 20) == .adopt(11, bringsPointer: false))
        } else {
            #expect(replay.heard(.window(11), from: ghostty, at: 20) == .none)
            #expect(replay.heard(.window(11), from: ghostty, at: 22, read: true) == .adopt(11, bringsPointer: false))
        }
        #expect(replay.expire(1) == .none)
    }
}

@Test func aReadOfTheAppsOwnWindowCountsAsAWrongWindowUntilTheNamedOneComes() {
    // The kill switch (docs/focus-paths.md).
    var replay = Replay(windows: [1: ("1", helium), 11: ("1", ghostty), 12: ("1", ghostty)])
    _ = replay.heard(.window(1), from: helium, at: -100)
    replay.requested(.window(11), app: ghostty, at: 5, keyRecord: true)
    #expect(replay.heard(.window(12), from: ghostty, at: 10, read: true) == .none)
    replay.requested(.window(1), app: helium, at: 20, keyRecord: true)
    #expect(replay.misses.inARow == 1)
}

@Test func aReadAfterTheUsersChangeInsideTheAppConsumesTheKeyRecord() {
    // The user clicked another window of the app Kosmos had just key-recorded, before its
    // activation read ran, which finds the user's window (docs/focus.md).
    var replay = Replay(windows: [1: ("1", helium), 11: ("1", ghostty), 12: ("1", ghostty)])
    _ = replay.heard(.window(1), from: helium, at: -100)
    replay.command(at: 0)
    replay.requested(.window(11), app: ghostty, at: 5, keyRecord: true)
    #expect(replay.heard(.window(12), from: ghostty, at: 10) == .adopt(12, bringsPointer: false))
    #expect(replay.heard(.window(12), from: ghostty, at: 12, read: true) == .none)
    // A later click on the key record's window is the user's.
    #expect(replay.heard(.window(11), from: ghostty, at: 20) == .adopt(11, bringsPointer: false))
}

@Test func aKeyRecordsReadThatLandsAfterANewerIntentRequestsTheIntentAgain() {
    // Kosmos key-recorded window 11, and a command made window 1 the intent before Ghostty's
    // read came, from the front or once another app came front (tla/Kosmos.tla, ObserveSplit).
    for front in [true, false] {
        var replay = Replay(windows: [1: ("1", helium), 11: ("1", ghostty)])
        _ = replay.heard(.window(1), from: helium, at: -100)
        replay.requested(.window(11), app: ghostty, at: 5, keyRecord: true)
        replay.command(at: 8)
        replay.requested(.window(1), app: helium, at: 10, keyRecord: true)
        let action = front ? replay.heard(.window(11), from: ghostty, at: 12, read: true)
                           : replay.heardInBackground(.window(11), from: ghostty, at: 12, read: true)
        #expect(action == .requestFocus(retry: false))
        #expect(!replay.reports.isEcho(.window(11), receivedAt: ms(13)))
        #expect(replay.heard(.window(1), from: helium, at: 20, read: true) == .none)
    }
}

@Test func theNamedWindowsReportAfterAReadThatWaitedRequestsANewerIntentAgain() {
    // The pointer key-recorded Preview's window 12, and Preview came front with 11. The
    // pointer went back onto 11, which the focus queue skipped as key already, and the read
    // found 11 and waited for 12's report (tla/Kosmos.tla, ObserveSplit).
    var replay = Replay(windows: [1: ("1", helium), 11: ("1", preview), 12: ("1", preview)])
    _ = replay.heard(.window(1), from: helium, at: -100)
    replay.command(at: 0)
    replay.requested(.window(12), app: preview, at: 2, keyRecord: true)
    replay.command(at: 8)
    replay.intent = .window(11)
    #expect(replay.heard(.window(11), from: preview, at: 10, read: true) == .none)
    #expect(replay.heard(.window(12), from: preview, at: 20) == .requestFocus(retry: false))
}

@Test func aKeyRecordsReadMatchesItWhateverWindowItReadsOnlyWithinASecond() {
    // Ghostty came front before the key record was posted, so no read of it came. Seconds
    // later a Command-Tab to Ghostty's window 15 on a hidden workspace is followed
    // (docs/focus.md).
    var replay = Replay(windows: [1: ("1", helium), 11: ("1", ghostty), 15: ("5", ghostty)], concealed: [15])
    _ = replay.heard(.window(1), from: helium, at: -100)
    replay.requested(.window(11), app: ghostty, at: 0, keyRecord: true)
    #expect(replay.reports.isEcho(.window(15), activationOf: ghostty, receivedAt: ms(1000)))
    replay.pickedAway = true
    #expect(replay.heard(.window(15), from: ghostty, at: 3000, read: true) == .hold(1))
    #expect(replay.expire(1) == .follow(15, bringsPointer: true))
    #expect(replay.reports.isEcho(.window(11), receivedAt: ms(3001)))
}

@Test func aHeldReportIsDecidedByWhetherTheKeyWindowBeforeItLeft() {   // change 11
    // Live: Command-H on the only window of workspace 2 took Kosmos to workspace 1, where
    // macOS keyed Ghostty before WindowServer ordered the hidden app's window out.
    var replay = Replay(windows: [21: ("2", helium), 11: ("1", ghostty)], shown: ["2"], concealed: [11])
    _ = replay.heard(.window(21), from: helium, at: -100)
    #expect(replay.heard(.window(11), from: ghostty, at: 10) == .hold(1))
    replay.left = [21]
    #expect(replay.expire(1) == .requestFocus(retry: false))
    // A Command-Tab follows as usual, 100 ms late.
    replay.left = []
    replay.pickedAway = true
    #expect(replay.heard(.window(21), from: helium, at: 200) == .adopt(21, bringsPointer: true))
    #expect(replay.heard(.window(11), from: ghostty, at: 300) == .hold(2))
    #expect(replay.expire(2) == .follow(11, bringsPointer: true))
}

@Test func aHeldCommandTabIsFollowedAfterKosmossEchoMovesTheKeyOn() {   // change 26
    // After `workspace 3` the user Command-Tabbed to window 11 on hidden workspace 1, and
    // Kosmos's older request then keyed the empty workspace's window. Dropping the held
    // report once the echo moved the key on lost the Command-Tab (`split-user-helddrop`).
    var replay = Replay(windows: [11: ("1", ghostty), 12: ("1", helium)], shown: ["3"], concealed: [11, 12])
    _ = replay.heard(.window(12), from: helium, at: -100)
    replay.command(at: 0)
    replay.requested(.noWindow, app: kosmos, at: 20)
    replay.pickedAway = true
    #expect(replay.heard(.window(11), from: ghostty, at: 10, read: true) == .hold(1))
    #expect(replay.heard(.noWindow, from: kosmos, at: 30) == .none)
    #expect(replay.expire(1) == .follow(11, bringsPointer: true))
}

@Test func aReportOfAnotherWindowReplacesTheHeldOneAndARepeatLeavesItHeld() {
    var replay = Replay(windows: [21: ("2", helium), 22: ("2", preview), 11: ("1", ghostty)], shown: ["2"],
                        concealed: [11])
    _ = replay.heard(.window(21), from: helium, at: -100)
    #expect(replay.heard(.window(11), from: ghostty, at: 10) == .hold(1))
    // An activation read after its notification. The spec drops this check with the miss
    // rule (tla/README.md, change 21); Kosmos keeps both (docs/focus-paths.md).
    #expect(replay.heard(.window(11), from: ghostty, at: 12) == .none)
    #expect(replay.heard(.window(22), from: preview, at: 20) == .adopt(22, bringsPointer: false))
    #expect(replay.expire(1) == .none)
    let held = KeyReportIntake.Report(key: .window(11), received: ms(10), reporter: ghostty, previous: 21,
                                      concealed: true, miss: .none)
    #expect(replay.log.notes.contains(.replaced(held: held, by: .window(22))))
}

@Test func aLateReportStampedBeforeTheHeldOneStillReplacesIt() {
    // The spec takes such a report as overtaken by the held one (tla/README.md, change 21);
    // Kosmos defers that rule (docs/focus-paths.md, Deferred).
    var replay = Replay(windows: [21: ("2", helium), 22: ("2", preview), 11: ("1", ghostty)], shown: ["2"],
                        concealed: [11])
    _ = replay.heard(.window(21), from: helium, at: -100)
    #expect(replay.heard(.window(11), from: ghostty, at: 10) == .hold(1))
    #expect(replay.heard(.window(22), from: preview, at: 5) == .adopt(22, bringsPointer: false))
    #expect(replay.expire(1) == .none)
}

@Test func aHeldReportWhoseWindowParkedIsDropped() {
    var replay = Replay(windows: [21: ("2", helium), 11: ("1", ghostty)], shown: ["2"], concealed: [11])
    _ = replay.heard(.window(21), from: helium, at: -100)
    #expect(replay.heard(.window(11), from: ghostty, at: 10) == .hold(1))
    replay.parked = [11]
    #expect(replay.expire(1) == .none)
    let held = KeyReportIntake.Report(key: .window(11), received: ms(10), reporter: ghostty, previous: 21,
                                      concealed: true, miss: .none)
    #expect(replay.log.notes.last == .heldWindowLeft(held))
}

@Test func aNewWindowItsAppKeyedBeforeItsAdmissionTakesTheFocusAtAdmission() {
    // Live on 2026-09-25: Cmd-N in Ghostty on workspace 1 keyed the new window before Kosmos
    // admitted it (docs/focus-follows-mouse.md). The admission moves the pointer itself.
    var replay = Replay(windows: [11: ("1", ghostty)])
    _ = replay.heard(.window(11), from: ghostty, at: -100)
    #expect(replay.heard(.window(12), from: ghostty, at: 10) == .none)
    replay.windows[12] = ("1", ghostty)
    let admission = replay.admit(12, at: 20)
    #expect(admission.focus == .adopt && admission.bringsPointer)
    #expect(replay.placed(12) == .none)
    // A native tab dragged out of its group is admitted with the drag still on.
    #expect(replay.heard(.window(13), from: ghostty, at: 30) == .none)
    replay.windows[13] = ("1", ghostty)
    replay.leftButtonDown = true
    let dragged = replay.admit(13, at: 40)
    #expect(dragged.focus == .adopt && !dragged.bringsPointer)
    // At launch the key window takes the focus and leaves the pointer, and another takes
    // neither.
    replay.leftButtonDown = false
    #expect(replay.heard(.window(14), from: ghostty, at: 50) == .none)
    replay.windows[14] = ("1", ghostty)
    replay.windows[15] = ("1", ghostty)
    let key = replay.admit(14, atLaunch: true, at: 60)
    #expect(key.focus == .adopt && !key.bringsPointer)
    let other = replay.admit(15, atLaunch: true, at: 60)
    #expect(other.focus == .none && !other.bringsPointer)
}

@Test func aNewWindowItsAppKeysWithinASecondOfItsAdmissionBringsThePointer() {
    // A launch can key its first window after Kosmos admitted it on a shown workspace
    // (docs/focus-follows-mouse.md).
    var replay = Replay(windows: [11: ("1", ghostty), 12: ("1", ghostty), 13: ("1", ghostty), 14: ("1", ghostty)])
    _ = replay.heard(.window(11), from: ghostty, at: -100)
    #expect(replay.admit(12, at: 0).focus == .awaitKey)
    #expect(replay.admit(13, at: 0).focus == .awaitKey)
    #expect(replay.admit(14, at: 0).focus == .awaitKey)
    #expect(replay.heard(.window(12), from: ghostty, at: 999) == .adopt(12, bringsPointer: true))
    // A native tab dragged out of its group is admitted with the drag still on.
    replay.leftButtonDown = true
    #expect(replay.heard(.window(13), from: ghostty, at: 999) == .adopt(13, bringsPointer: false))
    // After the second the Command-Tab test decides.
    replay.leftButtonDown = false
    #expect(replay.heard(.window(14), from: ghostty, at: 1000) == .adopt(14, bringsPointer: false))
}

@Test func aReopenedWindowClosedAndKeptIsDecidedAtItsNewPlace() {
    // Its key report waits for the place it takes as a new window (docs/tree-lifecycle.md), here on
    // its rule's workspace, which no display shows.
    var replay = Replay(windows: [11: ("1", ghostty), 30: ("1", activityMonitor)], parked: [30], closedByApp: [30])
    _ = replay.heard(.window(11), from: ghostty, at: -100)
    #expect(replay.heard(.window(30), from: activityMonitor, at: 10) == .none)
    replay.parked = []
    replay.closedByApp = []
    replay.concealed = [30]
    replay.windows[30] = ("4", activityMonitor)
    #expect(replay.admit(30, at: 20).focus == .placedHidden)
    #expect(replay.placed(30) == .follow(30, bringsPointer: true))
}

@Test func onlyAReportThatWouldEndAHeldOneEndsTheWaitingReport() {
    // As for a held report, Kosmos's echo, and the app's own report of no key window or of
    // a parked window, leave it (docs/focus.md).
    var replay = Replay(windows: [11: ("1", ghostty), 30: ("1", activityMonitor), 31: ("1", activityMonitor)],
                        parked: [30, 31], closedByApp: [30], intent: .window(11))
    _ = replay.heard(.window(11), from: ghostty, at: -100)
    #expect(replay.heard(.window(30), from: activityMonitor, at: 10) == .none)
    // 31 is minimized, and macOS keys it just before it returns.
    #expect(replay.heard(.window(31), from: activityMonitor, at: 20) == .none)
    #expect(replay.heard(.noWindow, from: activityMonitor, at: 22) == .none)
    replay.requested(.window(11), app: ghostty, at: 24)
    #expect(replay.heard(.window(11), from: ghostty, at: 26) == .none)
    replay.parked = [31]
    replay.closedByApp = []
    #expect(replay.admit(30, at: 30).focus == .adopt)
    // A report of another window ends it.
    #expect(replay.heard(.window(32), from: preview, at: 40) == .none)
    replay.windows[32] = ("1", preview)
    #expect(replay.heard(.window(11), from: ghostty, at: 50) == .adopt(11, bringsPointer: false))
    #expect(replay.admit(32, at: 60).focus == .awaitKey)
}

@Test func anotherAppsReportThatIsNoEchoEndsTheWaitingReport() {
    // The user's later choice: a Command-Tab to an app with no windows reports no key
    // window, and an unminimized window is key as it returns (docs/focus.md).
    for (key, app, parked) in [(KeyWindow.noWindow, finder, false), (.window(31), preview, true)] {
        var replay = Replay(windows: [11: ("1", ghostty), 31: ("1", preview)], parked: parked ? [31] : [],
                            intent: .window(11))
        _ = replay.heard(.window(11), from: ghostty, at: -100)
        #expect(replay.heard(.window(30), from: activityMonitor, at: 10) == .none)
        #expect(replay.heard(key, from: app, at: 20) == .none)
        replay.windows[30] = ("1", activityMonitor)
        #expect(replay.admit(30, at: 30).focus == .awaitKey)
    }
}

@Test func kosmossEchoAfterTheWaitingReportLeavesItToTheAdmission() {
    // Kosmos keyed Claude again before Chrome's first window, keyed at launch, was admitted
    // to workspace 4, which no display shows (docs/focus.md).
    var replay = Replay(windows: [80: ("8", claude)], shown: ["1", "8"])
    _ = replay.heard(.window(80), from: claude, at: -100)
    replay.requested(.window(80), app: claude, at: 5)
    #expect(replay.heard(.window(70), from: chrome, at: 10) == .none)
    #expect(replay.heard(.window(80), from: claude, at: 15) == .none)
    replay.windows[70] = ("4", chrome)
    #expect(replay.admit(70, at: 20).focus == .placedHidden)
    #expect(replay.placed(70) == .follow(70, bringsPointer: true))
    // On a shown workspace it takes the focus.
    replay.requested(.window(70), app: chrome, at: 25)
    #expect(replay.heard(.window(71), from: chrome, at: 30) == .none)
    #expect(replay.heard(.window(70), from: chrome, at: 35) == .none)
    replay.windows[71] = ("8", chrome)
    #expect(replay.admit(71, at: 40).focus == .adopt)
}

@Test func aCommandAfterTheWaitingReportWinsAtTheAdmission() {
    // As over a Command-Tab (docs/focus.md).
    var replay = Replay(windows: [11: ("1", ghostty)])
    _ = replay.heard(.window(11), from: ghostty, at: -100)
    #expect(replay.heard(.window(12), from: ghostty, at: 10) == .none)
    replay.command(at: 15)
    replay.windows[12] = ("1", ghostty)
    #expect(replay.admit(12, at: 20).focus == .awaitKey)
    #expect(replay.placed(12) == .none)
}

@Test func aParkedWindowsReportOnlyConsumesItsEcho() {
    // The pointer focuses a native fullscreen window it enters, and the window stays parked
    // (docs/focus-follows-mouse.md).
    var replay = Replay(windows: [11: ("1", ghostty), 40: ("1", moonlight)], parked: [40])
    _ = replay.heard(.window(11), from: ghostty, at: -100)
    replay.command(at: 0)
    replay.requested(.window(40), app: moonlight, at: 5, keyRecord: true)
    #expect(replay.heard(.window(40), from: moonlight, at: 10) == .none)
    #expect(!replay.reports.isEcho(.window(40), receivedAt: ms(11)))
    #expect(replay.heard(.window(40), from: moonlight, at: 20) == .none)
    #expect(replay.intake.key == .window(40))
    #expect(!replay.log.notes.contains(where: { note in if case .verdict(.window(40), _, _) = note { true } else { false } }))
}

@Test func aReportWhileLockedIsOnlyHeard() {
    // The resync after the unlock requests the intent again and forgets the echoes due
    // (docs/focus.md).
    var replay = Replay(windows: [11: ("1", ghostty), 12: ("1", ghostty), 13: ("1", ghostty)])
    _ = replay.heard(.window(11), from: ghostty, at: -100)
    let bound = replay.intake.awaitNextKey(after: 11)
    #expect(replay.admit(13, at: 0).focus == .awaitKey)
    replay.requested(.window(12), app: ghostty, at: 5)
    replay.locked = true
    #expect(replay.heard(.window(12), from: ghostty, at: 10) == .none)
    #expect(replay.intake.key == .window(12))
    #expect(replay.reports.isEcho(.window(12), receivedAt: ms(11)))
    let ended = replay.intake.boundEnds(bound)
    #expect(ended)
    replay.locked = false
    replay.reports.forgetRequests()
    #expect(replay.heard(.window(13), from: ghostty, at: 500) == .adopt(13, bringsPointer: true))
}

@Test func aHeldReportWhoseGraceEndsWhileLockedDecidesNothing() {
    // The session locked during the grace; the resync after the unlock requests the intent
    // again (docs/focus.md).
    var replay = Replay(windows: [21: ("2", helium), 11: ("1", ghostty)], shown: ["2"], concealed: [11])
    _ = replay.heard(.window(21), from: helium, at: -100)
    #expect(replay.heard(.window(11), from: ghostty, at: 10) == .hold(1))
    replay.locked = true
    #expect(replay.expire(1) == .none)
    let held = KeyReportIntake.Report(key: .window(11), received: ms(10), reporter: ghostty, previous: 21,
                                      concealed: true, miss: .none)
    #expect(replay.log.notes.last == .heldWhileLocked(held))
    #expect(replay.log.departureReads == 1)
}

@Test func aNewWindowOnARulesHiddenWorkspaceIsFollowedWithThePointer() {
    // Live on 2026-09-25: Chrome launched from workspace 8, and a rule put its first window
    // on workspace 4, which no display showed. Its worker reports its key window as it
    // starts, before the window is admitted (docs/focus.md).
    var replay = Replay(windows: [80: ("8", claude)], shown: ["1", "8"])
    _ = replay.heard(.window(80), from: claude, at: -100)
    #expect(replay.heard(.window(70), from: chrome, at: 10) == .none)
    replay.windows[70] = ("4", chrome)
    #expect(replay.admit(70, at: 20).focus == .placedHidden)
    #expect(replay.placed(70) == .follow(70, bringsPointer: true))
    #expect(replay.log.departureReads == 0)
    // A command received after the report wins, as over a Command-Tab.
    #expect(replay.heard(.window(71), from: chrome, at: 30) == .none)
    replay.command(at: 40)
    replay.windows[71] = ("4", chrome)
    #expect(replay.admit(71, at: 50).focus == .placedHidden)
    #expect(replay.placed(71) == .requestFocus(retry: false))
}

@Test func aWindowAnAgentOpenedOnARulesHiddenWorkspaceSwitchesNothing() {
    // Agents launch Chrome for Testing, whose rule sends its windows to workspace 4, while Steve
    // works on workspace 8 (docs/focus.md). The window stays concealed, the pointer stays, and
    // Kosmos keys its intent again, so no key goes to the concealed window.
    var replay = Replay(windows: [80: ("8", claude)], shown: ["1", "8"])
    replay.openedByAgents = [chrome]
    _ = replay.heard(.window(80), from: claude, at: -100)
    #expect(replay.heard(.window(70), from: chrome, at: 10) == .none)
    replay.windows[70] = ("4", chrome)
    let admission = replay.admit(70, at: 20)
    #expect(admission.focus == .placedHidden && !admission.bringsPointer)
    #expect(replay.placed(70) == .requestFocus(retry: false))
    #expect(replay.intent == .window(80))
    // A report after the admission, before its conceal lands, too.
    replay.windows[71] = ("4", chrome)
    #expect(replay.admit(71, at: 30).focus == .placedHidden)
    #expect(replay.heard(.window(71), from: chrome, at: 40) == .requestFocus(retry: false))
    let refused = replay.log.notes.compactMap { note -> KeyWindow? in
        if case .notTheUsers(let report) = note { report.key } else { nil }
    }
    #expect(refused == [.window(70), .window(71)])
    // The user's own launch of it is followed.
    replay.openedByAgents = []
    #expect(replay.heard(.window(72), from: chrome, at: 50) == .none)
    replay.windows[72] = ("4", chrome)
    #expect(replay.admit(72, at: 60).focus == .placedHidden)
    #expect(replay.placed(72) == .follow(72, bringsPointer: true))
}

@Test func anAgentsActivationOfAConcealedWindowSwitchesNothing() {
    // `open -a 'Microsoft Teams'` with Teams on hidden workspace 5: macOS keys its concealed
    // window, and once the grace ends Kosmos keys its intent again.
    var replay = Replay(windows: [11: ("1", ghostty), 50: ("5", teams)], concealed: [50])
    replay.openedByAgents = [teams]
    replay.pickedAway = true
    _ = replay.heard(.window(11), from: ghostty, at: -100)
    #expect(replay.heard(.window(50), from: teams, at: 10, read: true) == .hold(1))
    #expect(replay.expire(1) == .requestFocus(retry: false))
    #expect(replay.intent == .window(11))
    // The user's Command-Tab to it is followed, with the pointer.
    replay.openedByAgents = []
    #expect(replay.heard(.window(11), from: ghostty, at: 200) == .adopt(11, bringsPointer: true))
    #expect(replay.heard(.window(50), from: teams, at: 300, read: true) == .hold(2))
    #expect(replay.expire(2) == .follow(50, bringsPointer: true))
}

@Test func anAgentsWindowOnAShownWorkspaceTakesTheFocusAndLeavesThePointer() {
    // On the focused display, a window an agent activates still takes focus (leaving the
    // pointer), so computer use can act on the display Steve works on (docs/focus.md).
    var replay = Replay(windows: [11: ("1", ghostty), 12: ("1", helium)])
    replay.openedByAgents = [helium]
    replay.pickedAway = true
    _ = replay.heard(.window(11), from: ghostty, at: -100)
    #expect(replay.heard(.window(12), from: helium, at: 10) == .adopt(12, bringsPointer: false))
    #expect(replay.heard(.window(13), from: helium, at: 20) == .none)
    replay.windows[13] = ("1", helium)
    let admission = replay.admit(13, at: 30)
    #expect(admission.focus == .adopt && !admission.bringsPointer)
}

@Test func anAgentsWindowOnAnotherShownDisplayGivesFocusBackAndUserInputAdoptsIt() {
    // A window on another display keyed with no input of the user's does not pull focus off
    // Steve's active monitor, whether keyed before or after admission (docs/focus.md).
    var replay = Replay(windows: [11: ("1", ghostty), 50: ("5", preview)], shown: ["1", "5"])
    replay.otherDisplayWorkspaces = ["5"]
    replay.openedByAgents = [preview]
    _ = replay.heard(.window(11), from: ghostty, at: -100)
    // Keyed after admission.
    #expect(replay.heard(.window(50), from: preview, at: 10) == .requestFocus(retry: false))
    #expect(replay.intent == .window(11))
    // Keyed before admission.
    #expect(replay.heard(.window(51), from: preview, at: 20) == .none)
    replay.windows[51] = ("5", preview)
    let admission = replay.admit(51, at: 30)
    #expect(admission.focus == .none && !admission.bringsPointer)
    #expect(replay.placed(51) == .requestFocus(retry: false))
    #expect(replay.intent == .window(11))
    let refused = replay.log.notes.compactMap { note -> KeyWindow? in
        if case .notTheUsers(let report) = note { report.key } else { nil }
    }
    #expect(refused == [.window(50), .window(51)])
    // The user's own click or Command-Tab on that other display still adopts normally.
    replay.openedByAgents = []
    #expect(replay.heard(.window(50), from: preview, at: 40) == .adopt(50, bringsPointer: false))
    #expect(replay.intent == .window(50))
}

@Test func anAgentsWindowOnAnotherShownDisplayStopsRetryingOnMissAccept() {
    // An app has window 11 on the focused display and window 50 on another shown display.
    // Window 50 reports key without user input -> Kosmos requests 11; when 50 repeats twice
    // (Miss.retry then Miss.accept), Miss.accept must terminate with .none instead of looping.
    var replay = Replay(windows: [11: ("1", preview), 50: ("5", preview)], shown: ["1", "5"])
    replay.otherDisplayWorkspaces = ["5"]
    replay.openedByAgents = [preview]
    _ = replay.heard(.window(11), from: preview, at: -100)
    // Initial non-user activation of 50 -> reassert 11.
    #expect(replay.heard(.window(50), from: preview, at: 10) == .requestFocus(retry: false))
    replay.requested(.window(11), app: preview, at: 15)
    // First repeat of 50 while 11 is requested -> Miss.retry.
    #expect(replay.heard(.window(50), from: preview, at: 20) == .requestFocus(retry: true))
    replay.requested(.window(11), app: preview, at: 25)
    // Second repeat of 50 -> Miss.accept -> must stop with .none (never emit .requestFocus again).
    #expect(replay.heard(.window(50), from: preview, at: 30) == .none)
    #expect(replay.intent == .window(11))
}

@Test func aReportBeforeTheAdmissionsConcealLandsIsFollowedAtOnceAndOneAfterAsACommandTab() {
    var replay = Replay(windows: [80: ("8", claude), 70: ("4", chrome), 71: ("4", chrome)], shown: ["1", "8"])
    _ = replay.heard(.window(80), from: claude, at: -100)
    #expect(replay.admit(70, at: 0).focus == .placedHidden)
    #expect(replay.placed(70) == .none)
    #expect(replay.heard(.window(70), from: chrome, at: 10) == .follow(70, bringsPointer: true))
    // Once the conceal has landed Kosmos requests its intent again. A later report is held
    // for the grace, and Kosmos's echo after it leaves the hold (change 26).
    #expect(replay.admit(71, at: 20).focus == .placedHidden)
    replay.intake.forgetPlacedHidden([71])
    replay.concealed = [71]
    replay.requested(.window(80), app: claude, at: 25)
    #expect(replay.heard(.window(71), from: chrome, at: 30) == .hold(1))
    #expect(replay.heard(.window(80), from: claude, at: 40) == .none)
    #expect(replay.expire(1) == .follow(71, bringsPointer: false))
}

@Test func aTabKeyedBeforeItsPlaceIsDecidedWhenItTakesTheDeselectedTabsPlace() {
    // Its key window before it, the deselected tab, did not depart (docs/tree-lifecycle.md).
    var replay = Replay(windows: [11: ("1", ghostty), 20: ("3", ghostty)])
    _ = replay.heard(.window(11), from: ghostty, at: -100)
    #expect(replay.heard(.window(12), from: ghostty, at: 10) == .none)
    replay.windows[12] = ("1", ghostty)
    replay.windows[11] = nil
    #expect(replay.tabReplaced(11, with: 12, concealing: false) == .adopt(12, bringsPointer: false))
    #expect(replay.log.departureReads == 0)
    // A switch the replace conceals takes the key window with it, and until its conceal
    // lands a report of the new tab is followed.
    replay.windows[21] = ("3", ghostty)
    replay.windows[12] = nil
    #expect(replay.tabReplaced(12, with: 21, concealing: true) == .none)
    #expect(replay.intake.key == .window(21))
    #expect(replay.heard(.window(21), from: ghostty, at: 20) == .follow(21, bringsPointer: false))
}

@Test func withMouseFollowsFocusOffNoReportBringsThePointer() {
    var replay = Replay(windows: [11: ("1", ghostty), 12: ("1", ghostty), 13: ("1", ghostty), 15: ("5", ghostty)],
                        concealed: [15])
    replay.mouseFollowsFocus = false
    replay.pickedAway = true
    _ = replay.heard(.window(11), from: ghostty, at: -100)
    #expect(replay.heard(.window(12), from: ghostty, at: 10) == .adopt(12, bringsPointer: false))
    #expect(replay.heard(.window(15), from: ghostty, at: 20) == .hold(1))
    #expect(replay.expire(1) == .follow(15, bringsPointer: false))
    #expect(replay.admit(13, at: 30).focus == .awaitKey)
    #expect(replay.heard(.window(13), from: ghostty, at: 40) == .adopt(13, bringsPointer: false))
    #expect(replay.heard(.window(14), from: ghostty, at: 50) == .none)
    replay.windows[14] = ("1", ghostty)
    let admission = replay.admit(14, at: 60)
    #expect(admission.focus == .adopt && !admission.bringsPointer)
}

@Test func anAppFrontedWithNoKeyWindowOnAnEmptyWorkspaceIsKeyedAwayUnlessTheUserChoseIt() {
    // Live on 2026-09-24: a click on the desktop of the left panel, which showed an empty
    // workspace, fronted Finder, and Cmd-Q quit it (docs/focus-paths.md).
    var replay = Replay(windows: [:], shown: ["7"])
    replay.requested(.noWindow, app: kosmos, at: 0)
    #expect(replay.heard(.noWindow, from: kosmos, at: 5) == .none)
    replay.pressedJustBefore = true
    #expect(replay.heard(.noWindow, from: finder, at: 10) == .none)
    replay.pressedJustBefore = false
    replay.launchedSinceEmptyWorkspaceKeyed = [finder]
    #expect(replay.heard(.noWindow, from: finder, at: 20) == .none)
    replay.launchedSinceEmptyWorkspaceKeyed = []
    #expect(replay.heard(.noWindow, from: finder, at: 30) == .keyEmptyWorkspaceAgain(app: finder))
    #expect(replay.heard(.noWindow, from: kosmos, at: 40) == .none)
    replay.intent = .window(11)
    #expect(replay.heard(.noWindow, from: finder, at: 50) == .none)
}

// MARK: Design changes

@Test func macOSsReportOfTheNextKeyWindowEndsADeparturesWaitAndKosmossEchoDoesNot() {   // change 13
    // A window keyed during a minimize's animation leaves macOS nothing to key when it ends.
    var replay = Replay(windows: [11: ("1", ghostty), 12: ("1", ghostty), 13: ("1", helium)])
    _ = replay.heard(.window(11), from: ghostty, at: -100)
    let first = replay.intake.awaitNextKey(after: 11)
    replay.requested(.window(12), app: ghostty, at: 5)
    #expect(replay.heard(.window(12), from: ghostty, at: 10) == .none)
    let firstEnded = replay.intake.boundEnds(first)
    #expect(firstEnded)
    _ = replay.heard(.window(11), from: ghostty, at: 100)
    let second = replay.intake.awaitNextKey(after: 11)
    replay.left = [11]
    #expect(replay.heard(.window(13), from: helium, at: 110) == .adopt(13, bringsPointer: false))
    let secondEnded = replay.intake.boundEnds(second)
    #expect(!secondEnded)
}

@Test func macOSsReKeyOntoAHiddenWindowAfterTheKeyWindowLeftKeepsTheWorkspace() {   // changes 8 and 24
    // The key window minimized and macOS keyed a concealed window of another app. The
    // activation read after the notification repeats its window, and finds the same window
    // key before it.
    var replay = Replay(windows: [11: ("1", ghostty), 31: ("3", preview)], concealed: [31], left: [11])
    _ = replay.heard(.window(11), from: ghostty, at: -100)
    #expect(replay.heard(.window(31), from: preview, at: 10) == .requestFocus(retry: false))
    #expect(replay.heard(.window(31), from: preview, at: 12) == .requestFocus(retry: false))
}

@Test func aMissIsRequestedAgainOnceThenTheKeyWindowStays() {   // change 12
    // Live: Kosmos fronted Ghostty for a window of workspace 1, and Ghostty reported the
    // window a switch had just concealed on workspace 3 again.
    var replay = Replay(windows: [11: ("1", ghostty), 13: ("3", ghostty)], concealed: [13])
    replay.conceals.changed([13], concealed: true, at: ms(2))
    _ = replay.heard(.window(13), from: ghostty, at: -100)
    replay.command(at: 0)
    replay.requested(.window(11), app: ghostty, at: 5, keyRecord: true)
    #expect(replay.heard(.window(13), from: ghostty, at: 10) == .requestFocus(retry: true))
    replay.requested(.window(11), app: ghostty, at: 12, keyRecord: true, retry: true)
    #expect(replay.heard(.window(13), from: ghostty, at: 15) == .none)
    #expect(replay.log.missed == [.window(13), .window(13)])
}

@Test func aBackgroundReportLeavesTheKeyWindowSoACommandTabIsFollowed() {   // change 17
    // A busy app's late raise of window 3, after the user switched away, changed only that
    // background app's focused window. The Controller hands such a report to FocusReports
    // alone.
    var replay = Replay(windows: [1: ("1", ghostty), 2: ("1", helium), 3: ("3", ghostty)], concealed: [3])
    _ = replay.heard(.window(2), from: helium, at: -100)
    replay.requested(.window(3), app: ghostty, at: 0)
    let echo = replay.reports.consumeEcho(.window(3), receivedAt: ms(20))
    #expect(echo == .named(waited: false))
    #expect(replay.intake.key == .window(2))
    replay.pickedAway = true
    #expect(replay.heard(.window(3), from: ghostty, at: 30) == .hold(1))
    #expect(replay.expire(1) == .follow(3, bringsPointer: true))
}

@Test func whetherAWindowWasHiddenIsJudgedAtTheReportsStamp() {   // change 19
    // alt-3 at 5 ms. The user clicks window 1 at 10 ms, before the switch conceals it at
    // 12 ms, and the report is decided after the conceal: the switch wins. A Command-Tab to
    // window 2 after the conceal is followed.
    var replay = Replay(windows: [1: ("1", ghostty), 2: ("1", helium), 3: ("3", preview)], shown: ["3"],
                        concealed: [1, 2])
    replay.conceals.changed([1, 2], concealed: true, at: ms(12))
    _ = replay.heard(.window(2), from: helium, at: -100)
    replay.command(at: 5)
    #expect(replay.heard(.window(1), from: ghostty, at: 10) == .requestFocus(retry: false))
    #expect(replay.log.departureReads == 0)
    #expect(replay.heard(.window(2), from: helium, at: 20) == .hold(1))
    #expect(replay.expire(1) == .follow(2, bringsPointer: false))
}

@Test func aHiddenWindowOpenedInsideTheFrontAppIsFollowed() {   // change 22
    // The Window menu or `open` on a document keys a concealed window of the front app, and
    // only the app's notification reports it.
    var replay = Replay(windows: [11: ("1", ghostty), 15: ("5", ghostty)], concealed: [15])
    _ = replay.heard(.window(11), from: ghostty, at: -100)
    #expect(replay.heard(.window(15), from: ghostty, at: 10) == .hold(1))
    #expect(replay.expire(1) == .follow(15, bringsPointer: false))
    #expect(replay.log.departureReads == 2)
}

@Test func theRaiseAfterAKeyRecordHasAnEchoThatGoesOnceTheRaiseIsDone() {   // change 23
    var replay = Replay(windows: [1: ("1", ghostty), 2: ("1", helium)])
    _ = replay.heard(.window(2), from: helium, at: -100)
    replay.command(at: 0)
    replay.requested(.window(1), app: ghostty, at: 5, keyRecord: true)
    #expect(replay.heard(.window(1), from: ghostty, at: 10) == .none)
    // The raise after it, which the app reports again: an echo, and no miss.
    replay.requested(.window(1), app: ghostty, at: 12)
    #expect(replay.heard(.window(1), from: ghostty, at: 14) == .none)
    #expect(replay.log.missed.isEmpty)
    // A raise that changed nothing: the worker's word that it is done forgets its record,
    // so the user's later choice of the window is theirs.
    replay.requested(.window(1), app: ghostty, at: 20)
    replay.reports.requestDropped(.window(1), at: ms(20))
    #expect(replay.heard(.window(2), from: helium, at: 30) == .adopt(2, bringsPointer: false))
    #expect(replay.heard(.window(1), from: ghostty, at: 40) == .adopt(1, bringsPointer: false))
}

@Test func concealFallbackRejectsPreConcealFallbacksButHonorsPostConcealUserInput() {
    // Switching display 3 from Outlook (ws 9) to empty ws 0 hides Outlook starting at t=40 ms.
    var replay = Replay(windows: [465: ("2", helium), 1283: ("9", preview)], shown: ["2", "0"], concealed: [1283])
    replay.otherDisplayWorkspaces = ["2"]
    replay.intent = .noWindow
    replay.concealFallbackStart = ms(40)
    replay.pressedJustBefore = true
    replay.command(at: 0)

    // Pre-conceal click (e.g. bar click at t=0, ago=60 ms at t=60) or unheard input -> macOS hide
    // fallback must be rejected, logged as .notTheUsers, and reassert empty workspace.
    replay.customCause[helium] = .opener(.click(target: 999), ago: .milliseconds(60), beforeLaunch: false)
    #expect(replay.heard(.window(465), from: helium, at: 60) == .requestFocus(retry: false))
    #expect(replay.log.notes.contains { if case .notTheUsers(let r) = $0 { r.key == .window(465) } else { false } })

    replay.customCause[helium] = .unheard
    #expect(replay.heard(.window(465), from: helium, at: 65) == .requestFocus(retry: false))

    // macOS activates Finder (.noWindow) with no press after t=40 -> re-key empty workspace.
    replay.customCause[finder] = .opener(.click(target: 999), ago: .milliseconds(70), beforeLaunch: false)
    #expect(replay.heard(.noWindow, from: finder, at: 70) == .keyEmptyWorkspaceAgain(app: finder))

    // User clicks Finder desktop AFTER conceal started (t=50, ago=25 ms at t=75) -> stays on Finder.
    replay.customCause[finder] = .inApp(.click(target: finder), ago: .milliseconds(25))
    #expect(replay.heard(.noWindow, from: finder, at: 75) == .none)

    // User Cmd-Tab, launcher hotkey, Dock click, or direct click strictly AFTER conceal started
    // (press at t=50, report at t=80 -> ago=30 ms) must ALL be honored, never bounced!
    for cause in [
        OwnInput.Cause.opener(.key(target: 999), ago: .milliseconds(30), beforeLaunch: false),
        OwnInput.Cause.opener(.hotkey, ago: .milliseconds(30), beforeLaunch: false),
        OwnInput.Cause.opener(.click(target: 999), ago: .milliseconds(30), beforeLaunch: false),
        OwnInput.Cause.inApp(.click(target: helium), ago: .milliseconds(30)),
    ] {
        var fresh = Replay(windows: [465: ("2", helium)], shown: ["2", "0"])
        fresh.otherDisplayWorkspaces = ["2"]
        fresh.intent = .noWindow
        fresh.concealFallbackStart = ms(40)
        fresh.customCause[helium] = cause
        fresh.command(at: 0)
        #expect(fresh.heard(.window(465), from: helium, at: 80) == .adopt(465, bringsPointer: false))
    }
}

@Test func modifierChangesAfterKosmossOwnHotkeyDoNotAuthorizeHideFallbackWhileCmdTabStillWorks() {
    // End-to-end with real OwnInput (no mocked causes): Alt-0 (or Cmd-0) switches display 3 to
    // empty ws 0, conceal starts at 40 ms, modifier releases or new modifier presses arrive
    // after 40 ms, and macOS activates Helium or Finder during the fallback window.
    let dock: Int32 = 999
    let regularApps: Set<Int32> = [helium, preview, finder]

    func eval(ownInput: OwnInput, app: Int32, at stamp: ContinuousClock.Instant) -> OwnInput.Cause? {
        ownInput.cause(at: stamp, launched: nil, listening: true, now: stamp + .milliseconds(20)) { target in
            if target == app { return .app }
            return regularApps.contains(target) ? .otherApp : .notRegular
        }
    }

    func makeFacts(ownInput: OwnInput, intent: KeyWindow = .noWindow, concealStart: ContinuousClock.Instant?) -> KeyReportIntake.Facts {
        let windows: [WindowID: (String, Int32)] = [465: ("2", helium), 1283: ("9", preview)]
        let shown: Set<String> = ["2", "0"]
        return KeyReportIntake.Facts(
            workspace: { windows[$0]?.0 }, isShown: { shown.contains($0) }, isParked: { _ in false },
            closedByApp: { _ in false }, wasConcealed: { id, _ in id == 1283 },
            leftScreen: { _ in false }, app: { windows[$0]?.1 },
            intent: intent, locked: false, recovered: false, mouseFollowsFocus: false,
            pointer: PointerReadings(focusOnAnotherDisplay: { false }, leftButtonDown: { false },
                                     activation: { (click, onDock: false) }),
            userPressedJustBefore: { true }, launchedSinceEmptyWorkspaceKeyed: { _ in false },
            onFocusedDisplay: { windows[$0]?.0 != "2" },
            concealFallbackStart: { _ in concealStart },
            userCause: { app, stamp in eval(ownInput: ownInput, app: app, at: stamp) },
            note: { _ in }
        )
    }

    func run(hotkeyModifiers: KeyCombo.Modifiers = [.alt],
             afterConceal: [(target: Int32, modifiers: KeyCombo.Modifiers, at: Int)] = [],
             repeatsAt: [Int] = [],
             reportKey: KeyWindow, reportApp: Int32, reportAt: Int = 150) -> KeyReportIntake.Action {
        var input = OwnInput()
        input.heardModifiers(from: 0, target: preview, modifiers: hotkeyModifiers, at: ms(0))
        input.heardSessionKey(from: 0, event: 1, isRepeat: false, at: ms(5))
        input.heardOwnHotkey(at: ms(8))
        for step in afterConceal {
            input.heardModifiers(from: 0, target: step.target, modifiers: step.modifiers, at: ms(step.at))
        }
        for (idx, repeatAt) in repeatsAt.enumerated() {
            input.heardSessionKey(from: 0, event: UInt64(100 + idx), isRepeat: true, at: ms(repeatAt))
        }
        var intake = KeyReportIntake(ownApp: kosmos)
        var reports = FocusReports()
        var misses = FocusMisses()
        reports.commandExecuted(receivedAt: ms(8))
        let facts = makeFacts(ownInput: input, concealStart: ms(40))
        return intake.heard(reportKey, from: reportApp, receivedAt: ms(reportAt), activationRead: false,
                            facts: facts, reports: &reports, misses: &misses)
    }

    // Releasing Alt to Kosmos or directly to Helium after conceal starts must NOT adopt Helium.
    #expect(run(afterConceal: [(kosmos, [], 50)], reportKey: .window(465), reportApp: helium, reportAt: 60) == .requestFocus(retry: false))
    #expect(run(afterConceal: [(helium, [], 50)], reportKey: .window(465), reportApp: helium, reportAt: 60) == .requestFocus(retry: false))
    // Releasing Alt, then pressing Alt down again (for the next binding) to Kosmos or Helium
    // must NOT adopt Helium, and must NOT leave Finder in front on an empty workspace.
    #expect(run(afterConceal: [(kosmos, [], 50), (kosmos, [.alt], 130)], reportKey: .window(465), reportApp: helium) == .requestFocus(retry: false))
    #expect(run(afterConceal: [(kosmos, [], 50), (helium, [.alt], 130)], reportKey: .window(465), reportApp: helium) == .requestFocus(retry: false))
    #expect(run(afterConceal: [(kosmos, [], 50), (kosmos, [.alt], 130)], reportKey: .noWindow, reportApp: finder) == .keyEmptyWorkspaceAgain(app: finder))
    // Adding Shift while Alt is held (for an Alt-Shift binding) must NOT adopt Helium.
    #expect(run(afterConceal: [(kosmos, [.alt, .shift], 130)], reportKey: .window(465), reportApp: helium) == .requestFocus(retry: false))
    // Multi-modifier Kosmos chord (Alt+Shift) releasing Shift then Alt must stay rejected.
    #expect(run(hotkeyModifiers: [.alt, .shift], afterConceal: [(kosmos, [.alt], 45), (kosmos, [], 50)],
                reportKey: .window(465), reportApp: helium, reportAt: 60) == .requestFocus(retry: false))
    // Releasing Alt to Kosmos must NOT leave Finder in front on an empty workspace.
    #expect(run(afterConceal: [(kosmos, [], 50)], reportKey: .noWindow, reportApp: finder, reportAt: 60) == .keyEmptyWorkspaceAgain(app: finder))
    // A Command-based Kosmos hotkey releasing Command must NOT adopt Helium either.
    #expect(run(hotkeyModifiers: [.cmd], afterConceal: [(kosmos, [], 50)],
                reportKey: .window(465), reportApp: helium, reportAt: 60) == .requestFocus(retry: false))

    // Holding Alt-N past InitialKeyRepeat (150 ms) produces autorepeat keyDowns after
    // conceal started; they must never authorize macOS's hide fallback.
    let repeats = [155, 170, 185, 200, 215]
    #expect(run(repeatsAt: repeats, reportKey: .window(465), reportApp: helium, reportAt: 170) == .requestFocus(retry: false))
    #expect(run(repeatsAt: repeats, reportKey: .noWindow, reportApp: finder, reportAt: 170) == .keyEmptyWorkspaceAgain(app: finder))
    #expect(run(repeatsAt: repeats, reportKey: .window(465), reportApp: helium, reportAt: 240) == .requestFocus(retry: false))

    // Real Cmd-Tab (Cmd down, then Cmd release) AFTER conceal starts MUST still adopt Helium,
    // whether the Command release is addressed to Dock or to Kosmos on an empty workspace.
    for cmdReleaseTarget in [dock, kosmos] {
        #expect(run(afterConceal: [(kosmos, [], 20), (cmdReleaseTarget, [.cmd], 45), (cmdReleaseTarget, [], 55)],
                    reportKey: .window(465), reportApp: helium, reportAt: 65) == .adopt(465, bringsPointer: false))
    }
}
