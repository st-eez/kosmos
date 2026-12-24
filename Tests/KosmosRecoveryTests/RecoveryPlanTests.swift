import Testing
@testable import KosmosRecovery

private let ws = ProcessIdentity(pid: 1, start: 100)
private let app1 = ProcessIdentity(pid: 10, start: 1000)
private let app2 = ProcessIdentity(pid: 20, start: 2000)
private let deadApp = ProcessIdentity(pid: 30, start: 3000)

@Test func planRestoresLiveEntriesAndDropsDeadProcesses() {
    let w1 = RecoveryRecord.MinimizedWindow(id: 101, owner: app1)
    let wDead = RecoveryRecord.MinimizedWindow(id: 301, owner: deadApp)
    let record = RecoveryRecord(windowServer: ws, hiddenApps: [app1, deadApp, app1], minimizedWindows: [w1, wDead, w1])

    let plan = RecoveryPlan.make(record: record, isAlive: { $0 != deadApp })
    #expect(plan.appsToUnhide == [app1])
    #expect(plan.windowsToUnminimize == [w1])
    #expect(plan.sparedApps.isEmpty)
    #expect(plan.sparedWindows.isEmpty)
    #expect(plan.remainingRecord(windowServer: ws, stillHiddenApps: [], stillMinimizedWindows: []) == nil)
}

@Test func planSparesAdoptedAppsAndWindowsWhileRestoringTheRest() {
    let w1 = RecoveryRecord.MinimizedWindow(id: 101, owner: app1)
    let w2 = RecoveryRecord.MinimizedWindow(id: 201, owner: app2)
    let record = RecoveryRecord(windowServer: ws, hiddenApps: [app1, app2], minimizedWindows: [w1, w2])

    let plan = RecoveryPlan.make(record: record, isAlive: { _ in true },
                                 spared: Recovery.Spared(apps: [app1], windows: [w1]))
    #expect(plan.sparedApps == [app1])
    #expect(plan.appsToUnhide == [app2])
    #expect(plan.sparedWindows == [w1])
    #expect(plan.windowsToUnminimize == [w2])

    let afterComplete = plan.remainingRecord(windowServer: ws, stillHiddenApps: [], stillMinimizedWindows: [])
    #expect(afterComplete == RecoveryRecord(windowServer: ws, hiddenApps: [app1], minimizedWindows: [w1]))

    let afterPartial = plan.remainingRecord(windowServer: ws, stillHiddenApps: [app2], stillMinimizedWindows: [w2])
    #expect(afterPartial == RecoveryRecord(windowServer: ws, hiddenApps: [app1, app2], minimizedWindows: [w1, w2]))
}

@Test func unhideCancelsPendingHideOnUnconfirmedAppAndKeepsLookupFailuresInRecord() {
    var unhidden: [ProcessIdentity] = []
    var states: [ProcessIdentity: Recovery.AppState] = [
        app1: .running(hidden: false),   // stalled pending hide: isHidden is still false
        app2: .lookupFailed,             // kernel says alive, LaunchServices returned nil
        deadApp: .gone,                  // exited process
    ]
    let (restored, stillHidden) = Recovery.unhide(
        apps: [app1, app2, deadApp],
        appState: { states[$0] ?? .gone },
        unhide: { unhidden.append($0) },
        timeout: .milliseconds(20)
    )
    #expect(unhidden == [app1], "must send unhide() even when isHidden is still false to cancel a pending hide")
    #expect(restored == 1)
    #expect(stillHidden == [app2], "live app with failed LaunchServices lookup must stay in the recovery record")

    // Hidden app that transitions to visible confirms; one that stays hidden remains in stillHidden.
    unhidden.removeAll()
    states = [app1: .running(hidden: true), app2: .running(hidden: true)]
    var polls = 0
    let second = Recovery.unhide(
        apps: [app1, app2],
        appState: { id in
            if id == app1, polls > 0 { return .running(hidden: false) }
            return states[id] ?? .gone
        },
        unhide: { unhidden.append($0) },
        timeout: .milliseconds(30),
        sleep: { _ in polls += 1 }
    )
    #expect(unhidden == [app1, app2])
    #expect(second.restored == 1)
    #expect(second.stillHidden == [app2])
}
