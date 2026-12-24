# Kosmos verification map

Read this index before driving Kosmos, then open the matching feature file.

## Baseline preconditions

- Run `.agents/skills/verify/scripts/doctor.sh` and require exit status `0` before driving live features.
- Set `KOSMOS_VERIFY_DIR=/tmp/kosmos-verify-$(date +%Y%m%d-%H%M%S)` and save all proof files there.
- Never start a second managing Kosmos instance alongside `/Applications/Kosmos.app`.
- Only install a branch build to `/Applications/Kosmos.app` with `script/install.sh --prototype` after explicit user approval.

## Driving conventions

- Drive Kosmos through `~/.local/bin/kosmos` (or `.build/out/Products/Debug/kosmos` with `KOSMOS_SOCKET` for isolated test servers).
- Capture both the command output (stdout, stderr, exit code) and an independent state check (`kosmos state`, `lsof`, or `log show`).
- Restore any changed workspace or throwaway window before ending the run; never delete `KOSMOS_VERIFY_DIR` during cleanup.

## Features

- [IPC and CLI](./ipc-cli.md): read-only queries (`ping`, `version`, `state`, `list-workspaces`, `list-windows`, `list-bindings`) and unknown-command error handling.
- [Workspace switching](./workspace-switch.md): switching workspaces, moving an owned throwaway window between workspaces, and confirming concealment and focus.
- [Install and handover](./install-handover.md): bundling, signing, rollback, uninstall, guardian wait, and handover in a disposable directory.
