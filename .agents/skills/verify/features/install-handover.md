# Install and handover

`script/install.sh` builds a signed release bundle, swaps `/Applications/Kosmos.app` atomically while preserving `/Applications/Kosmos-previous`, links `~/.local/bin/kosmos`, and coordinates handover or recovery with `kosmos-guardian`.

## Sub-features

- `install-dry-run`: `script/install.sh --dry-run` prints planned commands without changing `/Applications` or `~/.local/bin`.
- `install-sandbox`: `script/test-install.sh` verifies install, rollback, uninstall, failed-install restart, guardian wait, and handover in a disposable directory.
- `install-prototype-guard`: installing a non-`main` or dirty checkout into `/Applications` fails unless `--prototype` is passed.

## How to get to it (user POV)

- Run `script/install.sh` from a clean `main` checkout, or `script/install.sh --prototype` from a feature branch after approval.

## Driving it with CLI

Preconditions: Apple Development signing certificate available in the keychain (`security find-identity -v -p codesigning`).

- **Dry run:** check `script/source.sh`. When the stamp matches `^main [0-9a-f]+$`, run `script/install.sh --dry-run`; otherwise pass `--prototype` (`script/install.sh --dry-run --prototype`) and save stdout to `$KOSMOS_VERIFY_DIR/install-dry-run.txt`. Expect exit `0` and no changes to `/Applications/Kosmos.app`.
- **Sandboxed full cycle:** run `script/test-install.sh | tee "$KOSMOS_VERIFY_DIR/test-install.txt"`. Expect exit `0` and final line `install, rollback, uninstall, restart after a failure, the wait for the guardian and the handover passed`.
- **Prototype guard:** when `script/source.sh` does not match `^main [0-9a-f]+$` (a branch ahead of `main` or a dirty tree), run `script/install.sh --dry-run` without `--prototype`. Expect exit `1` with `not main with every change committed`.

## Gotchas

- `script/test-install.sh` compiles a release build (`swift build -c release`) and signs it, taking ~20 to 40 seconds.
- Never pass `--app-dir /Applications` during automated verification unless explicitly installing a user-approved prototype or release.
