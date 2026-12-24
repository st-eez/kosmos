# Focus execution paths

Companion to [focus.md](focus.md): focus queue execution (`FocusQueue`, `KeyRequest`),
private key records and `AXRaise`, floating-window overlap, kill switch, public fallback,
`Departures`, `EmptyWorkspaceWindow`, and deferred TLA+ model refinements.

- Skip activation when the target is already key, checked by the focus queue when the
  request runs: the target's app is the front process and its focused window, read on the
  app's worker, is the target. The key window last reported can be older than a request
  still in flight: after `workspace 2` then `workspace 1` in quick succession, a skip
  against it dropped the request for w1 before w3's report arrived, and w3's echo then
  left macOS keying w3 while Kosmos focused w1 (kosmos-hover's TLC counterexample;
  tla/Kosmos.tla, ExecFocus). The front process lookup takes 1.6 us, and only a request for
  the front app pays an AX read. A read with no answer stops a request for a window and is
  logged. The read and the raise go to the same app with the same timeout, so the app is
  not answering, and a record for a call that changes nothing would swallow a later click
  on the window: going ahead failed TLC's user configs, whose model assumes reads answer.
  The empty workspace's window, its display's (below), is key already when Kosmos is the
  front process and the window's last key change on the main actor said it became key.
- A private request for a window runs as the split model in tla/Kosmos.tla specifies it,
  one step per action (KosmosCore's KeyRequest: FocusStart, WorkerStart, WorkerRead,
  WorkerRaise, FocusDecide as `queueKeys`, WorkerPost). Each side records the echo,
  through the main queue, right before its own call that changes the key window, never at
  the request and never for the other side's call (tla/README.md, changes 16 and 18).
  The queue checks the generation, reads whether the target's app is front, hands the app's
  worker one job, and waits for it at most 30 ms. No measurement chose the 30 ms. When
  the wait runs out, the key record goes before the worker's job, the order the wait is
  for. Each wait logs its length at info level, and a notice when it runs out, so the log
  can size the wait, or show it is needed only while a job of the app is queued.
  - Inside the front app the key record changes nothing and only AXRaise, or the focus
    without a raise for a tile a floating window overlaps (below), keys a window, so the
    worker keys it and the queue posts no key record. The worker ends a stale request,
    and one whose front app already has the target focused; then, just before the raise,
    it records and raises if the request is current and the app is still front. The app
    stays front while it has no key window after its key window closed or minimized, and
    Kosmos reads the front process from WindowServer, so the worker raises there too
    (change 24).
  - For a background app the queue keys it, and nothing raises the window before the key
    record: a raise in a background app lands after anything that fronts the app
    meanwhile, and in TLC it keyed a stale window over a newer activation (change 19,
    `split-user-bgraise`). The app's job does nothing, and the queue waits on it only so
    its key record follows the app's queued activation reads. Unless the request went stale
    or the app came front meanwhile, the queue records and posts the key record, which
    activates the app with the named window but leaves it where it sits in its app's
    stacking order.
  - Then the app's worker raises the window, only while the app is front and the window is
    its focused window, so it never raises over a window the user chose since. Every
    private request for a background app's window gets this raise, whatever made it: a
    focus command, the focus after a switch, a move that follows its window, the next
    window after a departure, a reassert, or the pointer ([focus-follows-mouse.md](focus-follows-mouse.md)),
    unless a floating window overlaps its tile (below). The window then comes up over the
    windows it overlaps. The
    raise does not check that the request is current: with that check, a hover on the same
    window made the raise stale, the new request found the window key and raised nothing,
    and the window stayed behind its app's other windows (`FocusOnTop` failed
    `split-hover`; without the raise `split-user-nopostraise` fails it). The worker records
    the raise's echo just before it, since the raise keys the window again if the user
    keyed another window of the app first. Once the raise has returned and the worker has
    read the app's focused window, the main actor forgets the record if no report used it.
    Without the record `split-open-postraisenone` fails, and with a record kept until
    matched `split-open-postraisekept` does (changes 21 and 23). The ceiling: the worker's
    read can reach the app before the app handles the key record, and then finds the
    window it had focused before and skips the raise, and the window can stay behind its
    app's others. The spec reaches this once a key record keys the app's own window first,
    and exempts it (change 25, `lowTop`). Each skip is logged with whether the
    app was front and the window it had focused. The log stays until `kosmos-probe keying`
    runs its `record, then AXRaise while front and focused` order, which measures that
    read.
  - A tile that a shown floating window overlaps is keyed without a raise, so the tile
    takes the keyboard and the floating window stays on top, as Hyprland keeps floating
    windows over tiles. For another app no raise follows
    the key record, which alone keyed another app's window in 20 of 20 trials and put it on
    top in none ([overview.md, section 2](overview.md#2-what-the-fork-measured)). The main actor
    decides the overlap as it requests the focus, from frames it has: the tile's from the
    layout, and each floating window's from a write of Kosmos's still landing, else the
    inventory's last frame (`Session.floatingOverlaps`). Any overlap counts, so a tile in
    fullscreen stays under every floating window on its display. The queue logs each tile
    it keys without a raise. A click on the tile still brings it forward, as macOS
    does, and a floating window a tile buries comes back with `focus` in a direction
    ([tree.md](tree.md)) or Mission Control. The public path raises every window still.
    The spec lets a floating window overlap the window of any request (`FloatOver`): no
    raise follows its key record, the front app's window is keyed without a raise, and
    the window's app is exempt from `FocusOnTop` until one of its windows comes to its
    front, as without the raise `split-user-nopostraise` fails it.
  - Inside the front app, where AXRaise would bring the tile over the floating window, the
    worker runs yabai's focus without a raise in its place, its echo recorded just before
    (`kosmos_make_key_in_place`, AutoRaise.mm:204 under FOCUS_FIRST): an AppKit-defined
    record (type 0x0d) with 0x8a = 0x02 to the app's key window, as the worker just read
    it, 10 ms later one with 0x8a = 0x01 to the tile, then the private front and the key
    record. `kosmos-probe keying 20 in-place` keyed the target in 40 of 40 trials inside
    the front app, stacked under the key window and beside it, with the stacking order of
    the stub windows the same before and after each (checked 2026-10-02). The key record alone to
    a background app kept that order in 40 of 40 trials of the same run. The worker's thread
    sleeps the 10 ms. The kill switch guards the call, and it is no key record, so it
    counts toward no wrong window. Ceiling: an app with no key window, as after its key
    window closed, has nothing to start from, and the worker raises the tile; a probe of
    the records with no key window would settle it.
  - Only the raise after a key record has its record forgotten, once the raise is done, so
    no late answer can orphan any other call; `forgetRecord` otherwise serves only a call that
    fails.
  - Kosmos builds the model's RaiseKeys case, where AXRaise alone keys the target inside
    the front app ([overview.md, section 2](overview.md#2-what-the-fork-measured)). The model's WorkerKey step, for the other case, is left out.
    TLC checks the spec's full rule set, and no TLC run checks the part Kosmos builds
    (Deferred, below).
  - Recording when the request was made failed TLC's `user` config. The user clicked w2, and
    Kosmos requested w2 again. Before the queue ran that request, the user clicked w1 and
    then w2, the second click on w2 was taken for the queued request's echo, and Kosmos
    stayed on w1.
  - An expectation whose echo arrived while the session was locked is never consumed, since
    reports are not classified then, so a resync forgets every pending one.
- The focus queue never names a concealed window (tla/Kosmos.tla, ExecFocus). A request for
  a window Hiding held concealed when the request was made still supersedes older requests,
  and then keys nothing; the switch that reveals the window requests focus once its
  reveal completes. The concealment is read directly from `Hiding` on the main actor.
- When a newer command for another workspace is already queued, the older one lays out but
  doesn't focus.
- A switch that shows nothing and asks for no focus, as the conceal of a new window on a
  hidden workspace, an agent's on the agent workspace among them, requests none when its
  batch is done, so a key the user holds in a window Kosmos does not focus, as Finder's
  desktop after a click on another display's ([displays.md](displays.md)), stays with it.
  An older switch whose focus such a switch took over still gets its request. Before this,
  every `kosmos open` keyed the focused workspace's window once its conceal landed.
- Every focus request passes one gate: while macOS shows a native fullscreen window's
  Space, only a command requests focus. The Space counts as shown while its window is
  key, or a panel or dialog of its app that Kosmos does not manage. Parking the fullscreen
  window moved Kosmos's focus to a desktop window. Focusing the next one when that window
  closes or hides, or after an unhide conceals the app's other windows, would take the
  user out of fullscreen.
- Never front a window that just left the screen, before Kosmos heard of it: that would
  unminimize it or unhide its app. The window's departure then focuses its workspace's
  next window, or Kosmos's empty workspace window. A closed focus is replaced at once. A minimized or hidden one is
  replaced at once too, unless the key window macOS last reported left with it: then
  macOS's report of the next key window is still on its way and focuses. Focusing earlier
  could put Kosmos's echo between the departure and that report. When macOS keys no
  window, the departure focuses, and when no report comes within a second, as when an
  app keeps no key window after its last window minimizes, the departure focuses then.
  The second outlasts a minimize, whose next key window macOS reported 0.73 s after the
  minimize. A window keyed during the animation, by Kosmos or the user, is taken to leave
  macOS nothing to key when it ends (not measured; the departures probe asks). A click
  or Command-Tab during the animation reads as macOS's own key change, so Kosmos keeps
  its workspace.
  - A window its app closed and kept departs when Kosmos counts it closed
    ([tree-lifecycle.md](tree-lifecycle.md)). When its app has no other candidate window macOS could key, one
    ordered in and not minimized, the app stays front with no window and no report comes,
    so the departure focuses at once. Activity Monitor's only
    window, closed while key, got no report, and Helium became key 1.1 s after the window
    parked, when the second ran out. A concealed window
    counts as one macOS could key: it stays ordered in, and macOS keyed concealed windows
    (below). With such a window macOS keys it as the window closes, and the departure
    waits for that report as a minimize's does, up to the second. A window that closes
    and is destroyed has no such wait: its removal requests the next focus at once.
  - macOS fronted no other app when an app's last window closed. In live logs
    (checked 2026-09-25), seven closes of an app's only managed window while it was key,
    three of Activity Monitor's, one of Spotify's and three of Microsoft Teams', were
    followed by no report from any app for 1.2 to 2.1 s, until Kosmos's own request or
    the user's next command. The app stays front with no key window (tla/README.md, change
    24). One close is unexplained: 0.68 s after Claude's window closed,
    Finder came front with no key window, as a click on the desktop also
    makes it, and no debug log was kept.
- The private path has a kill switch with two triggers. Once off, it stays off across
  restarts until `kosmos reload-config`, and the status item names the cause.
  - A crash guard. A byte in a file mapped shared is set while any private call runs, on
    the focus queue or an app's worker, and cleared after the last, and a byte found set at
    launch turns the path off. The count of calls running sits behind a lock: a guarded
    call cost about 5.2 ns against 2 ns for the two stores alone (50 million calls each,
    uncontended, checked 2026-10-02), with no system call. A kill that lands inside the call turns
    the path off too.
  - Wrong windows. Only the private key record counts, which keys a background app's
    window; inside the front app the raise, or the focus without a raise, keys it. A
    request misses when its app reports another of its windows key, and neither an echo
    of any request nor a report of the requested window arrives first, before Kosmos's
    next request. A background report that
    consumes the echo leaves the count alone. A miss and a retry that misses too count as
    one miss. Five misses in a row turn the path off. On this Mac AXRaise and then the
    private sequence keyed the right window in 60 of 60 AutoRaise trials, 9 of them
    between two windows of the active app, so the miss rate is at most about 5% at 95%
    confidence, and five misses in a row at 5% come once in about 3 million runs. Those
    trials raised first and posted a down and up record pair. Kosmos's own sequence, the
    down record alone to a background app, keyed the named window in every trial ([overview.md, section 2](overview.md#2-what-the-fork-measured)).
    The public path chose the wrong window in 9 of 9 trials, so a false trip costs more
    than a few late wrong windows ([overview.md, section 3](overview.md#3-primitive-decisions);
    AutoRaise trials, checked 2026-09-08).
    A request with no report neither misses nor clears the count, so a record that changes
    nothing, as the record alone did inside the active app, goes uncounted.
- AXRaise runs on the app's worker, inside the front app, where it keys a window, and
  after the key record, which leaves another app's window where it sits in its app's
  stacking order ([overview.md, section 2](overview.md#2-what-the-fork-measured)). yabai and alt-tab raise after the record too. A hung app
  holds only its own worker.
- The worker waits for the app to perform the raise, for up to the 1 s timeout of every
  Accessibility call. A raise it stopped waiting for still lands when the app gets to it:
  in TLC it keyed a concealed window after a newer command, and Kosmos followed it there
  (tla/README.md, change 19, `split-user-timeout`). A raise that waits out the timeout
  counts as made, so its echo is still recognized, and its app is backed off
  ([geometry.md](geometry.md)). Only a raise the app refuses or fails at once is dropped.
  AXRaise took 0.30 to 1.02 ms at the median and 3.70 ms at most, in runs of 120 raises
  ([overview.md, section 2](overview.md#2-what-the-fork-measured)), and a
  three-day live log sample (checked 2026-09-26) had no raise that waited out the 5 s the worker allowed before,
  which held a hung app's worker, with its frame writes and reads, five times as long.
- While the path is off, and for a request whose SkyLight call fails, focus takes the
  public path on the app's worker: make the window the app's main window, raise it, then
  activate the app. Each step can wait out the timeout on a slow app, so each first checks
  that the request is still current: a request stale before its record does nothing, and
  one that goes stale after its record stops and keeps it for any report its steps cause.
  A background accessory app with no window, as Kosmos is, made another app the front
  process in 10 of 10 trials with each of `activate`, yielding and then
  `activate(from:)` itself, and `activate(from:)` the front app, and Finder in 10 of 10
  with each (`kosmos-probe keying`, checked 2026-09-24). An empty workspace has no public
  path: its window is Kosmos's own, and an accessory app that activated itself became the
  front process in 0 of 10 trials, as activate returned false. The app
  picks its key window, so the spec's assumption that the requested window becomes key no
  longer holds, and a wrong window is adopted like the user's choice. A public request's
  expectation ends at the first report from its app that is no echo, so a click on the
  requested window afterwards is the user's. Private requests keep theirs until matched
  (tla/README.md, change 6). The spec models exact keying only, so its TLC passes do not
  cover the public path. If the app keys the requested window late, after the user chose
  another of its windows, that late report reads as the user's and pulls focus back,
  change 6's bounce in the fallback alone.
- An empty workspace keys a window of Kosmos's own (EmptyWorkspaceWindow): 1 by 1 point at
  the bottom left corner of the display the workspace is on, borderless, clear and
  transparent, ignoring the mouse, on every Space, and out of the window cycle and Mission
  Control (`transient`). With displays that have separate Spaces, keying a window makes its
  display the active one, which takes the menu bar and the next new window. An app fronted
  with no window brought forward still keys its own last key window:
  `kosmos_front_without_windows` let a stub key its window in 10 of 10 trials, and a stub
  whose every window was concealed keyed one of them in 10 of 10 in each of four ways, kept
  in their ordinary Space or concealed exclusively, fronted by `activate` or by
  `kosmos_front_without_windows`. So Finder, or any app with a concealed window, cannot be
  the target: Kosmos would follow the concealed window it keys off the empty workspace on
  every switch. A background accessory app keyed an invisible window of its own by the
  private key record in 10 of 10 trials, from its own background thread and from another
  process (`kosmos-probe keying`, checked 2026-09-24).
  - Each display has a window of its own, made at its bottom left corner and never moved,
    as each display keeps its own border window ([borders.md](borders.md)). Moving one
    shared window to the empty workspace's display before each request raced AppKit's
    `setFrameOrigin` on the main actor against the focus queue posting the key record from
    its own thread, and the border hop showed AppKit's new frame reaching WindowServer after
    another thread's SkyLight call. Keyed at its old place, the window left the menu bar and
    the next new window on the display it came from. The focus queue also skipped the moved
    window as key already when it was key on the other display. At each display change,
    a display whose window is no longer at its corner gets a new window, created there, and
    the old one closes, so no move is left to land late. That covers a display whose frame
    changed, and a display that comes back: macOS moves an ordered in window off a display
    that goes, and the empty workspace windows stay ordered in, so a returning display's
    window is somewhere else by then and is replaced. Unmeasured: whether the order-in of a window made at a display change can
    reach WindowServer after the key record of the resync that follows in the same main
    actor turn.
  - Inside the front app the key record keys nothing
    ([overview.md, section 2](overview.md#2-what-the-fork-measured)), so while Kosmos is
    the front process with another of its windows key, as another display's empty
    workspace window, AppKit keys the window on the main actor, and the request records
    its echo just before. Unmeasured: whether AppKit's key change inside Kosmos moves the
    menu bar to the window's display as the key record does.
  - Kosmos is an accessory app, and the inventory tracks only regular apps' windows, so it
    never manages or conceals the window. The window becoming key is the key window report
    for an empty workspace, as Kosmos keeps no worker for itself; it names no window and
    is the echo of the request's record of no key window.
  - Kosmos has no main menu, and the window swallows every key and key equivalent, so
    typing on an empty workspace neither beeps nor reaches a menu command such as Quit.
    Hotkeys still fire: Carbon hotkeys are taken before the key reaches any window.
  - Another app fronted with no key window takes the keys and key equivalents instead. Live
    a click on the desktop of the left panel, which showed an empty
    workspace, fronted Finder, and Cmd-Q quit it; the report of no key window from Finder
    repeated the empty workspace's and went unnoticed. After a key press or a click in the
    last second such a report is the user's choice and stays, as is an app launched since
    the empty workspace window became key, which activates before its first window. The one
    exception is macOS's hide fallback right after Kosmos hides an outgoing regular app
    (`Hiding.concealFallbackStart`): because Kosmos is an accessory app, hiding the outgoing
    app causes macOS to auto-activate the next regular app in Z-order (such as Finder or a
    window on another display). During a conceal and for 200 ms after, any activation
    without a user press strictly after the conceal began (`OwnInput.Cause.isUserPressAfter`)
    is rejected and logged, and Kosmos keys the empty workspace window again. With neither
    user input nor a launch, macOS or the app fronted it, and Kosmos keys the empty workspace
    window again.
  - The kill switch guards the call like any private call, and a crash inside it turns the
    path off. The wrong window count judges only key records to other apps' windows, so
    that trigger leaves the empty workspace's window keyed privately. After a crash the
    empty workspace keys nothing and the previous window stays key, as there is no public
    path to Kosmos's own window.
  - AeroSpace does nothing on an empty workspace, so macOS keeps the outgoing window key
    while it is hidden and keystrokes reach it (`refresh.swift`, upstream at 39e51904). The
    aerospace-steez fork fronts Finder with `kCPSNoWindows` instead, following yabai (its
    commit 2031030b), which keys a Finder window whenever Finder has one.
- Open item: a focus request reads WindowServer on the main thread to skip a window that
  just left the screen (`leftScreen`). Right after a switch that read waits on
  WindowServer's Space transaction: 29 of about 290 busy main thread samples in 40
  switches (checked 2026-09-24). The focus queue could read it at FocusStart instead, off the
  main thread and closer to the key call. That changes RequestFocus and FocusStart in
  tla/Kosmos.tla, as the request would take a new generation even when the queue drops its
  target, so it waits for that change to the spec and a TLC run of it.
- Open item: a switch requested while a native fullscreen Space is on screen. The private
  path keys the target window but leaves the fullscreen Space on screen: fronting Ghostty
  left the display on Helium's fullscreen Space until a swipe 3.4 s later (WindowServer's
  SetManagedDisplayCurrentSpace log, checked 2026-09-24).
  AeroSpace focuses with the public `NSRunningApplication.activate` on one monitor, which
  lets the Dock switch to the Space that holds the window. The plan is that when the main
  display's current Space is not ordinary and the target is a window, the focus queue
  follows the private call with that public activation. An empty workspace would still
  leave the fullscreen Space on screen, as in AeroSpace. It waits for a probe with a real
  fullscreen Space, which takes over the screen.
- Deferred. The spec's split model makes these changes too (tla/README.md, changes 19 to
  24). Each answers a race TLC found, and none has been seen live, so Kosmos leaves them
  out until one is:
  - Held notifications (change 20, `HoldNotes`; `split-user-background-nohold`). A
    notification from an app Kosmos activated, received before that activation's read,
    waits for the read, and stands only if the read finds its window. Without it, a
    background app's own change whose callback runs after Kosmos's older request brought
    the app front is adopted, over the user's later Command-Tab. The live evidence: a
    window adopted just after Kosmos activated its app, one the user did not pick, with its
    notification logged before the app's activation read.
  - Removing only the matched record, with two rules that come with it (change 19): a
    notification of a key record's window only joins the record, and a notification that
    echoes a request no read waited on, as a raise inside the front app, requests the
    intent again when it names a window other than the intent. Kosmos builds the rest of
    change 19: an activation read matches its app's key record whatever window it reads,
    and a read's echo, or the named window's report after a read that waited, requests the
    intent again when it names a window other than the intent ([focus.md](focus.md)). Removing only the
    matched record alone leaves a record whose echo never comes, as when an app keeps its
    own key window, to swallow a later Command-Tab to its window. Kosmos drops the records
    before the matched one, so an earlier request's echo that arrives after a later one's
    reads as the user's choice. Kosmos also lets the notification of its own activation
    consume the record, so the activation read is a report of its own. The split configs
    found these races before change 19, and none keeps the old rules. The live evidence: on
    a fast sweep of the pointer across apps, focus going back to a window the pointer left,
    with that window's report logged after the echo of the later request.
  - An activation read of an app that lost the front that still stands when Kosmos
    recorded an activation after its stamp, or when the app had already lost the front to
    Kosmos's activation as the main actor noticed it (changes 19 and 20, `NoticeCheck`;
    `split-user-actcheck`, `split-user-notice-nocheck`). Kosmos ignores such a read, so
    a Command-Tab is lost when an older request of Kosmos's fronts another app before the
    read runs (Apps.activated). The live evidence: a Command-Tab that Kosmos did not
    follow, with a request of Kosmos's to another app just before.
  - Dropping the miss rule (change 21). The rule dates from the key record inside the
    front app, which keys nothing there ([overview.md, section 2](overview.md#2-what-the-fork-measured)): live, Kosmos fronted Ghostty for a
    window of workspace 1, Ghostty reported the window a switch had just concealed on
    workspace 3, and Kosmos followed it there. The worker's raise keys that window now.
    The activation read of a Command-Tab repeats the window its own notification just
    reported, so the rule takes it for a miss of an older request to that app, and the
    Command-Tab is lost (`split-user-missrule`). The spec drops the rule along with the
    rule that an activation read matches its app's key record whatever window it reads,
    which Kosmos now builds. A read of the app's own window leaves the key record waiting
    for the named window, and the miss rule clears it when the app reports its own window
    again; without the miss rule that record swallows the user's later report of the named
    window. The spec drops the held report's repeat check with the rule; Kosmos keeps it,
    so a newer Command-Tab to the window of an older held report is taken for that report,
    and lost when the grace finds the older one stale. The live evidence: a Command-Tab
    lost as a miss, with "focus request missed" logged for the window it reached, or lost
    at a grace's end.
  - Reports overtaken by a newer one (changes 19 to 21). A report stamped before the last
    report Kosmos adopted or followed is ignored, as is one stamped before a held report,
    which it would otherwise end and replace: the user clicked a window of one app, then of
    another, and the first app's report came last. It comes only with the rule above that a
    notification of Kosmos's key record only joins that record. Without it, one of the two
    reports of Kosmos's own activation is adopted and counts as the last report taken, and
    a Command-Tab of the user's whose notification arrives after it is dropped. The live
    evidence: a late older report adopted, as focus going back to a window the user left,
    with its report logged after the report of the window the user chose next, or a held
    report's log line "replaced by" naming a report stamped before it.
