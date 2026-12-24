# Hiding and recovery

## macOS 27.3+ Hybrid Hiding Backend

macOS 27.3 (`WindowManager.app`) disabled all `SLSBridged*Operation` calls for unentitled
processes (`bridgedOperationsDisabled`). Kosmos conceals hidden workspaces using public
macOS APIs only, planned deterministically by `ConcealLedger` in `KosmosCore`:

- **Whole-app hiding (`NSRunningApplication.hide()` / `.unhide()`):** Used when an app has
  managed windows on hidden workspaces, no managed windows wanted visible, no native
  fullscreen window, no dragged window, and no unmanaged visible Accessibility window on
  screen. Stops the app from drawing at 0 FPS with no corner parking.
- **Split-app minimization (`kAXMinimizedAttribute`):** Used when an app has windows on both
  shown and hidden workspaces (or has a fullscreen, lifted, or unmanaged visible AX window
  blocking whole-app hide). Only the hidden workspaces' windows are minimized; visible
  windows stay on screen.
- **Zero-flash `hidden -> split` transitions:** Pre-implementation probes on macOS 27.3.1
  confirmed `kAXMinimizedAttribute = true` succeeds while `app.isHidden == true` (10 to
  65 ms on Spotify and Teams) and survives `app.unhide()` intact (`AXMinimized == true`,
  `orderedIn == false`). `Hiding` minimizes still-hidden windows before calling
  `app.unhide()`.
- **Reveal -> Focus -> Conceal ordering:** On every workspace switch, `Hiding` reveals
  incoming apps and split windows first, waits for `FocusQueue` to activate the incoming
  window (or `EmptyWorkspaceWindow`), and then hides outgoing apps and minimizes outgoing
  split windows. This avoids macOS activating a random third app when hiding the frontmost
  app.
- **AX frame writes while concealed:** Probes on macOS 27.3.1 confirmed `kAXPositionAttribute`
  and `kAXSizeAttribute` writes land while `app.isHidden == true` and while
  `kAXMinimizedAttribute == true`, so `BatchOrder` continues to write frames before reveal.
- **Notification and order-change ownership:** `Hiding` owns its state on `@MainActor` and
  distinguishes Kosmos-initiated hides, unhides, minimizes, unminimizes, and order changes
  from user Cmd-H, Cmd-M, Cmd-Tab, Dock clicks, and native tab switches. User Cmd-Tab or
  Dock clicks on Kosmos-concealed targets switch to that window's workspace; unprompted
  background self-unhides are re-concealed and focus is reasserted.
- **Pending unconfirmed sends:** Once Kosmos sends `hide()` or `kAXMinimizedAttribute = true`,
  a slow app can take longer than the 500 ms confirmation wait before hiding. `Hiding`
  retains sent-but-unconfirmed hides and minimizes in pending state (still counted for
  ownership and still written to the v2 recovery record) until observed visible, revealed,
  closed, or exited.
- **Slide animations and bridged Spaces:** Slide animations are unavailable on macOS 27.3+
  (noted in the status menu when `animations = true`). All legacy `SLSBridged*Operation`
  helpers live strictly in probe-only `CKosmosSweep`, and `bin/lint` (`kosmos/no-bridged-spaces`)
  bans bridged Space symbols in all production targets.

### Batch Ordering and Frame Writes (`BatchOrder`)

- **Wait for incoming frame writes to land:** A batch that reveals a window waits until that
  window's pending frame write lands (both the worker's read-back and a WindowServer row
  show the frame), and every later batch waits behind it (`BatchOrder`). WindowServer can
  take the new frame before the worker's read-back arrives, so the controller checks the
  last WindowServer row when a read-back comes as well as checking at each change event. A
  concealed window's WindowServer row reports its real frame (with no off-screen offset),
  just as a shown window's does. A write no row confirms counts as landed 1 s after it was
  sent (the Accessibility timeout), checked by `BatchOrder.recheck`. The wait skips windows
  already shown and apps that are backed off; a plain switch whose hidden windows were
  already laid out goes immediately with no wait.
- **Entering windows:** When a revealed workspace takes in a window already on screen on
  the same display (such as `move-node-to-workspace --focus-follows-window` or a followed
  rule window), `Session.move` leaves it out of both `plan.show` and `plan.hide`, so it
  stays on screen, `BatchOrder.write` sends its frame write immediately, and
  `sendReadyBatches` does not wait for that write (`landing` counts only concealed or
  concealing windows). Ceiling: the entering window can land at its new tile over the old
  workspace before the rest of the workspace reveals, by the time any other incoming frame
  writes take to land plus the reveal (earlier bridged Spaces concealed it in a separate
  batch first; see [evidence/holding-space.md](evidence/holding-space.md)).
- **Defer outgoing writes:** Frame writes to windows a pending batch conceals wait until
  that batch completes so the reflow of the outgoing workspace lands concealed. A later
  switch that conceals a window again drops it from an earlier batch's landing wait so
  rapid switches do not stall behind stale writes.

### Recovery Record v2 and Handover (`KosmosRecovery`)

- **Shared memory-mapped record:** The record is a file of two 4 KiB slots mapped shared,
  with no fsync (page cache outlives Kosmos). Each publish writes the older slot with a
  CRC32 payload checksum and updates its generation last so a crash mid-publish leaves the
  prior slot intact.
- **v2 payload:** Stores `windowServer` (`ProcessIdentity`), `hiddenApps`
  (`ProcessIdentity`), and `minimizedWindows` (`WindowID` + `ProcessIdentity`), published
  before any hide or minimize call.
- **Guardian and crash recovery:** `kosmos-guardian` (which inherits Accessibility trust
  via `posix_spawn` and retains `AXIsProcessTrusted() == true` after reparenting to PID 1)
  watches Kosmos with `NOTE_EXIT`. On crash or plain quit, `Recovery.run` sends `unhide()`
  to every live recorded app (including stalled apps whose pending hide has not yet landed)
  and clears `kAXMinimizedAttribute` on live recorded split windows, keeping any live app
  whose lookup transiently failed in the record for retry. An incomplete recovery retries
  every 2 s for about 30 s (`Recovery.guardianExit`).
- **Flicker-free handover across restarts:** `kosmos handover [record version]` arms a quit
  requested within 5 s (`Handover`), which `script/install.sh` sends before `SIGTERM` with
  `KosmosRecordVersion` from the new build's Info.plist (`script/bundle.sh`; `SIGTERM`
  arrived 2, 6, and 7 ms after the arm across three installs, checked 2026-09-26).
  `Handover.arm` clears any earlier arm and refuses on bad arguments, when the given record
  version differs from `RecoveryRecord.version`, or before Kosmos manages windows (it does
  not check guardian readiness). Guardian readiness is checked at quit
  (`Handover.handsOver(at:guardianReady:)`): an armed quit hands over only while the
  guardian is still ready (writing `layout.json`, [tree-lifecycle.md](tree-lifecycle.md),
  and exiting with concealed apps and minimized windows left in place); otherwise quit runs
  recovery.
- **Guardian grace and adoption:** After Kosmos exits leaving a record, the old guardian
  waits up to 5 s (polling the lock file every 50 ms) for the new Kosmos to name itself by
  pid and start time once its own guardian reports ready (across three handover installs,
  the old guardian saw the new Kosmos named 371, 903, and 901 ms after the old one exited,
  checked 2026-09-26). On startup (`Controller.adopt`),
  the new Kosmos waits up to 1 s for its guardian, restores `layout.json`, adopts live
  recorded apps and minimized windows without unhiding them, and reconciles any unadmitted
  item within 5 s. [tla/Handover.tla](../tla/Handover.tla) models the handover protocol
  ([tla/README.md](../tla/README.md)).

### Peeking Concealed Windows (`kosmos peek`)

`kosmos peek <window id> -- <command>` temporarily reveals a concealed window past a
display edge around a command, such as an agent capture ([ipc.md](ipc.md) has the
protocol). For a window Kosmos does not conceal (on a shown workspace, unmanaged, or
unknown id), it answers at once and the command runs as it is. A concealed window's peek,
implemented in `Peeks` (`KosmosCore`) and `Controller+Peek.swift`:

- waits behind any other peek, and while a frame write of Kosmos's to the window is still
  landing, such as the write-back of an earlier peek (`Peeks.prepare`);
- refuses the peek (running the command without it) while a display change waits for its
  apply (0.5 s at most), so an edge chosen from stale displays cannot land on a new
  display;
- writes a frame past the display's right edge, else its left, with one column of points
  on the display, its top 40 points down, and no part on another display (`PeekEdge`)
  while the window is still concealed, waiting up to 1 s for a WindowServer row there
  (any other read-back ends the peek);
- marks `peeking.revealedWindow = peek.window` and calls `Hiding.apply`, which temporarily
  excludes that window from concealment demands (`Controller.concealDemands()`) and
  reveals it via `unhide()` or unminimize while keeping any sibling hidden windows of the
  same app minimized. Its change events remain ignored as a concealed window's
  ([geometry.md](geometry.md)) and `FrameLedger` tracks both writes as Kosmos's own;
- waits 160 ms (`Peeks.settle`, above the 74 to 118 ms medians and 156 ms maximum measured
  by `kosmos-probe peek`, checked 2026-10-05) for the app to draw, then lets the command run
  (up to the 10 s `Peeks.timeout`, over twenty times `CuaDriver`'s 458 ms `get_window_state`,
  checked 2026-10-05). Because a peek keeps only one column of points on screen, it
  supports captures only; pixel clicks require a shown workspace;
- when the command finishes or ends early (due to a workspace switch showing it, display
  relayout/reload/profile/wake, close, deselected tab, lock, sleep, display change, quit,
  client disconnect, or timeout), `Peeks.end` undoes only what the peek's phase and
  outcome require:
  - **Waiting (`.waiting`):** does nothing (`conceal: false, rest: nil`).
  - **Moving (`.moving`):** writes only the rest frame back (`conceal: false, rest: peek.rest`).
  - **Revealed (`.revealing`, `.settling`, `.running`):** `endPeek` clears
    `peeking.revealedWindow`, queues `BatchOrder.addSent(hide: [peek.window])`, calls
    `Hiding.apply` with focus-before-conceal to conceal it again, and writes its rest
    frame back via `PeekFrames` (owed until `sendWrites` hands it over unlocked). If a
    workspace switch now shows the window's workspace, `concealDemands()` wants it
    visible, so `Hiding.apply` leaves it revealed. The switch waits for that batch to
    finish and for the rest frame to be sent, but does not wait for the write to land
    because `sendReadyBatches` waits only for concealed windows (ceiling: the window can
    briefly show at the display edge until its write lands). Any newer relayout target for
    that window waits for the peek to end and replaces `rest`.
  - **Closed (`.closed`):** does nothing (`conceal: false, rest: nil`).
  - **Deselected tab (`.replaced`):** does not conceal the deselected tab again
    (`conceal: false`); if the peek had moved past `.waiting`, `PeekFrames.replaced`
    transfers the owed rest frame to the replacing tab so a floating tab group does not
    show at the display edge when its workspace later shows.
- A peek keys, raises, and focuses nothing, and moves neither the pointer nor a workspace.
  One notice-level line logs each (`peek of ...`).
- Ceilings: a quit or crash during a peek leaves the window at its edge frame, where
  recovery shows it with one column on screen until the next Kosmos lays it out. A click
  on the 1-point column during a peek hits the window.

## Pre-27.3 holding Space archive

Earlier bridged holding-Space mechanics, Space stripping, Mission Control probes, and
cover/`below` peek probe measurements are archived in
[evidence/holding-space.md](evidence/holding-space.md).
