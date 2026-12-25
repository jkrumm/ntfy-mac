#!/usr/bin/env bash
# Test of scripts/ci-select.sh: file lists on stdin, and base/head pairs in a throwaway repo.
set -uo pipefail

SELECT="$(cd "$(dirname "$0")" && pwd)/ci-select.sh"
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

[ "$failures" = 0 ] && echo "ci-select: ok"
[ "$failures" = 0 ]
