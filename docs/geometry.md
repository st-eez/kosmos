# Geometry

For relayout and frame-capture benchmarks (`script/bench-relayout.sh`,
`script/bench-frames.sh`, `KosmosBench`), see [benchmarks.md](benchmarks.md).

- Layout compares each target with the last confirmed frame and the pending target.
  Unchanged windows get no write, and each window keeps only its newest target. A size a
  window kept for a target, as by rounding, counts as that target, and a target the window
  is back to while a write of another size is in flight goes whole. A write
  that goes to no worker, or that a worker drops for a window it has no element for,
  makes the ledger forget the window, so its target is not left pending and the next
  write is whole.
- When the size changes, write size, then position, then size again, since an app can
  clamp the size against the old position; otherwise write the position alone. A position
  write queued behind a frame write that has not run becomes a whole frame write, since it
  assumed that size had landed. Read the frame back once after each window's write, and
  report it at once; the writes a worker drops go in one report before it makes the rest.
  An app's writes run one after another, 7.6 ms each at the median and 186 ms at p99 in
  3,177 live writes (checked 2026-09-26), and a batch that reveals a window
  waits until its read back comes ([hiding.md](hiding.md)), so a read back reported after
  the app's last write waited for all of them.
- AppKit ignores a shrink that leaves a window's bottom within 25 pt of a display edge
  that another display adjoins, while the bottom is at or past that edge. A window moved
  at its old height from the built-in display up to the panel above it hangs past the
  panel's bottom edge, and the 10 pt gap puts its target's bottom in that zone. At y = 35
  on the 1080 pt panel above the built-in display (checked 2026-09-24), Activity Monitor
  and a probe window kept 1070 pt when asked for 1035. From a bottom at the edge,
  Activity Monitor ignored 1035 to 1025 and took 1020, and from 1020 it took 1035. The
  probe window showed no such zone at a bottom edge with no display below, nor at a right
  edge another display adjoins. So a window left more than 2 pt taller than a frame write
  asked is written again through a height 40 pt shorter, then the target's, and only a
  window still taller refused the height. In a three-day live log sample
  (checked 2026-09-26), 14 such writes occurred: 2 took the target, from 1045 and 1080 pt to 1035,
  and 12 were windows that hold their height, at 588, 1080 and 1084 pt.
- AppKit holds a window that grows onto another display to the old display's edge until
  its app has taken the move, 10 to 30 ms after the position write. Measured live
  (checked 2026-09-26), a Ghostty window moved from the built-in display up to the 1920 pt main panel above it
  was asked 1900 pt and kept 1718, its right edge on the built-in display's right edge at
  1728, and the ledger took that read back as the app's rounding.
  `kosmos-probe display-clamp` reproduced it with a window of its own, moved
  between the built-in display's tile, 1708 by 1070 pt at 10, 1117, and the panel's,
  1900 by 1035 pt at 10, 35, 10 trials each. The reads at once, 50 ms and 300 ms after
  the last call matched in every row, and the calls took 4 to 16 ms at the median:

  | Calls, in order | Up, as tiled | Up, 1 pt shorter | Up, 30 pt shorter | Down |
  |---|---|---|---|---|
  | size, position, size | 1718x1035, 0 of 10 | 1718x1034, 0 of 10 | 1718x1005, 0 of 10 | 10 of 10 |
  | position, size | 1718x1070, 0 of 10 | 1718x1070, 0 of 10 | 1718x1070, 0 of 10 | 10 of 10 |
  | position, size, position | 1718x1070, 0 of 10 | 1718x1070, 0 of 10 | 1718x1070, 0 of 10 | 10 of 10 |
  | size, position, size, read, size | 1718x1035, 0 of 10 | 1718x1034, 0 of 10 | 1718x1005, 0 of 10 | 10 of 10 |
  | size, position, size, read, size 40 pt shorter, size | 1718x1035, 0 of 10 | | | 10 of 10 |
  | size, position, size 40 pt shorter, size | 1718x1035, 0 of 10 | | | 10 of 10 |
  | size 40 pt shorter, position, size | 1718x1035, 0 of 10 | | | 10 of 10 |

  The 1 pt shorter target is AeroSpace's, which lays out each tile 1 pt short for
  displays stacked with a narrower one below (`layoutWorkspace` in its
  layoutRecursive.swift); the 30 pt shorter one puts the bottom out of the 25 pt zone
  above. Down ran as tiled, and 1 pt shorter for the first four orders. `AXFrame` is not
  settable (AXError -25205). The size written again after size, position, size, going up:

  | Size written again | Took the target |
  |---|---|
  | at once | 0 of 10 |
  | 5 ms later | 1 of 10, in two runs |
  | 10 ms later | 3 of 10, then 7 of 10 |
  | 20, 50 and 100 ms later | 10 of 10 |
  | every 2 ms while it reads back smaller | 10 of 10, the write 26 ms at the median and 41 at most, with 3 more sizes at the median and 5 at most |
  | with no pause while it reads back smaller | 10 of 10, the write 31 ms at the median and 37 at most, with 9 more sizes at the median and 43 at most |
  | alone, to a window its app placed on the panel 1718 pt wide | 10 of 10 at once |

  So no order lands in one pass. A frame write that moves the window to another display,
  as `Session.movesDisplay` judges from where WindowServer last had the window and the
  target, and reads back more than 2 pt smaller than the target on an axis, writes the
  size again every 2 ms while it reads back smaller, for up to 50 ms
  (`FrameLedger.writesSizeAgain`). The worker does so after the app's other writes of the
  same drain, so none of them waits, and the app has longer to take the move. It logs how many more sizes it wrote, the read back and the time, and a
  notice with the same when the window still reads back smaller at 50 ms. The ceiling:
  the app's worker starts retries for up to 50 ms for each such window, one after another, as when a
  display change moves several of the app's windows. The app's writes that come
  meanwhile wait, and so does a reveal that waits for them. The focus queue waits up to
  30 ms for the worker before it keys a window of the app while the app is in the
  background, and every focus request queued behind it waits too; with the app in front,
  its raise lands after the wait. A window its app holds smaller, by rounding its size
  down or by a maximum size, blocks the worker the whole 50 ms at each move to another
  display, and remembering each window that still read back smaller would spare it the
  next ones. A tiled window still smaller at 50 ms gets its tile written again at once, as
  any tiled window seen smaller than its tile does (below).
- `AXEnhancedUserInterface` can make an app animate frame writes itself. Measured live
  (checked 2026-10-20), Codex had this flag on and retained the old display origin or intermediate sizes after
  moves between a main panel and a lower MacBook to its right. Position retries within
  50 ms, together with size or before size, did not resolve it. With the flag temporarily
  off, the same installed build passed nine exact WindowServer geometry checks, including
  repeated crossings and a rapid reversal, while Kosmos animation stayed on.
  The worker reads the flag once per nonempty drain, turns it off only when it was on,
  and restores it after all writes and size recovery. Codex applies the flag while
  returning `notImplemented`; independent readback confirmed both changes. Restoration
  clears the obligation only after reading the flag on, regardless of setter status.
  An off or unreadable result retains the obligation and backs off. On the next answer, restoration runs before
  further frame writes, even when none remain queued. Unsupported and already-off flags
  are left alone. This matches the scope of
  [AeroSpace's frame-write animation suppression](https://github.com/nikitabobko/AeroSpace/blob/main/Sources/AppBundle/tree/MacApp.swift).
  Normal quit waits for each worker's current drain, stops later frame writes and
  retries any outstanding restoration before handing windows over or recovering them.
  The final restoration bypasses the worker's backoff, but still has the 1 s AX call
  timeout. A hung or refusing app can leave restoration unconfirmed; Kosmos logs that
  failure. Abrupt death has no restoration journal. Another accessibility client can
  enable the flag again (as Cua did in live testing). Crash recovery is out of
  scope unless that interruption proves disruptive in use.
  `script/check-app-worker.sh` compiles the production worker against an AX fixture and
  checks restoration after writes, unsupported and already-off flags, failed restoration
  with an empty queue, shutdown during a drain or backoff, and the quit hook through
  AppKit after a direct terminate, after SIGTERM, and after SIGTERM while a menu tracks.
  Kosmos answers a quit later, after main-actor work, which a block on the main queue
  holds off, so the SIGTERM handler starts the quit from the run loop, in its common
  modes so an open menu doesn't hold it. Started inside the handler, every quit by
  `script/install.sh` hung until killed (checked 2026-10-22). Native geometry remains
  a separate check. A remaining
  origin mismatch is classified as misplaced, never accepted or learned as a minimum.
  No new position retry or longer recovery deadline remains.
  `script/check-display-move.py --help` describes the repeatable native check. It requires
  an owned spare window on `agent`, enhanced UI already on, and two empty workspaces on
  adjacent displays. Supply their expected tiled frames. It checks geometry and restored
  enhanced UI after each move, then restores shown workspaces and focus and saves its
  evidence even on failure. Cleanup attempts each restoration independently. If Kosmos
  leaves enhanced UI off, `kosmos-probe eui-restore <pid>` turns it back on and checks the
  readback; needing this fallback still fails the test. It needs the debug probe build
  and `cua-driver`.
- Each window's minimum size comes first from WindowServer. The inventory's reads of
  window rows take the size WindowServer holds each window to
  (`SLSWindowIteratorGetConstraints`), and for a row at level 0 with no parent that holds
  no constraint at all, the one its package keeps (`SLSPackagesGetWindowConstraints`), as
  rift reads them (`constraints()` in src/sys/window_server.rs). `kosmos-probe
  constraints` (checked 2026-09-25) read a probe window's AppKit `minSize` exactly, and its
  `contentMinSize` as the frame size it makes. Of the 19 regular windows at the desk, 18
  held a constraint in the row, among them Helium's 785 by 588 pt, the width Kosmos had
  learned from its refusals, Activity Monitor's 740 by 384 and Discord's 800 by 500.
  - The minimums added nothing measurable to a read of 2 windows, 0.0132 and 0.0138 ms at
    the median with or without them in two runs, and 0.008 and 0.010 ms to a read of all
    50 windows, a sweep's, at 0.098 ms. A package read takes 0.0074 ms, so only a row
    Kosmos could manage takes one. Only the inventory's reads, off the main thread, take
    the minimums; all other `SkyLight.rows` callers (floating checks, adoption, recovery,
    focus checks) read rows without them.
  - Kosmos gives a window its minimum as it places it, from the row the inventory read,
    and again whenever a read shows another. A selected tab takes its own. A minimum
    WindowServer changes with no event for the window is seen at its next change.
  - On each axis a window's minimum is the larger of WindowServer's and one learned from
    refusals (below), which stay the fallback for an app that holds its size in its own
    code, where WindowServer reads 0. Where the minimums take effect is in
    [tree.md](tree.md).
- A window whose frame reads back more than 2 pt larger than a write's target on an axis
  refused the size. After its first refusal the target is written again whole 100 ms
  later, and only a second refusal of the target records the size kept as the window's
  minimum on that axis. Kosmos doesn't retry that size until the target changes. A first
  refusal can pass: `move-node-to-workspace` once sent a 1900 pt wide Preview
  window from the main panel to a hidden workspace on the left panel, shown 13 ms later.
  Its 945 pt target read back 1900, and an Accessibility write of 945 seconds later
  landed, so one refusal is no limit of the app's; recorded as a minimum, the width kept
  the window over its neighbour until Kosmos restarted. An app can also apply a live
  resize step queued before the button came up after Kosmos's write at the mouse up. The
  mouse up forgets the windows it sends back or drops from the ledger, refusals too, so
  that write's larger read back is a first refusal as well. The retry waits out the
  100 ms, since the window's next change event can come inside a queued live resize step
  or the display or Space change itself. A window the user holds again by then gets its
  tile at that press's mouse up. A refusal read back while the window is concealed or
  its workspace hidden says nothing of the app's limit either, as when it moves there,
  its hidden workspace is laid out again, the displays change, or its reveal has not
  landed yet, so it is a first refusal at most. A window on a hidden workspace gets no
  retry, and showing the workspace forgets its refusal, so the write that shows the
  window, sent before the reveal, is a first attempt, retried until the reveal lands. A
  window a failed batch left concealed on a shown workspace is written every 100 ms while
  it refuses, until a switch reveals it. The upgrade: the retry skips a concealed window,
  and the switch that reveals it after the failed batch writes its tile. A window moved on screen to another display, by
  `move-node-to-workspace --focus-follows-window` or `move-node-to-monitor`, is neither
  concealed nor revealed, so only the 100 ms retry keeps a size it ignores during the
  move from counting. One that ignores the retry too records a minimum, until it is
  seen smaller.
  - No measurement shows the retry landing. In a three-day live log sample
    (checked 2026-09-26), 82 retries ran: 29 ended in a minimum a median of 109 ms after the retry was
    scheduled, 47 in a refusal of a newer target, as in a resize burst, and 6 in
    neither, and a retry that landed logged nothing. Since racereveal holds a write until
    its window's conceal lands, and the worker writes a size again after a move to
    another display (above), no probe has shown a shrink ignored. Each retry now logs how
    it went at notice level, as `<id> retry` then `landed`, `refused again` or
    `superseded by a newer target` at the next read back of the window, `dropped` when
    the mouse holds the window, its workspace is hidden or it is gone, or `wrote nothing`
    when the window took its tile before the retry or has none. The `left mouse up` line
    names the windows each mouse up sends back.
  - The retry goes once a week of use logs no `retry landed` line. The first refusal
    then records the minimum, and `writeTileAgain`, the ledger's `refusedLarger` and
    `forgetLargerReadBack`, the two exemptions for concealed and hidden windows and the
    10 Hz write loop above go with it. If only windows that a mouse up sent back land,
    the retry stays for those windows alone, in the mouse up's path.
- A window seen smaller than its minimum on an axis, by more than 2 pt, with no write of
  Kosmos's in flight, as when the user or its app resized it, loses the minimum on that
  axis. Its workspace is laid out again then, or at the mouse up during a press.
- A tiled window of a shown workspace that a read back or a change shows more than 2 pt
  smaller than its tile on an axis, with no write in flight, the left button up and no
  press or modifier drag on it, gets its tile written again whole at once
  (`TileRewrites`). Measured live (checked 2026-10-06), Alarm.com's Safari web app shrank its own window to 480
  pt wide about 200 ms after its tile landed, and Helium kept its old width past the 50 ms
  of size writes after a move to another display (above). A reveal judges each window it
  shows by where its row or newest write has it, since the ledger takes a size kept
  smaller while hidden for rounding and would skip the write. A window seen below its
  minimum loses it first, and the relayout's write goes in place of the rewrite.
  - After 3 rewrites in 5 s the log has one notice, `<id> stayed smaller than its tile`,
    and the window keeps its size until its tile changes, since a window its app holds
    smaller, by a maximum size or by rounding to a cell, would be written without end.
    Each rewrite logs `seen smaller than its tile`, and its read back how many ms after the
    window was first seen smaller it came.
  - A floating window keeps the size its app gives it, and one larger than its tile
    follows the refusals above.
  - The ceilings: a window its app holds smaller costs 3 more writes at each new tile, a
    reveal of it waits for them, and after a move to another display each can take the
    worker's 50 ms of size writes. A change applied once a press has begun, or a read back
    that comes during any press, is left smaller until the window's next change.
- WindowServer reports each move and resize as a change event (`WindowServerEvent.changed`
  lists its ids), and the inventory reads the window's frame again. A frame it reads for
  a tiled or floating window of a shown workspace while no write of Kosmos's is in flight
  replaces the confirmed one, and a size other than the one the window kept at a refusal
  ends that refusal, so the next layout writes the target again, as a first attempt. A
  concealed, hidden or parked window's change replaces the confirmed frame too, and does
  nothing else, so the write that shows the window compares with the frame it has. Its row
  gives that frame, as a shown window's does ([hiding.md](hiding.md)). Left out, an app's
  resize while its window was concealed made the reveal skip the window's write as done,
  and it showed at the app's size until its tile changed.
- A tiled window the user resizes by its edges, as a change event reports it while the
  left button is down, goes back to its tile when the button comes up, which an `NSEvent`
  global monitor hears, as AeroSpace's GlobalObserver does. Omarchy leaves Hyprland's
  `resize_on_border` off, so a tile's edges resize nothing there, and macOS gives Kosmos
  no way to stop such a resize. So does a tiled window moved while another window is
  key, as by a Command drag, or moved less than a lift takes ([displays.md](displays.md)). The ledger
  forgets the window first, so it gets a whole frame write. A lock or a resync forgets the
  presses and the windows they moved, and the resync lays those windows out, so a press
  that spans a resync loses its snap-back: its later changes count as made with the button
  up, and the window keeps what the rest of the press gives it. That is rare, and accepted.
  The resize command and the right button's modifier drag size tiles past their minimums,
  and floating windows down to theirs ([tree.md](tree.md)). A floating window keeps the
  size the user gives it by its edges.
- The inventory applies a change event after reading the window's row off the main thread
  ([inventory.md](inventory.md)), by which time Kosmos's write may be confirmed and the button up. So
  Kosmos judges the change as of its arrival. It is a write's when it came before the
  write's read back confirmed it, even after a mouse up made the ledger forget the window,
  or when it shows the frame the newest write read back, as WindowServer takes that frame
  about 9 ms after the worker reports the read back. It is the user's when it came during
  a press, from the left button's down to its up as `NSEvent` global monitors hear them. A
  mouse down off every display is left out,
  since the focus path's key record ([overview.md, section 3](overview.md#3-primitive-decisions)) is a mouse down far off every display with
  no mouse up, and a lock or a resync forgets the presses. A mouse up can come between a
  change and its apply, and it sends back or drops only the windows the press had moved by
  then, each with a write the change counts as. So a tiled window changed in a press that
  has ended by the time the change applies goes back to its tile, as the mouse up would
  have sent it. Only the last press that ended is kept, so a change from the press before
  it reads as one with the button up; keeping the presses back to the oldest change
  waiting to apply would cover it. Judged as it applied, the late echo of a hotkey's
  write to the window the user holds the button in would lift it. A change that came
  before a write was sent counts as the write's too; recording when each write was sent
  would tell them apart. The write's change still records its row when it differs from
  the frame confirmed: the row applies after the confirm and can hold the app's next step,
  as of a live resize, whose own event then finds no difference. The pointer for the
  resize border check is read as the change applies. `FrameLedger.change` tells a write's
  change from the user's.
- Every AX call times out after 1 s, set once for the whole process, so elements copied
  out of an app's attributes, which do not take their app element's timeout (as paneru
  found), are covered too. Reads use the same 1 s. Each app's calls run
  on its own worker, so a slow read delays only that app, and a read cut off at 50 ms would
  leave its window unknown.
- A call that waited out at least half the timeout backs its app off. The worker then makes
  no call to the app, keeps only the newest frame target of each window, and asks for the
  app's role with a 50 ms timeout every 0.5 s. When the app answers, the worker tracks the
  windows created meanwhile and writes the held frames. It stops asking and reports that
  the app answers only if none of those calls timed out, and the inventory then reads the
  facts it could not read before. A launching app fails fast and is left to the launch
  retries.
- A worker that starts, or whose app answers again, reports the app's focused window after
  `answering`. A focus change the worker could not read is lost otherwise: one during the
  backoff, as a Command-Tab to the app, and one before the observer was registered, as a
  launching app's first window, whose activation read got no answer while the app
  launched (focus.md). The app can leave the front while the worker reads, so the report
  is a key window report only when the app is front after the read, and a background one
  otherwise, as for an activation read. A worker answers no read of a window's facts
  before it starts, and the inventory admits a window only once it has them, so the report
  comes before the admission of the window it names. Read before the start, between two
  launch retries, the facts let Kosmos admit a launching app's window and conceal it on a
  rule's hidden workspace before the report said the app had keyed it. The ceiling: an app
  that answers reads but refuses the observer's registration, or whose window list read
  fails, has none of its windows managed, where before it was managed without
  notifications. None has been seen; the log after the launch retries names the failing
  step.
