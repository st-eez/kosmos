import CoreGraphics
import Foundation
import Testing
@testable import KosmosCore

private let mainDisplay = Monitor(id: 1, frame: CGRect(x: 0, y: 0, width: 1000, height: 800))
private let leftDisplay = Monitor(id: 2, frame: CGRect(x: -1000, y: 0, width: 1000, height: 800))

private func deskSession() -> Session {
    Session(
        names: ["1", "2", "3", "4", "5", "6"],
        monitors: [leftDisplay, mainDisplay],
        assigned: ["1": 1, "2": 1, "3": 1, "4": 1, "5": 2, "6": 2]
    )
}

private func appRule(workspace: String?, title: String? = nil) -> WindowRule {
    WindowRule(appID: "net.imput.helium", title: title, workspace: workspace)
}

@Test func ruleWorkspaceUsesConfiguredWorkspaceWhenAppHasNoOpenWindow() {
    let s = deskSession()
    #expect(s.ruleWorkspace(for: 10, rule: appRule(workspace: "1"), siblings: [], recent: []) == "1")
    #expect(s.ruleWorkspace(for: 10, rule: appRule(workspace: nil), siblings: [], recent: []) == nil)
    #expect(s.ruleWorkspace(for: 10, rule: nil, siblings: [], recent: []) == nil)
}

@Test func secondWindowFollowsMovedAppInsteadOfSplittingAcrossWorkspaces() {
    var s = deskSession()
    let rule = appRule(workspace: "1")

    // First window lands on workspace 1 by rule.
    let firstTarget = s.ruleWorkspace(for: 465, rule: rule, siblings: [], recent: [])
    #expect(firstTarget == "1")
    _ = s.add(465, to: firstTarget)
    #expect(s.workspace(of: 465) == "1")

    // User moves it to workspace 2 and focuses workspace 2.
    _ = s.perform(.moveNodeToWorkspace(.named("2"), focusFollowsWindow: true))
    #expect(s.focusedWorkspace == "2")
    #expect(s.workspace(of: 465) == "2")

    // Second window (such as incognito) follows the existing window on workspace 2.
    let secondTarget = s.ruleWorkspace(for: 5583, rule: rule, siblings: [465, 5583], recent: [465])
    #expect(secondTarget == "2")
    let plan = s.add(5583, to: secondTarget)
    #expect(s.workspace(of: 5583) == "2")
    #expect(plan.hide.isEmpty)

    // Switching away hides both windows together on workspace 2 instead of splitting the app.
    let switchPlan = s.perform(.workspace(.named("3")))!
    #expect(Set(switchPlan.hide) == [465, 5583])

    // Once every window of the app closes, the next window starts fresh on workspace 1.
    _ = s.remove(465)
    _ = s.remove(5583)
    #expect(s.ruleWorkspace(for: 7000, rule: rule, siblings: [], recent: []) == "1")
}

@Test func secondWindowFollowsHiddenSiblingWhenTriggeredFromAnotherWorkspace() {
    var s = deskSession()
    _ = s.add(465, to: "2")
    _ = s.perform(.workspace(.named("3")))
    #expect(s.focusedWorkspace == "3")

    let target = s.ruleWorkspace(for: 5583, rule: appRule(workspace: "1"), siblings: [465], recent: [465])
    #expect(target == "2")
}

@Test func splitAppPrefersFocusedThenShownThenMostRecentHiddenSibling() {
    var s = deskSession()
    // Focus workspace 2 on mainDisplay, workspace 5 is shown on leftDisplay, 4 and 6 are hidden.
    _ = s.perform(.workspace(.named("2")))
    _ = s.add(10, to: "2")
    _ = s.add(20, to: "5")
    _ = s.add(30, to: "4")
    _ = s.add(40, to: "6")

    let rule = appRule(workspace: "1")

    // 1. Focused workspace beats another shown workspace even if the other sibling was more recent.
    #expect(s.ruleWorkspace(for: 99, rule: rule, siblings: [10, 20, 30, 40], recent: [10, 30, 40, 20]) == "2")

    // 2. Without a sibling on the focused workspace, a shown workspace beats a hidden one.
    #expect(s.ruleWorkspace(for: 99, rule: rule, siblings: [20, 30, 40], recent: [20, 30, 40]) == "5")

    // 3. When all siblings are hidden, the most recently focused sibling wins.
    #expect(s.ruleWorkspace(for: 99, rule: rule, siblings: [30, 40], recent: [30, 40]) == "6")
    #expect(s.ruleWorkspace(for: 99, rule: rule, siblings: [30, 40], recent: [40, 30]) == "4")
}

@Test func multipleShownSiblingsUseRecencyAndTieBreakDeterministically() {
    let thirdDisplay = Monitor(id: 3, frame: CGRect(x: 1000, y: 0, width: 1000, height: 800))
    var three = Session(
        names: ["1", "2", "5", "8"],
        monitors: [leftDisplay, mainDisplay, thirdDisplay],
        assigned: ["1": 1, "2": 1, "5": 2, "8": 3]
    )
    // Focused on "2" (main); "5" (left) and "8" (third) are both shown.
    _ = three.perform(.workspace(.named("2")))
    _ = three.add(10, to: "5")
    _ = three.add(20, to: "8")
    let rule = appRule(workspace: "1")
    #expect(three.ruleWorkspace(for: 99, rule: rule, siblings: [10, 20], recent: [10, 20]) == "8")
    #expect(three.ruleWorkspace(for: 99, rule: rule, siblings: [10, 20], recent: [20, 10]) == "5")

    var s = deskSession()
    _ = s.perform(.workspace(.named("2")))
    _ = s.add(10, to: "1")
    _ = s.add(20, to: "4")
    _ = s.add(30, to: "6")

    // Tie with rule.workspace present prefers rule.workspace regardless of sibling input order.
    let ruleOn4 = appRule(workspace: "4")
    #expect(s.ruleWorkspace(for: 99, rule: ruleOn4, siblings: [10, 20, 30], recent: []) == "4")
    #expect(s.ruleWorkspace(for: 99, rule: ruleOn4, siblings: [30, 20, 10], recent: []) == "4")

    // Tie without rule.workspace prefers the earliest workspace in Session.names regardless of order.
    let ruleOn3 = appRule(workspace: "3")
    #expect(s.ruleWorkspace(for: 99, rule: ruleOn3, siblings: [20, 30], recent: []) == "4")
    #expect(s.ruleWorkspace(for: 99, rule: ruleOn3, siblings: [30, 20], recent: []) == "4")
}

@Test func ruleWorkspaceIgnoresAgentSelfAndClosedByAppSiblings() {
    var s = deskSession()
    let rule = appRule(workspace: "1")

    // Agent workspace sibling and unplaced sibling (such as a deselected native tab) are ignored.
    _ = s.add(10, to: Session.agent)
    #expect(s.ruleWorkspace(for: 99, rule: rule, siblings: [10, 777], recent: [10, 777]) == "1")

    // Closed-and-kept sibling is ignored, and a reopened window never follows itself.
    _ = s.add(20, to: "2", parked: .closedByApp)
    #expect(s.ruleWorkspace(for: 20, rule: rule, siblings: [10, 20], recent: [20]) == "1")
    #expect(s.ruleWorkspace(for: 99, rule: rule, siblings: [10, 20], recent: [20]) == "1")

    // A live sibling on a non-agent workspace still wins even when agent/closed siblings exist.
    _ = s.add(30, to: "4")
    #expect(s.ruleWorkspace(for: 99, rule: rule, siblings: [10, 20, 30], recent: [10, 20]) == "4")
}

@Test func ruleWorkspaceFollowsParkedUserWindows() {
    var s = deskSession()
    let rule = appRule(workspace: "1")

    _ = s.add(10, to: "2", parked: .minimized)
    #expect(s.ruleWorkspace(for: 99, rule: rule, siblings: [10], recent: []) == "2")

    _ = s.remove(10)
    _ = s.add(11, to: "3", parked: .appHidden)
    #expect(s.ruleWorkspace(for: 99, rule: rule, siblings: [11], recent: []) == "3")

    _ = s.remove(11)
    _ = s.add(12, to: "4", parked: .fullscreen)
    #expect(s.ruleWorkspace(for: 99, rule: rule, siblings: [12], recent: []) == "4")
}

@Test func titleSpecificAndAgentWorkspaceRulesStillTargetTheirConfiguredWorkspace() {
    var s = deskSession()
    _ = s.add(465, to: "2")

    let titleRule = appRule(workspace: "6", title: "Music")
    #expect(s.ruleWorkspace(for: 5583, rule: titleRule, siblings: [465], recent: [465]) == "6")

    let agentRule = appRule(workspace: Session.agent)
    #expect(s.ruleWorkspace(for: 5583, rule: agentRule, siblings: [465], recent: [465]) == Session.agent)
}

@Test func agentPlacedWindowOnShownDisplayDoesNotPullUserWindows() {
    var s = deskSession()
    let rule = appRule(workspace: "1")
    // Focus workspace 3 on mainDisplay; workspace 5 is shown on leftDisplay, workspace 1 is hidden.
    _ = s.perform(.workspace(.named("3")))

    // Case B: agent-placed window on another display's shown workspace is the app's only window.
    let agentDest = s.agentTarget()
    #expect(agentDest == "5")
    _ = s.add(500, to: agentDest, agentPlaced: true)
    #expect(s.ruleWorkspace(for: 501, rule: rule, siblings: [500], recent: []) == "1")

    // Case A: user also has window 465 on hidden workspace 1; agent's shown window on 5 must not beat it.
    _ = s.add(465, to: "1")
    #expect(s.ruleWorkspace(for: 501, rule: rule, siblings: [465, 500], recent: [465]) == "1")

    // Tab replacement carries the agentPlaced mark onto the replacement tab.
    _ = s.replace(500, with: 502)
    #expect(s.ruleWorkspace(for: 501, rule: rule, siblings: [502], recent: []) == "1")
    #expect(s.ruleWorkspace(for: 501, rule: rule, siblings: [465, 502], recent: [465]) == "1")

    // An agent moving its own window from the CLI keeps the agentPlaced mark.
    _ = s.perform(.moveNodeToWorkspace(.named("2"), focusFollowsWindow: false, window: 502), from: .cli)
    #expect(s.workspace(of: 502) == "2")
    #expect(s.ruleWorkspace(for: 501, rule: rule, siblings: [502], recent: []) == "1")

    // Once the user moves the window by hotkey, it becomes theirs.
    _ = s.perform(.workspace(.named("2")), from: .hotkey)
    _ = s.perform(.moveNodeToWorkspace(.named("4"), focusFollowsWindow: true), from: .hotkey)
    #expect(s.workspace(of: 502) == "4")
    #expect(s.ruleWorkspace(for: 501, rule: rule, siblings: [502], recent: []) == "4")

    // Reopening a parked window for an agent also marks it agentPlaced, and removing cleans up.
    _ = s.add(600, to: "4", parked: .closedByApp)
    _ = s.reopen(600, to: "5", floating: false, agentPlaced: true)
    #expect(s.ruleWorkspace(for: 601, rule: rule, siblings: [600], recent: []) == "1")
    _ = s.remove(600)
}

@Test func draggingAgentPlacedWindowClearsAgentMark() {
    var s = deskSession()
    let rule = appRule(workspace: "1")
    _ = s.perform(.workspace(.named("3")))
    _ = s.add(500, to: "5", agentPlaced: true)
    #expect(s.ruleWorkspace(for: 501, rule: rule, siblings: [500], recent: []) == "1")

    _ = s.lift(500)
    // Dropping onto mainDisplay (workspace 3) hands ownership to the user.
    _ = s.drop(at: CGPoint(x: 500, y: 400))
    #expect(s.workspace(of: 500) == "3")
    #expect(s.ruleWorkspace(for: 501, rule: rule, siblings: [500], recent: []) == "3")
}

@Test func agentPlacedSurvivesSavedLayoutRestartAndQuickDoubleRestart() throws {
    var s = deskSession()
    let rule = appRule(workspace: "1")
    _ = s.perform(.workspace(.named("3")))
    _ = s.add(465, to: "1")
    _ = s.add(500, to: "5", agentPlaced: true)

    let encoded = try JSONEncoder().encode(s.savedLayout())
    let decoded = try JSONDecoder().decode(SavedLayout.self, from: encoded)

    // Quick second restart while 500 is still pending preserves the agent mark too.
    var mid = deskSession()
    mid.restore(decoded)
    let encodedAgain = try JSONEncoder().encode(mid.savedLayout())
    let decodedAgain = try JSONDecoder().decode(SavedLayout.self, from: encodedAgain)

    var restarted = deskSession()
    restarted.restore(decodedAgain)
    _ = restarted.add(465)
    _ = restarted.add(500)

    // Case A & Case B still hold after restart.
    #expect(restarted.workspace(of: 500) == "5")
    #expect(restarted.ruleWorkspace(for: 501, rule: rule, siblings: [500], recent: []) == "1")
    #expect(restarted.ruleWorkspace(for: 501, rule: rule, siblings: [465, 500], recent: [465]) == "1")
}

@Test func savedLayoutWithoutAgentPlacedFieldStillDecodes() throws {
    let legacyJSON = Data("""
    {
      "shown": [{"display": 1, "workspace": "1"}],
      "focusedWorkspace": "1",
      "focusedWindow": 465,
      "windows": [{
        "window": 465,
        "workspace": "2",
        "floating": true,
        "parked": false,
        "fullscreen": false,
        "stale": false
      }]
    }
    """.utf8)
    let layout = try JSONDecoder().decode(SavedLayout.self, from: legacyJSON)
    #expect(layout.windows.count == 1)
    #expect(layout.windows[0].agentPlaced == nil)

    var s = deskSession()
    s.restore(layout)
    _ = s.add(465)
    #expect(s.ruleWorkspace(for: 501, rule: appRule(workspace: "1"), siblings: [465], recent: [465]) == "2")
}

@Test func retitlingAgentPlacedWindowPreservesAgentMarkWhileUserMovesClearIt() {
    var s = deskSession()
    let rule = appRule(workspace: "1")
    _ = s.perform(.workspace(.named("3")))
    _ = s.add(500, to: "5", agentPlaced: true)

    // Title-rule move is not a user action, so 500 remains excluded from ruleWorkspace.
    _ = s.retitled(500, floating: false, frame: nil, to: "6")
    #expect(s.workspace(of: 500) == "6")
    #expect(s.ruleWorkspace(for: 501, rule: rule, siblings: [500], recent: []) == "1")

    // CLI move-to-monitor and cross-display move keep the agent mark.
    _ = s.perform(.workspace(.named("6")), from: .cli)
    _ = s.perform(.moveNodeToMonitor(.direction(.right), focusFollowsWindow: true, wrapAround: false, window: 500), from: .cli)
    #expect(s.workspace(of: 500) == "3")
    #expect(s.ruleWorkspace(for: 501, rule: rule, siblings: [500], recent: []) == "1")

    _ = s.perform(.move(.left, boundaries: .allMonitors), from: .cli)
    #expect(s.workspace(of: 500) == "6")
    #expect(s.ruleWorkspace(for: 501, rule: rule, siblings: [500], recent: []) == "1")

    // User hotkey cross-display move clears the agent mark.
    _ = s.perform(.move(.right, boundaries: .allMonitors), from: .hotkey)
    #expect(s.workspace(of: 500) == "3")
    #expect(s.ruleWorkspace(for: 501, rule: rule, siblings: [500], recent: []) == "3")

    // Dragging a floating agent-placed window onto another display also clears the agent mark.
    _ = s.add(600, to: "5", floating: true, agentPlaced: true)
    _ = s.perform(.workspace(.named("5")))
    let moved = s.dragged(600, to: CGRect(x: 200, y: 200, width: 400, height: 300),
                          from: CGRect(x: -800, y: 200, width: 400, height: 300))
    #expect(moved != nil)
    #expect(s.workspace(of: 600) == "3")
    #expect(s.ruleWorkspace(for: 601, rule: rule, siblings: [600], recent: []) == "3")
}
