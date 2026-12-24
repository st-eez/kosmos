import KosmosCore
import Testing

private func applyFull(_ plan: ConcealLedger.Plan, to ledger: inout ConcealLedger) {
    var minBefore: [WindowID: Int32] = [:]
    for (pid, ids) in plan.reveal.minimizeBeforeUnhide {
        for id in ids { minBefore[id] = pid }
    }
    let unminimized = Set(plan.reveal.unminimizeWindows.values.joined())
    ledger.commitReveal(minimizedBeforeUnhide: minBefore, unhiddenApps: Set(plan.reveal.unhideApps),
                        unminimizedWindows: unminimized)

    var minConceal: [WindowID: Int32] = [:]
    for (pid, ids) in plan.conceal.minimizeWindows {
        for id in ids { minConceal[id] = pid }
    }
    ledger.commitConceal(hiddenApps: Set(plan.conceal.hideApps), minimizedWindows: minConceal)
}

@Test func visibleToHiddenAndBackUsesWholeAppHide() {
    var ledger = ConcealLedger()
    let hidePlan = ledger.plan(demands: [10: .init(wantedHidden: [1, 2])])
    #expect(hidePlan.reveal.isEmpty)
    #expect(hidePlan.conceal.hideApps == [10])
    #expect(hidePlan.conceal.minimizeWindows.isEmpty)
    applyFull(hidePlan, to: &ledger)
    #expect(ledger.isAppHidden(10))
    #expect(ledger.isConcealed(1, pid: 10))
    #expect(ledger.isConcealed(2, pid: 10))

    // Idempotent when demands stay the same.
    #expect(ledger.plan(demands: [10: .init(wantedHidden: [1, 2])]).isEmpty)

    // Back to visible unhides in reveal phase (before focus).
    let showPlan = ledger.plan(demands: [10: .init(wantedVisible: [1, 2])])
    #expect(showPlan.reveal.unhideApps == [10])
    #expect(showPlan.conceal.isEmpty)
    applyFull(showPlan, to: &ledger)
    #expect(!ledger.isAppHidden(10))
    #expect(!ledger.isConcealed(1, pid: 10))
}

@Test func hiddenToSplitMinimizesBeforeUnhideForZeroFlash() {
    var ledger = ConcealLedger(hiddenApps: [10])
    let plan = ledger.plan(demands: [10: .init(wantedVisible: [1], wantedHidden: [2, 3])])
    #expect(plan.reveal.minimizeBeforeUnhide == [10: [2, 3]])
    #expect(plan.reveal.unhideApps == [10])
    #expect(plan.reveal.unminimizeWindows.isEmpty)
    #expect(plan.conceal.isEmpty)
    applyFull(plan, to: &ledger)
    #expect(!ledger.isAppHidden(10))
    #expect(!ledger.isConcealed(1, pid: 10))
    #expect(ledger.isWindowMinimized(2))
    #expect(ledger.isWindowMinimized(3))
}

@Test func splitToHiddenAndBackReusesMinimizedWindows() {
    var ledger = ConcealLedger(minimizedOwners: [2: 10])
    let toHidden = ledger.plan(demands: [10: .init(wantedHidden: [1, 2])])
    #expect(toHidden.reveal.isEmpty)
    #expect(toHidden.conceal.hideApps == [10])
    #expect(toHidden.conceal.minimizeWindows.isEmpty)
    applyFull(toHidden, to: &ledger)
    #expect(ledger.isAppHidden(10))
    #expect(ledger.isWindowMinimized(2))

    // Back to same split (1 visible, 2 hidden): 2 is already minimized, so only unhide runs.
    let backSameSplit = ledger.plan(demands: [10: .init(wantedVisible: [1], wantedHidden: [2])])
    #expect(backSameSplit.reveal.minimizeBeforeUnhide.isEmpty)
    #expect(backSameSplit.reveal.unhideApps == [10])
    #expect(backSameSplit.reveal.unminimizeWindows.isEmpty)
    #expect(backSameSplit.conceal.isEmpty)

    // Switch to opposite split (2 visible, 1 hidden): minimizes 1 before unhide, unhides app, unminimizes 2.
    let oppositeSplit = ledger.plan(demands: [10: .init(wantedVisible: [2], wantedHidden: [1])])
    #expect(oppositeSplit.reveal.minimizeBeforeUnhide == [10: [1]])
    #expect(oppositeSplit.reveal.unhideApps == [10])
    #expect(oppositeSplit.reveal.unminimizeWindows == [10: [2]])
    #expect(oppositeSplit.conceal.isEmpty)
    applyFull(oppositeSplit, to: &ledger)
    #expect(!ledger.isAppHidden(10))
    #expect(ledger.minimizedOwners == [1: 10])
}

@Test func splitToSplitRevealsIncomingBeforeFocusAndMinimizesOutgoingAfterFocus() {
    var ledger = ConcealLedger(minimizedOwners: [2: 10])
    let plan = ledger.plan(demands: [10: .init(wantedVisible: [2], wantedHidden: [1])])
    #expect(plan.reveal.unminimizeWindows == [10: [2]])
    #expect(plan.reveal.unhideApps.isEmpty)
    #expect(plan.conceal.minimizeWindows == [10: [1]])
    #expect(plan.conceal.hideApps.isEmpty)
    applyFull(plan, to: &ledger)
    #expect(ledger.minimizedOwners == [1: 10])
}

@Test func blockingWholeAppHideForcesSplitMinimization() {
    var ledger = ConcealLedger()
    let plan = ledger.plan(demands: [10: .init(wantedHidden: [1, 2], blocksWholeAppHide: true)])
    #expect(plan.conceal.hideApps.isEmpty)
    #expect(plan.conceal.minimizeWindows == [10: [1, 2]])
    applyFull(plan, to: &ledger)
    #expect(!ledger.isAppHidden(10))
    #expect(ledger.minimizedOwners == [1: 10, 2: 10])

    let hiddenLedger = ConcealLedger(hiddenApps: [10])
    let blocked = hiddenLedger.plan(demands: [10: .init(wantedHidden: [1], blocksWholeAppHide: true)])
    #expect(blocked.reveal.minimizeBeforeUnhide == [10: [1]])
    #expect(blocked.reveal.unhideApps == [10])
    #expect(blocked.conceal.isEmpty)
}

@Test func unconfirmedHideAndMinimizeStayOwnedAndRecordedUntilObservedOrRevealed() {
    var ledger = ConcealLedger()
    let hidePlan = ledger.plan(demands: [10: .init(wantedHidden: [1]), 20: .init(wantedVisible: [2], wantedHidden: [3])])
    #expect(hidePlan.conceal.hideApps == [10])
    #expect(hidePlan.conceal.minimizeWindows == [20: [3]])

    // Neither hide nor minimize confirmed within 500 ms -> marked pending, NOT dropped!
    ledger.commitConceal(pendingHiddenApps: [10], pendingMinimizedWindows: [3: 20])
    #expect(ledger.isAppHidden(10))
    #expect(ledger.isWindowMinimized(3))
    #expect(ledger.recordHiddenApps == [10])
    #expect(ledger.recordMinimizedOwners == [3: 20])

    // If the stalled app later processes the hide/minimize, Kosmos still owns it and promotes it.
    let ownedHide = ledger.noteObservedHidden(app: 10)
    let ownedMin = ledger.noteObservedMinimized(window: 3)
    #expect(ownedHide && ownedMin)
    #expect(ledger.hiddenApps == [10] && ledger.pendingHideApps.isEmpty)
    #expect(ledger.minimizedOwners == [3: 20] && ledger.pendingMinimizedOwners.isEmpty)

    // If a pending hide is wanted visible BEFORE the late notification arrives, plan reveals it.
    var pendingOnly = ConcealLedger()
    pendingOnly.commitConceal(pendingHiddenApps: [10], pendingMinimizedWindows: [3: 20])
    let revealPlan = pendingOnly.plan(demands: [10: .init(wantedVisible: [1]), 20: .init(wantedVisible: [2, 3])])
    #expect(revealPlan.reveal.unhideApps == [10])
    #expect(revealPlan.reveal.unminimizeWindows == [20: [3]])
    applyFull(revealPlan, to: &pendingOnly)
    #expect(pendingOnly.recordHiddenApps.isEmpty && pendingOnly.recordMinimizedOwners.isEmpty)
}

@Test func userCmdHOnSplitAppDoesNotUnminimizeHiddenWorkspaceWindow() {
    // W1 on shown workspace 5, W2 on hidden workspace 7 (minimized by Kosmos).
    var ledger = ConcealLedger(minimizedOwners: [2: 10])
    // User presses Cmd-H: Kosmos parks both W1 and W2 as .appHidden -> parked=[1, 2], wantedVisible=[], wantedHidden=[].
    let duringCmdH = ledger.plan(demands: [10: .init(parked: [1, 2])])
    #expect(duringCmdH.isEmpty)
    #expect(ledger.minimizedOwners == [2: 10])

    // User later unhides the app: W1 returns on shown ws 5, W2 stays on hidden ws 7 -> W2 stays minimized.
    let afterUnhideSameWS = ledger.plan(demands: [10: .init(wantedVisible: [1], wantedHidden: [2])])
    #expect(afterUnhideSameWS.isEmpty)

    // Switching to ws 7 unminimizes W2 cleanly.
    let showWS7 = ledger.plan(demands: [10: .init(wantedVisible: [1, 2])])
    #expect(showWS7.reveal.unminimizeWindows == [10: [2]])
    applyFull(showWS7, to: &ledger)
    #expect(ledger.minimizedOwners.isEmpty)
}

@Test func deferRevealDeferConcealAndFrontmostGuardPreserveBatchOrderAndFocusBeforeHide() {
    // Window 1 (pid 10) is hidden and its frame write is still landing in a waiting BatchOrder batch.
    // Window 4 (pid 20) belongs only to that waiting batch's hide list; pid 30 is currently frontmost
    // while focus was deferred to the newer batch.
    let ledger = ConcealLedger(hiddenApps: [10])
    let demands: [Int32: ConcealLedger.AppDemand] = [
        10: .init(wantedVisible: [1]),
        20: .init(wantedVisible: [8], wantedHidden: [4, 9]),
        30: .init(wantedHidden: [3]),
        40: .init(wantedHidden: [5]),
    ]
    let superseded = ledger.plan(demands: demands, deferReveal: [1], deferConceal: [4], deferFrontmostPID: 30)
    #expect(superseded.reveal.isEmpty)
    #expect(superseded.conceal.hideApps == [40])
    #expect(superseded.conceal.minimizeWindows == [20: [9]])

    // Split app that is currently frontmost also defers its minimize when focus was deferred.
    let splitFrontmost = ledger.plan(demands: demands, deferReveal: [1], deferConceal: [4], deferFrontmostPID: 20)
    #expect(splitFrontmost.conceal.minimizeWindows.isEmpty)
    #expect(splitFrontmost.conceal.hideApps == [30, 40])

    // Whole-app hide is deferred if any unconcealed window of the app belongs to a waiting batch.
    let wholeDeferred = ledger.plan(demands: demands, deferReveal: [1], deferConceal: [5])
    #expect(wholeDeferred.conceal.hideApps == [30])

    // Once the newer batch is ready (no deferred windows or focus), window 1 reveals and all outgoing conceal.
    let finalPlan = ledger.plan(demands: demands)
    #expect(finalPlan.reveal.unhideApps == [10])
    #expect(finalPlan.conceal.hideApps == [30, 40])
    #expect(finalPlan.conceal.minimizeWindows == [20: [4, 9]])
}

@Test func adoptionHoldsPreventPrematureRevealUntilCleared() {
    let ledger = ConcealLedger(hiddenApps: [10], minimizedOwners: [201: 20])
    // Before admission completes, empty demands must NOT reveal held adopted apps or windows.
    let held = ledger.plan(demands: [:], holdingApps: [10], holdingWindows: [201: 20])
    #expect(held.isEmpty)

    // Once the 5 s admission bound clears holds, any unadmitted adopted entry is revealed.
    let released = ledger.plan(demands: [:])
    #expect(released.reveal.unhideApps == [10])
    #expect(released.reveal.unminimizeWindows == [20: [201]])
}

@Test func userParkedAppAndCanConcealFalseAreRespected() {
    let untouched = ConcealLedger().plan(demands: [10: .init()])
    #expect(untouched.isEmpty)

    var ledger = ConcealLedger(hiddenApps: [10], minimizedOwners: [2: 20])
    let plan = ledger.plan(demands: [
        10: .init(wantedHidden: [1]),
        20: .init(wantedVisible: [3], wantedHidden: [2]),
        30: .init(wantedHidden: [4]),
    ], canConceal: false)
    #expect(plan.reveal.unhideApps == [10])
    #expect(plan.reveal.unminimizeWindows == [20: [2]])
    #expect(plan.conceal.isEmpty)
    applyFull(plan, to: &ledger)
    #expect(ledger.hiddenApps.isEmpty)
    #expect(ledger.minimizedOwners.isEmpty)
}

@Test func partialCommitsAndExternalUnconcealmentStayAccurate() {
    var ledger = ConcealLedger()
    let plan = ledger.plan(demands: [
        10: .init(wantedHidden: [1]),
        20: .init(wantedHidden: [2]),
    ])
    #expect(plan.conceal.hideApps == [10, 20])
    ledger.commitConceal(hiddenApps: [10])
    #expect(ledger.hiddenApps == [10])

    let retry = ledger.plan(demands: [
        10: .init(wantedHidden: [1]),
        20: .init(wantedHidden: [2]),
    ])
    #expect(retry.conceal.hideApps == [20])

    let firstUnhide = ledger.removeHiddenApp(10)
    let secondUnhide = ledger.removeHiddenApp(10)
    #expect(firstUnhide)
    #expect(!secondUnhide)
    #expect(!ledger.isAppHidden(10))

    var exiting = ConcealLedger(hiddenApps: [10, 20], minimizedOwners: [1: 10, 2: 20])
    exiting.forget(app: 10)
    #expect(exiting.hiddenApps == [20])
    #expect(exiting.minimizedOwners == [2: 20])
}

@Test func randomizedStateMachineMaintainsConcealmentInvariants() {
    var rng = ConcealRNG(seed: 0xC05E_A127)
    var ledger = ConcealLedger()
    let pids: [Int32] = [10, 20, 30, 40, 50]
    let windowsByPID: [Int32: [WindowID]] = [
        10: [101, 102, 103],
        20: [201, 202],
        30: [301],
        40: [401, 402, 403],
        50: [501, 502],
    ]

    for step in 0..<500 {
        var demands: [Int32: ConcealLedger.AppDemand] = [:]
        for pid in pids {
            var vis: Set<WindowID> = []
            var hid: Set<WindowID> = []
            for wid in windowsByPID[pid]! {
                switch rng.next() % 3 {
                case 0: vis.insert(wid)
                case 1: hid.insert(wid)
                default: break
                }
            }
            let blocked = (rng.next() % 5) == 0
            demands[pid] = .init(wantedVisible: vis, wantedHidden: hid, blocksWholeAppHide: blocked)
        }

        if step % 11 == 0, let pid = ledger.hiddenApps.sorted().first {
            _ = ledger.removeHiddenApp(pid)
        }
        if step % 13 == 0, let wid = ledger.minimizedOwners.keys.sorted().first {
            _ = ledger.removeMinimized(wid)
        }
        if step % 29 == 0 {
            ledger.forget(app: pids[Int(rng.next() % UInt64(pids.count))])
        }

        let canConceal = (step % 17) != 0
        let plan = ledger.plan(demands: demands, canConceal: canConceal)
        applyFull(plan, to: &ledger)

        // Re-planning with the same demands must be a no-op (idempotence).
        #expect(ledger.plan(demands: demands, canConceal: canConceal).isEmpty)

        // Check every visibility and safety invariant.
        for (pid, demand) in demands {
            if !canConceal {
                #expect(!ledger.isAppHidden(pid))
                for wid in windowsByPID[pid]! {
                    #expect(!ledger.isWindowMinimized(wid))
                }
                continue
            }
            for wid in demand.wantedVisible {
                #expect(!ledger.isConcealed(wid, pid: pid))
            }
            for wid in demand.wantedHidden {
                #expect(ledger.isConcealed(wid, pid: pid))
            }
            if !demand.wantedVisible.isEmpty || demand.blocksWholeAppHide {
                #expect(!ledger.isAppHidden(pid))
            }
        }
    }
}

private struct ConcealRNG {
    var state: UInt64
    init(seed: UInt64) { state = seed }
    mutating func next() -> UInt64 {
        state &+= 0x9e3779b97f4a7c15
        var z = state
        z = (z ^ (z >> 30)) &* 0xbf58476d1ce4e5b9
        z = (z ^ (z >> 27)) &* 0x94d049bb133111eb
        return z ^ (z >> 31)
    }
}
