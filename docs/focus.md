# Focus

- There is one current focus intent, identified by a focus generation. A switch has its own
  generation, so a focus change adopted during a switch leaves the switch to finish.
- Every report names the key window, the front app's focused window. A key change inside
  an app is reported by the app's focused window notification, and an app that came front
  also by its activation read: the main actor notices and stamps the activation, and the
  app's worker reads the app's focused window. A notification is stamped, and checked
  against the front process, in its callback on an observer thread that never waits
  behind the worker's calls into the app. Checked when the worker got to it, a click inside
  the front app that raced Kosmos's activation of another app was dropped (tla/README.md,
  change 19, `split-user-latenote`). The callback still runs some time after the change,
  and Kosmos can key or hide windows in between (change 20). An activation read is checked
  against the front process on the main actor, once the worker's read returns. Hotkeys and
  socket commands are stamped on receipt.
- Reports are classified in order:
  - An echo is a report of a requested window received after the request. Matching the
    app alone would take a Command-Tab to another window of that app for an echo. Records
    requested before the matched one go with it, so a record whose echo never comes goes
    once a later request's echo comes.
  - The activation read of an app Kosmos key-recorded is that key record's echo whatever
    window it reads (tla/README.md, change 25). The key record can activate the app with
    its last key window, and the app keys the named window a moment later, so the read can
    find the last key window. Live on 2026-09-24 at 23:56, with Activity Monitor front, the
    pointer entered Preview's window 100924, Preview reported 99816, 100924 and 99816
    within about 40 ms, and Kosmos adopted 99816, its main window, and keyed it. On
    2026-09-25, after alt-1 key-recorded Ghostty's window on workspace 1, Ghostty's first
    report was its last key window, concealed on workspace 5, and the grace followed it
    there. A read of another window leaves the record for the named window's report, and
    the kill switch counts it as a wrong window until that report comes. After a report
    from the app that was no echo, as the user's click on another of its windows, the read
    finds that window and consumes the record. When a read that consumes its record, or the
    named window's report after a read that waited, names a window other than the intent,
    it landed after a newer intent, and Kosmos requests the intent again, for a report of
    an app no longer front too. A key record whose read never comes, as when the app came
    front before the record was posted or did not answer, would take a later activation of
    the app, as a Command-Tab seconds later, for its echo, so the read matches the record
    whatever window it reads only within 1 s. Past that it matches as a notification does.
    The spec has no time, and leaves the bound out. The log names each activation read in
    its debug line for the report. Two ceilings. If the app never keys the named window,
    its last key window stays key under a focus intent on the named window, and the record
    takes a later report of the named window for its echo, until a later request's echo or
    a miss clears it; the spec's apps always key it, and a timer, as a departure has, would
    drop the record and request the intent again. The spec lets an app key its last key
    window first only while that is still its focused window, so the first key sends no
    notification. After a raise in the background the two differ, and no probe has shown
    which window the app keys first then. If it is the last key window, its notification is
    adopted as the user's change on a shown workspace. On a hidden one it is held and the
    named window's report replaces it (below), unless no window was key before it, as on an
    empty workspace, and then Kosmos follows it at once. A probe that raises a window of a
    background app and then key-records another would settle it.
  - A report from an app that is not the front process, at the notification's callback or
    once the activation read returns, consumes an echo it matches and is otherwise
    ignored: background apps report windows they open, and a raise in a background app
    reports a focus change. Such a report is never the key window Kosmos last heard of
    (change 17).
  - A click or Command-Tab received before the latest command is stale. The command wins,
    and its focus is requested again.
  - A window on a workspace that a display shows becomes the focus intent, and its
    display becomes the focused one ([displays.md](displays.md)). It is requested again, in case an
    older request of Kosmos's landed after the user's change.
  - The user reaches a window that was hidden when it became key with Command-Tab, or by
    opening that window, as `open` on a document, an app's Window menu or the Dock's window
    list do. Kosmos follows it to its workspace, whether a notification or an activation
    read reports it: a window opened inside the front app has only its notification
    (tla/README.md, change 22, `split-open-readfollows`). An agent, a script or `open -a`
    reaches one too, and Kosmos follows only a report the user's own input made (below). Whether the window
    was hidden is judged at the report's stamp: `Hiding` records when it starts each
    window's conceal and reveal (`ConcealHistory`), because a switch can reveal or conceal the window before
    the report is classified (change 19). Only each window's last change is kept: a report
    is classified within milliseconds of its stamp. That excludes the report right
    after the key window left, when it closed or minimized or its app hid. macOS then keys
    another window itself, sometimes a concealed one, and Kosmos keeps its workspace and
    focuses it again. The window key before the report left the screen within the last second if
    WindowServer ordered it out or destroyed it, Accessibility reported it minimized, or
    NSWorkspace reported its app hidden. The window key before a report is the one Kosmos
    last heard of, unless the report repeats that window, as an activation read after its
    app's notification of the same change does. Then it is the window before that one:
    otherwise the read follows the re-key the notification declined (tla/README.md,
    change 24).
  - A window the front app keyed before Kosmos admitted it, as a launching app keys its
    first window, is the user's choice too when his input opened it (below), and its report
    waits for the window's place (`AdmissionFocus`). So does the key report of a window closed and kept, which takes a
    place as a new window when its app opens it again ([tree.md](tree.md)). The wait ends
    at a report that would end a held report (below), of another placed window and not
    Kosmos's echo, at another window's report with no place, which replaces it, and at a
    report from another app that is not Kosmos's echo, the user's later choice: a
    Command-Tab to an app with no windows or a click on the desktop reports no key window,
    and an unminimized window is key as it returns. Kosmos's echo, and the app's own report
    of no key window or of a parked window, leave the wait. On a shown workspace the window
    becomes the focus. On a hidden one, which only a rule names for a new window, the
    report is decided as one of a concealed window whose key window before it stayed, since
    an app keys a window it opens, and Kosmos follows it there (displays.md). A report that
    comes after the admission and before the window's conceal completes is followed the
    same way. After that, Kosmos requests its focus intent again, and a later report is one
    of a concealed window, held for the grace and followed as a Command-Tab is. A command
    received after the report wins, as over a Command-Tab. Kosmos follows no window parked
    at admission or admitted while the session is locked. On 2026-09-25 at 10:25:31 Steve
    launched Chrome from workspace 8, and a rule put its first window on workspace 4, which
    no display showed. The log has no key window report from Chrome, and Accessibility
    answered for the window 854 ms after WindowServer made it a candidate, within the
    launch retries: Chrome keyed the window before its worker's observer was registered,
    and its activation read got no answer while it launched. Kosmos concealed the window,
    keyed Claude on workspace 8 again, and Steve pressed alt-4 himself. A worker now
    reports its app's focused window when it starts, before any of the app's windows is
    admitted (geometry.md). KosmosCore's tests replay the waiting report through the
    admission and its follow (`KeyReportIntake`), and cover `AdmissionFocus` and the
    classification. The Controller decides the report before the admission's plan runs, and
    a follow joins that plan, so one switch shows the rule's workspace with the window
    never concealed. Before this, the plan concealed the window where its app opened it,
    and the follow's switch revealed it there before its write moved it. No test covers
    that order, the worker's report at its start or its refusal of window reads before it:
    they are in KosmosApp, which has no test target.
  - macOS can key the next app before WindowServer orders a hidden app's windows out, so a
    report that would follow waits 100 ms, then is decided by what Kosmos knows of the
    window key before it. A report of another window that is not Kosmos's echo replaces it.
    A report that repeats its window leaves it held and consumes the echo it matches. After
    a key record's first key is held, if its read comes next, it repeats the held window
    and consumes the record, and the named window's report is no echo and replaces it. If
    the named window's report comes first, it is the record's echo and leaves the hold, and
    the read of that window after it is a report of its own and replaces it. A held report
    whose grace ends while the session is locked is dropped, as the resync after the unlock
    requests the intent again. Every held report logs its outcome. From September 24 to
    26, 2026, 4 held reports found the key window before them left, its evidence 2, 23, 43
    and 70 ms after the held report, and 183 found it stayed, each followed about 105 ms
    late (live log). A Command-Tab after that
    report follows as usual, 100 ms late. This happened live: Command-H on the only window
    of workspace 2 took Kosmos to workspace 1, where macOS keyed Ghostty. From 6f54cda to
    change 26 Kosmos also dropped a held report whose window was no longer the key window
    it last heard of when the grace ended, for Ghostty's first key after alt-1 (above). The
    drop lost a Command-Tab whose report came before the echo of an older request of
    Kosmos's (tla/README.md, change 26, `split-user-helddrop`).
  - A report that repeats the key window Kosmos last heard of, while a request of Kosmos's
    to another window of that app awaits its echo, is a miss of that request, not the
    user's choice: the app kept its key window, or keyed another one itself before
    reporting the requested one. The missed request, the oldest to the app as the focus
    queue runs requests in order, never comes back, so it leaves the expected echoes.
    Kosmos requests the focus again, once for each requested window; if that misses too,
    it leaves the key window where macOS put it. A report that echoes a request is no
    miss: an app can report the window again after the raise that follows its key record
    (below). A report that repeats the held window leaves the hold standing.
  - A visible window of a workspace that no display shows is key only during a switch:
    macOS re-keyed after a hide, or the user clicked or Command-Tabbed to a window about to be
    concealed. The switch wins, and its focus is requested again. After a batch fails,
    recovery shows every workspace's windows until a switch conceals them again. A
    click on one is then the user's, and Kosmos follows it as it follows a Command-Tab.
- Kosmos follows a report into a hidden workspace only when the user's own input made it.
  Windows that agents, scripts, `open -a` or computer use open never switch a display
  (Steve's decision, [backlog.md](backlog.md)). Over any other report it would follow,
  Kosmos keeps its workspaces and requests its intent again, so no key goes to the
  concealed window macOS keyed, and the log says `came with no key or click of the
  user's`. Such a report brings no pointer ([focus-follows-mouse.md](focus-follows-mouse.md)),
  and neither does an unhide no input of the user's made ([tree.md](tree.md)). On a shown
  workspace of another display than Steve's focused display, a key report with no input of
  the user's gives the focus back to the active display as well, so automated windows opened
  on a free side monitor never pull typing off the focused monitor; on the focused display
  itself, a window an app keys still takes focus so computer use can act on the screen Steve
  is working on. Kosmos's own commands, hotkeys and hover focus switch and
  focus directly and pass no such test. The spec's `agent` configs check it (tla/README.md,
  change 27).
  - The input comes from a listen-only tap at the annotated session location
    (KosmosApp's `InputTap`), on its own thread, for key downs, modifier changes and left
    and right mouse downs. WindowServer fills in each event's source process
    (`eventSourceUnixProcessID`) and the process it goes to (`eventTargetUnixProcessID`).
    A listen-only tap for keys needs Input Monitoring, so Kosmos makes the tap only with
    that grant and never asks for it here. Without the tap, or before it hears anything,
    every change counts as the user's, as before (`OwnInput.Cause.unheard`).
  - `kosmos-probe input-source 90` sampled Steve's input on 2026-10-02 while he clicked,
    typed and used Command-Tab. Of 222 events, every key down of his (72 to
    ChatGPT, 64 to Ghostty, and 11 to the Dock, whose Command-Tab switcher takes them) and
    every left mouse down of his carried source pid 0 and the HID system state. Logitech
    Options+ posted nothing. BetterTouchTool posted 9 modifier changes under its own pid.
    Steve's three-finger swipe is a BetterTouchTool gesture that posts Option-Tab for his
    `alt-tab` binding, and the tap saw no key down from it. Kosmos's own focus records
    showed as 16 left mouse downs under Kosmos's pid, to Activity Monitor, ChatGPT, Ghostty,
    Helium and Spotify. Siri posted one modifier change. Steve dictates with Epos, whose
    input the sample missed. A child process's posts carried its own pid, also when it set
    the field to 0 before the post.
  - What makes a change the user's (KosmosCore's `OwnInput.cause`), judged at the report's
    stamp:
    - A key or click of his that went to the app or a process inside its .app bundle in the
      last 10 s. A click on Teams' call notification goes to
      `com.microsoft.teams2.notificationcenter`, inside Microsoft Teams.app, and the meeting
      window can come seconds later. Cmd-N in Ghostty goes to Ghostty. No measurement chose
      10 s. Chrome keyed its first window 5.2 s after a launcher's hotkey
      ([focus-follows-mouse.md](focus-follows-mouse.md)), and the log names the input behind
      each follow and its age, as in `following window(70) of Google Chrome: a key to
      Raycast 300 ms before its launch`.
    - In the second before the report, or before the app's launch for a window that comes
      later, the Command-Tab test's second: a click of his anywhere, as on the Dock, a
      Finder double-click, a link in another app or a notification; a key of his that went
      to a process that is not a regular app, as the Dock's Command-Tab switcher, Raycast's
      panel, Spotlight (whose process is Siri) or Notification Center, all accessory apps
      on 2026-10-02; or a key down the tap never saw (below). A Command release counts as a
      key (excluding a Command release belonging to a Kosmos hotkey chord that held Command),
      while pressing or releasing Option, Control, Shift or Command down does not. The
      Command-Tab switcher activates its app as Command comes up, a change that goes to the
      Dock (or to Kosmos when an empty workspace is key), so a switcher held open past the
      second still counts.
    - A key that went to another regular app counts for nothing. Steve types into the apps
      agents run in while they work, and in the sample a key of his came within the second
      before most moments.
    - Input another process posts counts for nothing, as computer use's, `osascript`'s and
      Kosmos's own focus records.
  - A hotkey's key never reaches the annotated tap: macOS hands it to the hotkey first. On
    2026-11-16 Raycast's Opt-D and Opt-Shift-S sent the tap their modifier changes, to the
    front app, and neither the key's down nor its up. A second listen-only tap, at the
    session location, hears each key down before that, a hotkey's too: a posted
    Opt-Shift-S's S, and the Up of an Opt-Shift-Up from Steve's keyboard under source pid
    0, reached it and the hidden-system tap, and not the annotated one. The
    two copies of a key carry the same event time, measured on Steve's typing the same
    day, so a key down of the user's the session tap heard and the annotated tap never did
    is a hotkey's (`OwnInput.Press.hotkey`), as a launcher's, such as Raycast's app
    hotkeys, with or without modifiers. OS key repeats (`keyboardEventAutorepeat != 0`) are
    ignored at the session tap, and Carbon hotkeys handled by Kosmos itself are
    recorded via `OwnInput.heardOwnHotkey` and excluded from `Press.hotkey`, so pressing or
    holding a workspace binding such as Opt-Tab or Opt-3 is never mistaken for a launcher
    hotkey activating an unrelated app. Each of 319 key downs of
    Steve's reached a probe's annotated tap from 4.1 ms before its session tap to the same
    moment, on one run loop, so a key with no annotated copy 10 ms after it is a hotkey's.
    That is judged when Kosmos decides, not at the activation's stamp: Raycast activated
    Spotify within about 100 ms of its key at 10:04:51 on 2026-11-16, and a rule that waited
    50 ms past the key before the stamp refused that Opt-Shift-S, the first of the day's
    refusals after the session tap.
    The log says `a hotkey 824 ms before it`. In 1,059 key downs of Steve's typing, every
    plain key reached both taps, and only hotkey chords, as Opt-Shift-Up and a held
    Ctrl-Opt-Shift-=, reached the session tap alone. `kosmos-probe hotkey-keys` measures
    this again.
  - Before 2026-11-16 Kosmos found a hotkey's key by HID's key down count passing the one
    at the tap's last key down. On macOS 27.2.1 HID counts key downs, and gives the last
    one's time, in batches 500 ms apart: a 2 ms poll saw the count move 109 ms after the
    tap heard a key, which it dated 505 ms back. So Steve's Opt-Shift-S and Opt-D often
    came before the count and logged `came with no key or click of the user's`, taking two
    to five presses, while keys the tap had heard came out of a later batch as missed
    ones, and an agent's posted Opt-Shift-S had Kosmos follow Spotify at 09:32.
  - Ceilings:
    - An agent's new window of an app Steve pressed a key or clicked in during the last
      10 s is followed, and so is an agent's launch in the second after a click of his
      anywhere. Steve clicked 3 times in the 90 s sample.
    - A key into a regular app that opens another app, as Cmd-O on an app in Finder or
      `open` typed in a terminal, counts for nothing, so that app's window on a hidden
      workspace is not followed. A terminal's `open` is an agent's too.
    - Input another process posts for the user, as a BetterTouchTool gesture, counts for
      nothing, so a gesture that posts Command-Tab is not followed. The upgrade is a list
      of such posters, which focus follows mouse would share
      ([focus-follows-mouse.md](focus-follows-mouse.md)).
    - While Secure Input is on, the taps get no keys, so a hotkey pressed while a password
      field has the focus counts for nothing. With a probe's Secure Input on for 25 s on
      2026-11-16, no tap at the hidden-system, session or annotated location got an event,
      a posted key included.
    - A hotkey another app's active tap takes ahead of Kosmos's at the session location,
      as skhd's or Hammerspoon's, never reaches the session tap and counts for nothing.
      Steve's Raycast and Kosmos hotkeys are Carbon hotkeys, which macOS takes after the
      session location. The upgrade is a session tap at the head, which would also hear
      keys a remapper drops and posts again.
    - A press counts only when the tap stamped it before the report's stamp. The tap's
      thread stamps it as it sees the event, and the activation reaches the main actor
      later through NSWorkspace; no probe has timed the two.
  - Computer use's `open_application` activates its app with no input of the user's. Its
    window on a hidden workspace stays concealed, where computer use can neither see nor
    click it, and Kosmos's request of its intent then fails computer use's front app check.
    An agent shows the workspace first with `kosmos workspace N`
    ([integrations.md](integrations.md)).
- Five races leave Kosmos nothing to tell the cases apart. They are known limits, and the
  TLA+ spec exempts them:
  - Kosmos keys an app again before that app's activation read runs. The read finds
    Kosmos's window, and a Command-Tab to another window of that app is lost.
  - A request Kosmos made before the user's click inside the front app activates another
    app before the click's callback runs. The callback finds another app in front, as
    for a background app's own change, and the click is lost.
  - A switch reveals or conceals a window between the user's change and the main actor's
    notice or the notification's callback. Kosmos can then follow a click that lands on a
    window in the milliseconds it is being concealed, which costs one switch back, or lose
    a Command-Tab to a hidden window. Notifications follow so that a window opened inside
    the front app brings Kosmos to it, which admits this race.
  - The user keys a window of an app between the worker's read before a raise and the
    app performing that raise. A change to the raised window reads as the raise's echo,
    and after a change to another window the raise keys its window again over the user's.
    The report of a raise after a key record reaches the main actor from the app's
    observer thread, and the worker's word that the raise is done from the worker's, so
    the report can come after its record is forgotten and read as the user's choice of the
    raised window. The spec runs the app's callbacks for the raise before the worker's
    read. Forgetting the record only once the observer has handled the notifications the
    app sent before it answered the worker's read would close this. Besides this race, an
    app reported the window it had focused already after 6 of 40 such raises ([overview.md, section 2](overview.md#2-what-the-fork-measured)); read as the user's, that report takes focus back to the
    window only when a newer request came between the raise and the report.
  - The key window closes or minimizes, and macOS reports no next key window. Kosmos counts
    the departure for a second from when it heard of it (DepartureLog), so a Command-Tab
    within that second reads as macOS's re-key, and Kosmos keeps its workspace. The spec
    lets the second pass once Kosmos has every report (tla/README.md, change 24, `Age`),
    and exempts input inside it (`lastEarly`).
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
    windows over tiles. Steve decided this on 2026-10-02. For another app no raise follows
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
    the stub windows the same before and after each (2026-10-02). The key record alone to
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
    ([tree.md](tree.md)). When its app has no other candidate window macOS could key, one
    ordered in and not minimized, the app stays front with no window and no report comes,
    so the departure focuses at once. Activity Monitor's only
    window, closed while key, got no report, and Helium became key 1.1 s after the window
    parked, when the second ran out (live log, September 25, 2026). A concealed window
    counts as one macOS could key: it stays ordered in, and macOS keyed concealed windows
    (below). With such a window macOS keys it as the window closes, and the departure
    waits for that report as a minimize's does, up to the second. A window that closes
    and is destroyed has no such wait: its removal requests the next focus at once.
  - macOS fronted no other app when an app's last window closed. In the live logs of
    September 24 and 25, seven closes of an app's only managed window while it was key,
    three of Activity Monitor's, one of Spotify's and three of Microsoft Teams', were
    followed by no report from any app for 1.2 to 2.1 s, until Kosmos's own request or
    the user's next command. The app stays front with no key window (tla/README.md, change
    24). One close is unexplained: 0.68 s after Claude's window closed on September 24 at
    about 10:57:31.7, Finder came front with no key window, as a click on the desktop also
    makes it, and no debug log was kept.
- The private path has a kill switch with two triggers. Once off, it stays off across
  restarts until `kosmos reload-config`, and the status item names the cause.
  - A crash guard. A byte in a file mapped shared is set while any private call runs, on
    the focus queue or an app's worker, and cleared after the last, and a byte found set at
    launch turns the path off. The count of calls running sits behind a lock: a guarded
    call cost about 5.2 ns against 2 ns for the two stores alone (50 million calls each,
    uncontended, 2026-10-02), with no system call. A kill that lands inside the call turns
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
    AutoRaise trials of September 8, 2026).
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
  ([overview.md, section 2](overview.md#2-what-the-fork-measured)), and the live log of
  September 24 to 26, 2026 has no raise that waited out the 5 s the worker allowed before,
  which held a hung app's worker, with its frame writes and reads, five times as long.
- While the path is off, and for a request whose SkyLight call fails, focus takes the
  public path on the app's worker: make the window the app's main window, raise it, then
  activate the app. Each step can wait out the timeout on a slow app, so each first checks
  that the request is still current: a request stale before its record does nothing, and
  one that goes stale after its record stops and keeps it for any report its steps cause.
  A background accessory app with no window, as Kosmos is, made another app the front
  process in 10 of 10 trials with each of `activate`, yielding and then
  `activate(from:)` itself, and `activate(from:)` the front app, and Finder in 10 of 10
  with each (`kosmos-probe keying`, September 24, 2026). An empty workspace has no public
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
  process (`kosmos-probe keying`, September 24, 2026).
  - Each display has a window of its own, made at its bottom left corner and never moved,
    as each display keeps its own border window ([borders.md](borders.md)). Before
    2026-09-25 one window moved to the empty workspace's display before each request:
    `setFrameOrigin` ran on the main actor while the focus queue posted the key record from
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
    on 2026-09-24, a click on the desktop of the left panel, which showed an empty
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
  switches on 2026-09-24. The focus queue could read it at FocusStart instead, off the
  main thread and closer to the key call. That changes RequestFocus and FocusStart in
  tla/Kosmos.tla, as the request would take a new generation even when the queue drops its
  target, so it waits for that change to the spec and a TLC run of it.
- Open item: a switch requested while a native fullscreen Space is on screen. The private
  path keys the target window but leaves the fullscreen Space on screen. On 2026-09-24 at
  00:37:39 Kosmos fronted Ghostty, and the display stayed on Helium's fullscreen Space
  until the user swiped 3.4 s later (WindowServer's SetManagedDisplayCurrentSpace log).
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
    intent again when it names a window other than the intent (above). Removing only the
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
