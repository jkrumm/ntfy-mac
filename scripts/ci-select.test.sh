#!/usr/bin/env bash
# Test of basalt-changed.json, which picks the Mac jobs CI starts: file lists on stdin to `basalt-changed select --paths`.
# How CI finds the proven commit to diff against is the package's own and is tested there.
set -uo pipefail

cd "$(dirname "$0")/.." || exit 1
failures=0

log="$(mktemp)"
trap 'rm -f "$log"' EXIT

# the reasons on stderr are shown only for a failed case
select_paths() { bunx --package basalt-config@2.2.0 basalt-changed select --paths 2> "$log"; }

# `lint` reads what `check` reads, and the release-note fragments on top: LINT overrides it.
expect() { # <name> <check> <app> <actual output>
  local want
  want="check=$2"$'\n'"lint=${LINT:-$2}"$'\n'"app=$3"
  [ "$4" = "$want" ] && return
  echo "FAIL $1: want $(tr '\n' ' ' <<< "$want"), got $(tr '\n' ' ' <<< "$4")"
  cat "$log"
  failures=$((failures + 1))
}

paths() { # <check> <app> <path>...
  local check="$1" app="$2"
  shift 2
  expect "$*" "$check" "$app" "$(printf '%s\n' "$@" | select_paths)"
}

paths false false docs/plan/sweep/row.yaml
paths false false docs/plan/sweep/plan.md
paths false false docs/plan.yaml
paths false false README.md
LINT=true paths false false AGENTS.md docs/release.md .changes/unreleased/Fixed-1.yaml
paths true false docs/cli.md
paths true false docs/settings.md
LINT=false paths true false docs/usage.md
paths true false llms.txt
paths false false site/src/pages/index.astro site/bun.lock
paths false false site/package.json .github/workflows/site.yml
paths true true Sources/NtfyCore/a.swift
paths true false tests/NtfyCoreTests/a.swift
paths true true unlisted.txt
paths true true .changes/header.tpl.md
paths true true .github/workflows/ci.yml
paths true true basalt-changed.json
paths true true docs/plan/row.yaml Sources/NtfyCore/a.swift
expect 'empty list' true true "$(select_paths < /dev/null)"

[ "$failures" = 0 ] && echo "ci-select: ok"
[ "$failures" = 0 ]
