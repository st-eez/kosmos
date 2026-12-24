#!/usr/bin/env bash
# Read-only health check for the installed Kosmos app, CLI, guardian, and signature.
set -euo pipefail

app=/Applications/Kosmos.app
cli=$HOME/.local/bin/kosmos
fail=0

say() { printf '%s\n' "$*"; }
err() { printf 'FAIL: %s\n' "$*" >&2; fail=1; }

if [[ ! -d $app ]]; then
    err "$app does not exist"
    exit 1
fi

plist="$app/Contents/Info.plist"
source_stamp=$(/usr/libexec/PlistBuddy -c 'Print :KosmosSource' "$plist" 2>/dev/null || echo "(missing)")
record_ver=$(/usr/libexec/PlistBuddy -c 'Print :KosmosRecordVersion' "$plist" 2>/dev/null || echo "(missing)")
bundle_ver=$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' "$plist" 2>/dev/null || echo "(missing)")

say "app: $app"
say "bundle_version: $bundle_ver"
say "source_stamp: $source_stamp"
say "record_version: $record_ver"

if codesign --verify --strict "$app" 2>/dev/null; then
    say "codesign: valid"
else
    err "codesign verification failed for $app"
fi

kosmos_pids=$(lsof -t -a -d txt -c Kosmos "$app/Contents/MacOS/Kosmos" 2>/dev/null | tr '\n' ' ' | sed 's/ $//' || true)
guardian_pids=$(lsof -t -a -d txt -c kosmos-guardian "$app/Contents/Helpers/kosmos-guardian" 2>/dev/null | tr '\n' ' ' | sed 's/ $//' || true)

if [[ -n $kosmos_pids ]]; then
    say "kosmos_pids: $kosmos_pids"
else
    err "Kosmos is not running from $app"
fi

if [[ -n $guardian_pids ]]; then
    say "guardian_pids: $guardian_pids"
else
    err "kosmos-guardian is not running from $app"
fi

if [[ ! -x $cli ]]; then
    err "CLI not executable at $cli"
else
    cli_target=$(readlink "$cli" 2>/dev/null || echo "(not a symlink)")
    say "cli_link: $cli -> $cli_target"
    ping_out=$("$cli" ping 2>&1 || true)
    if [[ $ping_out == "pong" ]]; then
        say "ipc_ping: pong"
    else
        err "kosmos ping returned '$ping_out' (expected 'pong')"
    fi
    ver_out=$("$cli" version 2>&1 || true)
    say "cli_version: $ver_out"
    if [[ $source_stamp != "(missing)" && $ver_out != *"$source_stamp"* ]]; then
        err "cli version '$ver_out' does not match app KosmosSource '$source_stamp'"
    fi
fi

recent_errors=$(/usr/bin/log show --last 2m --predicate '(subsystem == "io.github.st-eez.kosmos" AND messageType >= 16) OR (process == "WindowManager" AND eventMessage CONTAINS "Rejecting" AND eventMessage CONTAINS "Kosmos")' --style compact 2>/dev/null | tail -n +2 | tail -n 5 || true)
if [[ -n $recent_errors ]]; then
    say "recent_errors:"
    printf '%s\n' "$recent_errors"
else
    say "recent_errors: none"
fi

exit "$fail"
