# Focus

Focus intent, key window report classification (`KeyReportIntake`, `FocusReports`,
`AdmissionFocus`), user-input attribution (`OwnInput`, `InputTap`), and known races.
For focus execution (`FocusQueue`, `KeyRequest`, private key record and `AXRaise`,
kill switch, `Departures`, `EmptyWorkspaceWindow`), see [focus-paths.md](focus-paths.md).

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
    find the last key window. Live (checked 2026-09-24), with Activity Monitor front, the
    pointer entered Preview's window 100924, Preview reported 99816, 100924 and 99816
    within about 40 ms, and Kosmos adopted 99816, its main window, and keyed it. Likewise,
    after alt-1 key-recorded Ghostty's window on workspace 1, Ghostty's first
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
    place as a new window when its app opens it again ([tree-lifecycle.md](tree-lifecycle.md)). The wait ends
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
    at admission or admitted while the session is locked. Before workers reported their
    app's focused window at start, launching Chrome from workspace 8 with a rule to hidden
    workspace 4 left Accessibility answering 854 ms after WindowServer made the window a
    candidate: Chrome keyed the window before its worker's observer was registered and its
    activation read got no answer while it launched, so Kosmos concealed it and keyed
    workspace 8 again. A worker now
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
    requests the intent again. Every held report logs its outcome. In a three-day live log
    sample (checked 2026-09-26), 4 held reports found the key window before them left, its
    evidence 2, 23, 43 and 70 ms after the held report, and 183 found it stayed, each
    followed about 105 ms late. A Command-Tab after that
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
    ([focus-paths.md](focus-paths.md)). A report that repeats the held window leaves the hold standing.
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
  and neither does an unhide no input of the user's made ([tree-lifecycle.md](tree-lifecycle.md)). On a shown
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
  - `kosmos-probe input-source 90` sampled Steve's input (checked 2026-10-02) while he clicked,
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
      (checked 2026-10-02); or a key down the tap never saw (below). A Command release counts as a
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
  - A hotkey's key never reaches the annotated tap: macOS hands it to the hotkey first.
    Raycast's Opt-D and Opt-Shift-S (checked 2026-11-16) sent the tap their modifier changes, to the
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
    Spotify within about 100 ms of its key, and a rule that waited
    50 ms past the key before the stamp refused that Opt-Shift-S.
    The log says `a hotkey 824 ms before it`. In 1,059 key downs of Steve's typing, every
    plain key reached both taps, and only hotkey chords, as Opt-Shift-Up and a held
    Ctrl-Opt-Shift-=, reached the session tap alone. `kosmos-probe hotkey-keys` measures
    this again.
  - Previously Kosmos found a hotkey's key by HID's key down count passing the one
    at the tap's last key down. On macOS 27.2.1 (checked 2026-11-16), HID counts key downs,
    and gives the last one's time, in batches 500 ms apart: a 2 ms poll saw the count move
    109 ms after the tap heard a key, which it dated 505 ms back. So Steve's Opt-Shift-S
    and Opt-D often came before the count and logged `came with no key or click of the
    user's`, taking two to five presses, while keys the tap had heard came out of a later
    batch as missed ones, and an agent's posted Opt-Shift-S caused Kosmos to follow Spotify.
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
      field has the focus counts for nothing. With a probe's Secure Input on for 25 s
      (checked 2026-11-16), no tap at the hidden-system, session or annotated location got an event,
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
