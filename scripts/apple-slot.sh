#!/usr/bin/env bash
# apple-slot.sh <cmd…> — run an Xcode build inside the mini's machine budget (same lock as iris's scripts/apple-slot).
#
#   on the mini  one Apple job at a time across repos (`lockf`), inside one of the factory's host-wide test slots
#   elsewhere    (hosted CI, the MacBook; no `factory`): the bare command
#
# APPLE_SLOT_NAME names the factory step (default ntfy-mac-apple); `app` and `snapshots` set their own so the retro can tell them apart.
# Exit 75 = no slot or lock within the wait (APPLE_LOCK_WAIT seconds, default 1800).
# Every run appends to APPLE_WAIT_LOG (default ~/Library/Logs/apple-slot.log, shared with iris): a `queued` line, then a
# `waited=<n>s` line once it holds the lock; a queued line with no waited line is a run that gave up (exit 75) or died in the queue.
set -u

[[ $# -gt 0 ]] || {
  echo "usage: apple-slot.sh <cmd…>" >&2
  exit 2
}

command -v factory >/dev/null 2>&1 || exec "$@"

APPLE_WAIT_FROM=$(date +%s); APPLE_WAIT_PID=$$; APPLE_WAIT_NAME="${APPLE_SLOT_NAME:-ntfy-mac-apple}"; APPLE_WAIT_LOG="${APPLE_WAIT_LOG:-$HOME/Library/Logs/apple-slot.log}"
export APPLE_WAIT_FROM APPLE_WAIT_PID APPLE_WAIT_NAME APPLE_WAIT_LOG
mkdir -p "$(dirname "$APPLE_WAIT_LOG")" 2>/dev/null
echo "$(date -u +%FT%TZ) $APPLE_WAIT_NAME pid=$$ queued" >> "$APPLE_WAIT_LOG" 2>/dev/null
# shellcheck disable=SC2016
held='waited=$(( $(date +%s) - APPLE_WAIT_FROM )); echo "apple-slot: waited ${waited}s for the Apple lock" >&2; echo "$(date -u +%FT%TZ) $APPLE_WAIT_NAME pid=$APPLE_WAIT_PID waited=${waited}s" >> "$APPLE_WAIT_LOG" 2>/dev/null; exec "$@"'
exec lockf -t "${APPLE_LOCK_WAIT:-1800}" "${APPLE_LOCK:-/tmp/iris-apple.lock}" sh -c "$held" apple-slot factory slot run --name "$APPLE_WAIT_NAME" -- "$@"
