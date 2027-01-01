#!/usr/bin/env bash
# Test of scripts/release-run.sh: a throwaway origin and checkout, with a fake npx as semantic-release and a fake make
# as the gate. PLAN says what each semantic-release call does, one word per call:
#   publish  tag HEAD and push the tag          behind   a merge lands, nothing is published (exit 0)
#   rejected a merge lands, the push fails      nothing  nothing is published (exit 0)
#   half     tag HEAD, push the tag, then fail
set -uo pipefail

script="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/release-run.sh"
work="$(mktemp -d)"
trap 'rm -rf "$work"' EXIT
failures=0
export GIT_AUTHOR_NAME=t GIT_AUTHOR_EMAIL=t@example.com GIT_COMMITTER_NAME=t GIT_COMMITTER_EMAIL=t@example.com
export GIT_CONFIG_GLOBAL=/dev/null GIT_CONFIG_SYSTEM=/dev/null

mkdir -p "$work/bin"
cat >"$work/bin/merge" <<'SH'
#!/bin/sh
# A merge from elsewhere lands on origin's master.
git -C "$WORK/other" pull -q origin master &&
  git -C "$WORK/other" commit -q --allow-empty -m "fix: merged meanwhile" &&
  git -C "$WORK/other" push -q origin HEAD:master
SH
cat >"$work/bin/npx" <<'SH'
#!/bin/sh
echo call >>"$WORK/releases"
step=$(echo "$PLAN" | cut -d' ' -f"$(wc -l <"$WORK/releases" | tr -d ' ')")
case "$step" in
  publish | half)
    git tag v1.1.0 && git push -q origin v1.1.0 || exit 9
    [ "$step" = publish ] ;;
  behind) merge ;;
  rejected) merge; exit 1 ;;
  *) exit 0 ;;
esac
SH
cat >"$work/bin/make" <<'SH'
#!/bin/sh
git rev-parse HEAD >>"$WORK/checks"
echo "$*" >>"$WORK/goals"
[ -z "${GITHUB_TOKEN:-}${SIGN_IDENTITY:-}" ] || echo leaked >>"$WORK/leaks"
[ -z "${MAKE_FAILS:-}" ]
SH
# git, with LISTING_FAILS=1: the second ls-remote, the one after semantic-release, fails.
real_git="$(command -v git)"
cat >"$work/bin/git" <<SH
#!/bin/sh
if [ -n "\${LISTING_FAILS:-}" ] && [ "\$1" = ls-remote ]; then
  [ ! -f "\$WORK/listed" ] || exit 128
  touch "\$WORK/listed"
fi
exec "$real_git" "\$@"
SH
chmod +x "$work/bin/"*

count() { if [[ -f "$1" ]]; then wc -l <"$1" | tr -d ' '; else echo 0; fi; }

# <name> <want exit> <releases> <checks> <text in the output> <stale: yes|no> <plan> [VAR=value...]
expect() {
  local name="$1" status="$2" releases="$3" checks="$4" text="$5" stale="$6" plan="$7" got tagged
  shift 7
  rm -rf "$work/origin.git" "$work/repo" "$work/other" "$work/releases" "$work/checks" "$work/goals" "$work/leaks" "$work/output" "$work/listed"
  git init -q --bare -b master "$work/origin.git"
  git clone -q "$work/origin.git" "$work/repo" 2>/dev/null
  git -C "$work/repo" commit -q --allow-empty -m "fix: waiting"
  git -C "$work/repo" push -q origin HEAD:master
  git clone -q "$work/origin.git" "$work/other"
  [[ "$stale" == no ]] || WORK="$work" "$work/bin/merge"
  (cd "$work/repo" && env PATH="$work/bin:$PATH" WORK="$work" PLAN="$plan" CI=true GITHUB_OUTPUT="$work/output" \
    GITHUB_TOKEN=t SIGN_IDENTITY=developer-id "$@" bash "$script") >"$work/log" 2>&1
  got=$?
  local problem=""
  [[ $got -eq $status ]] || problem="exit $got, want $status"
  [[ "$(count "$work/releases")" == "$releases" ]] || problem="$problem; $(count "$work/releases") releases, want $releases"
  [[ "$(count "$work/checks")" == "$checks" ]] || problem="$problem; $(count "$work/checks") checks, want $checks"
  grep -qF -- "$text" "$work/log" || problem="$problem; output lacks '$text'"
  [[ ! -f "$work/goals" ]] || ! grep -qvx "cask-check check" "$work/goals" || problem="$problem; checked without 'cask-check check'"
  [[ ! -f "$work/leaks" ]] || problem="$problem; make check saw a release secret"
  if [[ $status -eq 0 ]]; then
    grep -qx "new_release_version=1.1.0" "$work/output" || problem="$problem; no version in GITHUB_OUTPUT"
    tagged="$(git -C "$work/origin.git" rev-parse v1.1.0)"
    [[ "$tagged" == "$(git -C "$work/origin.git" rev-parse master)" ]] || problem="$problem; released an old master"
    [[ $checks -eq 0 || "$tagged" == "$(tail -n 1 "$work/checks")" ]] || problem="$problem; released an unchecked commit"
  fi
  [[ -n "$problem" ]] || return 0
  echo "FAIL $name: $problem"
  cat "$work/log"
  failures=$((failures + 1))
}

expect "master stands still" 0 1 0 "published v1.1.0" no "publish"
expect "moved after the checkout" 0 1 1 "published v1.1.0" yes "publish"
expect "moved while building" 0 2 1 "published v1.1.0" no "behind publish"
expect "release commit rejected" 0 2 1 "published v1.1.0" no "rejected publish"
expect "moves every time" 1 2 1 "master moved during each of 2 tries" no "behind behind" RELEASE_TRIES=2
expect "nothing published" 1 1 0 "nothing published: semantic-release exited 0" no "nothing"
expect "new master is red" 1 0 1 "make cask-check check failed" yes "publish" MAKE_FAILS=1
expect "half-published" 1 1 0 "half-published: v1.1.0" no "half"
expect "unreadable tags after the release" 1 1 0 "cannot list the tags on origin" no "publish" LISTING_FAILS=1
expect "not in CI" 1 0 0 "runs only in CI" no "publish" CI=

if [[ $failures -gt 0 ]]; then
  echo "release-run.test: $failures failed"
  exit 1
fi
echo "release-run.test: ok"
