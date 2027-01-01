#!/usr/bin/env bash
# Tests of test-failures.sh, and of test-watch.sh calling it, on event lines as `swift test` writes them.
set -euo pipefail

cd "$(dirname "$0")"
tmp="$(mktemp -d)"
trap 'rm -rf "$tmp"' EXIT

event() { printf '{"kind":"event","payload":%s,"version":"6.4.0"}\n' "$1"; }
started() { event "{\"kind\":\"testStarted\",\"messages\":[],\"testID\":\"$1\"}"; }
ended() { event "{\"kind\":\"testEnded\",\"messages\":[],\"testID\":\"$1\"}"; }
issue() {
  event "{\"kind\":\"issueRecorded\",\"testID\":\"$1\",\"issue\":{\"isFailure\":$2,\"isKnown\":$3,\"sourceLocation\":{\"fileID\":\"T/T.swift\",\"line\":4}},\"messages\":[{\"text\":\"Expectation failed: 1 == 2\"}]}"
}
expect() { [ "$1" = "$2" ] || { printf 'test-failures.test: expected:\n%s\ngot:\n%s\n' "$2" "$1" >&2; exit 1; }; }

bad='T.S/bad()/T.swift:3:4'
known='T.S/known()/T.swift:7:4'
{
  started T.S
  started "$bad"
  started "$known"
  issue "$bad" true false
  issue "$known" false true
  ended "$bad"
  ended "$known"
  event '{"kind":"runEnded","messages":[]}'
} > "$tmp/failed.jsonl"
expect "$(./test-failures.sh "$tmp/failed.jsonl")" '=== failed tests ===
✘ T.S/bad() at T/T.swift:4: Expectation failed: 1 == 2
=== end of failed tests ==='

# A crash: no runEnded, and the last line is half written.
{
  started T.S
  started "$bad"
  started "$known"
  ended "$known"
  printf '{"kind":"ev'
} > "$tmp/crashed.jsonl"
expect "$(./test-failures.sh "$tmp/crashed.jsonl")" '=== failed tests ===
The run stopped before it ended; 1 tests had started and not finished:
  T.S/bad()
=== end of failed tests ==='

# test-watch.sh hands the command the file, names the failure and keeps the exit code.
cat > "$tmp/run" <<EOF
#!/usr/bin/env bash
cat "$tmp/failed.jsonl" > "\$2"
exit 3
EOF
chmod +x "$tmp/run"
status=0
out="$(./test-watch.sh "$tmp/run")" || status=$?
expect "$status" 3
expect "$(printf '%s\n' "$out" | grep -c '^✘ T.S/bad() ')" 1

echo "test-failures.test: ok"
