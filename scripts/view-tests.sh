#!/usr/bin/env bash
# view-tests.sh <derived-data-dir> — `make view-tests`: builds App/Tests once, then runs them in two processes side by
# side. A view test runs on the main thread, so one process has one at a time however many cores there are. The second
# process skips exactly what the first one runs, so a new suite lands there without being listed. Run it from the repo root.
set -euo pipefail

derived="${1:?usage: view-tests.sh <derived-data-dir>}"
destination=platform=macOS,arch=arm64
# The largest suite, which has a process of its own.
alone=NtfyMacViewTests/HistoryAccessTests

# A restored build cache may hold the file of another SDK.
rm -f "$derived"/Build/Products/NtfyMacViewTests_*.xctestrun
APP_SCHEME=NtfyMacViewTests APP_CONFIGURATION=Debug APP_ACTION=build-for-testing \
  scripts/build-app.sh "$derived" -destination "$destination"
runs=("$derived"/Build/Products/NtfyMacViewTests_*.xctestrun)

run() {
  xcodebuild test-without-building -xctestrun "${runs[0]}" -destination "$destination" "$2" 2>&1 |
    sed -l "s/^/[$1] /"
}

SECONDS=0
run alone "-only-testing:$alone" &
first=$!
run rest "-skip-testing:$alone" &
second=$!
status=0
wait "$first" || status=$?
wait "$second" || status=$?
echo "view tests: both runs ended after ${SECONDS} s"
exit "$status"
