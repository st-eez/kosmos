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
