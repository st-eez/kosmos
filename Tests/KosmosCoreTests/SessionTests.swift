import CoreGraphics
import Testing
@testable import KosmosCore

private let display = CGRect(x: 0, y: 0, width: 1000, height: 800)

private func session(_ names: [String] = ["1", "2", "3"]) -> Session {
    Session(names: names, display: display)
}

@Test func aCommandNamingAWorkspaceTheProfileLeavesOutFails() {
    let s = session(["1", "2", "3", "4", "5"])
    #expect(s.missingWorkspace(in: .workspace(.named("6"))) == "6")
    #expect(s.missingWorkspace(in: .moveNodeToWorkspace(.named("0"), focusFollowsWindow: true)) == "0")
    #expect(s.missingWorkspace(in: .workspace(.named("5"))) == nil)
    #expect(s.missingWorkspace(in: .moveNodeToWorkspace(.named("2"), focusFollowsWindow: false, window: 42)) == nil)
    #expect(s.missingWorkspace(in: .workspace(.next)) == nil)
    #expect(s.missingWorkspace(in: .focus(.left)) == nil)
}

@Test func newWindowsJoinTheShownWorkspaceAndGetFrames() {
    var s = session()
    let plan = s.add(1)
    #expect(plan.frames == [1: display])
    #expect(plan.hide.isEmpty)
    #expect(s.workspace(of: 1) == "1")
    let second = s.add(2)
    #expect(second.frames.count == 2)
}

@Test func windowForAHiddenWorkspaceIsConcealed() {
    var s = session()
    let plan = s.add(7, to: "3")
    #expect(plan.hide == [7])
    #expect(s.workspace(of: 7) == "3")
}

/// A window taken over concealed at launch is revealed unless its plan hides it: on a shown
/// workspace, and parked at its admission. On a hidden workspace it stays concealed
/// (docs/hiding.md).
@Test func aConcealedWindowIsRevealedUnlessItsPlanHidesIt() {
    var session = Desk.session()
    #expect(session.add(1, to: "1", concealed: true).show == [1])
    #expect(session.add(2, to: "2", concealed: true).hide == [2])
    let parked = session.add(3, to: "2", parked: .minimized, concealed: true)
    #expect(parked.show == [3] && parked.hide.isEmpty)
}

@Test func aWindowARuleFloatsKeepsTheFrameItsAppGaveIt() {
    var s = session()
    _ = s.add(1); _ = s.add(2)
    _ = s.adopt(2)
    let tiles = s.frames(of: "1")
    let plan = s.add(3, floating: true)
    #expect(plan.frames == tiles)
    #expect(s.workspaces["1"]!.tree == "h[1 2]" && s.workspaces["1"]!.floating == [3])
}

@Test func switchShowsAndHidesAndFocusesTheWorkspaceMRU() {
    var s = session()
    _ = s.add(1); _ = s.add(2)
    _ = s.adopt(2)
    _ = s.add(3, to: "2")
    let plan = s.perform(.workspace(.named("2")))!
    #expect(Set(plan.hide) == [1, 2])
    #expect(plan.show == [3])
    #expect(plan.focus == .window(3))
    let back = s.perform(.workspaceBackAndForth)!
    #expect(back.show.count == 2)
    #expect(back.focus == .window(2))
}

@Test func switchToAnEmptyWorkspaceFocusesNothing() {
    var s = session()
    _ = s.add(1)
    #expect(s.perform(.workspace(.named("3")))?.focus == .noWindow)
}

@Test func switchToTheShownWorkspaceDoesNothing() {
    var s = session()
    #expect(s.perform(.workspace(.named("1"))) == nil)
    #expect(s.perform(.workspace(.named("nope"))) == nil)
}

@Test func nextAndPreviousWrapAround() {
    var s = session()
    #expect(s.perform(.workspace(.previous)) != nil)
    #expect(s.focusedWorkspace == "3")
    _ = s.perform(.workspace(.next))
    #expect(s.focusedWorkspace == "1")
}

@Test func moveNodeToWorkspaceConcealsTheWindowAndFocusesTheNextOne() {
    var s = session()
    _ = s.add(1); _ = s.add(2)
    _ = s.adopt(1); _ = s.adopt(2)
    let plan = s.perform(.moveNodeToWorkspace(.named("2"), focusFollowsWindow: false))!
    #expect(plan.hide == [2])
    #expect(plan.focus == .window(1))
    #expect(plan.frames[1] == display)
    #expect(s.workspace(of: 2) == "2")
}

@Test func moveNodeWithFocusFollowingSwitchesWithTheWindow() {
    var s = session()
    _ = s.add(1); _ = s.add(2)
    _ = s.adopt(2)
    let plan = s.perform(.moveNodeToWorkspace(.next, focusFollowsWindow: true))!
    #expect(s.focusedWorkspace == "2")
    #expect(plan.hide == [1])
    #expect(plan.show.isEmpty)
    #expect(plan.focus == .window(2))
}

@Test func followSwitchesToAHiddenWindowsWorkspace() {
    var s = session()
    _ = s.add(1)
    _ = s.add(5, to: "2")
    let plan = s.follow(5)
    #expect(s.focusedWorkspace == "2")
    #expect(plan.focus == .window(5))
    #expect(plan.hide == [1])
}

@Test func removingTheFocusedWindowFocusesTheNext() {
    var s = session()
    _ = s.add(1); _ = s.add(2)
    _ = s.adopt(1); _ = s.adopt(2)
    let plan = s.remove(2)
    #expect(plan.focus == .window(1))
    #expect(plan.frames == [1: display])
    #expect(s.remove(2).isEmpty)
}

@Test func treeCommandsActOnTheFocusedWindow() {
    var s = session()
    _ = s.add(1); _ = s.add(2)
    _ = s.adopt(2)
    #expect(s.perform(.focus(.left))?.focus == .window(1))
    #expect(s.perform(.focus(.left)) == nil)   // at the edge
    let toggled = s.perform(.layout(.toggleOrientation))!
    #expect(toggled.frames[1]!.width == display.width)
    #expect(s.perform(.fullscreen)?.frames.values.contains(display) == true)
}

@Test func moveAtTheEdgeOfTheWorkspaceWrapsTheRootOnlyWithinIt() {
    var s = session()
    _ = s.add(1); _ = s.add(2)
    _ = s.adopt(2)
    // With one display, wrapping comes back to it, and the window stays.
    #expect(s.perform(.move(.up, boundaries: .allMonitorsWrapping)) == nil)
    #expect(s.workspaces["1"]!.tree == "h[1 2]")
    #expect(s.perform(.move(.up)) != nil)
    #expect(s.workspaces["1"]!.tree == "v[2 1]")
}

@Test func commandsOnAnEmptyWorkspaceDoNothing() {
    var s = session()
    #expect(s.perform(.focus(.left)) == nil)
    #expect(s.perform(.moveNodeToWorkspace(.named("2"), focusFollowsWindow: false)) == nil)
}

@Test func moveNodeByWindowIdFromTheShownWorkspace() {
    var s = session()
    _ = s.add(1); _ = s.add(2)
    _ = s.adopt(2)
    let plan = s.perform(.moveNodeToWorkspace(.named("3"), focusFollowsWindow: false, window: 1))!
    #expect(plan.hide == [1])
    #expect(plan.focus == nil)   // the focused window stayed
    #expect(s.workspace(of: 1) == "3")
    #expect(plan.frames[2] == display)
}

@Test func moveNodeByWindowIdIntoTheShownWorkspaceShowsIt() {
    var s = session()
    _ = s.add(1)
    _ = s.add(7, to: "2")
    let plan = s.perform(.moveNodeToWorkspace(.named("1"), focusFollowsWindow: false, window: 7))!
    #expect(plan.show == [7])
    #expect(plan.hide.isEmpty)
    #expect(s.workspace(of: 7) == "1")
    #expect(plan.frames.count == 2)
}

@Test func moveNodeBetweenHiddenWorkspacesTouchesNothingOnScreen() {
    var s = session()
    _ = s.add(7, to: "2")
    let plan = s.perform(.moveNodeToWorkspace(.named("3"), focusFollowsWindow: false, window: 7))!
    #expect(plan.show.isEmpty && plan.hide.isEmpty && plan.focus == nil)
    #expect(s.workspace(of: 7) == "3")
}

@Test func followingAWindowFromAHiddenWorkspaceRevealsIt() {
    var s = session()
    _ = s.add(1)
    _ = s.add(7, to: "2")
    let plan = s.perform(.moveNodeToWorkspace(.named("3"), focusFollowsWindow: true, window: 7))!
    #expect(s.focusedWorkspace == "3")
    #expect(plan.show == [7])      // concealed on 2, it must be revealed on 3
    #expect(plan.hide == [1])
    #expect(plan.focus == .window(7))
}

@Test func movedFloatingWindowKeepsFloating() {
    var s = session()
    _ = s.add(1); _ = s.add(2)
    _ = s.adopt(2)
    _ = s.perform(.layout(.toggleFloating))
    _ = s.perform(.moveNodeToWorkspace(.named("2"), focusFollowsWindow: false))
    #expect(s.workspaces["2"]!.floating == [2])
    #expect(s.frames(of: "2").isEmpty)   // floating windows get no tile
}

@Test func minimizedWindowCannotBeMovedIntoATile() {
    var s = session()
    _ = s.add(1); _ = s.add(2)
    _ = s.park([2], because: .minimized)
    #expect(s.perform(.moveNodeToWorkspace(.named("2"), focusFollowsWindow: false, window: 2)) == nil)
    #expect(s.workspace(of: 2) == "1")
}

@Test func aLearnedMinimumSpillsTheWindowAndKeepsTheSplit() {
    var s = session()
    _ = s.add(1); _ = s.add(2)
    let plan = s.setMinimum(2, CGSize(width: 700, height: 100))
    #expect(plan.frames[1] == CGRect(x: 0, y: 0, width: 500, height: 800))
    #expect(plan.frames[2] == CGRect(x: 500, y: 0, width: 700, height: 800))
    #expect(s.setMinimum(2, CGSize(width: 600, height: 50)).isEmpty)   // no larger
    #expect(s.setMinimum(2, CGSize(width: 600, height: 200)).frames.count == 2)
    #expect(s.minimums[2] == CGSize(width: 700, height: 200))
    #expect(s.setMinimum(9, CGSize(width: 10, height: 10)).isEmpty)   // unknown window
}

@Test func aWindowSeenBelowItsMinimumLosesItOnThatAxis() {
    var s = session()
    _ = s.add(1); _ = s.add(2)
    _ = s.setMinimum(2, CGSize(width: 900, height: 700))
    #expect(s.sizeObserved(2, CGSize(width: 899, height: 700)).isEmpty)   // within the slack
    #expect(s.sizeObserved(1, CGSize(width: 10, height: 10)).isEmpty)     // no minimum
    let plan = s.sizeObserved(2, CGSize(width: 495, height: 800))
    #expect(plan.frames[1] == CGRect(x: 0, y: 0, width: 500, height: 800))
    #expect(plan.frames[2] == CGRect(x: 500, y: 0, width: 500, height: 800))
    #expect(s.minimums[2] == CGSize(width: 0, height: 700))
    _ = s.sizeObserved(2, CGSize(width: 495, height: 600))
    #expect(s.minimums[2] == nil)
}

/// Steve's decision of September 25, 2026: the user's resize moves the split past a minimum.
@Test func aResizePastAMinimumMovesTheSplitAndTheWindowSpills() {
    var s = session()
    _ = s.add(1); _ = s.add(2)
    _ = s.adopt(1)
    _ = s.constrain(2, to: CGSize(width: 400, height: 0))
    // 2 keeps its left edge on its 250 point tile and goes 150 points past the right edge.
    var plan = s.perform(.resize(.width, by: 250))
    #expect(plan?.frames[1] == CGRect(x: 0, y: 0, width: 750, height: 800))
    #expect(plan?.frames[2] == CGRect(x: 750, y: 0, width: 400, height: 800))
    // At the left edge, 1 keeps its right edge and goes past the left edge.
    _ = s.constrain(1, to: CGSize(width: 400, height: 0))
    _ = s.adopt(2)
    plan = s.perform(.resize(.width, by: 500))
    #expect(plan?.frames[1] == CGRect(x: -150, y: 0, width: 400, height: 800))
    #expect(plan?.frames[2] == CGRect(x: 250, y: 0, width: 750, height: 800))
}

/// Steve's main panel with his gaps, where 1 was written above the display before (review of
/// September 25, 2026).
@Test func aWindowHeldTallerThanItsTileAtTheTopSpillsDown() {
    let gaps = Gaps(inner: 10, outer: Insets(top: 35, left: 10, bottom: 10, right: 10))
    var s = Session(names: ["1"], display: CGRect(x: 0, y: 0, width: 1920, height: 1080), gaps: gaps)
    _ = s.add(1, minimum: CGSize(width: 0, height: 588))
    _ = s.add(2)
    var tiles: [WindowID: CGRect] = [:]
    let before = s.perform(.layout(.orientation(.vertical)))!.frames
    #expect(s.spilling(before, written: [1, 2], tiles: &tiles) { _ in nil } == [1])
    _ = s.adopt(2)
    let plan = s.perform(.resize(.height, by: 200))!
    #expect(plan.frames[2] == CGRect(x: 10, y: 358, width: 1900, height: 712))
    #expect(plan.frames[1] == CGRect(x: 10, y: 35, width: 1900, height: 588))
    // It stays where it was, over 2, and flashes as its tile shrinks under it; a plan that
    // leaves its tile flashes nothing.
    #expect(plan.frames[1] == before[1])
    #expect(s.spilling(plan.frames, written: [2], tiles: &tiles) { before[$0] } == [1])
    #expect(s.spilling(plan.frames, written: [], tiles: &tiles) { plan.frames[$0] }.isEmpty)
}

/// Steve's decision of September 25, 2026: the split the user chose wins over a minimum, so
/// Kosmos grows only the window it places.
@Test func aSplitTheUserSqueezedStaysWhenKosmosPlacesAnotherWindow() {
    var s = session()
    _ = s.add(1)
    _ = s.add(2, minimum: CGSize(width: 600, height: 0))
    #expect(s.workspaces["1"]!.shares == [0.4, 0.6])
    _ = s.adopt(1)
    _ = s.perform(.resize(.width, by: 300))
    #expect(s.workspaces["1"]!.shares == [0.7, 0.3])
    // A new window beside 1 takes its share from both, and 2 keeps its part of the rest.
    _ = s.add(3)
    #expect(s.workspaces["1"]!.shares == [0.467, 0.333, 0.2])
    _ = s.adopt(3)
    _ = s.perform(.move(.left))
    #expect(s.workspaces["1"]!.shares == [0.333, 0.467, 0.2])
    // A window held to 300 takes its room from 3 and 1, as 2 is already under its minimum.
    _ = s.add(4, minimum: CGSize(width: 300, height: 0))
    let tiles = s.workspaces["1"]!.tileFrames(in: display, gaps: Gaps())
    #expect([3, 4, 1, 2].map { tiles[$0]!.width } == [229, 300, 321, 150])
}

/// A move within its container and a layout keep the weights, so they give no window its
/// minimum; a move into another container does.
@Test func aSqueezedSplitSurvivesMovesAndLayoutsWithinItsContainer() {
    var s = session()
    _ = s.add(1)
    _ = s.add(2, minimum: CGSize(width: 600, height: 600))
    _ = s.adopt(1)
    _ = s.perform(.resize(.width, by: 300))
    _ = s.adopt(2)
    _ = s.perform(.move(.left))
    #expect(s.workspaces["1"]!.tree == "h[2 1]" && s.workspaces["1"]!.shares == [0.3, 0.7])
    _ = s.perform(.layout(.toggleOrientation))
    _ = s.perform(.layout(.toggleOrientation))
    #expect(s.workspaces["1"]!.shares == [0.3, 0.7])
    _ = s.perform(.layout(.orientation(.vertical)))
    #expect(s.workspaces["1"]!.shares == [0.3, 0.7])
    // Moved into the container of 3 and 2, 1 grows to its 600 of the 800 points.
    s = session()
    for window: WindowID in [1, 2, 3] { _ = s.add(window) }
    _ = s.adopt(2)
    _ = s.perform(.joinWith(.left))
    _ = s.constrain(1, to: CGSize(width: 0, height: 600))
    _ = s.adopt(1)
    _ = s.perform(.move(.right))
    #expect(s.workspaces["1"]!.tree == "v[3 2 1]" && s.workspaces["1"]!.shares == [0.125, 0.125, 0.75])
}

/// Steve's Helium beside Outlook on the 1920 by 1080 main panel with his gaps, Helium held to
/// 785 points wide and Outlook to 1145 (live log, September 25, 2026).
@Test func aNewWindowGetsItsMinimumWhereTheMinimumsFitAndSpillsWhereTheyDoNot() {
    let gaps = Gaps(inner: 10, outer: Insets(top: 35, left: 10, bottom: 10, right: 10))
    var s = Session(names: ["3"], display: CGRect(x: 0, y: 0, width: 1920, height: 1080), gaps: gaps)
    _ = s.add(1, minimum: CGSize(width: 785, height: 588))
    _ = s.adopt(1)
    // A window held to 1000 fits beside Helium in the 1890 points between the gaps.
    var plan = s.add(2, minimum: CGSize(width: 1000, height: 0))
    #expect(plan.frames[1] == CGRect(x: 10, y: 35, width: 890, height: 1035))
    #expect(plan.frames[2] == CGRect(x: 910, y: 35, width: 1000, height: 1035))
    var tiles: [WindowID: CGRect] = [:]
    #expect(s.spilling(plan.frames, written: Set(plan.frames.keys), tiles: &tiles) { _ in nil }.isEmpty)
    // 785, 10 and 1145 make 1940: the split stays equal, and Outlook goes 200 points past the
    // right edge.
    _ = s.remove(2)
    plan = s.add(2, minimum: CGSize(width: 1145, height: 0))
    #expect(plan.frames[1] == CGRect(x: 10, y: 35, width: 945, height: 1035))
    #expect(plan.frames[2] == CGRect(x: 965, y: 35, width: 1145, height: 1035))
    #expect(s.spilling(plan.frames, written: Set(plan.frames.keys), tiles: &tiles) { _ in nil } == [2])
}

@Test func aBalanceGivesEachWindowItsMinimumWhereTheyFit() {
    var s = session()
    for window: WindowID in [1, 2, 3] {
        _ = s.add(window)
        _ = s.adopt(window)
    }
    _ = s.constrain(3, to: CGSize(width: 500, height: 0))
    var frames = s.perform(.balanceSizes)!.frames
    #expect([1, 2, 3].map { frames[$0]!.width } == [250, 250, 500])
    // 1200 points do not fit in 1000, so the shares stay equal and each window spills.
    _ = s.constrain(1, to: CGSize(width: 400, height: 0))
    _ = s.constrain(2, to: CGSize(width: 400, height: 0))
    frames = s.perform(.balanceSizes)!.frames
    #expect([1, 2, 3].map { frames[$0]!.minX } == [-67, 333, 667])
    #expect([1, 2, 3].map { frames[$0]!.width } == [400, 400, 500])
}

@Test func removingAWindowForgetsItsMinimum() {
    var s = session()
    _ = s.add(1)
    _ = s.setMinimum(1, CGSize(width: 900, height: 0))
    _ = s.constrain(1, to: CGSize(width: 800, height: 0))
    _ = s.remove(1)
    #expect(s.minimums.isEmpty)
}

@Test func aWorkspaceWithWindowsAlwaysHasFocus() {
    var s = session()
    _ = s.add(1); _ = s.add(2)
    #expect(s.focused == 1)   // no focus report yet, and commands still have a target
    #expect(s.perform(.focus(.right))?.focus == .window(2))
    _ = s.add(7, to: "3")
    _ = s.perform(.workspace(.named("3")))
    #expect(s.focused == 7)
}

// MARK: Returning windows (docs/tree.md)

@Test func aReturningWindowTakesKosmosToItsWorkspace() {
    var s = session()
    _ = s.add(1)
    _ = s.park([1], because: .minimized)
    _ = s.perform(.workspace(.named("2")))
    _ = s.add(2)
    let plan = s.unpark([1], follow: 1)
    #expect(s.focusedWorkspace == "1")
    #expect(plan.show == [1])
    #expect(plan.hide == [2])
    #expect(plan.focus == .window(1))
    #expect(plan.frames[1] == display)
}

@Test func followingAWindowOfTheShownWorkspaceSwitchesNothing() {
    var s = session()
    _ = s.add(1); _ = s.add(2)
    _ = s.adopt(1)
    _ = s.park([2], because: .minimized)
    let plan = s.unpark([2], follow: 2)
    #expect(plan.show.isEmpty && plan.hide.isEmpty && plan.focus == nil)
    #expect(plan.frames.count == 2)
    #expect(s.focused == 2)
}

@Test func anAppsWindowsParkAndReturnTogether() {
    var s = session()
    _ = s.add(1); _ = s.add(2); _ = s.add(3)
    let before = s.frames(of: "1")
    #expect(s.park([1, 3], because: .appHidden).frames == [2: display])
    #expect(s.isParked(1) && s.isParked(3) && !s.isParked(2))
    #expect(s.unpark([3, 1], follow: 1).frames == before)
    #expect(!s.isParked(1) && !s.isParked(3))
    #expect(s.unpark([9], follow: 9).isEmpty)
}

@Test func parkedWindowsSitOutSwitches() {
    var s = session()
    _ = s.add(1); _ = s.add(2)
    _ = s.park([1], because: .minimized)
    #expect(s.perform(.workspace(.named("2")))?.hide == [2])
    #expect(s.perform(.workspace(.named("1")))?.show == [2])
    let plan = s.unpark([1], follow: 1)
    #expect(plan.show.isEmpty && plan.hide.isEmpty)
}

@Test func anAppsWindowsOnOtherHiddenWorkspacesStayConcealed() {
    var s = session()
    _ = s.add(1)
    _ = s.add(3, to: "3")
    _ = s.park([1, 3], because: .appHidden)
    _ = s.perform(.workspace(.named("2")))
    _ = s.add(2)
    let plan = s.unpark([1, 3], follow: 1)
    #expect(s.focusedWorkspace == "1")
    #expect(plan.show == [1])
    #expect(Set(plan.hide) == [2, 3])
}

@Test func aReturnAfterACommandLeavesKosmosWhereTheCommandTookIt() {
    var s = session()
    _ = s.add(1)
    _ = s.park([1], because: .minimized)
    _ = s.perform(.workspace(.named("2")))
    _ = s.add(2)
    let plan = s.unpark([1], follow: nil)
    #expect(s.focusedWorkspace == "2")
    #expect(plan.hide == [1])
    #expect(plan.show.isEmpty && plan.focus == nil)
    #expect(s.focused == 2)
}

@Test func aReturnNotFollowedKeepsTheShownWorkspacesFocus() {
    var s = session()
    _ = s.add(1); _ = s.add(2)
    _ = s.adopt(2)
    _ = s.park([2], because: .minimized)
    let plan = s.unpark([2], follow: nil)
    #expect(s.focused == 1)   // though 2 was focused more recently
    #expect(plan.focus == nil)
}

@Test func aReturnNotFollowedIntoAnEmptyShownWorkspaceIsFocused() {
    var s = session()
    _ = s.add(1)
    _ = s.park([1], because: .minimized)
    #expect(s.focused == nil)
    let plan = s.unpark([1], follow: nil)
    #expect(s.focused == 1)
    #expect(plan.focus == .window(1))
}

@Test func aKeyedWindowThatDidNotHideWithItsAppIsNotFollowedWithIt() {
    // App A has 1 minimized on workspace 1 and 2 on workspace 2, and hides. Clicking 1's
    // Dock thumbnail unhides A and keys 1, which returns on its own.
    var s = session()
    _ = s.add(1)
    _ = s.add(2, to: "2")
    _ = s.park([1], because: .minimized)
    _ = s.park([2], because: .appHidden)
    _ = s.perform(.workspace(.named("3")))
    #expect(s.focusOnUnhide([2], keyed: 1, fallback: 2, front: true, byUser: true) == .stays)
    let plan = s.unpark([2], follow: nil)
    #expect(s.focusedWorkspace == "3")
    #expect(plan.hide == [2] && plan.show.isEmpty)
    #expect(s.isParked(1))
}

@Test func anUnhiddenAppIsFollowedToTheWindowItKeys() {
    var s = session()
    _ = s.add(1)
    _ = s.add(2, to: "2")
    _ = s.park([1, 2], because: .appHidden)
    #expect(s.focusOnUnhide([1, 2], keyed: 2, fallback: 1, front: true, byUser: true) == .follow(2))
    // A dialog Kosmos does not manage, or no key window: the most recently focused one.
    #expect(s.focusOnUnhide([1, 2], keyed: 99, fallback: 1, front: true, byUser: true) == .follow(1))
    #expect(s.focusOnUnhide([1, 2], keyed: nil, fallback: 1, front: true, byUser: true) == .follow(1))
}

@Test func anUnhideNoInputOfTheUsersFrontedShowsNoHiddenWorkspaceOrOtherDisplay() {
    // `open -a` on a hidden app unhides and fronts it. Its window on the focused display is
    // followed, while one on a hidden workspace or another display leaves focus where it was.
    var s = Desk.session()
    _ = s.add(1, to: "1")
    _ = s.add(4, to: "1")
    _ = s.add(2, to: "5")
    _ = s.add(3, to: "6")
    _ = s.adopt(1)
    #expect(s.isShown("5") && !s.isShown("6"))
    _ = s.park([2, 3, 4], because: .appHidden)
    #expect(s.focusOnUnhide([2, 3, 4], keyed: 3, fallback: 2, front: true, byUser: false) == .reassert)
    #expect(s.focusOnUnhide([2, 3, 4], keyed: 2, fallback: 3, front: true, byUser: false) == .reassert)
    #expect(s.focusOnUnhide([2, 3, 4], keyed: 4, fallback: 2, front: true, byUser: false) == .follow(4))
    #expect(s.focusOnUnhide([2, 3, 4], keyed: 2, fallback: 3, front: true, byUser: true) == .follow(2))
    #expect(s.focusOnUnhide([2, 3, 4], keyed: 3, fallback: 2, front: true, byUser: true) == .follow(3))
    var plan = s.unpark([2, 3], follow: nil)
    plan.focus = s.intent
    #expect(s.focused == 1 && s.focusedWorkspace == "1" && s.isShown("5") && !s.isShown("6"))
    #expect(plan.focus == .window(1) && plan.hide == [3])
}

@Test func unminimizeFollowsOnlyFocusedDisplayWithoutUserInputAndIgnoresUnmanagedWindows() {
    var s = Desk.session()
    _ = s.add(1, to: "1")
    _ = s.add(4, to: "1")
    _ = s.add(2, to: "5")
    _ = s.add(3, to: "6")
    _ = s.adopt(1)
    _ = s.park([2, 3, 4], because: .minimized)
    // Unmanaged or non-minimized window: left completely alone (never reasserts).
    #expect(s.focusOnUnminimize(999, byUser: false) == .stays)
    #expect(s.focusOnUnminimize(1, byUser: false) == .stays)
    // Without user input: hidden workspace and other shown display reassert; focused display follows.
    #expect(s.focusOnUnminimize(3, byUser: false) == .reassert)
    #expect(s.focusOnUnminimize(2, byUser: false) == .reassert)
    #expect(s.focusOnUnminimize(4, byUser: false) == .follow(4))
    // With user input: follows everywhere.
    #expect(s.focusOnUnminimize(2, byUser: true) == .follow(2))
    #expect(s.focusOnUnminimize(3, byUser: true) == .follow(3))
}

@Test func anAppUnhiddenInTheBackgroundIsNotFollowed() {
    // Live on 2026-09-29, computer use unhid Spotify and Activity Monitor on the left panel at
    // the end of its turn, and Kosmos followed them away from Claude on the main panel.
    var s = Desk.session()
    _ = s.add(1, to: "1")
    _ = s.add(2, to: "5")
    _ = s.adopt(1)
    #expect(s.focused == 1 && s.isShown("5"))
    _ = s.park([2], because: .appHidden)
    #expect(s.focusOnUnhide([2], keyed: 2, fallback: 2, front: false, byUser: true) == .stays)
    let plan = s.unpark([2], follow: nil)
    #expect(s.focused == 1 && s.focusedWorkspace == "1")
    #expect(plan.focus == nil)
    #expect(!s.isParked(2))
}

@Test func aWindowAdmittedParkedWaitsForItsOwnReturn() {
    #expect(ParkReason.atAdmission(fullscreen: false, minimized: false, appHidden: false) == nil)
    #expect(ParkReason.atAdmission(fullscreen: false, minimized: true, appHidden: false) == .minimized)
    #expect(ParkReason.atAdmission(fullscreen: false, minimized: false, appHidden: true) == .appHidden)
    #expect(ParkReason.atAdmission(fullscreen: false, minimized: true, appHidden: true) == .minimized)
    #expect(ParkReason.atAdmission(fullscreen: true, minimized: false, appHidden: true) == .fullscreen)
}

@Test func aWindowConcealedWhenItParkedIsRevealedOnTheShownWorkspace() {
    var s = session()
    _ = s.add(1)
    _ = s.add(2, to: "2")
    _ = s.park([1, 2], because: .appHidden)
    _ = s.perform(.workspace(.named("2")))
    let plan = s.unpark([1, 2], follow: 2)
    #expect(s.focusedWorkspace == "2")
    #expect(plan.show == [2])
    #expect(plan.hide == [1])
}

@Test func aReopenedWindowOpensOnTheFocusedWorkspace() {
    var s = session()
    _ = s.perform(.workspace(.named("3")))
    _ = s.add(3)
    _ = s.setMinimum(3, CGSize(width: 600, height: 400))
    _ = s.park([3], because: .closedByApp)
    _ = s.perform(.workspace(.named("2")))
    let plan = s.reopen(3, to: nil, floating: false)
    #expect(s.workspace(of: 3) == "2" && !s.isParked(3) && s.windows(of: "3").isEmpty)
    #expect(plan?.frames == [3: display] && plan?.show == [] && plan?.hide == [])
    #expect(s.focused == 3 && s.focusedWorkspace == "2")
    #expect(s.minimums[3] == CGSize(width: 600, height: 400))
    #expect(s.reopen(3, to: nil, floating: false) == nil)
}

@Test func aReopenedWindowTakesItsRulesWorkspaceAndIsConcealedOrRevealed() {
    var s = session()
    _ = s.add(1)
    _ = s.add(2, to: "2")   // concealed, then closed and kept
    _ = s.park([2], because: .closedByApp)
    var plan = s.reopen(2, to: "3", floating: true)
    #expect(s.workspace(of: 2) == "3" && s.workspaces["3"]!.floating == [2] && s.windows(of: "2").isEmpty)
    #expect(plan?.hide == [2] && plan?.show == [])
    _ = s.park([2], because: .closedByApp)
    plan = s.reopen(2, to: nil, floating: false)
    #expect(s.workspace(of: 2) == "1" && plan?.show == [2] && plan?.hide == [])
    #expect(plan?.frames[1] != nil && plan?.frames[2] != nil)
    // Concealed, and minimized as it opens again on a hidden workspace, it is revealed, as a
    // window taken over that parks at its admission is.
    _ = s.park([2], because: .closedByApp)
    _ = s.perform(.moveNodeToWorkspace(.named("2"), focusFollowsWindow: false, window: 1))
    _ = s.park([1], because: .closedByApp)
    plan = s.reopen(1, to: "3", floating: false, parked: .minimized)
    #expect(s.isParked(1) && plan?.show == [1] && plan?.hide == [])
}

// MARK: Native tabs (docs/tree.md)

@Test func aSelectedTabTakesThePlaceOfTheTabItReplaces() {
    var s = session()
    _ = s.add(1); _ = s.add(2); _ = s.add(3)
    _ = s.adopt(2)
    let before = s.frames(of: "1"), order = s.windows(of: "1")
    let plan = s.replace(2, with: 7)!
    #expect(s.workspace(of: 7) == "1" && s.workspace(of: 2) == nil)
    #expect(s.windows(of: "1") == order.map { $0 == 2 ? 7 : $0 })
    #expect(s.focused == 7)
    #expect(plan.frames[7] == before[2] && plan.frames[1] == before[1] && plan.frames[3] == before[3])
    #expect(plan.show.isEmpty && plan.hide.isEmpty && plan.focus == nil)
    _ = s.replace(7, with: 2)
    #expect(s.frames(of: "1") == before)
}

@Test func aNewTabTiledAsAWindowOfItsOwnJoinsItsGroupsPlace() {
    var s = session()
    _ = s.add(1); _ = s.add(2)
    let before = s.frames(of: "1")
    _ = s.add(9)   // admitted before its switch was seen
    let plan = s.replace(2, with: 9)!
    #expect(s.windows(of: "1") == [1, 9])
    #expect(plan.frames[9] == before[2] && plan.frames[1] == before[1])
}

@Test func aTabOnAHiddenWorkspaceStaysConcealed() {
    var s = session()
    _ = s.add(1)
    _ = s.add(2, to: "2")
    #expect(s.replace(2, with: 8)?.hide == [8])
    #expect(s.replace(42, with: 5) == nil)
    #expect(s.replace(8, with: 8) == nil)
}

@Test func aParkedWindowReturnsBesideTheTabThatReplacedItsNeighbour() {
    var s = session()
    _ = s.add(1); _ = s.add(2); _ = s.add(3)
    let before = s.frames(of: "1"), order = s.windows(of: "1")
    _ = s.park([3], because: .minimized)
    _ = s.replace(2, with: 7)   // 2's tab group switched tabs
    _ = s.unpark([3], follow: nil)
    #expect(s.windows(of: "1") == order.map { $0 == 2 ? 7 : $0 })
    #expect(s.frames(of: "1")[3] == before[3])
}

@Test func aWindowParkedWhenItBecameATabJoinsItsGroupsPlace() {
    // Merge All Windows orders 2 out with no tab coming in, so it parks as closed and kept.
    var s = session()
    _ = s.add(1); _ = s.add(2); _ = s.add(3)
    _ = s.park([2], because: .closedByApp)
    let before = s.frames(of: "1"), order = s.windows(of: "1")
    _ = s.replace(3, with: 2)
    #expect(!s.isParked(2) && s.workspace(of: 3) == nil)
    #expect(s.windows(of: "1") == order.map { $0 == 3 ? 2 : $0 })
    #expect(s.frames(of: "1")[2] == before[3])
}

@Test func aTabParkedAsClosedBeforeItsSwitchTookEffectGivesTheNewTabItsPlace() {
    // Tab 2 parked as closed and kept before tab 7's admission let the switch take effect
    // (Controller.tabSwitched).
    var s = session()
    _ = s.add(1, to: "2"); _ = s.add(2, to: "2")
    let before = s.frames(of: "2"), order = s.windows(of: "2")
    _ = s.park([2], because: .closedByApp)
    _ = s.unpark([2], follow: nil)
    let plan = s.replace(2, with: 7)!
    #expect(!s.isParked(7) && s.workspace(of: 7) == "2")
    #expect(s.windows(of: "2") == order.map { $0 == 2 ? 7 : $0 })
    #expect(plan.hide == [7] && plan.frames[7] == before[2])
}

@Test func aTabSwitchInsideANativeFullscreenGroupSwapsTheParkedTab() {
    var s = session()
    _ = s.add(1); _ = s.add(2)
    let before = s.frames(of: "1")
    _ = s.setMinimum(2, CGSize(width: 1000, height: 800))   // read back while in fullscreen
    _ = s.park([2], because: .fullscreen)
    _ = s.perform(.workspace(.named("2")))
    let plan = s.replace(2, with: 7)!
    #expect(s.isParked(7) && s.workspace(of: 2) == nil)
    #expect(plan.hide.isEmpty && plan.frames[7] == nil)
    #expect(s.minimums[7] == nil)
    _ = s.perform(.workspace(.named("1")))
    _ = s.unpark([7], follow: 7)
    #expect(s.frames(of: "1")[7] == before[2])
}

@Test func aTabInheritsTheMinimumOfTheTabItReplaces() {
    var s = session()
    _ = s.add(1); _ = s.add(2)
    _ = s.setMinimum(2, CGSize(width: 700, height: 0))
    let before = s.frames(of: "1")
    let plan = s.replace(2, with: 7)!
    #expect(s.minimums[7] == CGSize(width: 700, height: 0) && s.minimums[2] == nil)
    #expect(plan.frames[7] == before[2])
}

@Test func aWindowOnScreenThatARevealedWorkspaceTakesInEntersIt() {
    var s = session()
    _ = s.add(1); _ = s.add(2)
    _ = s.add(3, to: "2")
    // Workspace 2's window is concealed; the moved window is on screen.
    let concealed: (WindowID) -> Bool = { s.workspace(of: $0) == "2" && $0 != 2 && $0 != 4 }
    let shown: (WindowID) -> DisplayID? = { _ in s.monitors[0].id }
    var probe = s
    let follow = probe.perform(.moveNodeToWorkspace(.named("2"), focusFollowsWindow: true, window: 2))!
    #expect(probe.entering(show: follow.show, hide: follow.hide, frames: follow.frames.keys, concealed: concealed, display: shown) == [2])
    // Into an empty workspace, and without following, nothing is revealed around it.
    probe = s
    let empty = probe.perform(.moveNodeToWorkspace(.named("3"), focusFollowsWindow: true, window: 2))!
    #expect(probe.entering(show: empty.show, hide: empty.hide, frames: empty.frames.keys, concealed: concealed, display: shown).isEmpty)
    probe = s
    let stay = probe.perform(.moveNodeToWorkspace(.named("2"), focusFollowsWindow: false, window: 2))!
    #expect(probe.entering(show: stay.show, hide: stay.hide, frames: stay.frames.keys, concealed: concealed, display: shown).isEmpty)
    // A plain switch reveals only concealed windows.
    probe = s
    let plain = probe.perform(.workspace(.named("2")))!
    #expect(probe.entering(show: plain.show, hide: plain.hide, frames: plain.frames.keys, concealed: concealed, display: shown).isEmpty)
    // A rule window opened on screen for workspace 2 and followed there.
    _ = s.add(4, to: "2")
    let rule = s.follow(4)
    #expect(s.entering(show: rule.show, hide: rule.hide, frames: rule.frames.keys, concealed: concealed, display: shown) == [4])
}

/// Only a tiled window of a shown workspace has a tile its rewrite goes back to; a floating
/// one keeps the size its app gives it (docs/geometry.md).
@Test func onlyATiledWindowOfAShownWorkspaceHasATile() {
    var s = session()
    _ = s.add(1); _ = s.add(2); _ = s.add(3, floating: true); _ = s.add(4, to: "2"); _ = s.add(5)
    _ = s.park([5], because: .minimized)
    #expect(s.tile(of: 1) == CGRect(x: 0, y: 0, width: 500, height: 800))
    #expect(s.tile(of: 2) == CGRect(x: 500, y: 0, width: 500, height: 800))
    #expect(s.tile(of: 3) == nil)
    #expect(s.tile(of: 4) == nil)
    #expect(s.tile(of: 5) == nil)
    #expect(s.tile(of: 9) == nil)
}

/// A window seen below its minimum loses it before any rewrite, which then goes to the tile
/// laid out without it; one seen smaller above its minimum keeps it.
@Test func aRewritesTileFollowsTheMinimum() {
    var s = session()
    _ = s.add(1); _ = s.add(2)
    _ = s.setMinimum(2, CGSize(width: 700, height: 0))
    #expect(s.tile(of: 2) == CGRect(x: 500, y: 0, width: 700, height: 800))
    #expect(s.sizeObserved(2, CGSize(width: 699, height: 800)).isEmpty)
    #expect(s.tile(of: 2)?.width == 700)
    _ = s.sizeObserved(2, CGSize(width: 480, height: 800))
    #expect(s.tile(of: 2) == CGRect(x: 500, y: 0, width: 500, height: 800))
}
