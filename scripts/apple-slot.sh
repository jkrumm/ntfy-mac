#!/usr/bin/env bash
# apple-slot.sh <cmd…> — run an Xcode build inside the mini's machine budget.
#
#   on the mini  a factory test slot of the apple class: one Apple job at a time across repos, no lock file
#   elsewhere    (hosted CI, the MacBook; no `factory`): the bare command
#
# APPLE_SLOT_NAME names the factory step (default ntfy-mac-apple); `app` and `snapshots` set their own so the retro can tell them apart.
# It must end in -apple: a differently named step gets no apple class and runs beside other Apple jobs.
# Exit 75 = no slot within the wait (FACTORY_SLOT_WAIT_MS).
# Every run appends to APPLE_WAIT_LOG (default ~/Library/Logs/apple-slot.log, shared with iris): a `queued` line, then a
# `waited=<n>s` line once it holds the slot; a queued line with no waited line is a run that gave up (exit 75) or died in the queue.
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
held='waited=$(( $(date +%s) - APPLE_WAIT_FROM )); echo "apple-slot: waited ${waited}s for the Apple slot" >&2; echo "$(date -u +%FT%TZ) $APPLE_WAIT_NAME pid=$APPLE_WAIT_PID waited=${waited}s" >> "$APPLE_WAIT_LOG" 2>/dev/null; exec "$@"'
exec factory slot run --name "$APPLE_WAIT_NAME" -- sh -c "$held" apple-slot "$@"
