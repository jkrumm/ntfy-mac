#!/usr/bin/env bash
# Tests scripts/ci-cold-retry.sh with a stand-in `make` that fails: each retried command removes its own build
# products and leaves the others for the cache.
set -euo pipefail

script="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/ci-cold-retry.sh"
work="$(mktemp -d)"
trap 'rm -rf "$work"' EXIT

mkdir "$work/bin"
printf '#!/usr/bin/env bash\necho run >>runs\nexit 3\n' >"$work/bin/make"
chmod +x "$work/bin/make"

all=(arm64-apple-macosx debug release cli xcode xcode-snap checkouts)
failed=0

# check <targets> <exit code> <runs> <what is left in .build>
check() {
  local targets want_code="$2" want_runs="$3" want_left="$4" code=0 runs=0 left=""
  read -ra targets <<<"$1"
  rm -rf "$work/tree"
  mkdir -p "$work/tree"
  for dir in "${all[@]}"; do mkdir -p "$work/tree/.build/$dir"; done
  (cd "$work/tree" && PATH="$work/bin:$PATH" bash "$script" make "${targets[@]}") >/dev/null 2>&1 || code=$?
  [ ! -f "$work/tree/runs" ] || runs="$(grep -c run "$work/tree/runs")"
  for dir in "${all[@]}"; do
    [ ! -d "$work/tree/.build/$dir" ] || left="$left${left:+ }$dir"
  done
  if [ "$code $runs $left" != "$want_code $want_runs $want_left" ]; then
    echo "ci-cold-retry.test: make $1: got '$code $runs $left', want '$want_code $want_runs $want_left'"
    failed=1
  fi
}

check build-tests 3 2 "cli xcode xcode-snap checkouts"
check snapshots-build 3 2 "arm64-apple-macosx debug release cli xcode checkouts"
check "snapshots-build view-tests-build" 3 2 "arm64-apple-macosx debug release cli xcode checkouts"
check app 3 2 "arm64-apple-macosx debug release xcode-snap checkouts"
check unknown 2 0 "${all[*]}"

[ "$failed" = 0 ] && echo "ci-cold-retry.test: ok"
exit "$failed"
