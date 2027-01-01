#!/usr/bin/env bash
# `brew style` on the cask as the template renders it, with a placeholder version and sha256: a cask Homebrew refuses
# is found on the pull request and before the release tags, not in the `tap` job after it is public. The online audit
# needs the published zip and stays in `tap`. In CI it updates Homebrew first, as `brew tap` does in that job:
# Homebrew's rules change without a change here.
set -euo pipefail

root="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
brew="$(command -v brew || echo /home/linuxbrew/.linuxbrew/bin/brew)" # ubuntu runners leave it off PATH

[[ "${CI:-}" != true ]] || "$brew" update --quiet

work="$(mktemp -d)"
trap 'rm -rf "$work"' EXIT
mkdir "$work/Casks" # the directory is what makes brew style apply the cask rules
"$root/scripts/render-cask.sh" 0.0.0 "$(printf '0%.0s' {1..64})" >"$work/Casks/ntfy-mac.rb"
"$brew" style "$work/Casks/ntfy-mac.rb"
