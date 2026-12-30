#!/usr/bin/env bash
# Test of scripts/ci-mtimes.sh in a throwaway repo: a file's time follows its content and nothing else.
set -uo pipefail

SCRIPT="$(cd "$(dirname "$0")" && pwd)/ci-mtimes.sh"
tmp="$(mktemp -d)"
trap 'rm -rf "$tmp"' EXIT
failures=0

mtime() { perl -e 'print((stat $ARGV[0])[9])' "$1"; }

check() { # <name> <test args>...
  local name="$1"; shift
  if test "$@"; then echo "ok   $name"; else echo "FAIL $name: test $*"; failures=$((failures + 1)); fi
}

cd "$tmp" || exit 1
git init -q
mkdir 'a dir'
echo one > 'a dir/a file'
echo one > same
echo two > other
ln -s same link
git add -A

bash "$SCRIPT" || exit 1
first="$(mtime 'a dir/a file')"
check 'same content, same time' "$first" = "$(mtime same)"
check 'other content, other time' "$first" != "$(mtime other)"
check 'the time is in the fixed range' "$first" -ge 1500000000 -a "$first" -lt 1600000000

touch 'a dir/a file'
bash "$SCRIPT" || exit 1
check 'a touched file gets the same time again' "$(mtime 'a dir/a file')" = "$first"

echo changed > 'a dir/a file'
git add -A
bash "$SCRIPT" || exit 1
check 'changed content, another time' "$(mtime 'a dir/a file')" != "$first"

[ "$failures" = 0 ] && echo "ci-mtimes: ok"
[ "$failures" = 0 ]
