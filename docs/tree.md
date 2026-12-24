# Tree

Tree invariants, layout and minimum sizes, and commands (`move`, `join-with`, `swap`,
`resize`, `fullscreen`, `focus` in a direction). For returning windows, closed-and-kept
windows, saved layout across restarts, and native tabs, see
[tree-lifecycle.md](tree-lifecycle.md).

- Invariants, checked by `validate()` after every mutation in debug builds and tests:
  - no container except a root is empty or has exactly one child;
  - no `tiles` container nests a `tiles` child with the same orientation (it is spliced
    into the parent at unchanged on-screen sizes);
  - weights are positive fractions;
  - each window has exactly one place;
  - a root holds no lone container: normalizing puts that container in its place, as
    AeroSpace does, so the root's orientation is the one on screen.
- The layout is a pure function of the tree, the display area, the gaps and the sizes
  windows refuse to go below ([geometry.md](geometry.md)). Frames have whole point edges,
  and a fullscreen window, tiled or floating, gets the whole area (below). The weights alone
  split each container.
  Outer and inner gaps shrink as sway's do, to leave each window 100 by 60 pt, sway's
  `MIN_SANE_W` and `MIN_SANE_H` (include/sway/tree/node.h): the outer gaps on an axis in
  proportion, as `workspace_add_gaps` does, and the inner gaps to whole points, as
  `apply_horiz_layout` does (sway/tree/arrange.c).
- A window whose minimum is longer than its tile on an axis spills to its minimum there.
  Across, it keeps the tile's edge that faces the other windows: at the right edge of the
  tiling rectangle its left edge, and at the left edge its right edge, so the rest goes
  off screen; between windows its left edge, over the next window. A tile across the whole
  width keeps its left edge. Down, it always keeps its top edge, over the window below or
  off the bottom. macOS keeps a titled window's title bar on its display, so a top written
  above it lands lower, differing from the target in position alone, which the ledger
  takes as taken, and every plan for the workspace would write the window and flash it
  again. Kosmos writes the spilled frame, so the app takes a size it accepts, and its
  border flashes ([borders.md](borders.md)).
  - On each axis the window keeps its center in its display's visible frame, moving in
    over its neighbour as far as that takes, since with separate Spaces macOS shows a
    window only on the display that holds most of it, and can move it to that display's
    Space. At the 5% floor at the right of a 1920 pt panel with no gaps, Helium, held to
    785 pt, would start at x = 1824, its center at 2216; it starts at 1527. Its top stays
    at or below the tiling rectangle's, which wins for a window more than about twice as
    tall as the room below that top.
- Kosmos gives a window its minimum where it chooses a split itself: a new window's
  placement, a window moved to another workspace or display or dropped after a drag, a
  `move` into another container and `join-with`. Where it fits, the
  window grows to its minimum in its container, and the others give the room by weight,
  each keeping the larger of its own minimum and 5% of the container, the floor `resize`
  keeps (below), or what it has when that is less. So a split the user squeezed past a
  window's minimum stays: Steve chose full control of the split. `balance-sizes` and
  `flatten-workspace-tree` grow every child of every container to its minimum, parents
  first, each keeping 5%. The lengths go in whole points, as rift's `solve_axis_lengths` does
  (layout_engine/systems/constraints.rs), and the weights take them. Where the minimums
  do not fit, the weights stay and the windows spill; rift scales such minimums down in
  proportion, and Steve asked for them only where they fit. A minimum Kosmos learns or
  WindowServer changes later, a window returning to its place, a profile's merge, a `move`
  within the window's container, which swaps places with the weights, `layout`, `swap` and
  `resize` leave the split as it is. So a split comes back from two `move`s within a
  container, and from two `layout` toggles of a window whose container is the root; a
  toggle of a nested container splices it into its parent, as h[v[1 3] 2] becomes
  h[1 3 2]. A merge's windows leave again by a proportional normalize, so a display
  unplugged and plugged back in comes back to the split it had.
  - On Steve's main panel, 1900 pt between the outer gaps, Helium is held to 785 pt and
    Outlook to 1145. With the 10 pt gap between them that is 1940 pt, so Outlook opening
    beside Helium splits the panel equally and goes 200 pt past its right edge. A window
    held to 1000 pt would get its 1000 beside Helium, and Helium the other 890.
- First operations: insert, remove, park, unpark, move, swap, join-with, layout, resize,
  balance-sizes, flatten-workspace-tree, fullscreen, floating and tiling, focus direction.
  A workspace with tiled or floating windows always has a focused one, as in i3.
- A tiled window its app raises off level 0, as IINA's Video > Float on Top does, floats at
  the frame it has and stays on its workspace, and the other tiles fill its space
  (`Session.leveled`). When its level returns to 0 it tiles again, where it was if its
  restore hint still holds, unless `layout floating tiling` toggled it meanwhile, which wins.
  A window floating by a rule, as a dialog, or by the user's toggle is never tiled by its level. One
  reopened or dragged out of a tab group while raised floats at once, and one that opens
  above level 0 is never managed ([inventory.md](inventory.md)). The ceiling: a window whose
  level returns while it is parked comes back floating, until the user tiles it.
- `move` takes one step, as i3's `tree_move` does (src/move.c). Into a sibling container
  the window lands beside that container's window at the near edge, or its most recently
  focused one when the container runs across the direction, as i3's
  `con_descend_direction` picks it. At the workspace's edge a plain `move` wraps the root
  along the direction, as i3 and AeroSpace do ([displays.md](displays.md)).
  - A floating window has no place in the tree, so a plain `move` leaves it where it is.
    With `--boundaries all-monitors-outer-frame` it goes to the display in the direction,
    as a tiled window at the edge does, and stays floating with the focus
    ([displays.md](displays.md)). Omarchy binds Super+Shift+arrows to Hyprland's `swap`
    (`hl.dsp.window.swap` in default/hypr/bindings/tiling.lua in basecamp/omarchy at
    c5b4db7). From a floating window that swap looks only at floating and fullscreen
    windows, on this display and, with Hyprland's default
    `binds:window_direction_monitor_fallback`, on the other displays' shown workspaces
    (`CWindowQuery::inDirection` in src/desktop/state/WindowQuery.cpp, Hyprland main at
    e368c13). With none in the direction it does nothing (`Actions::swapInDirection` in
    src/config/shared/actions/ConfigActions.cpp), so a lone floating window stays. Kosmos
    sends it to the display in the direction instead.
  - Left out: swapping a floating window with a floating window in the direction, as
    Hyprland does, and pushing it to the display's edge. Steve chose the display over
    both. Either comes in when Steve asks to rearrange floating windows within one
    display, which this `move` never does.
- `join-with` is AeroSpace's: the window joins its neighbour in the direction in a new
  container across the neighbour's parent. A neighbour that is a container already runs
  across its parent, so the window joins it.
- `swap` exchanges the window with the tile `focus` reaches in the direction, below, and
  each takes the other's place and share. AeroSpace's `swap` takes the window its `focus`
  reaches too (SwapCommand.swift in aerospace-steez at 40b2b44d). Floating windows do not
  count, since a swap exchanges places in the tree.
- `resize` takes the space from the window's siblings in proportion to their shares. For
  a dimension across the window's container, the nearest ancestor in a container along
  the dimension resizes. It moves the split past any window's minimum, and that window
  spills (above). It stops where it would leave a child under 5% of its container, and a
  child under 5% already may stay there. That is rift's floor for each side of a split
  (`clamp(0.05, 0.95)` in layout_engine/systems/bsp.rs); yabai keeps 10% to 90%
  (`clampf_range` in src/window_manager.c). Kosmos takes rift's, for the more control:
  5% of the 1890 pt between the gaps on Steve's main panel is about 95 pt, near sway's
  100 pt sane width. Stopping there does as much as the key press can, so repeated
  presses reach the floor exactly.
  - On a floating window `resize` changes the window's frame and keeps its center, as
    Hyprland's floating layout does (`pos.translate(-Δ / 2)` in
    `CDefaultFloatingAlgorithm::resizeTarget`,
    src/layout/algorithm/floating/default/DefaultFloatingAlgorithm.cpp, Hyprland main at
    e368c13). AeroSpace's `resize` fails on a floating window (ResizeCommand.swift in
    aerospace-steez at 40b2b44d). `smart` changes the width, as Omarchy binds Super minus
    and equal to a resize of the width alone by 100 pt and adds Shift for the height
    (default/hypr/bindings/tiling.lua in basecamp/omarchy at c5b4db7). Steve's Option
    minus and equal run `resize smart` by 100 pt, and by 50 with Shift.
  - The frame never goes below the window's minimum or 20 pt, the floor of a modifier
    drag's resize ([modifier-drags.md](modifier-drags.md)). It also stays in the area of
    its workspace's display, moved in from an edge it would cross, as the floating check
    fits a window it brings to another display ([displays.md](displays.md)). Hyprland's
    `resizeTarget` lets a window grow past the monitor's edge. Where a minimum is larger
    than the area, the area wins. A press that changes nothing does nothing.
  - A floating window in fullscreen keeps the display's area, as Hyprland's `resize` refuses
    a fullscreen window (`Actions::resize` in src/config/shared/actions/ConfigActions.cpp).
  - Left out: a size the app changes from the one written, as below a minimum WindowServer
    does not hold, above a maximum, or to keep an aspect ratio. The window keeps the
    target's top left corner, so its center moves by half the change. The 100 ms retry
    after a refusal writes tiles alone ([geometry.md](geometry.md)), so no minimum is
    recorded, and each press at such a minimum moves the window by half the amount.
    Writing the position again around the target's center at a read back of another size
    (`.frameApplied`) would keep the center. IINA, Pixea and FaceTime float in Steve's
    config and keep their aspect ratio under a user's resize; whether they keep it under an
    Accessibility write is unmeasured. A drift of one's center seen live at a resize calls
    for that write.
- `fullscreen` gives the focused window the display's area, tiled or floating, and a second
  `fullscreen` gives it back its place. One window of a workspace covers the area at a time,
  so `fullscreen` on another window moves it there. The area leaves out the menu bar and the
  Dock; Hyprland's covers the whole monitor. Before this, `fullscreen` on a floating window
  did nothing, where Hyprland's covers the monitor as it does for a tile and gives the
  window back its floating box on the way out: `setWindowFullscreenModeInternal` calls
  `CDefaultFloatingAlgorithm::recenter`, which sets the box that algorithm last gave the
  window (src/managers/fullscreen/FullscreenController.cpp, Hyprland main at e368c13).
  - Kosmos keeps no floating frames, as WindowServer has them, so the workspace keeps the
    one frame its floating fullscreen window had before (`Workspace.frameBeforeFullscreen`),
    as the inventory last read it when the command ran, or where a write of Kosmos's still
    in flight puts the window. So a second `fullscreen` pressed before the write back of the
    first one lands keeps the frame from before, where the inventory still has the display's
    area. A floating window with no frame stays out of fullscreen. Parked since, the window
    keeps the frame on its parked place (`Parked.frameBeforeFullscreen`).
  - Fullscreen ends for a floating window where it ends for a tiled one, and the window goes
    back to that frame: at a second `fullscreen` or one on another window, a focus on a tile
    of its workspace, by a command, a click, Command-Tab or a new window keyed, a move to
    another workspace or display, and a park: a minimize, a hide or native fullscreen. A
    parked window goes back to the frame as it returns. `layout floating tiling` tiles it,
    and a close leaves nothing to put back. Another floating window focused comes up over
    it, and it stays in fullscreen, as Hyprland brings a floating window to the top over a
    fullscreen one (`onFullscreenWorkspaceFocusWindow` in src/desktop/state/FocusState.cpp).
    A switch to another workspace and back keeps it, and so does a display change, on the
    display its workspace moves to.
  - A focus that ends a fullscreen, tiled or floating, lays the workspace out at once. Before
    this, Kosmos adopting a key window macOS reported, as at Command-Tab to another tile,
    ended a tiled window's fullscreen and wrote no frame until the next plan, so that window
    kept the display under the one raised. A return to another workspace that keeps the
    focus on a tile under the fullscreen window lays the focused workspace out too. Kosmos
    knows no path to that focus since `layout floating tiling` and a profile merge keep the
    focus off such a tile (below).
  - While a window of the workspace is in fullscreen, tiled or floating, a focus in a
    direction sees that window and the workspace's floating windows, never the tiles under
    it, and compares their centers. The fullscreen window's center is the display area's.
    - From any of them the focus goes to the nearest of those whose center lies that way,
      by the distance between centers, the most recently focused on a tie. A floating window centered exactly with the
      fullscreen window lies right of it and below it. Each press one way goes to a center
      further that way, so presses never loop: with a floating window on the right half,
      right goes from the fullscreen window to it and then to the next display, and left
      from it goes back to the fullscreen window.
    - With none that way, `--boundaries all-monitors-outer-frame` goes on to the display in
      the direction, from the focused window's frame, which for the fullscreen window is
      the display's area, and with no display there nothing happens
      ([displays.md](displays.md)). The window stays in fullscreen throughout.
    - A focus that comes in from another display lands on the one whose center is nearest
      the edge it crosses, the most recently focused on a tie.
    - The fullscreen window takes the keyboard without coming forward over a floating
      window that overlaps it, as any tile does, at a focus in a direction, a hover or a
      switch back to its workspace, and a floating window focused comes up
      ([focus-paths.md](focus-paths.md)). At a click, an app's activation or a new dialog, macOS brings
      the clicked window, the app's key window or the dialog forward, and Kosmos adopts the
      focus. So the floating windows stay in reach after a click brings the fullscreen
      window over them. `fullscreen` toggled off asks for no focus, so they stay on top of
      the layout too.
    - Hyprland's `CWindowQuery::inDirection` takes the monitor's box as a fullscreen
      window's frame and needs a window whose edge meets it, so from a fullscreen window it
      reaches only other displays (src/desktop/state/WindowQuery.cpp, Hyprland main at
      8e9a538). Steve asked for the floating windows too.
    - Before, the focus walked the tree from the fullscreen window or a floating window,
      reached a tile under the fullscreen window and ended the fullscreen.
  - The frame goes back on its workspace's display: as it was where its center is on that
    display, else moved there as the floating check moves a window
    ([displays.md](displays.md)), or into the area from off every display. So a window that
    went fullscreen on a display since unplugged comes back on the display its workspace
    moved to.
  - A drag ends it where the drag puts it, and the frame from before goes: a move of the
    window by more than 10 pt (`TitleBarDrag.dragThreshold`) from its frame at the press,
    or a resize by more than that on an axis, by the title bar, an edge or a modifier drag.
    Counted from the press, a window its app keeps short of the area, as a fixed size
    window, stays in fullscreen at a click that jitters its title bar. A tiled fullscreen
    window leaves fullscreen only as a title-bar move or a left-button modifier drag past
    10 pt lifts it ([displays.md](displays.md)): an edge resize goes back to the area at the
    mouse up, and a right-button modifier drag resizes nothing. Hyprland gives a dragged
    fullscreen window its floating size back, centered on the pointer
    (`binds:drag_center_window`, src/layout/supplementary/DragController.cpp); Kosmos
    keeps the frame the drag gives it.
  - A focus that reaches a tile under a fullscreen window some other way, as Command-Tab, a
    click, a notification or an app activation, ends the fullscreen, lays the workspace out
    and focuses the tile. That is Hyprland's default, `misc:on_focus_under_fullscreen = 2`
    (`onFullscreenWorkspaceFocusWindow` in src/desktop/state/FocusState.cpp). Omarchy sets
    it to 1, so the tile takes the fullscreen over (default/hypr/looknfeel.lua in
    basecamp/omarchy at e1614f2); Kosmos uses Hyprland's default.
    `layout floating tiling` or a rule on its title that tiles the focused floating window
    ends it the same way. Before, the window became a focused tile under the fullscreen
    window, where no focus in a direction found it.
  - Hyprland's `movetoworkspace` takes the window out of fullscreen and puts it back in on
    the workspace it moves to (`CGlobalWindowController::moveWindowToWorkspace`). Kosmos
    ends fullscreen there, for tiled and floating windows alike.
  - A profile that merges away a workspace keeps its floating fullscreen window in
    fullscreen on the workspace it joins, with its frame from before, when that workspace
    has no fullscreen window (`Session.carry`). Steve's laptop profile merges 6 to 0 into 1
    to 5, so an unplug to the laptop alone takes this path. The resync after the profile
    change gives the window its new display's area, and the workspace coming back takes it
    out of the one it joined, back into fullscreen on its own. The window takes that
    workspace's focus, so no tile under it keeps the focus.
  - Left out: where the workspace it joins has a fullscreen window already, and for a
    window parked from fullscreen, the merge keeps no frame from before. The first keeps the
    display's size out of fullscreen, and the second returns where macOS puts it. The
    resync writes no floating frame to put them back. Carrying those frames from
    `Session.reconfigure` into that resync would cover both.
- `focus` in a direction goes up the tree to the nearest container along the direction
  with a sibling on that side, as i3's `get_tree_next` does, then to the window over there.
  The sibling's windows at its edge facing the focused window are the first or last child
  of each container along the direction and every child of each container across it. Of
  those whose span across the direction overlaps the focused window's, the most recently
  focused takes the focus, or the last one when none of them was focused, as Hyprland's
  `movefocus` picks by default. An overlap of 1 pt or less counts as none, as Hyprland's
  `intersectLength <= 1` has it, so a window that meets the focused one only at a corner or
  along a line is not over there. When none overlaps, the nearest takes the focus, by the
  gap between its span and the focused window's, the most recently focused of the nearest
  on a tie. So from Ghostty left of Chrome over Finder, with Finder used last,
  `focus right` reaches Finder from a Ghostty at full height or over y 0 to 800 of 1080,
  and Chrome from a Ghostty in the top half, which Finder does not overlap. The workspace's
  floating windows count as tiles, as AeroSpace's `focus` counts them (FocusCommand.swift,
  `makeFloatingWindowsSeenAsTiling`, at 5f08f9c), so the keyboard reaches a floating window
  a tile covers ([focus-follows-mouse.md](focus-follows-mouse.md)). A workspace with a
  fullscreen window compares centers instead (above).
  - Each floating window stands in the container of the tile under its center, just
    before that tile, or just after it when its center is at or past the tile's center
    along the container. The tile under a center is the one whose share of the tiling
    rectangle, with no gaps, holds it, as AeroSpace's virtual rectangles do, and a center
    off that rectangle counts at its nearest point there. A floating window centered
    between two side by side tiles therefore stands between them: from the left tile,
    `focus right` reaches it, and again reaches the right tile. Windows at one place go in
    the order of their centers along the container, and stacking plays no part.
  - With no tiles, the floating windows stand in the root in the order of their centers,
    so the arrows walk between them, as on Steve's workspace 4, which holds only floating
    Chrome windows. AeroSpace does the same (FocusCommandTest.swift,
    `testFocusOverFloatingWindows`).
  - The frames are the ones the inventory last heard from WindowServer, which the
    pointer's center uses too ([focus-follows-mouse.md](focus-follows-mouse.md)), or where
    a write of Kosmos's in flight puts the window, so the command waits on no read. Only the
    focused workspace's floating windows count, and on a cross the target workspace's, and
    parked windows never do: minimized, hidden with their app or in native fullscreen.
  - A floating window's place in the tree decides only whether it stands at the edge; its
    overlap is its own frame's. Each window counts by its own focus. AeroSpace's
    temporary placement marks each floating window most recently focused, which its source
    calls a bug ("floating windows break mru").
  - Focusing a floating window raises it and centers the pointer on it as any focus does
    ([focus-paths.md](focus-paths.md) and [focus-follows-mouse.md](focus-follows-mouse.md)).
  - Hyprland's `movefocus` looks among windows of the focused window's kind first: from a
    tile, the tiles beside it on that side, and the floating windows only when no tile is
    there; from a floating window, the floating windows by angle and distance
    (`CWindowQuery::inDirection` in src/desktop/state/WindowQuery.cpp, Hyprland main at
    e368c13). From either of two side by side tiles the other tile is there, so a floating
    window centered between them is never reached from a tile. Kosmos follows AeroSpace
    here, where [overview.md, section 1](overview.md#1-goal-and-constraints) would follow Omarchy, because only AeroSpace's rule reaches that
    window. Steve chose it.
  - A focus that crosses to another display ([displays.md](displays.md)) enters the
    workspace there the same way, with that whole workspace as the sibling and the frame
    the focused window has on its own display, so it lands at the edge it crosses. That
    workspace's floating windows count as tiles, as above. A workspace with a fullscreen
    window takes the focus by centers, as above, and an empty workspace takes the focus
    with no window. From an empty workspace, with no window to overlap,
    the most recently focused window at the edge takes the focus.
  - Before this, the focus went into the sibling by focus order, the child holding the
    most recently focused window at each level, and into another display's workspace by
    its most recently focused window. With the left panel showing Discord
    and the main panel showing Helium left of Outlook, Command-Tab to Discord and
    then `focus right` reached Outlook where Helium stood at the edge. The directional edge
    rule reaches the window at the crossing edge instead, within a workspace too.
  - Hyprland's `movefocus` looks at the windows of the workspaces every display shows, and
    takes one whose edge meets the focused window's (within 2 px, or overlapping it by at
    most half the smaller size), with a span across the direction that overlaps it by more
    than 1 px. With `binds:focus_preferred_method` at its default of 0, which Steve's
    Omarchy keeps, it takes the most recently focused of those; with 1, the one that
    overlaps most (`CWindowQuery::inDirection` at e368c13). Kosmos takes the same window
    from the sibling's edge, and falls back to the nearest one where none overlaps.
  - AeroSpace goes into the sibling by `findLeafWindowRecursive(snappedTo:
    direction.opposite)` (FocusCommand.swift in aerospace-steez at 40b2b44d, which upstream
    39e51904 matches). It takes the first or last child along the direction, and across it
    the child holding the most recently focused window, whatever its overlap. From a Ghostty
    in the top half it reaches Finder, where Kosmos reaches Chrome, since Finder does not
    overlap it. Its most recent child is
    the one holding the most recently focused window anywhere below, where Kosmos compares
    the edge windows' own focus. It enters another display's workspace that way only when
    `wrap-around-all-monitors` wraps to the display at the other end
    (`hitAllMonitorsOuterFrameBoundaries`). Crossing to the next display it focuses the
    workspace's most recently focused window through `focusWorkspace` (focus.swift), so it
    too reached Outlook.
