import Testing
@testable import KosmosRecovery

private let t0 = ContinuousClock.now
private let deadline = t0 + .seconds(30)

@Test func theGuardianExitsOnceNoAttemptCouldRestoreMore() {
    let finals: [Recovery.Outcome] = [.nothingRecorded, .staleSession, .restored(apps: 2, windows: 1),
                                      .adopted(keptApps: 1, keptWindows: 1, restoredApps: 1, restoredWindows: 0)]
    for outcome in finals {
        #expect(Recovery.guardianExit(after: outcome, at: t0, retryingUntil: deadline) == 0)
        #expect(Recovery.guardianExit(after: outcome, at: deadline, retryingUntil: deadline) == 0)
    }
}

/// An exit here would leave apps or windows concealed with no process to restore them.
@Test func theGuardianAttemptsAgainUntilTheDeadlineWhileEntriesMayStayConcealed() {
    let open: [Recovery.Outcome?] = [.incomplete(remaining: 1), .windowServerUnknown, nil]
    for outcome in open {
        #expect(Recovery.guardianExit(after: outcome, at: t0, retryingUntil: deadline) == nil)
        #expect(Recovery.guardianExit(after: outcome, at: deadline - .milliseconds(1), retryingUntil: deadline) == nil)
        #expect(Recovery.guardianExit(after: outcome, at: deadline, retryingUntil: deadline) == 1)
    }
}
