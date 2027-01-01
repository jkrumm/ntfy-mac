#!/usr/bin/env bash
# Which legs of `warm` (ci.yml) build on a push, printed as `legs=["check","app"]` (docs/gate.md "CI caches").
# The changed paths are on stdin. PINS is the pin hash of the cache key, XCODE_VERSION its Xcode. A leg is left out when
# it reads nothing that changed, or when master holds a cache with its key prefix younger than 3 hours. A cache list
# that cannot be read keeps the leg.
set -euo pipefail

: "${PINS:?}" "${XCODE_VERSION:?}" "${GITHUB_REPOSITORY:?}"
max_age=10800 # seconds
week="$(date -u +%G%V)"

# an empty list selects every part
selected="$(bunx --package basalt-config@2.6.1 basalt-changed select --paths)"

legs=""
for leg in check app; do
  if grep -qx "$leg=false" <<< "$selected"; then
    echo "warm $leg: nothing it reads changed" >&2
    continue
  fi
  prefix="spm-$leg-macOS-xcode-$XCODE_VERSION-$week-$PINS-"
  if ! age="$(gh api "repos/$GITHUB_REPOSITORY/actions/caches?key=$prefix&ref=refs/heads/master&sort=created_at&direction=desc&per_page=1" |
    jq -r '.actions_caches | if length == 0 then "none" else now - (.[0].created_at | sub("\\.[0-9]+"; "") | fromdate) | floor end')"; then
    echo "warm $leg: the cache list cannot be read, building" >&2
  elif [ "$age" = none ]; then
    echo "warm $leg: no cache for $prefix, building" >&2
  elif [ "$age" -lt "$max_age" ]; then
    echo "warm $leg: the newest cache is $((age / 60)) minutes old, skipped" >&2
    continue
  else
    echo "warm $leg: the newest cache is $((age / 60)) minutes old, building" >&2
  fi
  legs="$legs${legs:+,}\"$leg\""
done
echo "legs=[$legs]"
