#!/usr/bin/env bash
# The shared Swift standard (basalt-config): the SwiftLint and swift-format base, its check, and the pinned SwiftLint,
# XcodeGen and Periphery. Usage: scripts/swift-standard.sh <write|check|tool <name>> (needs bun).
# Bump: change the version, run `scripts/swift-standard.sh write` and commit both files it writes.
set -euo pipefail

VERSION="2.6.1"
root="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"

# The tools land in .tools/ beside those of scripts/tools.sh, which CI caches. A factory native step already names a cache
# outside its copy of the tree (scripts/tools.sh says why), and bun's own cache follows XDG_CACHE_HOME: keep it there.
if [[ "${1:-}" == "tool" && -z "${FACTORY_SOCKET_DIR:-}" ]]; then export XDG_CACHE_HOME="$root/.tools"; fi
exec bunx --package "basalt-config@$VERSION" basalt-swift-standard "$@"
