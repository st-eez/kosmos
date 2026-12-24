# Borders

Kosmos draws a border around each tiled and floating window on screen, as Omarchy's
Hyprland does, in place of JankyBorders. JankyBorders runs in a process of its own and
draws from WindowServer's events, so it knows nothing of workspaces, concealment or slides.
In Steve's trial of the slide on 2026-09-25, its border scaled with the sliding window,
whose Space it copies its border into, and near a display's edge the border showed on the
neighbouring display, drawn at the window's frame while the slide showed the window
elsewhere. Kosmos knows each window's frame, focus, workspace, concealment and fullscreen
state, and during a slide the frame the slide shows the window at.

- The config's `borders` key turns borders on and off and sets their width and colors
  ([config.md](config.md)). The focused window's color defaults to the macOS accent,
  `NSColor.controlAccentColor` in sRGB under Kosmos's appearance. Kosmos reads it again
  when AppKit posts `NSColor.systemColorsDidChangeNotification`, which a new accent color
  in System Settings brings, and when its appearance changes between light and dark,
  which show the accent in shades of their own.
- Steve's dotfiles theme the table: their theme build renders it for each theme from the
  accent and border width that render JankyBorders' `bordersrc`, and `theme-set` links the
  current theme's copy to the file the config includes ([config.md](config.md)) and
  reloads the config.
- KosmosCore's `Session.bordered` names the windows that get a border: the tiled and
  floating windows of the shown workspaces, none of them parked (minimized, hidden with its
  app, in native fullscreen, or closed and kept by its app), and no tile of a workspace
  with a Kosmos fullscreen window, nor the fullscreen window, tiled or floating. The other
  floating windows keep theirs, as they come up over it. A tiled window the user
  holds lifted by its title bar is parked, and keeps its border ([displays.md](displays.md)).
- The window with the focus, `Session.focused`, takes `active`, or the accent color, and
  every other window `inactive`. The color changes with the model's focus: at a command,
  a hover or a key window report Kosmos adopts, before macOS's key change lands. A fully transparent color
  draws no border and makes no window, so with Steve's transparent `inactive` only the
  focused window has one.
- A window whose app refuses its tile takes `warning` for 0.3 s, focused or not, so with
  a transparent `inactive` the flash still shows. `warning` defaults to macOS's system
  red, `NSColor.systemRed` in sRGB under Kosmos's appearance, read again when the accent
  is, and `warning = true` keeps it. `warning = false` or a transparent `warning` leaves
  each window its own color.
  - A plan Kosmos carries out flashes each window that spills past its tile on an axis
    ([tree.md](tree.md)) where the plan writes its frame to move along that axis from where
    WindowServer last had it, or moves its tile along that axis from where the last plan
    had it: a resize, a placement or a balance that leaves a window's tile shorter than its
    minimum, or moves the tile it spills from. So a window whose frame stays as its tile
    moves under it flashes too, as the top window of a column, which keeps its top edge,
    does when the window below grows over it. A width resize leaves a window that spills
    in height alone.
  - Only a plan flashes, and never during a drag, so a modifier drag's writes, a lift's
    reflow and the 100 ms retry after a refusal never do. A drag's plans and its edge moves
    still record their tiles, so the plan after the drag does not flash for them. A window
    that flashes again keeps `warning` until 0.3 s after its last flash.
  - On September 25, 2026, Outlook, held to 1145 pt, covered 290 pt of Helium on Steve's
    main panel, and each resize moved only Helium's edge, with nothing to say why (live
    log).
  - The ceiling: a minimum learned from refusals, where WindowServer holds none
    ([geometry.md](geometry.md)), flashes only where the spill moves the window, as at the
    left edge or where its center would leave its display. At the right edge, between
    windows and down a column the app's refusal has already left the window where it
    spills, so Kosmos has no frame to write. A flash at the refusal that records the
    minimum would cover it.
- A bordered window gets its border only while it is on screen: not concealed, as a
  switch's incoming windows are until the batch that reveals them confirms, and ordered
  in, so the border goes as soon as WindowServer orders a window out, before Kosmos parks
  it. A window that a batch not yet done conceals, sent or still waiting for writes,
  counts as concealed: after a switch to workspace B and straight back to A, A's windows
  get their borders once the batch that conceals them and the one that reveals them have
  both finished. The outgoing workspace's borders go as Kosmos plans the switch, before
  its batch conceals the windows, and the incoming ones come when the batch confirms,
  after the windows show and after the switch's focus request. A failed batch, and a
  switch a newer one replaced, make no focus request and show their borders all the same.
  A border's AppKit calls wait on WindowServer while it applies the batch. With the border
  shown before the focus request, the batch's completion took 5.0 ms at the median, 29 ms
  at p90 and 136 ms at most in 164 revealing switches from the borders merge to September
  26, 2026, against 0.019 ms at the median in 434 revealing switches before borders, and
  the focus request waited for it (live log).
- `width` is the ring's thickness in points, from the window's edge outward. JankyBorders'
  `width = 4` looks like Kosmos's `width = 2`. Before 2026-09-25 Kosmos also drew 1 point
  inside the edge, over the window, which Steve found too thick. The ring's inner
  corners are the window's: WindowServer's corner radius for the window, read with its row
  (`SLSWindowIteratorGetCornerRadii`). The caller owns the array of radii despite the Get
  name: 50,000 reads that kept it grew the probe by 3.9 MB, and as many that released it
  by nothing (`kosmos-probe borders`). Its outer corners are that radius plus the
  width, concentric, as a layer's border draws its inner edge at the corner radius less
  the border's width (an offscreen render on macOS 27). Only the inventory's reads take
  the radius: it took a read of 2 windows' rows from 0.0138 and 0.0140 ms to 0.0152 and
  0.0155 ms at the median in two runs of the probe on 2026-09-25, and Slides' poll reads
  rows every 100 µs while a write lands. A titled window's corners are rounded 16 points
  on macOS 27 (26A428, `kosmos-probe borders`), and a square window gets a square border.
  JankyBorders' `style=round` and `hidpi=off` have no key: the corners always follow the
  window's, and Core Animation draws at the display's resolution. Its square style is left
  out: at a 16 point radius a square ring either shows the desktop in each corner or
  covers the window's content there.
- Each border is a window of Kosmos's own (`KosmosApp/Borders.swift`): borderless, clear,
  without a shadow, ignoring the mouse, never key or main, hidden in Mission Control and
  out of the window cycle (`.transient` and `.ignoresCycle`, as the empty workspace's
  window), and kept on screen when Hide Others in another app hides Kosmos
  (`canHide = false`). The ring is its layer's border, which Core Animation draws with no
  backing store: a border around 1200 by 800 points added nothing to the probe's memory
  footprint. A border hidden is ordered out and goes to its display's pool, and the next
  window bordered on that display reuses it, so each of Steve's displays keeps one border
  window, which moves from window to window with the focus. A slide across displays holds
  one on each display it crosses until it ends (below). A display that goes keeps its pool,
  ordered out, for its return.
- The border is ordered directly below its window with `NSWindow.order(_:relativeTo:)`,
  which takes another app's window, so the window is topmost over its whole frame and a
  window over it covers its border too. The ring lies outside the window's edge, where the
  window's content never covers it; its shadow does (below). Until 2026-09-26 Kosmos
  ordered the border above its window, and a tool that hit tests through the window list,
  taking the first window whose bounds hold a point, as Claude's computer use does, found
  the border window over the focused window's whole frame and refused to click there. In
  `kosmos-probe borders`, in each of three runs on 2026-09-26, the window list showed the
  border right below the child app's window, under the child's other window that covered
  it. At a point inside the child's window, the first window in the list whose bounds held
  it was that window, and on the ring the border. A capture of the probe's windows showed
  the ring's own color at the middle of its width beside the window's left and bottom
  edges. The child's window is never key, so its shadow is an inactive window's. When the
  child raised its window, WindowServer posted 808 (reordered) and 815 for it and left the
  border under the other window the raise put the target over. So at each 808 for a
  managed window the inventory sends `.reordered`, and Kosmos orders that window's border
  below it again: 0.010 to 0.021 ms at the median over 100 orders. Ordering the border
  below its window posted no event for the target, so the two never feed each other. The
  border's window level is its target's. Setting another level can move the border within
  the stacking order, so when the target's row shows another level, Kosmos orders the
  border below the target again.
- WindowServer's hit test passes through a border: `NSWindow.windowNumber(at:)`, the
  window a mouse down at a point would hit, named the target at a point 1 point outside
  its edge, under the ring and in the target's resize margin. So clicks and resizes by the
  edge reach the window.
- A border is in its window's Space. In the probe on 2026-09-26, a new border window
  joined the current Space of its display, kept its Space while ordered out and in, and
  stayed in another display's Space after it was ordered below its target again; moving it
  10 points put it back in its own display's current Space. A display's current Space can
  be another app's native fullscreen Space, so whenever a border window is shown for
  another window, Kosmos reads its Spaces and its target's off the main thread, since a
  read can wait out a Space transition, and moves the border to its target's ordinary
  Space with `SLSMoveWindowsToManagedSpace` when it is in none of them. Ordered in first,
  a border over a fullscreen Space drew on the app until the move landed. Ordered in only
  after the reads and the move, which take a hop to their queue and one back, every border
  blinked as the focus moved, since each focus move takes the border window from its
  display's pool for the newly focused window. So Kosmos orders a border in at once, and
  holds it ordered out until its move is sent only on a display that may show a native
  fullscreen Space, as slides judge it ([geometry.md](geometry.md)): a display that holds
  a window parked in native fullscreen, unless it holds the key window while no fullscreen
  Space shows. The ceiling: a fullscreen Space of an app Kosmos does not manage goes
  unseen, and a border shown on its display draws on the app until the move lands. Reading
  each display's current Space would tell. On such a display the border also gets its
  frame only after the move is sent, as Kosmos orders it in, since a frame set before the
  move might take it back to the Space its display shows, as moving it 10 points took it
  back from another display's Space (above). In `kosmos-probe borders` on 2026-09-25, a
  border ordered in before, then ordered out, moved to another display's Space and ordered
  above its target, was in the Space it was moved to, and the first direct read after the
  move showed it there. A new window framed, moved and then ordered in for the first time
  was in its display's current Space, so its first order-in, or its frame set before the
  move, took it there. So each border window is ordered in and out once as it is made, 1
  by 1 point at its display's bottom left corner, while it draws nothing. Untested:
  whether a frame set while a border is ordered out takes it back to the Space its display
  shows. `kosmos-probe border-space` settles it with its case "ordered in and out, framed,
  moved to S, ordered below T", and its other cases say whether a frame set after the move
  does too and whether a window needs its first order-in before a move. It needs a second
  ordinary Space on the built-in display or the leftmost one, and Steve keeps one Space on
  each display. A border moved to another display's Space was there when read back. The
  target's Spaces can include the holding Space or a slide's animation Space, whose
  transform would draw the border too, so Kosmos chooses from the ordinary Spaces of the
  border's own display alone, and leaves the border where it is when the target has none
  there, as during a drag or a slide across displays.
- A border window keeps to one display, and a window that moves to another display takes
  a border window of that display's. Before 2026-09-25 one pool served every display, so
  Steve's one border window moved between displays with the focus, and Kosmos moved it to
  the new display's Space. `kosmos-probe border-watch` sampled it every 1.5 ms while Steve
  moved the focus 28 times between Ghostty on the main display and a window on the
  built-in one. In 12 of the 28 hops, 8 of the 20 Steve made while he watched for it, the
  border showed on the new display at the last window's size for 9 to 40 ms. Toward Ghostty it showed at the other window's 1712 by
  1074 points at (8, -2), then at Ghostty's 1904 by 1039 at (8, 33), and Steve saw it
  appear inside Ghostty and stretch to fill it. Toward the built-in display it showed at
  Ghostty's size at (8, 1150), and the built-in display showed it there for 8 to 33 ms.
  Each time the Space move reached WindowServer before AppKit's new frame, and
  WindowServer moved the window onto the Space's display at its old size. In
  `kosmos-probe border-hop`, a hop took 10.4 and 12.4 ms of the main thread at the median
  in two runs of 20 with one border window, against 0.79 and 0.88 ms with a border
  window for each display. The probe's new frame always reached WindowServer before its
  Space move, so it showed no stray frame with one window either.
- The border follows the frame WindowServer last reported for its window: the inventory's
  row, read after each change event, so it follows every move and resize, the user's,
  the app's and Kosmos's own. It trails the window by the event's way to Kosmos and the
  read of the row, as JankyBorders trails it by its event's way.
  The Controller shows the borders again after each change of the model (`publishState`),
  each batch's completion, each change of a window's frame, level or corner radius or of
  whether it is ordered in, and each slide frame; nothing polls. A border that is the
  same as shown costs no AppKit call, and a move at the same size calls `setFrameOrigin`,
  0.014 ms at the median against 0.158 ms for a resize (the probe, 200 of each).
- The border shows on the display that holds the largest part of its window, cut to that
  display, so it never shows on a display the window is not on. At a display's edge it
  is cut there, as the window is.
- **Historical slide border design (removed on macOS 27.3+):** Slide animations and
  `Slides.swift` were removed when macOS 27.3 disabled bridged Space transforms, so borders
  now follow WindowServer rows directly through `BorderPool` without ready/handed slide
  windows. The notes below record the removed slide-border behavior and measurements:
  During a slide ([geometry.md](geometry.md)), the border followed the frame the slide
  showed the window at, as of the display frame its display's link last stepped
  (`Slides.shown`), at that frame's alpha, so a pop faded it in and scaled its frame with
  the window, at the same line width. Its window then covers its display, and each display
  frame moves only the ring's layer, off the main actor, which took a fourth of the time
  that moving the window did (both below). The border stays in the desktop Space, out of the
  animation Space and its transform, so its line keeps its width and its display. The
  animation Space draws above the desktop Space, and the ring lies outside the window's
  edge, so the window covers none of it during the slide. In `kosmos-probe borders` on
  2026-09-26, with the child's window in an animation Space the probe made, shown 60
  points right, the window list put that window first, above windows of higher levels, and
  the border stayed right below the window's place in the desktop Space. Joining the Space
  posted 815 for the window and no 808. Inside where the window showed, the window came
  first in the list, and the ring showed its own color. The ceiling: the border's window
  covers its display, so for a slide's 0.38 s the window list has the border over every
  window below the target on that display. Sizing it to the union of the slide's frames,
  as `kosmos-probe borders-cpu` does, would limit that to the slide's path. A new window
  waiting for its write to land, transparent, shows no border yet.
- A slide that crosses displays moves its ring to the display that holds the largest part
  of the window partway through. In the live log of September 27, 2026, 14:07:50 to
  14:08:05, focused Ghostty slid onto Steve's main panel five times, three from the
  built-in display and two from the left panel, and each move of its ring took 4.0 to
  52.5 ms of its display frame's border update, against 0.23 ms at most in three slides of
  Activity Monitor that stayed on the left panel. The main actor held every link that long,
  so a move cost its slide up to 6 display frames, as it did Spotify's slide on the left
  panel beside it. The move ordered the old display's border window out, framed the new
  display's pooled window to cover that display and ordered it in below Ghostty, all through
  AppKit, as Ghostty's write landed and WindowServer moved it to the new display. The
  slide's reads, on another thread, found the write landed from 7 ms before a move's border
  update began to 14 ms after it ended, and the inventory took Ghostty's Space change 1 to
  4 ms after four of the updates ended, and 6 ms before the fifth, the 4.0 ms one, began.
  Those reads, and the transforms they sent, went through during the updates, so
  WindowServer still answered other calls. Which of the move's AppKit calls waited is
  unmeasured. The pool served each move, and 2578 was the only border window made in the
  test, at a slide's start.
- So from a slide's start its border has a window ready on each other display the slide
  can still show the window on. Each is framed to cover its display, ordered in below the
  target and draws nothing. The union of the frame shown and the slide's end
  (`SlidingWindow.path`) holds every frame to come, as the ease never overshoots. The
  ring's move to a display with a window ready sets only layers, the ring in that window
  and a zero opacity in the one it leaves, which stays ready until the slide ends. Then
  every ready window goes back to its pool but the one on the display where the slide
  ended, which becomes the ring's window without leaving the screen, as a display frame
  may have moved the ring into it (below). When the pool gives the ring a ready window, at
  the next border update after the move or at the slide's end, Kosmos moves that window to
  its target's Space, off the main thread, as the target may have reached its display since
  the slide's start. A raise orders the ready windows below the
  target again. No
  window is made ready on a display that may show a native fullscreen Space, where a border
  stays ordered out until its Space move is sent (above), though the window the ring leaves
  there stays ready. KosmosCore's `BorderPool` chooses which window each ring takes, and
  which it readies, clears and puts back, and `Borders` makes the AppKit calls. At debug
  level the borders log gives each ring's move to a ready window, each border window
  ordered in or put back, and each raise's orders, with the time the AppKit calls took.
  The ceiling: until the slide ends, 0.38 s after it starts or, while its write has not
  landed, up to 1 s after the newest write (`SlidingWindow.landingWait`), the window list
  has a ready window over every window below the target on each other display the slide
  crosses, as it has the ring's window on its own. Framing each ready window and the
  ring's window to the slide's path cut to their display and widened by the ring would
  limit that to the path.
- A display frame's ring moves go out with its transforms, a quarter of a refresh after the
  vsync the link's callback reports, and land in the same composite ([geometry.md](geometry.md) has
  WindowServer's cut-off). In `kosmos-probe slide-sync` on 2026-09-26 the ring showed with
  its window in 137 of 137 and 116 of 122 frames.
  - The display frames are stepped off the main actor, on the slide frames queue
    ([geometry.md](geometry.md)), and each one moves the rings too, right after its
    transforms. At each border update of a sliding target, `BorderPool` names the target's
    border windows ordered in, the ready ones and the ring's, each covering its display, and
    `Borders` hands them to Slides. From then until the slide ends or the pool takes a
    window back, only Slides sets those rings' frames and opacity. Each display frame puts the ring in the
    window of the display holding the largest part of where the window shows, by the rule
    a border at rest follows (KosmosCore's `SlideRing`), and sets the others' opacity to 0,
    so a move to another display waits for no main actor turn. The border update keeps the
    windows' frames, order, level, color and corners, and gives the ready windows the
    ring's color, corners and level, as the ring can reach one before the next update.
  - The border update hands the slide the rings once each sliding window's ring window is
    shown covering its display, and each ring the relayout takes from a window that began
    to slide with it showing is put back. Only then does it put any other window back,
    order in any other ring or ready any window, and it hands the rings again once its new
    windows are ordered in. Ordering a ready window below Ghostty took the main actor 19.6
    and 24.8 ms at two slide starts in the debug log of September 27, 2026, 14:56, and a
    ring handed after it would have stood still that long while its window slid. Until then
    a ring whose window's largest part lies on a display with no window handed stays in the
    window it has, cut at that display's edge, and shows nowhere once the window has left
    every display with a window handed (`SlideRing`).
  - A window that begins to slide with its ring showing is held, and takes no display frame
    until that first hand-off, so its ring moves with it from the first display frame.
    Without that wait the first frames came before the hand-off, and the ease covers 11% of
    a move in its first 10 ms and 22% in 20 ms. Its first move waits for:
    - the rest of its relayout's main actor turn after the writes, which includes the focus
      request, the read of the floating windows' rows and the bar's state;
    - the border update's read of the borders, each sliding window's ring window framed to
      cover its display, which takes a resize at a slide's start, and the flush below;
    - the put-back of each such window's ring the relayout takes away, as when the window
      loses the focus, so a ring never stands still beside its moving window.

    With an `inactive` color that shows, every window that slides has a ring, so each one's
    first move waits for every sliding window's resize. A window with no ring showing, one
    with no border or one the relayout gives a ring, as when the focus moves to it, takes
    its first display frame from its link, a quarter of a refresh after the next vsync. Its
    new ring window is ordered in showing nothing, and goes to the slide once the update's
    new windows are ordered in, so its ring shows a few display frames into the slide,
    around the window, as a border shows at a focus change. A window a switch reveals has
    no ring while concealed, so it slides from its link's first display frame too, and its
    ring comes with the border update at its batch's completion, around where the slide
    shows it then, as a revealed window's border comes at a switch. A turn whose border
    update does not run lets the held windows go at the main queue's next turn. Before each
    hand-off `Borders` flushes the main actor's transaction, so a border window's resize
    commits on the main thread before a display frame's transaction on the frames queue can
    commit it.
  - A step sets the rings under the lock it sends the transforms under, and the hand-off
    places each handed ring under that lock too, from where its window shows then, so a
    ring is never placed from an older display frame than the last one sent. A window the
    pool takes back leaves Slides at the first hand-off, before it goes back to its pool,
    as the same steps can give it to another target. The rings change in an explicit
    `CATransaction`, since the queue has no run loop, and an implicit transaction commits
    only when its thread's run loop turns (`CATransaction.h`). In `kosmos-probe slide-sync`
    on September 27, 2026, a ring moved this way from a serial queue showed within 2 points
    of its window in 921 of 922 frames in its `threadbusy` mode, with the main thread
    blocked 20 to 60 ms at a time, and in 908 of 914 in its `thread` mode, with the main
    thread free. One Core Animation animation of the ring over the slide, on the slide's
    curve and a refresh late (its `animated` mode), trailed its window by a display frame
    in 14 of 102 frames the probe matched, and is left out. It runs on WindowServer's clock
    and the transforms on the steps', a retarget would need a new animation from the main
    actor, a pop starts when a step finds its write landed, and a move to another display
    would need a second animation.
  - Sent from the callback, after the border work, the ring often missed the composite its
    window's transform made. It showed with its window in 91 of 136 and 86 of 122 frames in
    the probe. In the first run of the frame benchmark it trailed its sliding window by a
    frame, about 24 px, in the first frames of 15 of 20 move lefts and 15 of 20 move
    rights, and in close, new window, order out, reopen and balance.
  - The border's window grows to cover its display as the slide starts, through AppKit, and
    AppKit's window moves landed a refresh after a transform sent with them in 74 of 84
    frames of the probe. So a first frame sent from the callback showed the ring where it
    had been. Sent a quarter of a refresh after the vsync, the first frame comes after the
    resize when the slide starts its display's link. A window that starts sliding while
    another slides on its display takes its first frame from the link's next send, which
    can come less than a refresh after its border's resize, so its ring can show where it
    had been, or cut off, for that refresh.
  - `CATransaction.flush()` after the border work left the ring out of step as often in the
    probe: each border's changes already commit in a transaction of their own.
  - The ring's window in the slide's animation Space showed with its window in all 71 and
    all 123 frames of two runs. It is left out: a window's transform changes when its
    write lands, and the ring's window, framed through AppKit, would follow a refresh later,
    displaced by the whole move for that refresh, and a resize's transform would scale the
    ring's width.
  - The ceilings: a display frame that WindowServer holds past the next cut-off shows a
    refresh late, the ring with its window. The rings' transaction waits for Core
    Animation's global lock, so main actor work that holds it holds the display frames
    too ([geometry.md](geometry.md) has the probe and the upgrade). A display that may show a native
    fullscreen Space has no ready window, so the ring shows only in the other displays'
    windows until the pool gives it one there, at the next border update.
- Borders need no recovery: they are Kosmos's own windows, so they go with its process,
  and a border hides by being ordered out, never through the holding Space.
- `kosmos-probe borders-cpu` times four windows of a child app, each moved and resized by
  12 relayouts half a second apart, at the bottom left of the built-in display, with
  JankyBorders running as Steve runs it, whose borders of those windows, never focused,
  are transparent. Two runs on 2026-09-25, CPU per relayout:

  | | Probe | JankyBorders |
  | --- | --- | --- |
  | No border of the probe's | 0.9 and 1.0 ms | 5.9 and 6.0 ms |
  | Four borders following change events | 5.4 and 9.9 ms | 7.1 and 6.4 ms |
  | Four borders slid, the window moved each display frame | 81.8 and 121.7 ms | 6.2 and 5.3 ms |
  | Four borders slid, the layer moved each display frame | 28.9 and 46.2 ms | 7.7 and 5.9 ms |

  During slides, each border step took 0.08 and 0.14 ms of the main thread with the layer
  moved, against 0.32 and 0.49 ms with the window moved. WindowServer took 225 to 288 ms
  each half second, at rest too, so its share is rough: about 42 and 48 ms more a
  relayout with the windows moved at each display frame, 13 and 15 ms more with the
  layers moved, and nothing measurable for borders following change events. Kosmos's
  slide log gives each display frame's time, the rings' included.
- Open until the live test:
  - how long the rings' transaction holds each display frame's lock in Steve's slides (the
    frame line's `rings`), whether a ready border window shows nothing until the ring
    reaches it, whether the ring now moves to another display in the display frame where
    the window's largest part crosses, how long a slide's first move waits for the ring's
    hand-off (the relayout's log line against its first frame line), whether a ring the
    relayout gives a sliding window first shows around the window, whether a slide that
    ends on another display keeps its ring on screen at the landing, what a
    slide's start costs now that it orders in a window for each other display it crosses,
    and makes one on a display with none in its pool, and what a raise mid-slide costs,
    now that it orders each ready window too (Ghostty's moves of September 27, 2026
    again, with the frame and borders lines at debug level);
  - how much later than its window a border shows at a revealing switch, now that it
    comes after the focus request;
  - whether a focus move between displays still shows the border at the last window's
    size (`kosmos-probe border-watch` with the border window's id);
  - whether the first focus on a display that comes back shows its border at an old frame
    once, as WindowServer may move a pooled window when its display goes
    (`kosmos-probe border-watch` over an unplug and replug); if it does, Kosmos should
    close a gone display's pool at the display change;
  - whether the ring's inner corners meet the window's: they are circular arcs of the
    window's radius, so corners of another curve would show a sliver of the desktop
    between ring and window at each corner, which JankyBorders' line, reaching 1 point
    under the window, covered;
  - whether the focused window's shadow, which falls on the ring now that the ring is below
    the window, dims it more than the probe's inactive window's did;
  - whether the border follows a new accent color and a switch between light and dark;
  - whether focus follows mouse and modifier drags, which read WindowServer's hit test
    from each event (`kCGMouseEventWindowUnderMousePointer`), see through a border as
    `NSWindow.windowNumber(at:)` does;
  - whether a border stays hidden in Mission Control and out of Command-backtick, and out
    of launchers' and window switchers' window lists, and leaves with its Space when a
    native fullscreen Space or another desktop shows;
  - whether a border shown for a window while a native fullscreen Space is on its display
    stays off the fullscreen app, now that Kosmos moves it before ordering it in;
  - whether keying the empty workspace's window, which fronts Kosmos, raises its border
    windows over other apps' windows;
  - whether Hide Others in another app leaves the borders on screen;
  - how far the border lags a window dragged by its title bar, whose moves WindowServer
    may not report while the button is down ([displays.md](displays.md));
  - whether a border steps in time with its sliding window in Steve's slides, now that its
    moves go with the transforms (the frame benchmark's flash border and flash other in
    slides), and the CPU of a relayout of Steve's windows with borders against JankyBorders
    (`script/bench-relayout.sh`, whose Kosmos log gives the slide frames' time).
