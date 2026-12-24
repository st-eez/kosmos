# Review scope

Changes to `Sources/KosmosApp/` and the `Sources/KosmosCore/` geometry code it uses can change the installed window manager's behavior. They move, resize, or conceal Steve's live windows, so review runs them against the installed build and verifies the items below whenever their files change.

## Live-only regression checks

- **Cross-display frame recovery** (`Sources/KosmosApp/AppWorker.swift`, `Sources/KosmosCore/FrameLedger.swift`, `Sources/KosmosApp/Controller+Windows.swift`): Verify a window moved across displays lands at its target frame and restores `AXEnhancedUserInterface` via `script/check-display-move.py` (commits `4984404`, `295173f`, `4406661`).
- **SIGTERM shutdown and worker drain** (`Sources/KosmosApp/AppDelegate.swift`, `Sources/KosmosApp/AppWorker.swift`): Verify `script/check-app-worker.sh` passes including `--sigterm` and `--sigterm-tracking` so `script/install.sh` never hangs for 10 s waiting for quit (commit `e66e09e`).
- **Hotkey vs agent input attribution** (`Sources/KosmosApp/InputTap.swift`, `Sources/KosmosApp/UserInput.swift`, `Sources/KosmosCore/OwnInput.swift`): Verify first-press launcher hotkeys (such as Raycast) are credited as user input and agent-posted events do not hijack Steve's focused workspace (commits `e93e048`, `c51fa4b`, `f21cf96`).
- **Agent window claim scoping** (`Sources/KosmosApp/Controller+Windows.swift`, `Sources/KosmosCore/AgentClaim.swift`): Verify pre-existing user popups are not routed to the agent workspace when `kosmos open` claims an app (commit `56f7cf8`).
- **Unminimize and unhide focus parity** (`Sources/KosmosCore/Session.swift`, `Sources/KosmosApp/Controller+Windows.swift`): Verify unminimizing or unhiding a window only follows focus when user-initiated and parked for the matching reason (commits `a127b69`, `ad90487`).
