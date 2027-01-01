#!/usr/bin/env bash
# check.sh <app> <out-dir> — `make gui-check`: builds the driver, hands it, the built app and gui/ to a throwaway guest
# (mac-guest, dotfiles docs/mac-guest.md) and brings back the pictures. Exits with the guest command's status: 75 means
# no room or no slot now, nothing ran and nothing was left behind.
set -euo pipefail

app="${1:?usage: check.sh <app> <out-dir>}"
out="${2:?usage: check.sh <app> <out-dir>}"
gui="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
command -v mac-guest >/dev/null || { echo "gui/check.sh: no mac-guest on this Mac" >&2; exit 1; }

work="$(mktemp -d)"
trap 'rm -rf "$work"' EXIT

xcrun swiftc -O -target arm64-apple-macos15.0 -o "$work/gui-drive" "$gui/drive.swift"
# One file: the guest's copy channel has dropped the bundle on a busy host.
tar -C "$(dirname "$app")" -czf "$work/NtfyMac.app.tar.gz" "$(basename "$app")"

mkdir -p "$out"
rm -f "$out"/*.png "$out"/failure.txt

# The steps take a few minutes; a run that stands must not hold the mini's one Apple slot for long.
mac-guest run --timeout 300 --copy "$work/NtfyMac.app.tar.gz" --copy "$work/gui-drive" --copy "$gui" \
  --copy "$gui/../scripts/clean-machine/fake-ntfy.py" \
  --grant /Users/admin/work/gui-drive --out "$out" ntfy-gui -- bash gui/guest.sh
