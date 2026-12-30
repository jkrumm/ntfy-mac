#!/usr/bin/env bash
# Test of scripts/check-fragment.sh: builds a throwaway repo per case and checks the gate's verdict.
set -uo pipefail

GATE="$(cd "$(dirname "$0")" && pwd)/check-fragment.sh"
tmp="$(mktemp -d)"
trap 'rm -rf "$tmp"' EXIT
failures=0

new_repo() {
  rm -rf "$tmp/r" && mkdir "$tmp/r" && cd "$tmp/r" || exit 1
  git init -q -b master
  git config user.email test@example.com && git config user.name test
  mkdir -p Sources/NtfyCore Sources/NtfyTesting docs .changes/unreleased
  echo base > Sources/NtfyCore/a.swift && echo base > docs/a.md && touch .changes/unreleased/.gitkeep
  git add -A && git commit -qm 'chore: base'
  git checkout -q -b topic
}

commit() { # <message> <file>...
  local message="$1"; shift
  for f in "$@"; do mkdir -p "$(dirname "$f")"; echo "$RANDOM" >> "$f"; done
  git add -A && git commit -qm "$message"
}

base=master
event=push

expect() { # <name> <want: pass|fail> [message-fragment]
  local out rc=0
  out="$(GITHUB_EVENT_NAME="$event" bash "$GATE" "$base" 2>&1)" || rc=$?
  local got=pass; [[ $rc -ne 0 ]] && got=fail
  if [[ "$got" != "$2" ]] || { [[ -n "${3:-}" ]] && ! grep -qF -- "$3" <<<"$out"; }; then
    echo "FAIL $1: want $2, got $got (rc=$rc)"; printf '%s\n' "$out" | sed 's/^/    /'; failures=$((failures + 1))
  else
    echo "ok   $1"
  fi
}

new_repo; expect 'empty range passes' pass
new_repo; commit 'fix(api): handle x' Sources/NtfyCore/a.swift
expect 'fix under a product path with no fragment fails and names changie' fail 'scripts/tools.sh changie)" new --kind'
new_repo; commit 'fix(api): handle x' Sources/NtfyCore/a.swift; commit 'docs: note' .changes/unreleased/Fixed-1.yaml
expect 'a fragment passes' pass
new_repo; commit 'feat: new thing' Sources/NtfyCore/a.swift
expect 'feat with no fragment fails' fail
new_repo; commit 'fix: handle x' Sources/NtfyCore/a.swift; commit 'docs: lead' .changes/unreleased/lead.md
expect 'a lead alone is no fragment' fail
new_repo; commit 'fix(install): handle x' install.sh
expect 'a fix in install.sh with no fragment fails' fail
new_repo; commit 'chore: tidy' Sources/NtfyCore/a.swift
expect 'chore passes without a fragment' pass
new_repo; commit 'fix(docs): typo' docs/a.md
expect 'fix outside the product paths passes' pass
new_repo; commit 'fix: test fake only' Sources/NtfyTesting/a.swift
expect 'fix touching only tests passes' pass
new_repo; commit $'fix: never shipped\n\nChangelog: none' Sources/NtfyCore/a.swift
expect 'the Changelog: none trailer passes' pass
new_repo; commit 'fix!: break x' Sources/NtfyCore/a.swift
expect 'a breaking fix with no fragment fails' fail

new_repo; git checkout -q master; commit 'docs: old' .changes/unreleased/Fixed-1.yaml; git checkout -q -B topic
git mv .changes/unreleased/Fixed-1.yaml .changes/unreleased/Fixed-2.yaml; git commit -qm 'docs: rename'
commit 'fix: handle x' Sources/NtfyCore/a.swift
expect 'a fragment replacing a similar deleted one passes' pass

base=origin/nowhere
new_repo; expect 'a missing base outside a pull request skips' pass 'gate skipped'
event=pull_request
new_repo; expect 'a missing base on a pull request fails' fail 'not found on a pull request'

exit $((failures > 0))
