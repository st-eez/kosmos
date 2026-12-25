import AppKit
import CKosmos
import KosmosCore
import os

extension Controller {
    func handle(_ event: Inventory.Event) {
        switch event {
        case .managedChange(let id, let pid, let managed):
            managedChanged(id, pid: pid, managed)
        case .report(let report):
            handle(report)
        case .appHidden(let pid, true, _):
            appHidden(pid)
        case .appHidden(let pid, false, let received):
            appUnhidden(pid, at: received)
        case .keptOrderedOut(let id, let orderedOut):
            keptOrderedOut(id, orderedOut: orderedOut)
        case .orderChange(let id, let pid, let orderedIn, let frame, let at):
            orderChanged(id, pid: pid, orderedIn, frame: frame, at: at)
            updateBorders()
        case .fullscreenChange(let id, let entered, let spaceChangeBegan):
            fullscreenChanged(id, entered, spaceChangeBegan: spaceChangeBegan)
        case .levelChange(let id, let raised):
            guard let plan = session.leveled(id, raised: raised) else { return }
            controllerLog.info("\(id) \(raised ? "floats, raised off level 0 by its app" : "tiles again, back at level 0", privacy: .public)")
            execute(plan)
        case .frameChange(let id, let old, let frame, let changedAt):
            let landed = ledger.seen(id, frame: frame)
            if landed { sendReadyBatches() }
            peekSaw(id, frame: frame)
            frameChanged(id, from: old, to: frame, changedAt: changedAt, landed: landed)
            updateBorders()
        case .reordered(let id):
            borderWindows.raise(id)
        case .minimumChange(let id, let minimum):
            execute(session.constrain(id, to: minimum))
        case .styleChange:
            updateBorders()
        }
    }

    private func managedChanged(_ id: WindowID, pid: pid_t, _ managed: Bool) {
        if managed {
            owner[id] = pid
            // A deselected tab waits as a hidden member. A tab selected before now, as a new
            // tab is, takes its group's place.
            switch tabs.admitting(id) {
            case .hidden: return
            case .takes(let old): if tabSwitched(from: old, to: id, frame: inventory.windows[id]?.frame) { return }
            case .own: break
            }
            place(id, pid: pid, .admitted)
        } else {
            unmanaged(id, pid: pid, at: .now)
        }
    }

    /// Perhaps a selected tab closed: its place waits for the next tab, or for the admission of
    /// a tab that claims it, decided again when each wait ends, as a look is (docs/tree-lifecycle.md).
    private func unmanaged(_ id: WindowID, pid: pid_t, at unmanagedAt: ContinuousClock.Instant) {
        guard !inventory.isManaged(id) else { return }
        if session.workspace(of: id) != nil,
           let wait = ClosedAndKept.hold(orderedOut: unmanagedAt, claimed: tabs.isClaimed(id),
                                         sibling: inventory.hasOrderedOutWindows(pid, besides: id),
                                         spacesChanged: nil, at: .now) {
            after(wait) { $0.unmanaged(id, pid: pid, at: unmanagedAt) }
            return
        }
        forget(id)
    }

    /// A tab dragged out of its group keeps out of its rule's workspace, and a window its app
    /// closed and kept opens again as a new window does (docs/tree-lifecycle.md).
    private enum Arrival { case admitted, detached, reopened }

    /// A window already minimized, in native fullscreen or hidden with its app waits parked,
    /// and a minimized or fullscreen one returns on its own, not when its app unhides. A
    /// reopened window opens as a new window does (docs/tree-lifecycle.md).
    private func place(_ id: WindowID, pid: pid_t, _ arrival: Arrival) {
        adoption.admitted(id, pid: pid)
        let app = inventory.appIdentity(pid)
        let rule = rules.first { $0.matches(appID: app.bundleID, appName: app.name, title: inventory.title(id)) }
        // A window there at launch joins the workspace of the display under it; a later one
        // joins the focused workspace, as in AeroSpace (docs/displays.md).
        let atLaunch = arrival != .reopened && inventory.wasThereAtLaunch(id)
        let center = atLaunch ? inventory.windows[id].map { CGPoint(x: $0.frame.midX, y: $0.frame.midY) } : nil
        let float = WindowRule.floats(rule, axIdentifier: inventory.axIdentifier(id), zoomButtonEnabled: inventory.zoomButtonEnabled(id))
        let floats = float != nil
        // A new window of an app an agent opened (`kosmos open`) or opened without user input
        // (`cua-driver launch_app`, scripts) goes to a free non-focused, non-fullscreen display
        // when one is shown, falling back to the hidden agent workspace (docs/displays.md).
        let saved = session.savedWorkspace(of: id)
        let fresh = arrival != .detached && !atLaunch && saved == nil
        let claim = fresh ? app.bundleID.flatMap { agentClaims[$0]?.running(at: .now) } : nil
        let claimed = claim?.takes(id, reopened: arrival == .reopened) == true
        let unprompted = fresh && !claimed && rule?.workspace == nil && userCause(of: pid, at: .now) == nil
        let agentTarget = (claimed || unprompted)
            ? session.agentTarget(preferring: claimed ? claim?.workspace : nil, busyDisplays: busyDisplays())
            : nil
        let ruleTarget = session.ruleWorkspace(
            for: id,
            rule: rule,
            siblings: windowsOfApp(pid),
            recent: recent
        )
        let workspace = arrival == .detached ? nil
            : claimed ? agentTarget
            : ruleTarget ?? agentTarget
        let minimum = inventory.windows[id]?.minimum ?? .zero
        let reason = ParkReason.atAdmission(
            fullscreen: inventory.fullscreen.contains(id),
            minimized: inventory.isMinimized(id) && !hiding.isWindowMinimized(id),
            appHidden: NSRunningApplication(processIdentifier: pid)?.isHidden == true && !hiding.isAppConcealed(pid)
        )
        let placedForAgent = claimed || unprompted
        let placed: Session.Plan? = arrival == .reopened
            ? session.reopen(id, to: workspace, floating: floats, minimum: minimum, parked: reason,
                             agentPlaced: placedForAgent)
            : session.add(id, to: workspace, at: center, floating: floats, minimum: minimum, parked: reason,
                          concealed: hiding.isConcealed(id, pid: pid), agentPlaced: placedForAgent)
        guard var plan = placed else { return }
        // Reopened, or out of a tab group, while its app holds it off level 0 (docs/tree.md).
        if inventory.windows[id].map({ $0.level != 0 }) == true, let raised = session.leveled(id, raised: true) {
            plan.frames[id] = nil
            plan.frames.merge(raised.frames) { $1 }
        }
        // A window there at launch, in the saved layout, reopened or out of a tab group has its
        // title already.
        if arrival == .admitted, !atLaunch, saved == nil, TitleWatch.watches(rules, appID: app.bundleID, appName: app.name) {
            watchTitle(id, pid: pid, rule: rule)
        }
        let floating = session.isFloating(id)
        if claimed, let bundleID = app.bundleID {
            agentClaims[bundleID]?.windows.append((id, .now))
            let dest = session.workspace(of: id) ?? Session.agent
            controllerLog.notice("\(id) of \(app.bundleID ?? "?", privacy: .public), opened by an agent, goes to workspace \(dest, privacy: .public)")
        } else if unprompted {
            let dest = session.workspace(of: id) ?? Session.agent
            controllerLog.notice("\(id) of \(app.bundleID ?? "?", privacy: .public), opened with no input of the user's, goes to workspace \(dest, privacy: .public)")
        } else if claim != nil {
            controllerLog.notice("\(id) of \(app.bundleID ?? "?", privacy: .public) was there before an agent's claim, so it stays out of it")
        }
        if let saved {
            controllerLog.info("\(id) back on \(saved, privacy: .public) as the saved layout had it\(floating ? ", floating" : "", privacy: .public)")
        } else {
            if let float, let frame = inventory.windows[id]?.frame {
                controllerLog.info("\(id) floats \(float.rawValue, privacy: .public) at its own frame, \(Int(frame.width))x\(Int(frame.height)) at \(Int(frame.minX)), \(Int(frame.minY))")
            }
            if !claimed, arrival != .detached,
               let ruleWorkspace = rule?.workspace, let ruleTarget, ruleTarget != ruleWorkspace,
               let dest = session.workspace(of: id), dest == ruleTarget {
                controllerLog.notice("""
                    \(id) of \(app.bundleID ?? "?", privacy: .public) follows its app to workspace \
                    \(dest, privacy: .public) instead of rule workspace \(ruleWorkspace, privacy: .public)
                    """)
            }
        }
        let (focus, bringsPointer) = intake.admit(id, atLaunch: atLaunch, at: .now, facts: reportFacts, reports: reports)
        if focus == .adopt { plan.frames.merge(session.adopt(id).frames) { $1 } }
        // A report that keyed the window before it had a place follows it in this plan's switch,
        // so its hidden workspace shows it without a conceal first (docs/focus.md).
        var action = intake.placed(id, facts: reportFacts, reports: &reports, misses: &misses)
        var movePointer = bringsPointer
        if case .follow(id, let followPointer) = action {
            touch(id)
            (plan, movePointer, action) = (session.follow(id), bringsPointer || followPointer, .none)
        }
        execute(plan, movePointer: movePointer, floatingCheck: floating)
        run(action)
    }

    /// Displays currently showing a native fullscreen Space or an untiled edge-to-edge fullscreen
    /// window, avoided when placing automated windows (docs/displays.md).
    func busyDisplays() -> Set<DisplayID> {
        var busy = fullscreenDisplays
        for (id, row) in inventory.windows where row.orderedIn && row.level == 0 && !isConcealed(id) && session.tile(of: id) == nil {
            guard let display = session.display(under: row.frame),
                  let monitor = session.monitors.first(where: { $0.id == display })
            else { continue }
            if row.frame.width >= monitor.frame.width - 2 && row.frame.height >= monitor.frame.height - 2 {
                busy.insert(display)
            }
        }
        return busy
    }

    /// Its app can retitle it into a rule on the title (docs/config.md).
    private func watchTitle(_ id: WindowID, pid: pid_t, rule: WindowRule?) {
        titleWatch.admitted(id, rule: rule, frame: inventory.windows[id]?.frame, at: .now)
        inventory.worker(pid)?.watchTitle(id)
        after(TitleWatch.bound) { controller in
            controller.titleWatch.end(id)
            controller.inventory.worker(pid)?.unwatchTitle(id)
        }
    }

    /// A rule on the title that only the new title matches applies now, as at admission. The
    /// pointer on the window goes with it, as a hotkey's `move` brings it (docs/config.md,
    /// docs/focus-follows-mouse.md).
    private func retitled(_ id: WindowID) {
        guard let pid = owner[id] else { return }
        let app = inventory.appIdentity(pid)
        let first = rules.first { $0.matches(appID: app.bundleID, appName: app.name, title: inventory.title(id)) }
        guard let (rule, watch) = titleWatch.retitled(id, rule: first, at: .now) else { return }
        let delay = (ContinuousClock.now - watch.admitted).milliseconds
        let title = rule.title ?? ""
        let float = WindowRule.floats(rule, axIdentifier: inventory.axIdentifier(id), zoomButtonEnabled: inventory.zoomButtonEnabled(id))
        let pointerOn = knownFrame(id).map { frame in CGEvent(source: nil).map { frame.contains($0.location) } ?? false } == true
        guard let plan = session.retitled(id, floating: float != nil, frame: watch.frame, to: rule.workspace) else {
            controllerLog.notice("\(id) takes the rule on its title '\(title, privacy: .public)' \(delay, format: .fixed(precision: 0)) ms after its admission, which changes nothing")
            return
        }
        let floating = session.isFloating(id)
        controllerLog.notice("""
            \(id) takes the rule on its title '\(title, privacy: .public)' \(delay, format: .fixed(precision: 0)) ms after its \
            admission: \(floating ? "floats" : "tiles", privacy: .public) on workspace \(self.session.workspace(of: id) ?? "?", privacy: .public)
            """)
        execute(plan, movePointer: session.focused == id && movesPointer(after: .retitled(pointerOnWindow: pointerOn)),
                floatingCheck: floating)
    }

    private func forget(_ id: WindowID) {
        peekGiveWay(id, .closed)
        peeking.frames.forget(id)
        titleWatch.end(id)
        owner[id] = nil
        recent.removeAll { $0 == id }
        tabs.forget(id)
        intake.forgetPlacedHidden([id])
        ledger.forget(id)
        tileRewrites.forget(id)
        hiding.forgetClosed(id)
        execute(session.remove(id))
    }

    /// A native fullscreen window is on a Space of its own, so it parks (docs/tree-lifecycle.md).
    private func fullscreenChanged(_ id: WindowID, _ entered: Bool, spaceChangeBegan: ContinuousClock.Instant) {
        if entered {
            execute(session.park([id], because: .fullscreen))
        } else if session.parkReason(of: id) == .fullscreen {
            // macOS restores the frame it had; write the tile's frame again all the same.
            ledger.forget(id)
            returned([id], follow: id, at: spaceChangeBegan)
        }
    }

    /// A window ordered in as another of its app with its frame leaves is a native tab
    /// switch. A hidden tab ordered in with no tab leaving is back a pairing window later. So
    /// is a window closed and kept while another window of its app is ordered in at its frame,
    /// as only that window's order-out can still pair, and otherwise it reopens now
    /// (docs/tree-lifecycle.md).
    private func orderChanged(_ id: WindowID, pid: pid_t, _ orderedIn: Bool, frame: CGRect, at: ContinuousClock.Instant) {
        // Ignore order changes caused by Kosmos's own app-hide or split-window minimize so two
        // same-app windows sharing a tile frame on different workspaces are never paired as tabs.
        if !hiding.ownsOrderChange(id, pid: pid, at: at),
           let change = tabSwitches.ordered(id, in: orderedIn, frame: frame, app: pid, at: at),
           tabSwitched(from: change.old, to: change.new, frame: frame) {
            return
        }
        let closed = session.parkReason(of: id) == .closedByApp
        guard orderedIn, tabs.hidden.contains(id) || closed else { return }
        // Ceiling: a window that waits and is no tab switch stays at its old place for the
        // pairing window, then moves to its tile (docs/tree-lifecycle.md).
        if closed, !inventory.hasOrderedInWindow(pid, at: frame, besides: id) {
            return reopen(id, pid: pid)
        }
        after(TabSwitches.window) { controller in
            guard controller.inventory.windows[id]?.orderedIn == true else { return }
            if controller.session.parkReason(of: id) == .closedByApp {
                controller.reopen(id, pid: pid)
            } else if controller.tabs.detached(id), let pid = controller.owner[id] {
                controller.place(id, pid: pid, .detached)
            }
        }
    }

    /// An ordered out window leaves concealed tracking, so a conceal from before it closed is
    /// cleared before the next batch.
    private func reopen(_ id: WindowID, pid: pid_t) {
        ledger.forget(id)
        hiding.forgetClosed(id)
        place(id, pid: pid, .reopened)
    }

    /// `new` takes the deselected tab's place with no reflow and no follow, once admitted
    /// (docs/tree-lifecycle.md). False when the deselected tab holds no place.
    private func tabSwitched(from deselected: WindowID, to new: WindowID, frame: CGRect?) -> Bool {
        let old: WindowID
        switch tabs.switched(from: deselected, to: new, admitted: owner[new] != nil,
                             placed: { self.session.workspace(of: $0) != nil },
                             sharesFrame: { frame != nil && self.inventory.windows[$0]?.frame == frame }) {
        case .none: return false
        case .pending:
            controllerLog.info("tab \(new) takes the place of \(deselected) once admitted")
            return true
        case .replace(let holder): old = holder
        }
        // Parked as closed and kept before the switch took effect, as when the new tab's
        // admission outlasted the claimed tab's wait. The replace's plan lays the place out.
        let parked = session.parkReason(of: old) == .closedByApp
        if parked { _ = session.unpark([old], follow: nil) }
        guard let plan = session.replace(old, with: new, minimum: inventory.windows[new]?.minimum ?? .zero) else { return false }
        controllerLog.info("tab \(new) replaces \(old)\(parked ? ", after \(old) parked as closed and kept" : "", privacy: .public)")
        tabs.replaced(old, with: new)
        // A deselected tab leaves every Space, and the tab selected lands on its ordinary
        // Space whatever was concealed (kosmos-probe tabs); the plan conceals it afresh.
        peekTabReplaced(old, by: new) {
            hiding.forgetClosed(old)
            hiding.forgetClosed(new)
            ledger.forget(new)
            intake.tabReplaced(old, with: new, concealing: plan.hide.contains(new))
            execute(plan)
        }
        // macOS can report the new tab key before it has a place: the user's or the app's
        // choice, whose key window before it, the deselected tab, did not depart (docs/tree-lifecycle.md).
        windowPlaced(new)
        return true
    }

    /// Parked, not removed: removing it would lose the place a tab switch gives the next tab,
    /// and the inventory would not admit it again while it stays managed (docs/tree-lifecycle.md).
    private func keptOrderedOut(_ id: WindowID, orderedOut: ContinuousClock.Instant) {
        guard !isConcealedOrConcealing(id),
              session.workspace(of: id) != nil, !session.isParked(id) || session.lifted.contains(id) else { return }
        if let wait = ClosedAndKept.hold(orderedOut: orderedOut, claimed: tabs.isClaimed(id),
                                         sibling: owner[id].map { inventory.hasOrderedOutWindows($0, besides: id) } ?? false,
                                         spacesChanged: inventory.spacesChangedAt, at: .now) {
            after(wait) { controller in
                if controller.inventory.isKeptOrderedOut(id) { controller.keptOrderedOut(id, orderedOut: orderedOut) }
            }
            return
        }
        controllerLog.info("\(id) closed and kept by its app: parked \((ContinuousClock.now - orderedOut).milliseconds, format: .fixed(precision: 3)) ms after it was seen ordered out")
        depart([id], because: .closedByApp, remaining: owner[id].map { inventory.otherWindows(of: $0, besides: id) } ?? [])
    }

    /// A command received after the return wins, and its focus is requested again, as macOS
    /// keyed the returning window (docs/tree-lifecycle.md; tla/Kosmos.tla, Rejoin). So is the focus after
    /// a return no input of the user's made, with `reassert`.
    private func returned(_ windows: [WindowID], follow: WindowID?, byUser: Bool = true, reassert: Bool = false,
                          at stamp: ContinuousClock.Instant) {
        let stale = reports.isStale(stamp)
        var plan = session.unpark(windows, follow: stale ? nil : follow)
        if stale || reassert { plan.focus = session.intent }
        // A Dock click or Command-Tab that brings it back picks it away from the pointer.
        execute(plan, movePointer: movesPointer(after: .returned(followed: follow != nil && !stale && byUser)))
    }

    /// When the key window left too and macOS has a window to key, the focus waits for its
    /// report of the next key window, up to the departure bound (tla/Kosmos.tla, Depart).
    private func depart(_ windows: [WindowID], because reason: ParkReason, remaining: [DepartureFocus.OtherWindow]? = nil) {
        let focusLeft = session.focused.map(windows.contains) == true
        execute(session.park(windows, because: reason))
        switch DepartureFocus.decide(focusLeft: focusLeft, key: key, departing: windows, left: inventory.leftScreen,
                                     remaining: remaining) {
        case .none:
            break
        case .now:
            requestFocus(session.intent)
        case .afterKeyReport:
            guard case .window(let keyWindow)? = key else { break }
            let number = intake.awaitNextKey(after: keyWindow)
            after(Inventory.departureBound) { controller in
                if controller.intake.boundEnds(number) { controller.requestFocus(controller.session.intent) }
            }
        }
    }

    /// A window the user drags parks too, where it stood. Kosmos's own hides are suppressed.
    private func appHidden(_ pid: pid_t) {
        guard !hiding.ownsHideEvent(pid) else { return }
        hiding.clearRecentUnhide(pid)
        let windows = owner.filter { id, app in
            app == pid && session.workspace(of: id) != nil && (!session.isParked(id) || session.lifted.contains(id))
        }.map(\.key)
        guard !windows.isEmpty else { return }
        depart(windows, because: .appHidden)
    }

    private func appUnhidden(_ pid: pid_t, at received: ContinuousClock.Instant) {
        guard !hiding.consumeUnhideEvent(pid, at: received) else { return }
        if hiding.isAppConcealed(pid) {
            handleExternalUnhideOfConcealedApp(pid, at: received)
            return
        }
        func hidden() -> [WindowID] { session.parked(because: .appHidden).filter { owner[$0] == pid } }
        guard !hidden().isEmpty else { return }
        Task {
            // An app that does not answer names no window, and the fallback is followed.
            let keyed = (await inventory.worker(pid)?.focusedWindow()).flatMap { $0 }
            let windows = hidden()
            // Hidden again while the worker answered: the windows wait for the next unhide.
            guard NSRunningApplication(processIdentifier: pid)?.isHidden != true, !windows.isEmpty else { return }
            // Read after the worker's answer, the latest point. Whether a Command-Tab fronts the
            // app before its unhide posts is unmeasured (docs/tree-lifecycle.md).
            let front = kosmos_front_pid() == pid
            let cause = front ? userCause(of: pid, at: received) : nil
            switch session.focusOnUnhide(windows, keyed: keyed, fallback: mostRecent(windows), front: front,
                                         byUser: cause != nil) {
            case .stays:
                returned(windows, follow: nil, at: received)
            case .follow(let window):
                returned(windows, follow: window, byUser: cause != nil, at: received)
            case .reassert:
                controllerLog.notice("\(self.appName(pid), privacy: .public) unhid with no key or click of the user's: the focus goes back")
                returned(windows, follow: nil, reassert: true, at: received)
            }
        }
    }

    /// Handles Cmd-Tab, Dock click, or unprompted self-unhide on an app Kosmos was hiding.
    private func handleExternalUnhideOfConcealedApp(_ pid: pid_t, at received: ContinuousClock.Instant) {
        hiding.markUserUnhid(pid)
        let managed = owner.filter { id, app in
            app == pid && session.workspace(of: id).map { !session.isShown($0) } == true && !session.isParked(id)
        }.map(\.key)
        guard !managed.isEmpty else {
            reconcileHiding()
            return
        }
        Task {
            let keyed = (await inventory.worker(pid)?.focusedWindow()).flatMap { $0 }
            guard NSRunningApplication(processIdentifier: pid)?.isHidden != true else { return }
            let front = kosmos_front_pid() == pid
            let cause = front ? userCause(of: pid, at: received) : nil
            let target: WindowID? = if let keyed, managed.contains(keyed) { keyed } else { mostRecent(managed) ?? managed.first }
            if cause != nil, !reports.isStale(received), let target {
                controllerLog.notice("\(self.appName(pid), privacy: .public) unhid by user (Cmd-Tab/Dock); following \(target)")
                touch(target)
                execute(session.follow(target), movePointer: movesPointer(after: .returned(followed: true)))
            } else {
                controllerLog.notice("\(self.appName(pid), privacy: .public) unhid without user input; re-hiding")
                reconcileHiding(focusFirst: true)
            }
        }
    }

    private func handle(_ report: AXReport) {
        switch report.kind {
        case .backgroundFocus(let id):
            backgroundFocusChanged(id, report: report)
        case .focusedWindowChanged(let id):
            focusedWindowChanged(id, report: report)
        case .minimized(let id, true):
            guard !hiding.ownsMinimizeEvent(id) else { return }
            hiding.clearRecentUnminimize(id)
            depart([id], because: .minimized)
        case .minimized(let id, false):
            guard !hiding.consumeUnminimizeEvent(id, at: report.received) else { return }
            let byUser = owner[id].map { userCause(of: $0, at: report.received) != nil } == true
            if hiding.isWindowMinimized(id) {
                hiding.markUserUnminimized(id)
                if byUser, !reports.isStale(report.received), session.workspace(of: id) != nil, !session.isParked(id) {
                    controllerLog.notice("window \(id) unminimized by user from Dock; following")
                    touch(id)
                    execute(session.follow(id), movePointer: movesPointer(after: .returned(followed: true)))
                } else {
                    controllerLog.notice("window \(id) unminimized without user input; re-minimizing")
                    reconcileHiding(focusFirst: true)
                }
                return
            }
            switch session.focusOnUnminimize(id, byUser: byUser) {
            case .stays:
                break
            case .follow(let window):
                returned([id], follow: window, byUser: byUser, at: report.received)
            case .reassert:
                returned([id], follow: nil, byUser: false, reassert: true, at: report.received)
            }
        case .frameApplied(let id, let target, let readBack):
            let asked = "asked \(Int(target.width))x\(Int(target.height)), kept \(Int(readBack.width))x\(Int(readBack.height))"
            // Concealed or on a hidden workspace, a window refused once at most, and its
            // retry waits for the reveal (docs/geometry.md). Ceiling: a window a failed batch
            // left concealed on a shown workspace is written every 100 ms while it refuses,
            // until a switch reveals it. Upgrade: writeTileAgain skips concealed windows, and
            // the switch that reveals them (needsResync) writes their tiles.
            if isConcealed(id) || session.workspace(of: id).map(session.isShown) != true {
                ledger.forgetLargerReadBack(id)
            }
            let fit = ledger.confirm(id, target: target, readBack: readBack, at: .now)
            if let retried = retries.removeValue(forKey: id) {
                let outcome = retried != target ? "superseded by a newer target" : fit == .took ? "landed" : "refused again"
                controllerLog.notice("\(id) retry \(outcome, privacy: .public): \(asked, privacy: .public)")
            }
            switch fit {
            case .took:
                break
            case .misplaced:
                controllerLog.notice("\(id) position refused: asked \(String(describing: target.origin), privacy: .public), kept \(String(describing: readBack.origin), privacy: .public)")
            case .refused:
                controllerLog.info("\(id) \(asked, privacy: .public); its tile is written again")
                retries[id] = target
                after(.milliseconds(100)) { $0.writeTileAgain(id) }
            case .minimum(let size):
                controllerLog.notice("minimum for \(id): \(asked, privacy: .public)")
                execute(session.setMinimum(id, size))
            }
            // WindowServer can take the frame before the read back comes (docs/hiding.md).
            if let row = inventory.windows[id] { ledger.seen(id, frame: row.frame) }
            if let since = tileRewrites.readBack(id, readBack, target: target) {
                let now = readBack.isSmaller(than: target) ? "still smaller" : "at its tile"
                controllerLog.notice("\(id) written again: \(asked, privacy: .public), \(now, privacy: .public) \((ContinuousClock.now - since).milliseconds, format: .fixed(precision: 1)) ms after it was seen smaller")
            }
            if fit == .took, let tile = rewritesTile(id, seen: readBack) { writeFrames([id: tile]) }
            peekAnswered(id, target: target, readBack: readBack)
            sendReadyBatches()
        case .framesDropped(let ids):
            // Forgotten, so their targets are not pending for good and the next writes are whole.
            for id in ids { ledger.forget(id) }
            sendReadyBatches()
        case .titleChanged(let id, _):
            retitled(id)
        case .windowCreated, .windowDestroyed, .answering:
            break
        }
    }

    /// A tiled window of a shown workspace seen smaller than its tile on an axis, with no write
    /// in flight and no press or drag on it, has its tile written again whole, 3 times in 5 s
    /// at most (docs/geometry.md). The tile, once the ledger forgot the window for that write.
    func rewritesTile(_ id: WindowID, seen frame: CGRect, since: ContinuousClock.Instant? = nil) -> CGRect? {
        let tile = session.tile(of: id)
        let busy = ledger.isWriting(id) || modifierDrag != nil || mouseMoved[id] != nil || session.lifted.contains(id)
            || leftButton.state(at: .now) != .up || UserInput.leftButtonDown
        let seen = "\(Int(frame.width))x\(Int(frame.height)) of \(Int(tile?.width ?? 0))x\(Int(tile?.height ?? 0))"
        switch tileRewrites.judge(id, seen: frame, tile: tile, busy: busy, at: .now, since: since) {
        case .none:
            return nil
        case .gaveUp:
            controllerLog.notice("""
                \(id) stayed smaller than its tile, \(seen, privacy: .public), after \(TileRewrites.limit) writes in \
                \(TileRewrites.span.components.seconds) s; written again once its tile changes
                """)
            return nil
        case .rewrite(let count):
            controllerLog.notice("\(id) seen smaller than its tile, \(seen, privacy: .public): written again, \(count) of \(TileRewrites.limit)")
            ledger.forget(id)
            return tile
        }
    }

    /// 100 ms after a first larger read back, as the window's next change event can come
    /// inside a live resize step still queued (docs/geometry.md).
    private func writeTileAgain(_ id: WindowID) {
        guard mouseMoved[id] == nil, let name = session.workspace(of: id), session.isShown(name) else {
            if retries.removeValue(forKey: id) != nil { controllerLog.notice("\(id) retry dropped: held by the mouse, hidden or gone") }
            return
        }
        writeFrames(session.frames(of: name))
        // With no write in flight, the window took its tile since, or has none.
        if retries[id] != nil, !ledger.isWriting(id) {
            retries[id] = nil
            controllerLog.notice("\(id) retry wrote nothing")
        }
    }
}
