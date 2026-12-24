/// Pure planner deciding which recorded hidden apps and minimized windows recovery restores,
/// which are dead or spared for handover adoption, and what record remains afterwards.
struct RecoveryPlan: Equatable {
    var appsToUnhide: [ProcessIdentity] = []
    var windowsToUnminimize: [RecoveryRecord.MinimizedWindow] = []
    var sparedApps: [ProcessIdentity] = []
    var sparedWindows: [RecoveryRecord.MinimizedWindow] = []

    static func make(record: RecoveryRecord,
                     isAlive: (ProcessIdentity) -> Bool,
                     spared: Recovery.Spared = Recovery.Spared()) -> RecoveryPlan {
        var plan = RecoveryPlan()
        var seenApps: Set<ProcessIdentity> = []
        for app in record.hiddenApps where seenApps.insert(app).inserted {
            guard isAlive(app) else { continue }
            if spared.apps.contains(app) {
                plan.sparedApps.append(app)
            } else {
                plan.appsToUnhide.append(app)
            }
        }
        var seenWindows: Set<RecoveryRecord.MinimizedWindow> = []
        for window in record.minimizedWindows where seenWindows.insert(window).inserted {
            guard isAlive(window.owner) else { continue }
            if spared.windows.contains(window) {
                plan.sparedWindows.append(window)
            } else {
                plan.windowsToUnminimize.append(window)
            }
        }
        return plan
    }

    /// Record to publish after a recovery attempt, or nil when nothing remains concealed.
    func remainingRecord(windowServer: ProcessIdentity,
                         stillHiddenApps: Set<ProcessIdentity>,
                         stillMinimizedWindows: Set<RecoveryRecord.MinimizedWindow>) -> RecoveryRecord? {
        let keptApps = sparedApps + appsToUnhide.filter(stillHiddenApps.contains)
        let keptWindows = sparedWindows + windowsToUnminimize.filter(stillMinimizedWindows.contains)
        let record = RecoveryRecord(windowServer: windowServer, hiddenApps: keptApps, minimizedWindows: keptWindows)
        return record.isEmpty ? nil : record
    }
}
