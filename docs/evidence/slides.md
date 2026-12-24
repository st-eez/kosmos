# Historical slide design (removed on macOS 27.3+)

Slides were removed when macOS 27.3 disabled private bridged Space transforms
([hiding.md](../hiding.md)). Window relayouts and workspace switches now jump directly to
their target frames, and `animations` in config defaults to `false` (setting
`animations = true` shows a status-menu note that slide animations are unavailable).
Everything below preserves the removed slide design and measurements for reference only.

- The previous slide design (`Slides.swift`, `KosmosCore/Slide.swift`) eased relayouts over
  0.38 s along easeOutQuint, cubic-bezier(0.23, 1, 0.32, 1), and popped new windows in from
  87% of their size about their center and alpha 0 over 0.41 s, using a bridged Space pool
  at level 1:
  - The window joins a Space of a pool, shown in place at level 1, one above the desktop
    Space's, and keeps its ordinary Space. Its frame goes through the ledger and its worker
    once, as any write. The Space's transform shows it where it showed, then eases to its
    frame. A display link per display, at that display's rate, steps the windows sliding on
    it, and stops once none is left; at the end the Space goes back to identity and the
    window leaves it. The links call back on a thread of their own (`kosmos.slide.links`)
    and every display frame is stepped on one serial queue (`kosmos.slide.frames`), so no
    main actor work delays a display frame. The main actor starts each slide, retargets it,
    and finishes it when a display frame hands it the end.
  - A window a switch reveals starts its slide from where its row has it, its old tile,
    and joins its Space while still in the holding Space, where it stays concealed; the
    batch that removes it from the holding Space goes after, from the bridge queue, and
    shows it where its slide has it by then (`kosmos-probe reveal-slide`,
    [hiding.md](../hiding.md)). A batch that waits for another window's write leaves it
    sliding concealed. Its ring shows from the border update at the batch's completion
    ([borders.md](../borders.md)).
  - Each display frame's transforms, alphas and rings go out together a quarter of a
    refresh after the vsync that the link's callback reports, and show a refresh after the
    link's target.
    WindowServer takes a change into the next composite only until about 0.3 ms after the
    vsync, and the link calls back 0.05 ms after it (`kosmos-probe slide-sync`, built-in
    display at 120 Hz, September 26, 2026). Sent from the callback, a transform made that
    composite or missed it by chance, and the border's ring, committed after the
    callback's border work, missed it more often. In the probe:
    - With both sent from the callback, as Kosmos sent them until then, the refresh after
      a slide's first move showed nothing new in 6 of 10 and 7 of 8 slides, and the ring
      showed with its window in 91 of 136 and 86 of 122 frames. Sent a quarter of a refresh
      later, 1 of 10 and 2 of 8 slides held, and the ring showed with its window in 137 of
      137 and 116 of 122 frames.
    - A ring sent 0.5 ms after its transform, as the border work delayed it, trailed the
      window in 97 of 132 frames. Both sent 0.3 ms after the vsync put every transform a
      refresh after its target and the ring ahead of it in 87 of 116 frames.
    - With the backdrop redrawn at every display frame, as on a busy screen, transforms
      sent from the callback showed at their target in a slide's first frames and a refresh
      after it later on, in two runs of three. The first run of the frame benchmark
      (`script/bench-frames.sh`, branch bench, September 26, 2026, with Moonlight
      streaming) showed the same in move right steps 26 and 42: the first frame showed at
      its target, the next came two refreshes later, and every later frame showed a refresh
      after its target, a double first step and then no change for a refresh.
    - The cost is the first move's latency. Deferred, the first move showed 25.5 ms after
      the first callback's timestamp in 16 of 18 slides and 33.8 ms in 2. Sent from the
      callback, it showed at 8.8 ms, the first frame's target, in 7 of 18 slides, and at
      17.2 or 25.5 ms in the rest. The built-in display showed nothing new for the refresh
      after a slide's first change in 35 of 36 slides, whatever the change: the window's
      first move, or the border's resize or the window joining its Space, which come before
      a deferred first frame. So deferred, the first move carries two display frames'
      steps, and sent from the callback, the first move is followed by a refresh with
      nothing new. Whether a display at a fixed refresh rate skips that refresh is
      unmeasured.
    - The ceilings:
      - The cut-off and the deferred send were measured on the built-in display at 120 Hz
        only, with the screen otherwise still. The probe records only the built-in display.
        External and fixed-rate displays, Steve's twin ASUS panels among them, are
        unmeasured, as is the deferred send on a busy screen. The upgrade is a display
        argument for `kosmos-probe slide-sync` and a run of its `deferred` mode with the
        display kept busy, as its `warm` mode keeps it.
      - A frame goes a quarter of a refresh after its vsync however late its callback ran,
        plus dispatch's timer leeway, and later when another display's step or a landing's
        read holds the lock the step takes. In `kosmos-probe slide-sync` on September 27,
        2026, steps from a link on its own thread went out 3.0 ms after the vsync at the
        median and 4.1 ms at most, the quarter point being 2.08 ms.
      - The links ran on the main run loop until September 27, 2026, and main actor work
        cost them frames. In the live log of September 25 and 26, 84 of 721 relayouts lost
        5 or more of a slide's 45 display frames, and 80 of the 90 vsyncs lost in bursts of
        3 or more on September 26, 22:44, came while Spotify's write landed on the left
        panel, with the main actor blocked 20 to 60 ms each time. In the second frame
        benchmark run, 2,812 of 8,826 slide frames were stepped 7.1 to 8.1 ms after their
        vsync, where the ring missed the composite its transforms made. Those callbacks came
        at a steady offset for whole slides, 4.2 ms after their vsync in 24 of 25 link runs
        of the frame benchmark at 23:42 on September 26 and 6.1 ms in 5 of 15 in the live log
        of September 27, 14:07, which blocking the probe's main thread never produced, so
        its cause is unexplained. On a thread of their own the links called back 0.05 ms
        after the vsync at the median and 2.1 ms at most, none of 2,722 past the quarter
        point. A callback past it steps its frame at once; if the frame line shows such
        callbacks, branch `frames` has the upgrade, a late callback's frame stepped at the
        next vsync's quarter point for that vsync's target.
      - With the main thread blocked 20 to 60 ms at a time, a link on the main run loop lost
        302 vsyncs in 20 slides of `kosmos-probe slide-sync` (its `mainbusy` mode), and one
        on a thread of its own, its steps on a serial queue, lost none, the ring within 2
        points of its window in 921 of 922 frames (`threadbusy`). In `kosmos-probe
        slide-links`, both displays' links on one thread lost none with the main thread
        blocked the same way (`threadbusy`), where on the main run loop they lost 379 and 371
        (`bothbusy`), each step going out at most 2.4 ms after its quarter point.
      - A slide's first display frame waits for its ring's hand-off at the end of its
        relayout's main actor turn when its ring shows, and for nothing when none does
        ([borders.md](../borders.md)). The hand-off no longer waits for the border windows
        ordered in or put back for other windows, or for the ready ones. In the 10
        relayouts of the debug log of September 27, 14:56, 29.2 ms went from the relayout's
        log line to its first step at the median and 41.9 ms at most, while two starts held
        the main actor 19.6 and 24.8 ms ordering a ready border window below Ghostty. In
        `kosmos-probe slide-sync` with the main thread blocked 19.6 to 24.8
        ms right after each start, a link on the main run loop stepped first 27.1 ms after
        the start at the median and 31.4 ms at most (`startbusy`), and one on a thread of
        its own 8.9 and 13.1 ms (`threadstart`), as with the main thread free (9.8 ms,
        `thread`).
      - A step still waits on WindowServer for its sends and the rings' commit, so a
        WindowServer stall still costs frames, and a slide's start and end still wait for
        the main actor. How many frames Kosmos's own slides lose now is open until the live
        test.
  - At debug level the slide log gives each display frame: how long after the link's
    timestamp it was stepped, when its callback came and its target, how long it waited for
    the lock the landing reads take, how long its transforms and then its rings took under
    that lock, and the frame each sliding window shows at and whether its transform
    changed; and each read that set a window's transform for a new frame.
    `script/bench-frames.sh` streams the log at debug level, so each step's lines place its
    captured frames against the frames Kosmos set.
    - The rings go under the lock so that a ring handed from the main actor is never placed
      from an older frame than a step's ([borders.md](../borders.md)). The rings' transaction
      took 0.018 ms at the median and 0.154 ms at most in `kosmos-probe slide-sync`
      (`threadbusy`, September 27, 2026), against reads 0.1 ms apart, so a landing's read
      waits that long at most behind it.
    - The ceiling is Core Animation's global lock, which the transaction takes. With the
      main thread holding that lock 20 to 60 ms at a time (`threadlocked`), the transaction
      waited up to 57.6 ms, the steps queued behind it went out up to 52 ms late, and the
      ring trailed its window by a display frame in 50 of 818 frames. Kosmos's slide start
      work does not hold it. In `kosmos-probe ca-lock` (September 27, 2026), 480 calls in
      three runs, two of them with WindowServer kept busy, framed a border window to cover
      the built-in display, ordered it in below a window that had just joined an animation
      Space, ordered it out and made a new one. They took up to 21.4 ms, and a ring's
      transaction on another thread waited 0.010 ms at most for the lock during any of
      them, against 5 ms with the main thread holding it 5 ms. The longest ring transaction
      under way during them, 1.3 ms, waited on WindowServer. Whether other main actor work
      holds the lock long is unmeasured, and a frame line whose rings take over a
      millisecond shows it. The upgrade places the rings on a queue of their own after the
      unlock, each placement checked against a generation the lock hands out, so neither
      the reads nor the next display frame's transforms wait for it.
  - WindowServer applies a Space's transform to each window the Space shows in that
    window's own coordinates, origin at its top left and y down, and maps where a point
    shows to the window's point: a translation of 300 in x shows the window 300 points
    left, and a scale of 2 shows it at half size, its top left corner in place. The hit
    test and the window list's bounds follow; SkyLight's bounds and the Accessibility frame
    do not (kosmos-probe space-anim, branch spaceanim).
  - A transform lands within about 0.4 ms, where an Accessibility write lands with the
    app's next commit, 9 ms later at the median and 15 ms at most, so the two cannot land
    together (kosmos-probe space-anim and its demo, branch spaceanim). A transform sent
    before the write lands, with the write, or with a barrier between, showed the window
    displaced backwards for 5 to 17 ms in 10 of 10 swaps. So the transform follows the
    frame instead: reads of the window's row off the main thread set the transform for
    each new frame WindowServer gives it. In the demo, reads every 0.1 ms left the window
    at its new place for one read of 10 swaps. The reads come every 0.1 ms within 20 ms of
    a window's write, its read back or a new frame, and every 1 ms after; a row a read
    misses tells nothing.
  - A landing can show its window off its slide for a refresh, a ceiling Kosmos accepts. In
    about one in eight steps that slide windows, a window shows for one refresh, about
    8 ms at 120 Hz, at its new frame without its Space's offset, displaced by up to its
    whole move: 31 of 240 steps in the first frame benchmark run, which found landings by
    reads alone, as Kosmos does now. The second run's 59 of 240 steps do not measure Kosmos
    now. That build also sent the transform at each move and resize event, since taken out,
    and the run changed its analyzer and capture. The displaced refresh comes more often
    when WindowServer is busy, since a read waits for it, 1.4 ms at the median and 5 ms at
    p90 in the live log of September 25 and 26, 2026, against 0.018 ms on an idle Mac in
    `kosmos-probe slide-landing`. The app commits its frame change on its own schedule, and
    no API lets Kosmos commit the Space's transform in the same composite, so a landing
    WindowServer composites before a read finds it shows without its transform. Steve
    watched 120 fps recordings at full resolution and could not see it at normal speed. An
    upgrade waits for Steve to notice it in normal use.
    - The evidence:
      - WindowServer takes a change into the next composite only until about 0.3 ms after
        the vsync (`kosmos-probe slide-sync`, September 26, 2026).
      - On an idle Mac, reads as Kosmos makes them, reads back to back, and a transform
        sent at the window's move (806) or resize (807) event each left the window
        displaced in 0 to 2 of 16 landings (`kosmos-probe slide-landing`, with and without
        `--size`, September 26, 2026).
      - With reads alone, displaced frames came in 31 of the 240 steps, besides 17 the
        analyzer made (the first frame benchmark run, `script/bench-frames.sh`, September
        26, 2026).
      - With the transform also sent at each 806 and 807 in WindowServer's callback, which
        runs on the main thread, the event set the transform first in 123 of 583 landings,
        and displaced frames came in 59 steps, up to 343 px in join-with (the second run,
        September 26, 2026, with its analyzer and capture changed as well). Kosmos went
        back to reads alone.
      - None of SkyLight's 79 bridged operations moves a window (the blip research of
        September 27, 2026, from SkyLight, WindowManager.app and QuartzCore on macOS 27).
      - WindowServer's rights check refuses a move, alpha or transform of another app's
        window from a connection without rights its owner granted or the Dock's
        entitlement, with Screen Recording or without (the blip research).
      - WindowManager.app, which runs Stage Manager and tiling, holds a window's move for
        the app's own Core Animation commit, by a fence the app's transaction carries and
        Kosmos cannot join (the blip research).
      - WindowServer draws another app's window into a `CAPluginLayer` only for the Dock, a
        connection entitled to it, or one holding rights on the window (the blip research).
      - 44 private SkyLight window calls, each made from a process of its own on a
        connection foreign to the window, as Kosmos's is, changed nothing on a test window
        that a child of the probe owns (`kosmos-probe api-sweep`, macOS 27 26A428,
        September 27, 2026). Besides 5 reads, the 39 calls that would change the window's
        frame, bounds, resolution, alpha, transform, Spaces, order, shape or level left it
        as it was, read back at once and 100 ms later, whatever they returned, and
        `SLSSetWindowTransformAtPlacement` crashed its own process. The run left out
        `SLSDisableUpdate` with `SLSReenableUpdate`, so the screen could not freeze, and
        `api-sweep --list` gives the 55 calls the probe never makes, for want of a
        signature or for a global effect.
    - The upgrades, each with its cost:
      - Writes timed to the refresh with the offset set ahead, for apps that commit fast.
        It is a probability game, since an app that commits after its transform lands shows
        its window displaced backwards instead, as the space-anim demo's swaps did.
      - A stand-in from a Screen Recording snapshot, as yabai animates windows. It costs a
        permission prompt and its re-approval after 30 days unused, the capture indicator
        flashing, protected video going black, about 50 ms a capture on macOS 27 (AltTab's
        measure), content frozen for the slide, and clicks on the stand-in lost.
      - Accessibility writes at each display frame, as Rift and glide animate. They stutter
        on an app slow to commit.
  - A write lands once WindowServer has the frame the worker read back after it, and the
    slide ends at that frame, so a window that rounds its size ends where it is, and one
    that refuses the move lands at once and slides back. A slide that is over holds its
    window at its end until the write lands, for 1 s after the write at most, the
    Accessibility timeout, and the reads follow the write that long.
  - A new relayout mid-slide continues from where the window shows, at the alpha it has.
    A write that does not slide ends the slide at once when it is to another frame, and is
    followed as the slide's own when it is to the same one, as the 100 ms retry after a
    refused size. A change of the window's frame during a press to a frame other than its
    newest write's target and read back, as when the user moves it, a modifier drag taking
    it, and a window concealed, parked, closed, on a workspace no longer shown or on a
    display that gains a native fullscreen window end the slide at once, before a batch
    conceals the window. So does a reload, a wake or an unlock, and a display change, both
    at AppKit's notification and when the change applies. Each stops every display link,
    since a link stops firing when its display goes and the next slide starts one on a
    display that has a screen. The notification also comes when the Dock changes a
    display's visible area. Ending slides there keeps a slide on a display that went from
    holding its window displaced through the 0.5 s wait for the burst to end
    ([displays.md](../displays.md)). A change to the write's own frame leaves the slide: the
    worker reads the frame back about 3 ms after the write and WindowServer takes it about
    9 ms later, so the other tiles' reflow at a title bar drag's lift lands with the button
    down.
  - An app shows its new window before Kosmos hears of it, so a window Kosmos places after
    launch that is ordered in already slides from where it shows to its place, as a
    relayout's window does, and stays put when that is its place. A pop hid it and faded it
    back. In seven Ghostty Command-N on September 25, 2026, each window was ordered in when
    Kosmos admitted it, 18 to 40 ms after its key report, so it showed opaque where Ghostty
    opened it for 2 to 5 frames at 120 Hz, then nothing until its write landed, then faded
    in (live log). At 60 fps, each of five Activity Monitor reopens showed the window for 1
    frame, then nothing for 1 or 2 frames, then faded it in over about 0.4 s (screen
    recording, September 25, 2026). A window its app closed and kept, then orders in again,
    shows at its old frame, and a hidden tab dragged out of its group shows for the pairing
    window before it takes a place ([tree.md](../tree.md)), so they slide from there too. A
    reopen that waits the pairing window slides after the wait, the ceiling
    [tree.md](../tree.md) names.
  - Only a window still ordered out when Kosmos places it pops in, as Discord's was,
    admitted 47 ms before its order-in (live log, September 25, 2026). Kosmos reads from
    WindowServer the row of a window it places that would slide or pop, since the
    inventory's row can lag an order-in whose read is under way. The pop's Space turns
    transparent before the window joins it, and the window pops in where its write landed.
    A write that has not landed after 0.25 s, as a launching app's, pops the window in at
    its target, and the reads follow it until it lands. The ceiling: an order-in between
    that read and the Space turning transparent, in the same main actor turn, shows the
    window until then, and whether a window added to a Space while ordered out stays in it
    once ordered in is unmeasured. If it leaves, the window shows where its app ordered it
    in, then jumps to its place when its write lands. Adding each candidate window of a
    regular app to a transparent Space of the pool at its first row, before its
    Accessibility facts, would remove both, once a probe shows that the add outlasts the
    order-in.
  - A window's border follows the frame the slide shows it at, at each display frame,
    from outside the animation Space ([borders.md](../borders.md)).
  - A window slides only while Kosmos can conceal, with the guardian ready and every
    bridged operation present, and each Space of the pool is recorded before any window
    enters it ([hiding.md](../hiding.md)). Kosmos makes 8 when animations first turn on, and
    a window that finds none free jumps and is logged. Turning animations off ends every
    slide and keeps the Spaces. Quit ends every slide, then recovery destroys the Spaces.
  - A slide's Space goes back to the pool once a barrier and a read of its windows, off
    the main thread, show its window out of it. A Space that still lists the window, as
    after a removal that did not land, or whose read fails, leaves the pool and is logged,
    since its next slide would move the window too. The ceiling: the window stays in the
    Space, above the desktop Space's windows, until the quit, the guardian's or the next
    start's recovery takes it out; if the log shows such a Space, the upgrade is to send
    the removal again and read once more. Another window the Space lists is logged and
    left, so a JankyBorders border window yet to follow its window out, as border windows
    follow the windows they border in and out of the holding Space
    ([hiding.md](../hiding.md)), takes no Space from the pool.
  - A Space of the pool shows over whatever Space its display shows, so a slide on a
    display showing a native fullscreen Space would draw over the fullscreen app. So no
    window slides to or from a display that holds a native fullscreen window, as the
    inventory last read its frame, unless it holds the key window while no fullscreen
    Space shows, as the focus gate judges it from the key window ([focus.md](../focus.md)):
    the user works on its desktop Space. The ceiling: another display that holds one
    slides nothing while it shows its desktop Space too. A slide under way when the user
    swipes its display to the fullscreen Space draws over the fullscreen app until the
    slide ends, 0.38 s after it began, or later while its write has not landed, and so
    does a relayout there before the report that the fullscreen window is key. Reading
    each display's current Space would tell them apart.
  - Limits, unmeasured: a resize scales the window's old content, so it stretches until
    the slide ends; a sliding window draws above every window of the desktop Space,
    floating windows included, and two sliding windows, whose Spaces share one level,
    stack in an order no probe read; a Space at level 1 was measured on the built-in
    display only; the reads stop once the write lands, so a later change the app makes on
    its own shows displaced until the slide ends; and a slide's bridged operations go from
    the main thread and the slide queue while the bridge queue sends its batches.
    `script/bench-relayout.sh` times the CPU of Kosmos, the app, WindowManager and
    WindowServer with animations on and off, and counts the reads.
  - Open until the live test: `kill -9` of Kosmos mid-slide and mid-pop, after which the
    guardian's recovery should show the window at its own frame and alpha 1, out of the
    pool's Space; a display unplugged or the lid closed mid-slide, after which the next
    slide should run; a relayout on a display showing a native fullscreen Space, which
    should jump, and one on its desktop Space with the key window, which should slide;
    and how Steve's slides start now that each display frame goes a quarter of a refresh
    after its callback: the frame benchmark's latency, jumps and skips in slides, with the
    slide log's frame lines.
