# Kosmos

A tree tiling window manager for macOS, built for fast workspace switching.

*Kosmos* is Greek for order and arrangement, the root of "cosmetic".

**Status:** early development. Kosmos runs in observer mode: it tracks every window and
follows focus next to another window manager, and moves nothing yet. The design is in
[docs/](docs/README.md), one doc per component, and the TLA+ spec of the workspace switch
is in [tla/](tla/README.md).

## Goals

- **Fast switches.** A workspace switch should cost a few milliseconds of the window
  manager's own work. The optimized AeroSpace fork this project grew out of spends 35 ms.
- **Nothing extra on the switch path:** no process launches, file writes or menu bar
  redraws.
- **No lost windows.** Hidden windows are always recoverable, including after a crash or
  a `kill -9`.
- **SIP stays on.** No scripting additions and no Dock injection.
- **Measured design.** Every choice rests on a measurement or a cited source, and the
  concurrency design is specified in TLA+ before it is written.

## Design at a glance

- **Tiling:** logical workspaces with i3-style tree tiling. Sizes are stored as fractions.
- **Hiding:** windows of hidden workspaces move into a concealed native Space. A switch
  is two batched WindowServer operations.
- **Discovery:** windows are tracked through WindowServer notifications, with no full
  window scan after every command.
- **Focus:** the exact window is keyed on a background queue, and the manager recognizes
  its own focus changes when macOS reports them back.
- **Hotkeys and control:** Carbon hotkeys, a Unix socket with a small CLI, and state pushed
  straight to the status bar, ZenithBar.
- **Config:** TOML with a strict schema. A reload applies completely or not at all.

## Requirements

macOS 27 on Apple Silicon.

## Building

With Xcode 27:

```sh
swift build                 # debug build of every target
swift test                  # unit tests
./script/bundle.sh          # .build/dist/Kosmos.app and .build/dist/bin/kosmos
./script/install.sh         # /Applications/Kosmos.app and ~/.local/bin/kosmos
```

`script/bundle.sh` signs with your first Apple Development certificate, or the identity in
`KOSMOS_SIGN_IDENTITY`. Keep using the same one: macOS ties the Accessibility grant to it.
`script/icon.swift` draws the app icon, `Resources/Kosmos.icns`; regenerate it with `swift script/icon.swift /tmp/Kosmos.iconset && iconutil -c icns /tmp/Kosmos.iconset -o Resources/Kosmos.icns`.
[docs/INSTALL.md](docs/INSTALL.md) covers installing, launch at login, switching from
AeroSpace and rolling back.

## What works

| Part | State | Evidence |
| --- | --- | --- |
| Window tracking from WindowServer events | Working | A 64 s run next to AeroSpace handled 41 events and missed none |
| Per-app Accessibility workers | Working | Found every standard window and followed each focus change |
| Hybrid hiding and v2 recovery | Working | Public `NSRunningApplication.hide/unhide` for whole-app workspaces and `kAXMinimizedAttribute` for split apps, with v2 handover adoption and guardian crash recovery |
| Recovery after `kill -9` | Working in probes | The guardian restored a concealed window in 130 ms |
| Bar push | Working in probes | 0.02 ms per send |
| Tiling, switching, hotkeys, config, CLI | In progress | |
| Several displays and profiles that follow them | In progress | Unit tests; the desk test is pending |

The probes are in `Sources/kosmos-probe`. Each acts only on a window it creates.

## Credits

Kosmos learns from [AeroSpace](https://github.com/nikitabobko/AeroSpace),
[i3](https://i3wm.org), [sway](https://swaywm.org), [Hyprland](https://hyprland.org) as
[Omarchy](https://omarchy.org) configures it, [yabai](https://github.com/koekeishiya/yabai),
[rift](https://github.com/acsandmann/rift), [AltTab](https://github.com/lwouis/alt-tab-macos),
[JankyBorders](https://github.com/FelixKratz/JankyBorders),
[SketchyBar](https://github.com/FelixKratz/SketchyBar),
[WindowKit](https://github.com/ejbills/WindowKit) and others. Where their code shaped a
decision, the design docs say so.

## License

MIT
