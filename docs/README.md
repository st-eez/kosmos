# Kosmos docs

The design is one doc per component. Before changing a component, read its doc; to find it
from the files you are changing, look for them below. Paths under `Sources/` leave out that
prefix.

- [overview.md](overview.md): the goal and constraints, what the AeroSpace fork measured,
  the primitive decisions, the processes, threads and queues, a workspace switch,
  verification, milestones and what the first version leaves out. Read it first.
  Code: `KosmosApp/Controller.swift`, `KosmosApp/RunLoopExecutor.swift`,
  `KosmosApp/Guardian.swift`, `kosmos-guardian/main.swift`, `KosmosRecovery/Recovery.swift`,
  `KosmosRecovery/GuardianRestarts.swift`, `KosmosApp/LaunchAtLogin.swift`,
  `kosmos-probe/main.swift`, `kosmos-probe/Support.swift`.
- [inventory.md](inventory.md): how Kosmos tracks windows from WindowServer, Accessibility
  and NSWorkspace events, the sweeps, the screen lock and wake, and which new windows it
  manages.
  Code: `KosmosApp/Inventory.swift`, `KosmosApp/Apps.swift`, `KosmosApp/AppWorker.swift`,
  `KosmosApp/LockWatch.swift`, `KosmosApp/AppDelegate.swift`,
  `KosmosCore/LockState.swift`, `KosmosCore/Sweeps.swift`, `KosmosCore/Tabs.swift`,
  `KosmosCore/ManagedWindows.swift`, `KosmosCore/RegularApps.swift`,
  `KosmosPolicyWatch/PolicyWatch.swift`,
  `KosmosSkyLight/SkyLight.swift`, `kosmos-probe/Events.swift`, `kosmos-probe/Policy.swift`,
  `kosmos-probe/PolicyExits.swift`, `kosmos-probe/WindowKinds.swift`.
- [geometry.md](geometry.md): frame writes and read backs, sizes a window refuses, the
  user's resizes and moves of tiled windows, and Accessibility timeouts and backoff.
  See also [benchmarks.md](benchmarks.md) for relayout and frame-capture benchmarks.
  Code: `KosmosCore/FrameLedger.swift`, `KosmosCore/TileRewrites.swift`, `KosmosCore/AXBackoff.swift`,
  `KosmosCore/LeftButton.swift`, `KosmosCore/Session.swift`,
  `KosmosApp/AppWorker.swift`, `KosmosApp/Controller.swift`,
  `KosmosApp/Controller+Windows.swift`, `KosmosApp/Controller+Mouse.swift`,
  `script/bench-relayout.sh`, `script/bench-frames.sh`, `KosmosBench/`, `kosmos-probe/Bench.swift`,
  `kosmos-probe/Frames.swift`, `kosmos-probe/AXTimeout.swift`,
  `kosmos-probe/Constraints.swift`, `kosmos-probe/DisplayClamp.swift`,
  `kosmos-probe/SlideSync.swift`, `KosmosApp/AppDelegate.swift` (the quit),
  `Tests/AppWorkerLifecycle/`, `script/check-app-worker.sh`.
- [hiding.md](hiding.md): hybrid concealment using whole-app hiding and split-app
  minimization, reveal/focus/conceal batch ordering, v2 recovery and handover across a
  restart, and peeks of concealed windows for screenshots.
  Code: `KosmosApp/Hiding.swift`, `KosmosApp/Guardian.swift`,
  `kosmos-guardian/main.swift`, `KosmosCore/ConcealLedger.swift`, `KosmosCore/BatchOrder.swift`,
  `KosmosCore/FrameLedger.swift`, `KosmosApp/Controller.swift`,
  `KosmosApp/AppDelegate.swift`, `KosmosRecovery/`, `KosmosSkyLight/Displays.swift`,
  `CKosmosSweep/BridgedSpaces.m`, `kosmos-probe/Hiding.swift`, `kosmos-probe/RevealSlide.swift`,
  `kosmos-probe/Handover.swift`, `kosmos-probe/MissionControl.swift`, `kosmos-probe/Peek.swift`,
  `kosmos-probe/PeekApps.swift`, `CKosmosSweep/Peek.m`, `KosmosCore/Peek.swift`,
  `KosmosApp/Controller+Peek.swift`, `script/install.sh`, `tla/Handover.tla`.
- [focus.md](focus.md) and [focus-paths.md](focus-paths.md): the focus intent, how Kosmos
  classifies key window reports, which reports the user's own input made, the private focus
  path with its kill switch and public fallback, departures, and the empty workspace's window.
  Code: `KosmosApp/FocusQueue.swift`, `KosmosApp/AppWorker.swift`,
  `KosmosApp/FocusKillSwitch.swift`, `KosmosApp/EmptyWorkspaceWindow.swift`,
  `KosmosApp/Apps.swift`, `KosmosApp/Controller.swift`,
  `KosmosApp/Controller+KeyReports.swift`, `KosmosApp/Controller+Windows.swift`,
  `KosmosApp/UserInput.swift`, `KosmosApp/InputTap.swift`, `KosmosCore/FocusReports.swift`,
  `KosmosCore/KeyReportIntake.swift`, `KosmosCore/OwnInput.swift`, `KosmosCore/KeyRequest.swift`,
  `KosmosCore/FocusRead.swift`, `KosmosCore/FocusMisses.swift`,
  `KosmosCore/Departures.swift`, `KosmosCore/ConcealHistory.swift`,
  `kosmos-probe/Focus.swift`, `kosmos-probe/InputSource.swift`, `tla/Kosmos.tla`.
- [tree.md](tree.md) and [tree-lifecycle.md](tree-lifecycle.md): the tree's invariants and
  operations, windows that return from a minimize, a hide or native fullscreen, the layout
  kept across restarts, and native tabs.
  Code: `KosmosCore/Tree.swift`, `KosmosCore/Workspace.swift`,
  `KosmosCore/TreeCommands.swift`, `KosmosCore/Layout.swift`, `KosmosCore/Session.swift`,
  `KosmosCore/Tabs.swift`, `KosmosCore/SavedLayout.swift`, `KosmosApp/LayoutFile.swift`,
  `KosmosApp/Controller+Windows.swift`, `kosmos-probe/Tree.swift`.
- [hotkeys.md](hotkeys.md): Carbon hotkeys, the hotkeys Secure Input stops, and how Kosmos
  shows Secure Input and its holder, in the status item and a badge.
  Code: `KosmosApp/Hotkeys.swift`, `KosmosCore/HotkeyTable.swift`,
  `KosmosCore/Config/KeyCombo.swift`, `KosmosCore/Config/KeyboardLayout.swift`,
  `KosmosApp/AppDelegate.swift`, `KosmosApp/SecureInputOverlay.swift`,
  `KosmosCore/SecureInputHold.swift`, `kosmos-probe/SecureInput.swift`.
- [ipc.md](ipc.md): the socket, the CLI, `kosmos peek`'s held request and the snapshots
  pushed to ZenithBar.
  Code: `KosmosIPC/`, `kosmos/main.swift`, `kosmos/Peek.swift`, `kosmos/Open.swift`,
  `KosmosApp/AgentOpen.swift`, `KosmosApp/Notify.swift`, `KosmosCore/Query.swift`,
  `KosmosApp/AppDelegate.swift`, `KosmosApp/BarPush.swift`, `KosmosCore/BarSnapshot.swift`,
  `CKosmos/KosmosBar.c`.
- [config.md](config.md): reloads, display profiles and how they match monitors,
  workspaces a profile leaves out, and window rules, those on a window's title too.
  Code: `KosmosCore/Config/`, `KosmosCore/Session+Profiles.swift`,
  `KosmosCore/TitleWatch.swift`, `KosmosApp/ConfigFile.swift`,
  `KosmosApp/Controller+Windows.swift`, `KosmosSkyLight/DisplayIdentity.swift`,
  `kosmos-probe/Displays.swift`.
- [onboarding.md](onboarding.md): the status item, the setup window that asks for
  permissions, and launch at login.
  Code: `KosmosApp/StatusItem.swift`, `KosmosApp/Onboarding.swift`,
  `KosmosApp/LaunchAtLogin.swift`.
- [distribution.md](distribution.md): the planned release zip and Homebrew cask, signing,
  notarization and the app icon.
  Code: `script/bundle.sh`, `script/install.sh`, `script/source.sh`, `script/test-install.sh`,
  `script/icon.swift`, `Resources/`, `KosmosIPC/Version.swift`.
- [focus-follows-mouse.md](focus-follows-mouse.md): hover focus from a pointer event tap,
  the pointer following keyboard focus, and whether the tap needs Input Monitoring.
  Code: `KosmosApp/PointerTap.swift`, `KosmosCore/PointerFocus.swift`,
  `KosmosApp/Controller+Pointer.swift`, `KosmosApp/Controller+KeyReports.swift`,
  `KosmosApp/Controller+Windows.swift`, `KosmosApp/UserInput.swift`,
  `KosmosCore/KeyReportIntake.swift`, `KosmosCore/Config/Config.swift`,
  `kosmos-probe/FloatRaise.swift`.
- [integrations.md](integrations.md): how Kosmos works with ZenithBar, JankyBorders,
  display profile scripts and launchers, and switching from another window manager.
  Code: `KosmosCore/BarSnapshot.swift`, `KosmosCore/CommandSummary.swift`,
  `KosmosCore/Query.swift`, `KosmosApp/BarPush.swift`, `KosmosApp/AppDelegate.swift`,
  `KosmosApp/Controller.swift`.
- [displays.md](displays.md): the display orders, workspaces assigned to displays, the
  monitor commands, display changes, floating windows across displays, and dragging a
  tiled window by its title bar.
  Code: `KosmosCore/Session.swift`, `KosmosCore/Session+Profiles.swift`,
  `KosmosCore/Session+Drags.swift`, `KosmosCore/Monitor.swift`,
  `KosmosCore/Command.swift`, `KosmosCore/Config/Config.swift`,
  `KosmosApp/AppDelegate.swift`, `KosmosApp/Controller.swift`,
  `KosmosApp/Controller+Windows.swift`, `KosmosApp/Controller+Mouse.swift`,
  `KosmosSkyLight/Displays.swift`, `KosmosCore/Session+Agent.swift`, `KosmosCore/AgentClaim.swift`.
- [modifier-drags.md](modifier-drags.md): moving and resizing windows with a modifier and
  the mouse, through an active event tap.
  Code: `KosmosApp/DragTap.swift`, `KosmosCore/ModifierDrag.swift`,
  `KosmosCore/Session+Drags.swift`, `KosmosCore/TreeCommands.swift`,
  `KosmosApp/Controller+Mouse.swift`.
- [borders.md](borders.md): borders around windows in windows of Kosmos's own, which
  windows get one, their shape, stacking and Spaces, how they follow frames and focus, and
  what they cost against JankyBorders.
  Code: `KosmosCore/Borders.swift`, `KosmosCore/BorderPool.swift`, `KosmosApp/Borders.swift`,
  `KosmosApp/Controller.swift`, `KosmosApp/Controller+Windows.swift`,
  `KosmosSkyLight/SkyLight.swift`, `kosmos-probe/Borders.swift`,
  `kosmos-probe/BorderHop.swift`, `kosmos-probe/SlideSync.swift`, `kosmos-probe/CALock.swift`.

Other docs:

- [backlog.md](backlog.md): open work, most urgent first, with what settles each item and
  what Steve has decided.
- [INSTALL.md](INSTALL.md): installing, launch at login, switching from AeroSpace and
  rolling back.
- [sample-config.toml](sample-config.toml): Steve's four AeroSpace profiles translated into
  one Kosmos config.
- [tla/README.md](../tla/README.md): the TLA+ spec of the workspace switch and focus
  classification, how to run it, its results, and the design changes TLC found.

Historical evidence (pre-macOS 27.3 bridged Spaces and slides, archived):

- [evidence/holding-space.md](evidence/holding-space.md): pre-27.3 bridged holding-Space
  design, Mission Control probes, and cover/`below` peek measurements.
- [evidence/slides.md](evidence/slides.md): removed bridged-Space slide animation design
  and measurements.
- [evidence/slides-borders.md](evidence/slides-borders.md): removed slide-border design
  and measurements.
