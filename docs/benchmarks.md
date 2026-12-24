# Relayout and frame benchmarks

Benchmarks for window geometry and workspace switches (`script/bench-relayout.sh`,
`script/bench-frames.sh`, `KosmosBench`, `kosmos-probe bench-frames`). See
[geometry.md](geometry.md) for frame writes and [evidence/slides.md](evidence/slides.md)
for historical slide animation metrics. Note that `KosmosBench`'s log parser was built
around the pre-macOS 27.3 bridged-Space and slide log format, so slide-specific and
bridge-completion columns stay empty on macOS 27.3+.

- The bench's latency is to the last frame change the stub saw for a step, the final
  frame Kosmos wrote, and to the log line of each window's final write, which Kosmos logs
  after reading the frame back, in millisecond steps. Each step's next response is a
  `list-workspaces` query sent as soon as the step's command answers, which Kosmos
  answers on the main actor. CPU times come
  from `ps -o time=` in 10 ms steps, fine for a run's total divided by its relayouts.
  WindowServer's include every other app's drawing, so the summary also gives each
  process's time over 10 s of rest with the windows tiled, scaled to the run's length.
  The stub prints a line per frame change, a cost both modes share. A real app's window,
  given by id, reports no frames of its own, so its latency is to its final write in
  Kosmos's log, and its CPU is its app's main process, without the helper processes that
  draw it. The summary records each app's AXEnhancedUserInterface (`kosmos-probe eui`),
  which makes Chrome and Firefox animate Accessibility moves themselves.
- `script/bench-frames.sh` measures what the screen shows, frame by frame, for the
  actions Steve uses: workspace switches, to and from an empty workspace too,
  `move-node-to-workspace --focus-follows-window` into a hidden workspace with windows,
  focus moves, resize, balance, join, flatten, move and fullscreen relayouts, a new
  window, a close, and a window ordered out and in again. `kosmos-probe bench-frames`
  records the built-in display with ScreenCaptureKit at its refresh rate, in sRGB, at 2
  points a pixel, below the menu bar and the notch. It runs as the terminal's child and uses the terminal's
  Screen Recording permission: it checks it with `CGPreflightScreenCaptureAccess` and
  exits without it, since asking would prompt. It also exits before recording when the
  run's workspace is on another display. Frames stay in memory until the step's
  figures are written (KosmosBench, tested on synthetic frames in KosmosBenchTests).
  - The stub paints each window one color of a palette, with no shadow, title or open
    animation, so a frame's pixels say which window each shows. A window of Steve's
    given by id is what the stub windows, the wallpaper and their rings leave. With
    `--slow` the stub holds its main thread at each new frame, so its writes answer and
    land late, as a busy app's do.
  - A step runs from the frame before its command until nothing has changed for 0.4 s, at
    least 0.6 s after the send, and ends with no change after 1.5 s or cut off at 4 s. A
    pixel differs when a channel differs by more than 24 levels, and a frame with fewer
    than 8 pixels that differ from the last kept one is dropped, so each kept frame is a
    change and a gap between kept frames is refreshes that showed nothing new.
  - Latency is from the send to the first changed frame, and includes the CLI's launch.
    Frames and span count the changed frames from the first to the last. In a switch or
    a focus move, the windows, the border and the key each settle at the last frame that
    changed them: the stub windows' pixels, the ring outside their edges, and their
    title bar buttons, which turn from gray to color as the window becomes key. So a
    revealing switch shows how long its border and its key come after its windows, the
    cost of showing the border before the focus request.
  - A sliding window's place in each frame is how far along the line from its start to
    its end its pixels fit best, since a slide mixes origin and size by one eased
    fraction. Other windows' pixels count neither way, as they pass over and under it, and
    neither do those along the frame's edges, since the start and the end are whole pixels
    and a window can show a row off the line between them: in the second run's fullscreen
    off, one row held the fit still for 125 ms over the windows it uncovered. Among equal
    fits the frame holding fewest of the other windows' pixels wins, then the one that fits
    the edges too, then the smallest, so a window growing over others, as in fullscreen, or
    filling the screen is placed by its own edges. Any window whose frame changes slides,
    as join-with and flatten slide one 3 points. A window new to the screen that first shows inside where
    it ends was uncovered in place and does not move. The slide's start is where the samples put it
    on the easing curve. A skip is a window still for one refresh, and a stall for two or
    more, while the easing moves it 2 pixels a refresh or more; a jump is a frame that takes it further than the easing by 10% of its way
    or 8 pixels, and a backward move one that takes it back. A displaced frame shows the
    window that far off its way, or a quarter of it off the line, for one frame between
    frames on it, as when a write lands before the read that sets its transform: the
    window then shows offset by its whole move, so the search runs a whole way before the
    start and past the end.
  - A flash in a slide is pixels that match neither the state before nor after, more than
    5 pixels outside every sliding window's fitted frame, which takes in its border, and
    outside the wallpaper its path uncovers. In a switch or a focus move, any frame
    between the states counts: a flash when pixels match neither, `partial` when part of
    the screen has changed and part not, as a border that moves a frame after the
    windows, and `revert` when the screen shows the state
    before again after it changed. What apps draw in their windows is left out: in a
    slide inside each window that stays put, and in a switch or focus move inside each
    window before or after it, as a revealed window's title bar buttons turn to color once
    it takes the key, and so is the whole corner the buttons sit in, since their edges
    blend with the window's color. Where the border moves, a pixel along a window's edge
    or in its rounded corners that matches neither state is the border not yet as after,
    since the capture blends the edge with the border or the wallpaper beside it: it
    counts toward `partial` and border ms. A window crossing under another has no place
    while hidden, and no stall is counted across those frames.
  - Each step is matched to Kosmos's log from its send to its settle, streamed at
    debug level with signposts: each switch's total, its wait for writes to land (`held`)
    and its batch completion on the main actor, its bridge time less the parts the line
    names; each slide's display frames stepped, its landing and the time between the
    reads that follow its write; the slowest slide display frame; and the inventory's
    Space membership events. Under each event in kosmos-steps.txt print the log lines
    during a stall, and for any other motion event the lines about its window, the
    display frames that say where Kosmos showed it among them. The summary also gives the CPU per step of Kosmos,
    WindowServer, the stub, the capture and SketchyBar. The capture reads Notification
    Center's windows on the display 5 times a second and names the steps a banner showed
    in; the script keeps the display awake with `caffeinate` and asks for Do Not Disturb.
  - The ceilings: a stray window drawn inside a sliding window's frame is taken for one
    it passes; a pop gives no position until it is nearly opaque; a frame the capture
    drops shows as a stall, and a capture held to 60 Hz would show every slide stalled,
    so the summary gives the median time between frames in slides, 8.3 ms at 120 Hz.
    Whether ScreenCaptureKit shows a Space's transform as the screen does is unmeasured;
    a slide recorded in about 45 frames settles it. The run leaves out drags and key
    presses, since it sends no input, the hotkey path, pops of windows ordered out when
    Kosmos places them, which the stub's windows never are, and other displays.
