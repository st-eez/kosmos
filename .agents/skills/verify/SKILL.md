---
name: verify
description: "Verify Kosmos macOS window manager and CLI: run doctor checks, drive mapped CLI and desktop features safely, capture proof artifacts, and clean up."
---

# Verify Kosmos

Kosmos is a single-instance macOS tiling window manager (`/Applications/Kosmos.app`) paired with the `kosmos` CLI (`~/.local/bin/kosmos`) and `kosmos-guardian` recovery helper. Because Kosmos holds a single instance lock (`KosmosFiles.lock`) and directly controls live desktop windows, never launch a second managing instance beside the installed app.

Read [features/README.md](features/README.md) first to pick the feature recipes matching the change under test.

## Launch

Kosmos has two safe verification surfaces:

1. **Isolated build and install checks (no effect on the live desktop):**
   - Run `bin/check` for full compilation, strict warnings, unit tests, worker lifecycle, SwiftLint, Periphery dead-code analysis, repository rules, and `steez surface .` doc surface checks.
   - Run `script/test-install.sh` to verify bundling, signing, rollback, uninstall, guardian waits, and handover in a disposable `/tmp/kosmos-install-test.*` directory.
2. **Live desktop verification (single shared instance):**
   - For read-only CLI checks or verifying the currently installed build, drive `/Applications/Kosmos.app` directly after `doctor.sh` passes.
   - To verify a branch build on the live desktop, install it ONLY after explicit user approval using `script/install.sh --prototype`. Ready means `kosmos ping` prints `pong` and `kosmos version` matches `script/source.sh`.
   - Teardown of a prototype build rolls back with `script/install.sh --rollback` and confirms `kosmos version` returns to the prior build.

## Doctor

Run the read-only doctor helper before driving any feature and after any install or rollback:

```sh
.agents/skills/verify/scripts/doctor.sh
```

It verifies:
- `Kosmos` and `kosmos-guardian` are running from `/Applications/Kosmos.app`.
- `kosmos ping` returns `pong` and `kosmos version` matches `KosmosSource` in `/Applications/Kosmos.app/Contents/Info.plist`.
- Code signature of `/Applications/Kosmos.app` passes `codesign --verify --strict`.
- Recent `io.github.st-eez.kosmos` and `WindowManager` rejection logs are reported without modifying desktop state.

If `doctor.sh` exits non-zero, stop and report `BLOCKED` with its output.

## Drive

Use the `kosmos` CLI and read-only `log show` / `CGWindowList` queries. Never kill Kosmos by process name and never drive workspaces that hold the user's active windows unless the feature recipe explicitly restores them in a `finally` block.

For desktop mutations (window moves, hiding, display moves), spawn an owned throwaway window or use the repo's dedicated check scripts (`script/check-display-move.py`, `kosmos-probe`), never the user's open apps unless specifically testing real-app compatibility with explicit restore.

See the feature map in [features/README.md](features/README.md):
- [IPC and CLI](features/ipc-cli.md)
- [Workspace switching](features/workspace-switch.md)
- [Install and handover](features/install-handover.md)

## Evidence

Save all proof artifacts in a run-specific directory under `${KOSMOS_VERIFY_DIR:-/tmp/kosmos-verify-$(date +%Y%m%d-%H%M%S)}`:
- Record the doctor output (`doctor.txt`).
- For every driven step, capture the exact command, stdout, stderr, exit code, and a read-only second check (`kosmos state` JSON or `log show` lines).
- Report outcomes as `PASS`, `FAIL`, or `BLOCKED` per the shared delivery contract. Keep failed step outputs intact.

## Cleanup

- Restore any workspace selection or window placement changed during the run.
- Terminate only throwaway child processes spawned by the verification run (by recorded PID, never `killall` or `pkill`).
- Remove temporary scratch directories created for child binaries, and keep the evidence directory under `KOSMOS_VERIFY_DIR` intact. Confirm the evidence files still exist after cleanup.

## Helpers

- `.agents/skills/verify/scripts/doctor.sh`: read-only health check of the installed Kosmos app, guardian, CLI, signature, and recent error logs. Run with no arguments; exits `0` when healthy and `1` when unhealthy or mismatched.
