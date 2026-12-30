#!/usr/bin/env bash
# Runs a build and, if it fails, removes the build products a cache restored and runs it once more, cold: a stale
# cache must not turn CI red. For builds only, never for tests. Run it from the repo root; the second code is kept.
#   ci-cold-retry.sh <command> [args...]
set -uo pipefail

"$@" && exit 0

echo "ci-cold-retry: the build failed, removing the build products and trying once more"
# Dependency checkouts and the pinned tools stay.
rm -rf .build/arm64-apple-macosx .build/debug .build/release .build/cli .build/xcode .build/xcode-snap
"$@"
