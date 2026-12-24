import AppKit
import CKosmos
import KosmosCore
import KosmosRecovery
import Synchronization
import os

private let focusLog = Logger(subsystem: "io.github.st-eez.kosmos", category: "focus")

/// Makes windows key off the main thread (docs/overview.md, section 4.2, and docs/focus-paths.md). Each
/// request starts a focus generation and is dropped when a newer one exists as the queue runs it.
final class FocusQueue: Sendable {
    private let queue = DispatchQueue(label: "kosmos.focus", qos: .userInteractive)
    private let current = Atomic<UInt64>(0)
    let killSwitch = FocusKillSwitch(url: KosmosFiles.support.appending(path: "private-focus"))

    /// The private path for a window runs the split model's `FocusStart`, `FocusDecide` and
    /// `WorkerPost` (tla/Kosmos.tla; KosmosCore's KeyRequest). Each side records the echo
    /// through `performing` right before its own call that changes the key window; recording
    /// at the request failed TLC (docs/focus-paths.md). `underFloating`: a floating window overlaps
    /// the target's tile. `emptyWorkspace` is the window `.noWindow` keys. `done`, when given,
    /// runs on the main actor after the focus call finishes (or is skipped) so workspace hiding
    /// can run strictly after focus leaves outgoing apps.
    func request(_ key: KeyWindow, pid: pid_t, worker: AppWorker?, privately: Bool, concealed: Bool,
                 underFloating: Bool, emptyWorkspace: EmptyWorkspaceWindow.Target?,
                 performing: @escaping @MainActor (_ stamp: ContinuousClock.Instant, _ path: FocusPath) -> Void,
                 forgetRecord: @escaping @MainActor (ContinuousClock.Instant) -> Void,
                 done: (@MainActor () -> Void)? = nil) {
        let generation = current.add(1, ordering: .relaxed).newValue
        let finish: @Sendable () -> Void = {
            if let done { onMain { done() } }
        }
        queue.async { [self] in
            let isCurrent = { @Sendable [self] in current.load(ordering: .relaxed) == generation }
            guard isCurrent(), !concealed else { return finish() }
            let raising: @Sendable (ContinuousClock.Instant) -> Void = { stamp in onMain { performing(stamp, .raise) } }
            let forgettingRecord: @Sendable (ContinuousClock.Instant) -> Void = { stamp in onMain { forgetRecord(stamp) } }
            let front = kosmos_front_pid() == pid
            if privately {
                let keyed: WindowID
                switch key {
                case .window(let id):
                    // Inside the front app yabai's focus without a raise keys a tile a floating window
                    // overlaps: 40 of 40 with the window order kept (`kosmos-probe keying 20 in-place`,
                    // docs/focus-paths.md).
                    var inPlace: (@Sendable (_ keyWindow: WindowID) -> Bool)?
                    if underFloating {
                        inPlace = { [killSwitch] keyWindow in
                            focusLog.info("\(id) keyed without a raise under a floating window that overlaps it")
                            return killSwitch.guarded { kosmos_make_key_in_place(pid, id, keyWindow) }
                        }
                    }
                    let request = KeyRequest(appWasFront: front)
                    Self.wait(for: worker, id, isCurrent, request, inPlace: inPlace, performing: raising,
                              forgetRecord: forgettingRecord)
                    guard request.queueKeys(isCurrent: isCurrent(), appIsFront: kosmos_front_pid() == pid) else {
                        return finish()
                    }
                    keyed = id
                case .noWindow:
                    // `FocusStart` for Kosmos's own window.
                    guard let emptyWorkspace else { return finish() }
                    if front {
                        // Inside the front app the key record keys nothing (docs/overview.md,
                        // section 2), so AppKit keys it, as when another display's window is key.
                        onMain {
                            if isCurrent(), !emptyWorkspace.isKey.load(ordering: .relaxed) {
                                performing(.now, .raise)
                                emptyWorkspace.makeKey()
                            }
                            done?()
                        }
                        return
                    }
                    keyed = emptyWorkspace.window
                }
                let stamp = ContinuousClock.now
                onMain { performing(stamp, .keyRecord) }
                let performed = killSwitch.guarded { kosmos_make_key(pid, keyed) }
                if performed {
                    // `WorkerPost`: the key record leaves the window where it sits in its app's
                    // stacking order, so a tile a floating window overlaps stays under it.
                    if case .window(let id) = key {
                        if underFloating {
                            focusLog.info("\(id) keyed under a floating window that overlaps it")
                        } else {
                            worker?.raiseAfterKeyRecord(id, performing: raising, raised: forgettingRecord)
                        }
                    }
                    return finish()
                }
                forgettingRecord(stamp)
            }
            switch key {
            case .window(let id):
                if let worker {
                    worker.focusPublicly(id, readFocus: front, isCurrent: isCurrent,
                                         performing: { stamp in onMain { performing(stamp, .activation) } },
                                         forgetRecord: forgettingRecord, done: finish)
                } else {
                    finish()
                }
            case .noWindow:
                focusLog.notice("the empty workspace keys nothing: the private path is off after a crash, or its call failed")
                finish()
            }
        }
    }

    /// No measurement chose the 30 ms, and the log gives each wait to choose it
    /// (docs/focus-paths.md). A slow app's job finishes on its own.
    private static func wait(for worker: AppWorker?, _ id: WindowID, _ isCurrent: @escaping @Sendable () -> Bool,
                             _ request: KeyRequest, inPlace: (@Sendable (_ keyWindow: WindowID) -> Bool)?,
                             performing: @escaping @Sendable (ContinuousClock.Instant) -> Void,
                             forgetRecord: @escaping @Sendable (ContinuousClock.Instant) -> Void) {
        guard let worker else { return }
        let start = ContinuousClock.now
        let finished = DispatchSemaphore(value: 0)
        worker.focusPrivately(id, isCurrent: isCurrent, request: request, inPlace: inPlace, performing: performing,
                              forgetRecord: forgetRecord) {
            finished.signal()
        }
        if finished.wait(timeout: .now() + .milliseconds(30)) == .timedOut {
            focusLog.notice("focus of \(id) ran out its 30 ms wait for the worker of pid \(worker.pid)")
        } else {
            focusLog.info("focus of \(id) waited \((ContinuousClock.now - start).milliseconds, format: .fixed(precision: 3)) ms for the worker of pid \(worker.pid)")
        }
    }
}

/// The call a recorded echo waits for.
enum FocusPath: Sendable {
    /// Activates a background app with the named window. Only these count toward the kill switch.
    case keyRecord
    /// Inside the front app, where it keys the window: AXRaise, the focus without a raise for a
    /// tile a floating window overlaps, or AppKit for Kosmos's own.
    case raise
    /// The public activation, which lets the app choose its key window.
    case activation
}
