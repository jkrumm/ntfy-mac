#!/usr/bin/env bash
# Runs a test command and, the first time its output stands still while a test process is alive, prints that process's
# thread stacks: a hang on a hosted runner leaves nothing else to read. The command's exit code is kept.
#   test-watch.sh <command> [args...]
# TEST_STALL_SECONDS (20) is the silence that counts as a hang, TEST_PROCESS_PATTERN names the test process.
set -uo pipefail

stall="${TEST_STALL_SECONDS:-20}"
pattern="${TEST_PROCESS_PATTERN:-swiftpm-testing-helper|PackageTests\.xctest}"
log="$(mktemp -t test-watch.XXXXXX)"

watch_output() {
  local size last=-1 still=0 pids pid children
  while sleep 1; do
    size="$(wc -c < "$log")"
    if [ "$size" = "$last" ]; then still=$((still + 1)); else still=0; fi
    last="$size"
    [ "$still" -ge "$stall" ] || continue
    pids="$(pgrep -f "$pattern")" || continue
    printf '\n=== test-watch: no output for %s s ===\n' "$stall"
    for pid in $pids; do
      # Its children only: the tools a test started and has not reaped.
      children="$(pgrep -d, -P "$pid")" && ps -o pid,ppid,stat,etime,command -p "$children"
      sample "$pid" 2 -mayDie 2> /dev/null | sed -n '/^Call graph:/,/^Binary Images:/p' | head -n 700
    done
    printf '=== test-watch: end ===\n'
    return
  done
}

watch_output &
watcher=$!
disown "$watcher" # no "Terminated" notice when the trap ends it
trap 'kill "$watcher" 2> /dev/null; rm -f "$log"' EXIT

"$@" 2>&1 | tee "$log"
exit "${PIPESTATUS[0]}"
