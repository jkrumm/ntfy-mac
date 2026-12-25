#!/usr/bin/env bash
# apple-slot.sh <cmd…> — run an Xcode build inside the mini's machine budget.
#
#   on the mini  a factory test slot of the apple class: one Apple job at a time across repos, no lock file
#   elsewhere    (hosted CI, the MacBook; no `factory`): the bare command
#
# APPLE_SLOT_NAME names the factory step (default ntfy-mac-apple); `app` and `snapshots` set their own so the retro can tell them apart.
# It must end in -apple: a differently named step gets no apple class and runs beside other Apple jobs.
# Exit 75 = no slot within the wait (FACTORY_SLOT_WAIT_MS).
set -u

[[ $# -gt 0 ]] || {
  echo "usage: apple-slot.sh <cmd…>" >&2
  exit 2
}

command -v factory >/dev/null 2>&1 || exec "$@"

exec factory slot run --name "${APPLE_SLOT_NAME:-ntfy-mac-apple}" -- "$@"
