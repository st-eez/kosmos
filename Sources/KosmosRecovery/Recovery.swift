import AppKit
import ApplicationServices
import CKosmos
import Foundation
import KosmosSkyLight
import os

private let recoveryLog = Logger(subsystem: "io.github.st-eez.kosmos", category: "recovery")

/// Restores Kosmos-hidden apps and Kosmos-minimized split windows on exit or crash.
/// Every step is idempotent. The caller holds KosmosFiles.lock (docs/hiding.md).
public enum Recovery {
    public struct Spared: Equatable, Sendable {
        public var apps: Set<ProcessIdentity>
        public var windows: Set<RecoveryRecord.MinimizedWindow>

        public init(apps: Set<ProcessIdentity> = [], windows: Set<RecoveryRecord.MinimizedWindow> = []) {
            self.apps = apps
            self.windows = windows
        }
    }

    public enum Outcome: Equatable, Sendable {
        case nothingRecorded
        /// The record belongs to an earlier WindowServer, whose apps and windows are gone.
        case staleSession
        /// The WindowServer could not be identified; the record is kept.
        case windowServerUnknown
        case restored(apps: Int, windows: Int)
        case adopted(keptApps: Int, keptWindows: Int, restoredApps: Int, restoredWindows: Int)
        /// Live hidden apps or minimized windows could not all be restored; the record is kept.
        case incomplete(remaining: Int)

        /// False when another attempt could restore more.
        var isFinal: Bool {
            switch self {
            case .incomplete, .windowServerUnknown: false
            case .nothingRecorded, .staleSession, .restored, .adopted: true
            }
        }
    }

    /// `NSRunningApplication(processIdentifier:)` can transiently return nil for a live app
    /// (docs/inventory.md), so fall back to `NSWorkspace.shared.runningApplications`.
    public static func runningApp(_ pid: Int32) -> NSRunningApplication? {
        NSRunningApplication(processIdentifier: pid)
            ?? NSWorkspace.shared.runningApplications.first { $0.processIdentifier == pid }
    }

    /// True only when the app is confirmed terminated or the kernel reports ESRCH, so a
    /// transient LaunchServices nil never drops a live app from hiding or recovery.
    public static func isProcessGone(_ pid: Int32) -> Bool {
        if let app = runningApp(pid) { return app.isTerminated }
        return kill(pid, 0) != 0 && errno == ESRCH
    }

    /// kosmos-guardian's exit status after an attempt, or nil to retry until `deadline`.
    public static func guardianExit(after outcome: Outcome?, at now: ContinuousClock.Instant,
                                    retryingUntil deadline: ContinuousClock.Instant) -> Int32? {
        if outcome?.isFinal == true { return 0 }
        return now < deadline ? nil : 1
    }

    /// `sparing`, for a Kosmos that takes the record over across a handover, receives only
    /// entries whose process identity is still alive and returns the ones to keep concealed.
    public static func run(file: RecordFile,
                           sparing: ((_ liveApps: [ProcessIdentity],
                                      _ liveWindows: [RecoveryRecord.MinimizedWindow]) -> Spared)? = nil) -> Outcome {
        guard let record = file.read() else { return .nothingRecorded }
        guard let windowServer = ProcessIdentity.windowServer() else { return .windowServerUnknown }
        guard record.windowServer == windowServer else {
            file.clear()
            return .staleSession
        }

        let liveApps = record.hiddenApps.filter { ProcessIdentity.of($0.pid) == $0 }
        let liveWindows = record.minimizedWindows.filter { ProcessIdentity.of($0.owner.pid) == $0.owner }
        let spared = sparing?(liveApps, liveWindows) ?? Spared()
        let liveSet = Set(liveApps).union(liveWindows.map(\.owner))
        let plan = RecoveryPlan.make(record: record, isAlive: liveSet.contains, spared: spared)

        // 1. Unhide all un-spared hidden apps under one shared deadline (no AX needed).
        let (restoredApps, stillHiddenApps) = unhide(apps: plan.appsToUnhide)

        // 2. Unminimize all un-spared split-app windows (best-effort via Accessibility).
        var stillMinimizedWindows: Set<RecoveryRecord.MinimizedWindow> = []
        var restoredWindows = 0
        if !plan.windowsToUnminimize.isEmpty {
            let liveRows = SkyLight.rows(plan.windowsToUnminimize.map(\.id)).map { Set($0.map(\.id)) }
            let existing = plan.windowsToUnminimize.filter { liveRows?.contains($0.id) != false }
            if !existing.isEmpty {
                if AXIsProcessTrusted() {
                    let grouped = Dictionary(grouping: existing, by: \.owner)
                    for (owner, windows) in grouped {
                        guard ProcessIdentity.of(owner.pid) == owner else { continue }
                        let failed = unminimize(windows: windows, pid: owner.pid)
                        restoredWindows += windows.count - failed.count
                        stillMinimizedWindows.formUnion(failed)
                    }
                } else {
                    recoveryLog.error("Accessibility not granted during recovery; \(existing.count) minimized windows left for the user to restore from the Dock")
                    stillMinimizedWindows.formUnion(existing)
                }
            }
        }

        let remaining = stillHiddenApps.count + stillMinimizedWindows.count
        if let kept = plan.remainingRecord(windowServer: windowServer, stillHiddenApps: stillHiddenApps,
                                           stillMinimizedWindows: stillMinimizedWindows) {
            file.publish(kept)
        } else {
            file.clear()
        }

        if remaining > 0 {
            recoveryLog.error("recovery incomplete: \(stillHiddenApps.count) apps still hidden, \(stillMinimizedWindows.count) windows still minimized")
            return .incomplete(remaining: remaining)
        }
        if !plan.sparedApps.isEmpty || !plan.sparedWindows.isEmpty {
            recoveryLog.notice("adopted \(plan.sparedApps.count) hidden apps and \(plan.sparedWindows.count) minimized windows; restored \(restoredApps) apps and \(restoredWindows) windows")
            return .adopted(keptApps: plan.sparedApps.count, keptWindows: plan.sparedWindows.count,
                            restoredApps: restoredApps, restoredWindows: restoredWindows)
        }
        recoveryLog.notice("restored \(restoredApps) hidden apps and \(restoredWindows) minimized windows")
        return .restored(apps: restoredApps, windows: restoredWindows)
    }

    enum AppState: Equatable {
        case gone
        case lookupFailed
        case running(hidden: Bool)
    }

    private static func unhide(apps: [ProcessIdentity]) -> (restored: Int, stillHidden: Set<ProcessIdentity>) {
        unhide(
            apps: apps,
            appState: { identity in
                guard ProcessIdentity.of(identity.pid) == identity else { return .gone }
                guard let app = runningApp(identity.pid) else { return .lookupFailed }
                if app.isTerminated { return .gone }
                return .running(hidden: app.isHidden)
            },
            unhide: { identity in
                _ = runningApp(identity.pid)?.unhide()
            },
            sleep: { interval in
                RunLoop.current.run(mode: .default, before: Date(timeIntervalSinceNow: interval / .seconds(1)))
            }
        )
    }

    /// Sends `unhide` to every live recorded app regardless of its current `isHidden` state so a
    /// pending hide on a stalled app is cancelled before it resumes, and keeps any live app whose
    /// LaunchServices lookup fails in `stillHidden` so the recovery record is never cleared early.
    static func unhide(
        apps: [ProcessIdentity],
        appState: (ProcessIdentity) -> AppState,
        unhide sendUnhide: (ProcessIdentity) -> Void,
        pollInterval: Duration = .milliseconds(5),
        timeout: Duration = .milliseconds(500),
        sleep: (Duration) -> Void = { _ in }
    ) -> (restored: Int, stillHidden: Set<ProcessIdentity>) {
        var pending: [ProcessIdentity] = []
        var unconfirmed: Set<ProcessIdentity> = []
        var restored = 0
        for identity in apps {
            switch appState(identity) {
            case .gone:
                continue
            case .lookupFailed:
                unconfirmed.insert(identity)
            case .running(let isHidden):
                sendUnhide(identity)
                if isHidden {
                    pending.append(identity)
                } else {
                    restored += 1
                }
            }
        }
        if !pending.isEmpty {
            let deadline = ContinuousClock.now + timeout
            while !pending.isEmpty {
                pending.removeAll { identity in
                    switch appState(identity) {
                    case .gone, .running(hidden: false):
                        restored += 1
                        return true
                    case .lookupFailed, .running(hidden: true):
                        return false
                    }
                }
                if pending.isEmpty || ContinuousClock.now >= deadline { break }
                sleep(pollInterval)
            }
            for identity in pending {
                recoveryLog.error("recovery could not confirm unhide of pid \(identity.pid)")
                unconfirmed.insert(identity)
            }
        }
        return (restored, unconfirmed)
    }

    private static func unminimize(windows: [RecoveryRecord.MinimizedWindow], pid: Int32) -> [RecoveryRecord.MinimizedWindow] {
        let appEl = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(appEl, 1.0)
        var ref: CFTypeRef?
        guard AXUIElementCopyAttributeValue(appEl, kAXWindowsAttribute as CFString, &ref) == .success,
              let elements = ref as? [AXUIElement] else {
            return windows
        }
        var byID: [UInt32: AXUIElement] = [:]
        for element in elements {
            var wid: UInt32 = 0
            if _AXUIElementGetWindow(element, &wid) == .success, wid != 0 { byID[wid] = element }
        }
        var failed: [RecoveryRecord.MinimizedWindow] = []
        var pending: [(window: RecoveryRecord.MinimizedWindow, element: AXUIElement)] = []
        for window in windows {
            guard let element = byID[window.id] else { continue }
            var minRef: CFTypeRef?
            let wasMin = AXUIElementCopyAttributeValue(element, kAXMinimizedAttribute as CFString, &minRef) == .success
                && (minRef as? Bool) == true
            guard wasMin else { continue }
            let err = AXUIElementSetAttributeValue(element, kAXMinimizedAttribute as CFString, kCFBooleanFalse)
            if err == .success {
                pending.append((window, element))
            } else {
                recoveryLog.error("recovery could not unminimize window \(window.id) (pid \(pid), err \(err.rawValue))")
                failed.append(window)
            }
        }
        let deadline = ContinuousClock.now + .milliseconds(600)
        while !pending.isEmpty {
            pending.removeAll { entry in
                var check: CFTypeRef?
                return AXUIElementCopyAttributeValue(entry.element, kAXMinimizedAttribute as CFString, &check) == .success
                    && (check as? Bool) == false
            }
            if pending.isEmpty || ContinuousClock.now >= deadline { break }
            RunLoop.current.run(mode: .default, before: Date(timeIntervalSinceNow: 0.005))
        }
        for entry in pending {
            recoveryLog.error("recovery could not confirm unminimize of window \(entry.window.id) (pid \(pid))")
            failed.append(entry.window)
        }
        return failed
    }
}
