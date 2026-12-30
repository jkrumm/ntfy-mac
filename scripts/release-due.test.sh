#!/usr/bin/env bash
# Test of scripts/release-due.sh, one case per rule: a throwaway directory holds the fragments, the environment stands
# in for the release, the tag and the clock, and a failing gh for a release that cannot be read.
set -uo pipefail

script="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/release-due.sh"
work="$(mktemp -d)"
trap 'rm -rf "$work"' EXIT
failures=0

mkdir -p "$work/bin"
printf '#!/bin/sh\nexit 1\n' >"$work/bin/gh"
chmod +x "$work/bin/gh"

published=2026-03-01T23:50:00Z
day() { jq -rn --arg t "2026-03-$1T00:10:00Z" '$t | fromdateiso8601'; }

expect() { # <name> <want: due=true|due=false|fail> <fragments> [VAR=value...]
  local name="$1" want="$2" fragments="$3" got status fragment
  shift 3
  rm -rf "$work/repo"
  mkdir -p "$work/repo/.changes/unreleased"
  for fragment in $fragments; do touch "$work/repo/.changes/unreleased/$fragment"; done
  got="$(cd "$work/repo" && env PATH="$work/bin:$PATH" EVENT=schedule PUBLISHED_AT="$published" \
    RELEASE_TAG=v1.2.0 LATEST_TAG=v1.2.0 NOW="$(day 02)" "$@" bash "$script" 2>"$work/log")"
  status=$?
  [[ $status -eq 0 ]] || got=fail
  [[ "$got" == "$want" ]] && return
  echo "FAIL $name: want $want, got $got (exit $status)"
  cat "$work/log"
  failures=$((failures + 1))
}

expect "started by hand" due=true "" EVENT=workflow_dispatch RELEASE_TAG= PUBLISHED_AT=
expect "nothing waits" due=false "" NOW="$(day 20)"
expect "only a lead waits" due=false "lead.md" NOW="$(day 20)"
expect "a security fix" due=true "Security-1.yaml"
expect "6 days" due=false "Fixed-1.yaml" NOW="$(day 07)"
expect "7 days" due=true "Fixed-1.yaml" NOW="$(day 08)"
expect "unreadable release" fail "Security-1.yaml" RELEASE_TAG= PUBLISHED_AT=
expect "half-published release" fail "Security-1.yaml" LATEST_TAG=v1.3.0

if [[ $failures -gt 0 ]]; then
  echo "release-due.test: $failures failed"
  exit 1
fi
echo "release-due.test: ok"
