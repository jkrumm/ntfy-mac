#!/usr/bin/env bash
# Test of ci-warm-plan.sh with a stand-in `gh` that answers the cache list, and of what ci.yml hands it.
set -uo pipefail

cd "$(dirname "$0")/.." || exit 1
failures=0

dir="$(mktemp -d)"
trap 'rm -rf "$dir"' EXIT

# One cache per leg, saved CACHE_AGE seconds ago under the prefix with the pins CACHE_PINS; CACHE_AGE=fail is a failed
# read.
cat > "$dir/gh" << 'STUB'
#!/usr/bin/env bash
[ "$CACHE_AGE" = fail ] && exit 1
if [[ "$2" =~ key=spm-(check|app)-macOS-xcode-1\.0-$(date -u +%G%V)-$CACHE_PINS-\& ]]; then
  jq -n --argjson age "$CACHE_AGE" '{actions_caches: [{created_at: (now - $age | floor | todate | sub("Z$"; ".5Z"))}]}'
else
  echo '{"actions_caches": []}'
fi
STUB
chmod +x "$dir/gh"

expect() { # <name> <legs> <cache age> <cache pins> <path>...
  local name="$1" want="legs=$2" age="$3" pins="$4" got
  shift 4
  got="$(printf '%s\n' "$@" | PATH="$dir:$PATH" CACHE_AGE="$age" CACHE_PINS="$pins" PINS=new XCODE_VERSION=1.0 \
    GITHUB_REPOSITORY=o/r bash scripts/ci-warm-plan.sh 2> "$dir/log")"
  [ "$got" = "$want" ] && return
  echo "FAIL $name: want $want, got $got"
  cat "$dir/log"
  failures=$((failures + 1))
}

expect 'a young cache' '[]' 600 new Sources/NtfyCore/a.swift
expect 'an old cache' '["check","app"]' 14400 new Sources/NtfyCore/a.swift
expect 'changed pins' '["check","app"]' 600 old scripts/tools.sh
expect 'an unreadable cache list' '["check","app"]' fail new Sources/NtfyCore/a.swift
expect 'only prose' '[]' 14400 new README.md
expect 'only tests' '["check"]' 14400 new tests/NtfyCoreTests/a.swift
expect 'no diff' '["check","app"]' 14400 new ''

# The script builds the key prefix itself, so it has to be the one the jobs use.
version="$(sed -n 's/^ *XCODE_VERSION: "\(.*\)"$/\1/p' .github/workflows/ci.yml)"
if [ -z "$version" ] || grep -vqx "xcode-$version" <<< "$(grep -oE 'xcode-[0-9.]+' .github/workflows/ci.yml)" ||
  ! grep -qF "key: spm-\${{ matrix.leg }}-\${{ runner.os }}-xcode-$version-" .github/workflows/ci.yml; then
  echo "FAIL ci.yml: XCODE_VERSION \"$version\" and the warm cache key differ"
  failures=$((failures + 1))
fi

# PINS has to hash the files the cache keys hash, or no planned prefix ever matches a saved cache.
pins="$(grep -E '^ *PINS: ' .github/workflows/ci.yml | grep -oE 'hashFiles\([^)]*\)')"
keys="$(grep -E 'spm-.*hashFiles' .github/workflows/ci.yml | grep -oE "hashFiles\([^)]*\)" | sort -u)"
if [ -z "$pins" ] || [ "$keys" != "$pins" ]; then
  echo "FAIL ci.yml: PINS is \"$pins\", the cache keys hash \"$keys\""
  failures=$((failures + 1))
fi

[ "$failures" = 0 ] && echo "ci-warm-plan: ok"
[ "$failures" = 0 ]
