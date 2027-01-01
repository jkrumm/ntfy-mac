#!/usr/bin/env bash
# view-tests.sh <derived-data-dir> [--build-only] — `make view-tests`: builds App/Tests once, then runs them in several
# processes side by side. --build-only (`make view-tests-build`, CI's job `warm`) stops after the build. A view test runs on the main thread, so one process has one at a time however many cores there are. The last
# process skips exactly the suites the others run, so a new suite lands there without being listed. Run it from the
# repo root.
set -euo pipefail

derived="${1:?usage: view-tests.sh <derived-data-dir> [--build-only]}"
mode="${2:-}"
[ -z "$mode" ] || [ "$mode" = --build-only ] || { echo "view-tests.sh: unknown argument $mode" >&2; exit 2; }
destination=platform=macOS,arch=arm64
# The two large suites. The first is shared out between several processes, the second has one of its own.
access=NtfyMacViewTests/HistoryAccessTests
keys=NtfyMacViewTests/HistoryKeysTests
shares=2

# A restored build cache may hold the file of another SDK.
rm -f "$derived"/Build/Products/NtfyMacViewTests_*.xctestrun
APP_SCHEME=NtfyMacViewTests APP_CONFIGURATION=Debug APP_ACTION=build-for-testing \
  scripts/build-app.sh "$derived" -destination "$destination"
[ "$mode" != --build-only ] || exit 0
runs=("$derived"/Build/Products/NtfyMacViewTests_*.xctestrun)

# run <label> <xcodebuild selection>...
run() {
  local label=$1
  shift
  xcodebuild test-without-building -xctestrun "${runs[0]}" -destination "$destination" "$@" 2>&1 |
    sed -l "s/^/[$label] /"
}

SECONDS=0
pids=()
for ((share = 1; share <= shares; share++)); do
  # xcodebuild hands a TEST_RUNNER_ variable to the test process without the prefix.
  TEST_RUNNER_VIEW_TESTS_SHARD=$share/$shares run "access $share" "-only-testing:$access" &
  pids+=($!)
done
run keys "-only-testing:$keys" &
pids+=($!)
run rest "-skip-testing:$access" "-skip-testing:$keys" &
pids+=($!)
status=0
for pid in "${pids[@]}"; do
  wait "$pid" || status=$?
done
echo "view tests: all runs ended after ${SECONDS} s"
exit "$status"
