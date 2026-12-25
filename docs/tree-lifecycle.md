# Tree lifecycle, saved layout, and native tabs

Companion to [tree.md](tree.md): returning windows (unminimize, unhide, native
fullscreen, restore hints, closed-and-kept), `SavedLayout` persistence across restarts,
and native tab pairing (`Tabs`).

- Returning windows (unminimize, app unhide, leaving native fullscreen) go back to their own
  workspace at their saved position, and Kosmos follows them to that workspace, as it does
  for Command-Tab. For an app that unhides, it follows the window the app keys if that
  window hid with the app. A keyed window that returns on its own, as a minimized one does
  when its Dock thumbnail unhides the app, is followed by its own return. A keyed
  fullscreen window is not followed, because macOS shows its Space, where a switch fails.
  With no managed window keyed, Kosmos follows the app's most recently focused window.
  - Kosmos follows an unhide only while the app is the front process, read once the app's
    worker has answered for its key window. An unhide that fronts nothing, as a script's
    `NSRunningApplication.unhide`, Show All, or computer use unhiding the apps it hid at
    the end of its turn, returns the windows and leaves the focus where it is. Before this,
    computer use unhiding Activity Monitor and Spotify on the left
    panel while Claude was front on the main panel pulled focus to Spotify and then
    Activity Monitor. The spec's `Return` keys the window as it returns, so it models the
    front case only. Unmeasured: whether macOS fronts an app before its unhide posts at a
    Command-Tab or Dock click. If it does not, such an unhide is no longer followed here,
    and what the app's key report then does is untested. A probe that hides a child app of
    its own, activates it, and reads the front process at the unhide notification and after
    a worker read would settle it.
  - An unhide that fronts the app with no input of the user's before it, as `open -a` on a
    hidden app, is followed only onto a shown workspace, with no switch and no pointer
    move. When the window returns to a hidden workspace, Kosmos returns the windows and
    requests its intent again, so no key goes to the concealed window macOS keyed
    (`Session.focusOnUnhide`, [focus.md](focus.md)).
  - Until then the window is parked: switches neither conceal nor reveal it, and it gets
    no frame. Parking asks for no focus, since macOS keys another window itself and a
    request would pull the screen out of a native fullscreen Space. A window already
    minimized, hidden or in fullscreen when Kosmos admits it, as at launch, is parked at
    once on the workspace it joins. At admission native fullscreen comes before a minimize,
    and a minimize before a hide. A parked window keeps the reason it parked for, and only
    a window closed and kept takes a later one (below).
  - A window that leaves the tree to float or park keeps a restore hint that records the
    windows it stood among at each level up to the root, with their shares, since windows
    outlive the containers around them. Its space goes to the windows it shared space
    with, which give it back when it returns. The hint is taken with every window that has
    a fresh hint put back, so windows that leave and return with no other change to the
    tree in between come back to the same places and sizes in any order. A hint is fresh
    while no other change to the tree came after it (`Workspace.edits`).
  - With a stale hint, or none, the window returns beside its old siblings, or after the
    most recently focused tile when none is tiled, only if no window that had a point along
    each axis ends with less, the floor `resize` keeps. Beside the siblings its share halves
    until that holds. Otherwise it takes half of the window with the most room, in a new
    container across that window's container, because adding a child to a container can
    shrink its gaps and move every edge in it, and the new container adds a child to none.
    Each stale return sees the returns before it, so a workspace a profile brings back
    returns its windows in its own saved order.
  - A window its app orders out and keeps, as a closed NSWindowController window, parks
    as a minimized one does, and its focus moves on as [focus-paths.md](focus-paths.md) says for a
    window closed and kept. When the app orders it in again it opens as a new window does
    (`Session.reopen`): it leaves its parked place, joins the focused workspace or its
    rule's workspace (following an open sibling of the same process when a whole-app
    non-`agent` rule applies, [config.md](config.md)), and keeps the minimum size Kosmos
    learned for it ([geometry.md](geometry.md)). To the user a closed window
    is closed, and in Omarchy reopening makes a new window on the current workspace.
    Before this, Activity Monitor closed with Command-W on workspace 3 came back there
    when reopened from workspace 5. It reopens at its order-in,
    unless another window of its app is ordered in at its frame: only that window's
    order-out can still pair with the order-in as a tab switch, as when the user selects
    the tab of a window Merge All Windows parked, so the reopen then waits the pairing
    window. Before this, every reopen waited the pairing window, and Activity Monitor,
    closed with Command-W on workspace 5 and reopened on workspace 6, showed at its
    workspace 5 tile for about 270 ms after its order-in, where its app ordered it in.
    The ceiling: a window that waits and is no tab switch
    stays at its old place for the 10 ms pairing window, then moves to its tile. A selected tab is
    already at its place. The reopen
    moves the window from where its app showed it to its place
    ([geometry.md](geometry.md)). Kosmos takes a managed
    window ordered out for none of the other reasons as closed and kept, and looks at it
    as soon as the read that saw its order-out is applied with no other read of window
    rows under way or waiting (`ClosedAndKept.Looks`), so the others reflow at once. A
    conceal leaves a window ordered in (`kosmos-probe reveal`). Before this, the look came
    a pairing window, then 250 ms, after the order-out, and Activity Monitor's Command-W parked
    257 and 267 ms after it.
  - A deselected tab is not one: its switch has paired by the look, and it left the
    session. A switch's two halves came 0.2 ms apart (`kosmos-probe tabs`), and a read took
    about 1.4 ms at the desk ([inventory.md](inventory.md)), so when the halves fall in two
    reads, the second is asked for before the first is applied, and the look waits for
    it. Each WindowServer event reaches the inventory through the main queue, though, and
    a half queued there only after the other half's read came back is neither under way
    nor waiting at the look. The deselected tab would then park as closed and kept, and
    give its place to the new tab when the switch pairs, after one reflow and focus change
    too many. So while the window's app has another window ordered out, which a switch
    could order in, the look waits until a pairing window after the order-out, as a
    destroyed tab's place does. Closing the selected Ghostty or Finder tab is the likely
    case. Activity Monitor, with no other window, parks at once.
  - A switch's two halves come within a millisecond. In a deliberate live run
    (checked 2026-09-26), switching, opening with Command-T
    and closing Finder tabs produced 75 order-ins and 75 order-outs: 72 switches paired,
    each with its halves logged 0 to 1 ms apart, and no window parked as closed and kept.
    Among them were a window's first Command-T while its app had no other window ordered
    out, so such a window needs no wait at the look either.
    Ghostty with `macos-titlebar-style = hidden` has no native tabs. The pairing window is
    10 ms; it was 250 ms, the yabai forks' value. Each order change is stamped when
    SkyLight's callback receives its event, before the hop to the main queue, and carries
    that stamp through the row read. So neither a job on the main actor nor a second read
    parts the halves, and the gap left is WindowServer's own, 0.2 ms in `kosmos-probe
    tabs`. The ceiling: a switch whose events come more than 10 ms apart does not pair.
    The deselected tab parks as closed and kept, and the selected tab, a hidden member
    ordered in with no partner, is placed 10 ms later as a tab dragged out is, on the
    focused workspace, so a group on another workspace moves there. The next switch
    between the two pairs through `Session.replace`, which keeps the selected tab's new
    place. Reading the AXTabGroup (below) would pair them.
  - A minimize and a hide have reports of their own, taken to come before the order-out:
    a minimized window was ordered out when its animation ended, 270 ms after miniaturize,
    and a hidden app's window 17 ms after the hide (`kosmos-probe departures`). A minimize
    reported after the look changes the window's reason, and it returns when restored.
    The ceiling: after a hide whose report lands after the look, the app's windows park
    as closed and kept, and when the app unhides they reopen on the focused workspace, or
    their rule's target (following an open sibling when one exists), instead of going back
    to their places. The log shows it as a "closed
    and kept by its app: parked" line for each window before the app's "hid" line. The
    upgrade path is for the hide to take its app's windows that parked as closed and kept
    within the departure bound.
  - A tab whose place a new tab claims before Kosmos admits it waits for that admission
    until a second after its order-out, then parks, and gives its place back if the new
    tab takes it later. Parking it sooner would request focus for the workspace's next
    window, away from the new tab the user just selected, and reflow twice once the new
    tab takes the place.
  - A native fullscreen transition orders its window out for about 0.53 s: entering, from
    84 ms after toggleFullScreen to 612 ms, and leaving, from 225 ms to 751 ms
    (`kosmos-probe fullscreen`, checked 2026-09-23). Entering, the window counts as in
    fullscreen only once it joins its fullscreen Space at 574 ms, after the order-out.
    Leaving, it still counts as in fullscreen at the order-out, until it joins the desktop
    Space at 543 ms, and a window in fullscreen never counts as closed and kept. Both
    ways the transition creates Spaces first, 37 to 46 ms before the order-out entering
    and 193 ms before it leaving. A close posts no Space event: a probe panel's close
    posted its order-out, then its leaving its Space, in one millisecond
    (checked 2026-09-23). So while the last Space event came within a second before the
    order-out, or since, the window waits until a second after its order-out, which
    outlasts the transition.
  - That Space event is the last one on any display: a Space created or destroyed, or
    the active Space changed, anywhere. So a close waits the second after another app's
    fullscreen transition, a new desktop, a display change or Kosmos's own recovery, and
    after a Space switch on any display.
  - A transition that posts no Space event until after the look, as Split View joining a
    Space that exists might, parks its window as closed and kept. When the window then
    counts as in fullscreen it changes reason and stays parked, and it returns when it
    leaves fullscreen. Its departure may have moved the focus meanwhile.
  - While the session is locked, and until the sweep after the unlock, no window counts
    as closed and kept, as none is removed then: whether the lock screen orders windows
    out is unmeasured. That sweep checks every managed window still ordered out again.
  - A return received before the latest command is stale, as a Command-Tab is ([focus.md](focus.md)). The
    window goes back, Kosmos stays where the command took it, and it requests the
    command's focus again. A return from fullscreen is stamped at the window's first
    Space event, not at the 1325 that ends the transition.
  - A window in native fullscreen moves to a Space of its own, and Accessibility has no
    notification for it. SkyLight reports 1326 as it leaves its Space and 1325 about 0.5 s
    later as it joins one of type 4 (the fullscreen probe in `kosmos-probe`).
- Kosmos keeps its layout across its own restarts: an install, a crash or a relaunch.
  Before this, quit recovery showed every concealed window and each window at launch joined
  the workspace its display showed, so ChatGPT and Claude on workspace 2, Spotify on 6 and a
  second Ghostty on 8 landed on the shown workspaces, and a script put the layout back after
  each install.
  - Kosmos writes `layout.json` beside the recovery record, in
    `~/Library/Application Support/Kosmos` (`SavedLayout`, `LayoutFile`). It holds each
    window's id and workspace, whether it floats, waits parked, covers its display or was
    placed for an agent, a floating window's frame from before fullscreen, its focus stamp
    and its restore hint,
    then the workspace each display shows and the focused workspace and window. A tiled
    window's hint is taken as any hint is, with the fresh hints put back, and a floating or
    parked window keeps the one it has. A window its app closed and kept is left out, as it
    opens as a new window when its app shows it again.
  - WindowServer numbers the windows, so their ids hold across a restart of Kosmos. The
    file names its WindowServer by pid and start time, as the recovery record does
    ([hiding.md](hiding.md)), and Kosmos leaves out a file from another one, as after a
    logout or a restart of the Mac, whose ids name other windows, and a file of another
    version (`SavedLayout.leftOut`). It leaves out a hint the
    file garbles too, as a slot index out of range, a weight outside 1e-6 to 1 or a level
    whose weights do not sum to 1, since placing a window divides by its siblings' weights,
    and takes the focus stamps as an order only, so none runs a workspace's clock over.
  - A change of the model asks for a write a second later, and the changes in that second
    share it, so a crash loses at most that second. The quit writes once more and waits for
    it. A write replaces the file by a rename, one that would change nothing is skipped,
    and one that failed is tried again at the next. A switch
    at most sets the timer. Building the layout on the main actor took 21 µs for 22 windows,
    and the JSON encoding, 155 µs, and the write, 0.3 ms, run on a utility queue (measured
    under `swift test -c release` on the development Mac, checked 2026-09-26).
  - At launch, before the inventory admits any window, Kosmos reads the file and keeps the
    windows WindowServer still has. Each display shows its saved workspace again where the
    profile lets it, the saved focused workspace takes the focus, and the rest goes as at a
    display change ([displays.md](displays.md)). The windows wait pending on their
    workspaces.
  - As Kosmos admits a pending window, it goes back to its workspace as the file has it
    (`Workspace.admit`). A tiled window returns to its place by its hint, as a returning
    window does, with no minimum fitted. A floating one floats, a floating one in fullscreen
    covers its display again with its frame from before kept, and a parked one keeps its
    hint, and its frame from before fullscreen, for its return. The file can garble a frame
    too: one with no area is left out, and a floating window saved in fullscreen without a
    frame comes back floating where it is. A window saved parked from fullscreen that is back
    on screen at the launch stays where macOS put it, as nothing writes its frame then;
    `admitSaved` writing the saved frame for a floating window admitted out of fullscreen
    and unparked would cover it. The
    hints were taken with each other put back, so the windows come back to the same places
    and sizes in any order, and one that never comes back leaves its share to the windows it
    stood among, as a close does.
    A window the file lacks goes where it would at any launch, and its insert makes the
    pending hints stale, so the windows after it return as with a stale hint, beside the
    windows they stood among.
  - Until then each pending window that was tiled holds its tile
    (`Workspace.holdingPending`), so each window back takes the tile it already has, and no
    window on screen moves while the apps answer Accessibility one by one. The hold ends at
    the first change to the tree. A pending window that closed gives its tile up at the
    next write, which reads the pending windows from WindowServer and drops each it no
    longer has, or has ordered out on no Space, as a window its app closed and kept, which
    opens as a new window. The launch reads the saved windows the same way. A failed read
    drops none, as read for every window closed it would lose the file at the next write
    (`SkyLight.rows` returns nil for it, [inventory.md](inventory.md)). A window parked at the save holds no
    tile, nor does one ordered out at the launch, as one minimized since
    (`SavedLayout.prune`).
  - During the hold, a focus in a direction and `swap` go by the tiles on screen, the held
    ones (`Workspace.shownFrames`), and a floating window whose center is on a tile a
    pending window holds stands first in the root. A `resize` ends the hold, as any change
    to the tree does, so it measures on the tiles it leaves.
  - A saved window keeps its saved workspace and floating over its rule. A rule places a
    new window, and the user may have moved this one since, as the second Ghostty from
    workspace 1, its rule's, to 8; a reload leaves placed windows alone the same way. Where
    the profile disagrees, the profile wins: a display shows only a workspace the profile
    lets it show, and the windows of a saved workspace the profile leaves out go where they
    would at any launch.
  - The window focused at the save is asked for again when it comes back, if it is then
    the focused workspace's most recently focused window. A window keyed and adopted since
    the launch is more recent, so it keeps the focus.
  - The windows of hidden workspaces stay concealed across an install, which hands the
    record over, and across a crash that launchd follows within 5 s. After any other quit
    they show until Kosmos admits them again ([hiding.md](hiding.md)).
  - Left out: the workspaces a profile merged away with the windows that came from them,
    the minimums Kosmos learned ([geometry.md](geometry.md)), and the workspace
    `workspace-back-and-forth` returns to. So after a restart under a profile that leaves a
    saved workspace out, or a profile change that leaves it out before its windows are
    back, its windows go where they would at any launch, and a later profile that lists
    the workspace does not bring them back. Saving `mergedAway` and `mergedFrom` would.
- Native tabs share one place. AppKit orders a deselected tab's window out: it keeps its
  id and leaves every Space (`kosmos-probe tabs`), and WindowServer tags it as it tags a
  window its app ordered out (alt-tab's measurements on macOS 26). A switch posts 1325
  for the incoming tab, 816 and 1326 for the outgoing, then 815 for the incoming, all
  within 0.2 ms (`kosmos-probe tabs`, macOS 27). Closing a tab can destroy it instead.
  - Kosmos pairs the two within 10 ms (above), in either order, as the yabai forks that
    follow tabs do within 250 ms, and only when they have one frame. Tabs share theirs: a
    tab that joined its group at another size took the group's, and a frame set on the
    selected tab alone, 0.3 s before a switch or in the same turn, was the incoming tab's
    at every event of the switch (`kosmos-probe tabs`, macOS 27). A native fullscreen
    window's toolbar window, a window leaving fullscreen and a new
    window cascaded from one closing have frames of their own. Before frames counted, a
    Terminal window leaving fullscreen paired with another Terminal window's order change
    as its toolbar windows went, and took the other fullscreen window's parked place.
    Changes of other frames between a switch's two halves
    do not part them.
  - The incoming tab takes the outgoing tab's place, share, focus and workspace, with no
    reflow and no follow, and gets that place's frame. The outgoing tab leaves the
    session, a hidden member of the place.
  - A switch forgets the deselected tab in the concealment ledger and the recovery record,
    and conceals the selected tab again when its place is on a hidden workspace.
  - A switch inside a native fullscreen group swaps the parked tab: the new tab is the one
    in fullscreen, and returns to the place when the group leaves fullscreen. A claim
    passes a place on only to a holder with the switch's frame, so no window takes a
    fullscreen tab's parked place without its fullscreen frame.
  - A tab inherits the minimum Kosmos learned for the tab it replaces, since tabs share a
    size, so a switch in a tight layout does not reflow to learn it again. A fullscreen
    tab's would fill the display, so a fullscreen switch passes none. The minimum
    WindowServer holds the new tab to is its own.
  - macOS can report the new tab key before the switch pairs, when the tab has no place.
    Kosmos decides that report again once the tab takes its place, as a report of a placed
    window, with any miss found when it came: the kill switch counts it, and it can answer
    a public request. It follows the tab to a place on a hidden workspace. The window key
    before it is the deselected tab, which did not depart. A report that comes after the
    tab took a place on a hidden workspace, before its conceal completed, is followed at
    once the same way. That lasts only until the conceal completes, the workspace is
    shown, or another tab replaces it, so a later re-key of the tab mid-switch still loses
    to the switch.
  - Only an admitted window takes a place. A new tab, and a tab selected for the first
    time, which Accessibility reports created then, take the place once Kosmos admits
    them, and a tab deselected before that stays a hidden member and passes its claim on,
    as when Finder opens several tabs or Command-T is pressed twice.
  - Closing the selected tab is a switch. When the destroy comes before the next tab, the
    closed tab's place waits the pairing window for it, if the app has windows ordered
    out, in native fullscreen too. While a tab Kosmos has not admitted yet claims the
    place, as a tab not selected since Kosmos launched, which no sweep lists while it is
    ordered out, the place waits for that admission until a second after the destroy, as a
    look does for a claim. Each wait is decided again when it ends, as a look's is, so a
    claim made during the pairing window extends it. Before this, the destroy dropped the
    claim, the place reflowed away, and the tab took a place of its own once admitted.
    Closing the group's last tab is a close. While a destroyed tab waits for pairing or an
    unadmitted claim (`ClosedAndKept.hold`), it stays in the session and in
    `concealDemands()` until forgotten: a switch that hides the whole app is unaffected,
    while a split-app minimize of the destroyed tab cannot confirm (`AppWorker.setMinimized`
    has no live element), so the switch ends `.partial`, records a pending minimize until
    forgotten, and sets `needsResync` so the next switch reconciles (ceiling; earlier
    bridged-Space batches filtered closed tabs out explicitly,
    [evidence/holding-space.md](evidence/holding-space.md)).
  - A hidden member ordered in with no tab leaving is back after the pairing window if it
    is still ordered in. A hidden member dragged out of its group takes a place of its own,
    parked at once when it is minimized, in native fullscreen or hidden with its app. It
    floats when a rule floats its app, and the workspace a rule names does not apply to it.
    It shows for the pairing window before it takes its place, so it moves from there as
    a reopened window does ([geometry.md](geometry.md)). A window its app had closed and
    kept opens again as a new window, 10 ms late only while another window of its app is
    ordered in at its frame (above). Merge All Windows parks the merged windows that way,
    and selecting one's tab brings it to the group's place.
  - Kosmos does not read the AXTabGroup of the selected tab. Frames tell the cases seen
    so far apart at no cost, and a false switch now needs two windows of one app with one
    frame, one leaving and one arriving within 10 ms. The AXTabs of the incoming window
    name tabs by title, not by window, so they cannot say which window left, and the read
    costs a round trip on every switch, on the worker that private focus waits on.
    Whether a fullscreen group's tab bar is in the tab's AX tree or its toolbar window's
    is unmeasured. If a false switch between windows with one frame shows up, that read
    is the next step.
