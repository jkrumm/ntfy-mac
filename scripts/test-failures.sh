#!/usr/bin/env bash
# Names the failed tests of a `swift test` run from its event stream (--event-stream-output-path, JSON lines). The test
# process writes that file itself, so the names are there when the run's own output was cut off or it crashed.
#   test-failures.sh <events.jsonl>
set -uo pipefail

[ -s "${1:-}" ] || exit 0

# A line the process did not finish writing is skipped. A test's id ends in its declaration's place; a suite's does not.
jq -rRn '
  def test: sub("/[^/]+\\.swift:[0-9]+:[0-9]+$"; "");
  [inputs | fromjson? | select(.kind == "event") | .payload] as $events
  | ([$events[] | select(.kind == "issueRecorded" and .issue.isFailure != false and .issue.isKnown != true)
      | "✘ \((.testID // "(outside a test)") | test)"
        + (.issue.sourceLocation | if . then " at \(.fileID):\(.line)" else "" end)
        + ([.messages[]?.text] | if length > 0 then ": \(join(" | ") | gsub("\n"; " ") | .[:300])" else "" end)
     ] | unique) as $failed
  | (if any($events[]; .kind == "runEnded") then []
     else [$events[] | select(.kind == "testStarted") | .testID | select(test("\\.swift:[0-9]+:[0-9]+$"))]
       - [$events[] | select(.kind == "testEnded" or .kind == "testSkipped") | .testID]
       | map(test)
     end) as $open
  | "=== failed tests ===",
    $failed[],
    (if ($open | length) > 0 then
       "The run stopped before it ended; \($open | length) tests had started and not finished:",
       ($open[:40][] | "  \(.)")
     elif ($failed | length) == 0 then "none recorded: see the output above"
     else empty end),
    "=== end of failed tests ==="
' "$1"
