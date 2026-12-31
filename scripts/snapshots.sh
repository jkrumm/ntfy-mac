#!/usr/bin/env bash
# snapshots.sh <snapshot-app-binary> <outdir> — draws the UI snapshots in several processes at once (docs/ui-snapshots.md).
# Each process takes a share of the plan (SNAP_SHARD) and has its own temporary HOME; SNAP_JOBS=n sets how many.
# Most of a picture's time is a wait for SwiftUI, so more processes than cores still pay off.
set -euo pipefail

app="${1:?usage: snapshots.sh <snapshot-app-binary> <outdir>}"
out="${2:?usage: snapshots.sh <snapshot-app-binary> <outdir>}"
jobs="${SNAP_JOBS:-6}"
case "$jobs" in
  '' | *[!0-9]* | 0) echo "SNAP_JOBS must be a positive number, not '$jobs'" >&2; exit 1 ;;
esac

work="$(mktemp -d)"
pids=()
# shellcheck disable=SC2329 # reached through the trap below
cleanup() {
  [ ${#pids[@]} -eq 0 ] || kill "${pids[@]}" 2>/dev/null || true
  rm -rf "$work"
}
trap cleanup EXIT
trap 'exit 130' INT TERM

mkdir "$work/clean"
HOME="$work/clean" CFFIXED_USER_HOME="$work/clean" "$app" --ui-snapshot-clean "$out"

for ((n = 1; n <= jobs; n++)); do
  mkdir "$work/$n"
  SNAP_SHARD="$n/$jobs" HOME="$work/$n" CFFIXED_USER_HOME="$work/$n" "$app" --ui-snapshot "$out" \
    >"$work/$n.log" 2>&1 &
  pids+=($!)
done

failed=0
for ((n = 1; n <= jobs; n++)); do
  status=0
  wait "${pids[n - 1]}" || status=$?
  echo "--- share $n/$jobs (exit $status)"
  cat "$work/$n.log"
  [ "$status" -eq 0 ] || failed=1
done
pids=()
exit "$failed"
