#!/usr/bin/env bash
# Test of scripts/ci-select.sh and scripts/ci-base.sh: file lists on stdin, and base/head pairs in a throwaway repo.
set -uo pipefail

SELECT="$(cd "$(dirname "$0")" && pwd)/ci-select.sh"
BASE="${SELECT%/*}/ci-base.sh"
tmp="$(mktemp -d)"
trap 'rm -rf "$tmp"' EXIT
failures=0

expect() { # <name> <check> <app> <actual output>
  local want
  want="check=$2"$'\n'"app=$3"
  [ "$4" = "$want" ] && return
  echo "FAIL $1: want $(tr '\n' ' ' <<< "$want"), got $(tr '\n' ' ' <<< "$4")"
  failures=$((failures + 1))
}

paths() { # <check> <app> <path>...
  local check="$1" app="$2"
  shift 2
  expect "$*" "$check" "$app" "$(printf '%s\n' "$@" | bash "$SELECT" --paths)"
}

paths false false docs/plan/sweep/row.yaml
paths false false docs/plan.yaml
paths false false README.md
paths false false AGENTS.md docs/release.md .changes/unreleased/Fixed-1.yaml
paths true false docs/cli.md
paths true false docs/settings.md
paths true false llms.txt
paths true true Sources/NtfyCore/a.swift
paths true false tests/NtfyCoreTests/a.swift
paths true true unlisted.txt
paths true true .changes/header.tpl.md
paths true true .github/workflows/ci.yml
paths true true docs/plan/row.yaml Sources/NtfyCore/a.swift
expect 'empty list' true true "$(bash "$SELECT" --paths < /dev/null)"

cd "$tmp" || exit 1
git init -q -b master
git config user.email test@example.com && git config user.name test
mkdir -p Sources docs/plan
echo base > Sources/a.swift && git add -A && git commit -qm base
base="$(git rev-parse HEAD)"
echo row > docs/plan/row.yaml && git add -A && git commit -qm row
row="$(git rev-parse HEAD)"
git mv Sources/a.swift docs/plan/a.yaml && git commit -qm move
moved="$(git rev-parse HEAD)"
git checkout -q -b other "$base" && mkdir -p docs/plan && echo x > docs/plan/x.yaml && git add -A && git commit -qm other
other="$(git rev-parse HEAD)"

between() { bash "$SELECT" "$1" "$2"; }
expect 'plan row commit' false false "$(between "$base" "$row")"
expect 'moved out of Sources' true true "$(between "$row" "$moved")"
expect 'zero base' true true "$(between 0000000000000000000000000000000000000000 "$row")"
expect 'unknown base' true true "$(between 1111111111111111111111111111111111111111 "$row")"
expect 'foreign base' true true "$(between "$other" "$row")"
expect 'no base' true true "$(between '' "$row")"
expect 'empty diff' true true "$(between "$row" "$row")"

# scripts/ci-base.sh against recorded API answers: a stand-in gh serves $api_dir/runs.json and $api_dir/<run id>.json.
api_dir="$tmp/api"
mkdir -p "$api_dir" "$tmp/bin"
cat > "$tmp/bin/gh" << 'EOF'
#!/usr/bin/env bash
case "$2" in
  repos/o/r/actions/workflows/ci.yml/runs\?branch=master\&event=push\&per_page=20) cat "$API_DIR/runs.json" 2> /dev/null ;;
  repos/o/r/actions/runs/*/jobs) id="${2%/jobs}" && cat "$API_DIR/${id##*/}.json" 2> /dev/null ;;
  *) exit 1 ;;
esac
EOF
chmod +x "$tmp/bin/gh"

runs() { # <id>:<sha>... newest first
  local run list=''
  for run in "$@"; do list="$list${list:+,}{\"id\":${run%%:*},\"head_sha\":\"${run#*:}\"}"; done
  echo "{\"workflow_runs\":[$list]}" > "$api_dir/runs.json"
}
jobs() { # <id> <check conclusion> <app conclusion>
  echo "{\"jobs\":[{\"name\":\"select\",\"conclusion\":\"success\"},{\"name\":\"check\",\"conclusion\":\"$2\"},
    {\"name\":\"app\",\"conclusion\":\"$3\"}]}" > "$api_dir/$1.json"
}
ci_base() {
  PATH="$tmp/bin:$PATH" API_DIR="$api_dir" GITHUB_REPOSITORY=o/r GITHUB_RUN_ID=100 bash "$BASE"
}
expect_base() { # <name> <want>
  local got
  got="$(ci_base)"
  [ "$got" = "$2" ] && return
  echo "FAIL $1: want '$2', got '$got'"
  failures=$((failures + 1))
}

git checkout -q master
mkdir -p Sources docs/plan
echo green > Sources/b.swift && git add -A && git commit -qm green && green="$(git rev-parse HEAD)"
echo code > Sources/b.swift && git commit -qam code && code="$(git rev-parse HEAD)"
echo p1 > docs/plan/p.yaml && git add -A && git commit -qm p1 && p1="$(git rev-parse HEAD)"
echo p2 > docs/plan/p.yaml && git commit -qam p2 && p2="$(git rev-parse HEAD)"

# The running run (100) is listed too and never counts.
runs "100:$p2" "99:$p1" "98:$code" "97:$green"
jobs 100 success success
jobs 99 skipped skipped
jobs 98 success success
jobs 97 success success
expect_base 'green code run below a prose run' "$code"
jobs 99 skipped skipped && jobs 98 skipped skipped
runs "100:$p2" "99:$p1" "98:$p1" "97:$code"
jobs 97 success success
expect_base 'green code run below two prose runs' "$code"
runs "100:$p2" "99:$p1" "98:$code" "97:$green"
jobs 98 failure success
jobs 97 success success
expect_base 'red code run below a prose run' "$green"
expect 'push over a red run' true true "$(between "$(ci_base)" "$p2")"
jobs 98 success skipped
expect_base 'a run with one Mac job does not count' "$green"

jobs 97 success failure
expect_base 'no green run' ''
expect 'no green run' true true "$(between "$(ci_base)" "$p2")"
jobs 97 success success
rm "$api_dir/98.json"
expect_base 'failed jobs call' ''
: > "$api_dir/runs.json"
expect_base 'empty answer' ''
rm "$api_dir/runs.json"
expect_base 'failed runs call' ''
expect 'failed runs call' true true "$(between "$(ci_base)" "$p2")"

[ "$failures" = 0 ] && echo "ci-select: ok"
[ "$failures" = 0 ]
