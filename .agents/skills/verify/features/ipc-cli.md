# IPC and CLI

The `kosmos` CLI communicates with the running Kosmos app over a per-user Unix domain socket to query state, issue window-management commands, and report clear errors for malformed arguments.

## Sub-features

- `ipc-ping`: `kosmos ping` returns `pong` with exit code `0`.
- `ipc-version`: `kosmos version` prints the semantic version and build source stamp matching `Kosmos.app`.
- `ipc-state`: `kosmos state` prints valid JSON listing displays, workspaces, and focused window.
- `ipc-lists`: `kosmos list-workspaces`, `kosmos list-windows`, and `kosmos list-bindings` return structured output.
- `ipc-bad-arg`: unknown commands exit non-zero with a diagnostic on stderr.

## How to get to it (user POV)

- Run `kosmos <subcommand>` from any terminal shell (resolving `~/.local/bin/kosmos` linked into `/Applications/Kosmos.app/Contents/Helpers/kosmos`).

## Driving it with CLI

Preconditions: `.agents/skills/verify/scripts/doctor.sh` exits `0`.

- **Ping:** run `kosmos ping`. Expect exit `0` and stdout `pong`.
- **Version:** run `kosmos version`. Expect exit `0` and stdout matching `KosmosSource` from `doctor.sh`.
- **State JSON:** run `kosmos state | python3 -m json.tool > "$KOSMOS_VERIFY_DIR/state.json"`. Expect exit `0` and JSON containing `displays`, `workspaces`, and `version`.
- **Workspaces and bindings:** run `kosmos list-workspaces` and `kosmos list-bindings | python3 -m json.tool > "$KOSMOS_VERIFY_DIR/bindings.json"`. Expect exit `0`, one workspace marked with `*`, and a JSON array of bindings.
- **Unknown command:** run `kosmos no-such-command`. Expect exit `1` and stderr starting with `kosmos: unknown command or arguments:`.

## Gotchas

- `kosmos` does not accept `--help`; passing `--help` returns exit `1` with `unknown command or arguments`.
- `KOSMOS_SOCKET` overrides the default socket path for isolated test servers (`Tests/KosmosIPCTests/`).
