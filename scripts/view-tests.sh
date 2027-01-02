#!/usr/bin/env bash
# view-tests.sh <derived-data-dir> [--build-only] — `make view-tests`: builds App/Tests once, then runs them in several
# processes side by side. --build-only (`make view-tests-build`, CI's job `warm`) stops after the build. A view test runs on the main thread, so one process has one at a time however many cores there are.
# Each process is `xctest` itself: `xcodebuild test-without-building` adds about 420 MiB per process and put this step
# over its 2 GiB peak budget. The last process runs the whole bundle with the two large suites switched off, so a new
# suite lands there without being listed. Run it from the repo root.
set -euo pipefail

derived="${1:?usage: view-tests.sh <derived-data-dir> [--build-only]}"
mode="${2:-}"
[ -z "$mode" ] || [ "$mode" = --build-only ] || { echo "view-tests.sh: unknown argument $mode" >&2; exit 2; }
destination=platform=macOS,arch=arm64
# The two large suites. The first is shared out between several processes, the second has one of its own.
access=NtfyMacViewTests.HistoryAccessTests
keys=NtfyMacViewTests.HistoryKeysTests
shares=2

APP_SCHEME=NtfyMacViewTests APP_CONFIGURATION=Debug APP_ACTION=build-for-testing \
  scripts/build-app.sh "$derived" -destination "$destination"
[ "$mode" != --build-only ] || exit 0
bundle="$derived/Build/Products/Debug/NtfyMacViewTests.xctest"
# Not through xcrun: a system binary on the way drops the DYLD_ variable.
xctest=$(xcrun -f xctest)
checker="$(xcode-select -p)/usr/lib/libMainThreadChecker.dylib"
[ -f "$checker" ] || { echo "view-tests.sh: no Main Thread Checker at $checker" >&2; exit 1; }

logs=$(mktemp -d)
trap 'rm -rf "$logs"' EXIT

# run <label> <xctest selection>...
run() {
  local label=$1
  shift
  # What xcodebuild sets for a test process and can fail a test: both checkers.
  DYLD_INSERT_LIBRARIES="$checker" SQLITE_ENABLE_THREAD_ASSERTIONS=1 "$xctest" "$@" "$bundle" 2>&1 |
    tee "$logs/$label" | sed -l "s/^/[$label] /"
}

SECONDS=0
pids=()
for ((share = 1; share <= shares; share++)); do
  VIEW_TESTS_SHARD=$share/$shares run "access $share" -XCTest "$access" &
  pids+=($!)
done
run keys -XCTest "$keys" &
pids+=($!)
VIEW_TESTS_REST=1 run rest &
pids+=($!)
status=0
for pid in "${pids[@]}"; do
  wait "$pid" || status=$?
done
echo "view tests: all runs ended after ${SECONDS} s"
# A name that selects nothing ends green, and a suite switched off in the last run needs a run of its own.
for label in "access 1" "access 2" keys; do
  grep -q 'Test run with [1-9]' "$logs/$label" || { echo "view-tests.sh: no test ran in \"$label\"" >&2; status=1; }
done
off=$(grep -c 'Suite .* skipped: "runs in a process of its own"' "$logs/rest" || true)
[ "$off" = 2 ] || { echo "view-tests.sh: $off suites are .ownProcess, this script runs 2 of them" >&2; status=1; }
exit "$status"
