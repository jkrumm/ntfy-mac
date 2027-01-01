#!/usr/bin/env bash
# Runs a build and, if it fails, removes the build products that command restored from a cache and runs it once more,
# cold: a stale cache must not turn CI red. Another command's products stay, since the warm job saves them with the
# cache afterwards. For builds only, never for tests. Run it from the repo root; the second code is kept.
#   ci-cold-retry.sh make build-tests|snapshots-build [view-tests-build]|app
set -uo pipefail

# Dependency checkouts and the pinned tools stay.
case "$*" in
  "make build-tests") products=(.build/arm64-apple-macosx .build/debug .build/release) ;;
  "make snapshots-build" | "make snapshots-build view-tests-build") products=(.build/xcode-snap) ;;
  "make app") products=(.build/xcode .build/cli) ;;
  *)
    echo "ci-cold-retry: no build products listed for '$*'" >&2
    exit 2
    ;;
esac

"$@" && exit 0

echo "ci-cold-retry: the build failed, removing ${products[*]} and trying once more"
rm -rf "${products[@]}"
"$@"
