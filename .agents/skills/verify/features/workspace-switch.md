# Workspace switching

Switching workspaces changes which workspace is shown on a display, conceals windows on the outgoing workspace, reveals windows on the incoming workspace, and updates focus without stranding or leaking windows.

## Sub-features

- `ws-switch`: `kosmos workspace <name>` makes `<name>` shown and focused.
- `ws-move-window`: `kosmos move-node-to-workspace --window-id <id> <name>` moves an owned window to `<name>` and conceals it when `<name>` is hidden.
- `ws-back-and-forth`: `kosmos workspace-back-and-forth` returns to the previous workspace.

## How to get to it (user POV)

- Press a configured workspace hotkey (such as `alt-1`..`alt-0`), or run `kosmos workspace <name>` in a terminal.

## Driving it with CLI

Preconditions: `.agents/skills/verify/scripts/doctor.sh` exits `0`. Record the starting focused workspace and shown workspaces from `kosmos state` before mutating anything.

- **Record baseline:** save `kosmos state > "$KOSMOS_VERIFY_DIR/before.json"`. Pick two empty workspaces on the same display (never move the user's active windows).
- **Switch workspace:** run `kosmos workspace <empty_ws>`. Confirm `kosmos state` reports `<empty_ws>` as shown and focused, and `log show --last 30s --predicate 'subsystem == "io.github.st-eez.kosmos" AND eventMessage BEGINSWITH "switch to"'` logs `confirmed`.
- **Restore baseline:** run `kosmos workspace <orig_ws>` for each originally shown workspace, ending on the originally focused workspace. Confirm `kosmos state` matches `before.json`.

## Invariants

- Every switch must restore the user's starting workspace and focus during cleanup even on assertion failure.
- Concealed windows must not remain ordered on screen or draw continuously while hidden (check `SLSWindowIsOrderedIn` and occlusion state).

## Gotchas

- Never run workspace switches while the screen is locked (`sessionLocked` refuses commands).
- On macOS 27.3+, Kosmos conceals hidden workspaces with hybrid public hiding (`NSRunningApplication.hide()` / `.unhide()` for whole-app hidden apps and `kAXMinimizedAttribute` for split apps); verify both whole-app and split-app paths when changing `Hiding.swift`.
