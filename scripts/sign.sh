#!/usr/bin/env bash
# Single entry point for code signing, notarization and stapling. Usage: scripts/sign.sh <path-to-app>
#
#   SIGN_IDENTITY=-             (default) ad-hoc, for `make check`, `make app`, `make snapshots` and CI
#   SIGN_IDENTITY=developer-id  the team's "Developer ID Application" certificate from the keychain search list,
#                               Hardened Runtime and a secure timestamp. Sparkle's helpers ship ad-hoc signed and
#                               notarization refuses them, so everything is re-signed inside out, never with --deep.
#   NOTARIZE=1                  (developer-id only) submit to Apple, wait, staple. The submission id is printed before
#                               the wait, which NOTARY_TIMEOUT bounds (default 40m). RESUME_NOTARY_ID=<id> waits on
#                               that submission without re-signing or re-submitting (a changed byte would void it),
#                               then staples.
#
# The team id and the App Store Connect key come from APPLE_TEAM_ID, ASC_KEY_P8, ASC_KEY_ID, ASC_ISSUER_ID or, on the
# mini, secrets-run (scripts/apple-credentials.sh). The app is not sandboxed. The one entitlement it claims,
# time-sensitive notifications (App/NtfyMac.entitlements), needs the Developer ID provisioning profile of the App ID:
# APPLE_DEVELOPER_ID_PROFILE_BASE64 (CI), NTFY_MAC_PROFILE (a path) or ~/.local/state/apple-developer/
# ntfy-mac-developer-id.provisionprofile (the mini). With a profile the script embeds it and adds the entitlement;
# without one it signs without both, and `verify-signature.sh --release` (so every notarized run) refuses that.
# Every run ends in scripts/verify-signature.sh; a failed verification is a non-zero exit.
set -euo pipefail

root="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
app="${1:?usage: sign.sh <path-to-app>}"
identity="${SIGN_IDENTITY:--}"
notarize="${NOTARIZE:-0}"
resume_id="${RESUME_NOTARY_ID:-}"

fail() {
  echo "sign: $*" >&2
  exit 1
}

[[ -d "$app" ]] || fail "no app at $app"
[[ "$notarize" == 0 || "$notarize" == 1 ]] || fail "NOTARIZE must be 0 or 1"
[[ -z "$resume_id" || "$notarize" == 1 ]] || fail "RESUME_NOTARY_ID needs NOTARIZE=1"

if [[ "$identity" == "-" ]]; then
  [[ "$notarize" == 0 ]] || fail "NOTARIZE=1 needs SIGN_IDENTITY=developer-id (an ad-hoc app cannot be notarized)"
  # An ad-hoc build carries neither the profile nor the entitlement (the app would be killed at launch); drop a
  # profile a reused build directory may still hold from an earlier Developer ID run.
  rm -f "$app/Contents/embedded.provisionprofile"
  codesign --force --deep --sign - "$app"
  "$root/scripts/verify-signature.sh" "$app"
  exit 0
fi
[[ "$identity" == "developer-id" ]] || fail "SIGN_IDENTITY must be '-' (ad-hoc) or 'developer-id', not '$identity'"

# shellcheck source=scripts/apple-credentials.sh
. "$root/scripts/apple-credentials.sh"
ASC_KEY_FILE=""
work="$(mktemp -d)"
trap 'rm -rf "$work"; [[ -z "$ASC_KEY_FILE" ]] || rm -f "$ASC_KEY_FILE"' EXIT

load_team || fail "no team id"
unlock_signing_keychain || fail "cannot unlock the signing keychain"
resolve_developer_id || fail "no signing identity"
command -v jq >/dev/null || fail "jq is required to check the provisioning profile"

# The time-sensitive entitlement is restricted: it is claimed only together with the Developer ID provisioning profile
# embedded in the bundle. Without a profile the app is signed without both (a release then fails verify-signature).
load_profile "$work"
entitlements="$root/App/NtfyMac.entitlements"
if [[ -n "$PROFILE_FILE" ]]; then
  profile_ok "$PROFILE_FILE" || fail "unusable provisioning profile (regenerate it, see docs/contributing.md)"
elif [[ "$notarize" == 1 ]]; then
  fail "no provisioning profile (APPLE_DEVELOPER_ID_PROFILE_BASE64, NTFY_MAC_PROFILE): a notarized build carries the time-sensitive entitlement"
else
  echo "sign: no provisioning profile (APPLE_DEVELOPER_ID_PROFILE_BASE64, NTFY_MAC_PROFILE): signing without the time-sensitive entitlement" >&2
fi

sign_one() { # path, extra codesign options...
  local path="$1"
  shift
  codesign --force --options runtime --timestamp "$@" --sign "$IDENTITY" "$path"
}

# Inside out: XPC services, helper tools and apps, the framework, the bundled CLI, the app last (its seal covers all).
sign_bundle() {
  local fw="$app/Contents/Frameworks/Sparkle.framework" item
  if [[ -d "$fw" ]]; then
    for item in "$fw"/Versions/B/XPCServices/*.xpc; do
      [[ -e "$item" ]] || continue
      sign_one "$item" --preserve-metadata=entitlements
    done
    for item in "$fw/Versions/B/Autoupdate" "$fw/Versions/B/Updater.app" "$fw"; do
      [[ -e "$item" ]] || fail "Sparkle layout changed: no $item"
      sign_one "$item"
    done
  fi
  sign_one "$app/Contents/MacOS/ntfy-mac"
  # The profile goes in before the app's seal, which covers it; the bundled CLI above stays entitlement-free.
  rm -f "$app/Contents/embedded.provisionprofile"
  if [[ -n "$PROFILE_FILE" ]]; then
    cp "$PROFILE_FILE" "$app/Contents/embedded.provisionprofile"
    sign_one "$app" --entitlements "$entitlements"
  else
    sign_one "$app"
  fi
}

if [[ -z "$resume_id" ]]; then
  sign_bundle
  "$root/scripts/verify-signature.sh" "$app" --developer-id
fi
[[ "$notarize" == 1 ]] || exit 0

command -v jq >/dev/null || fail "jq is required for notarization"
load_notary_credentials || fail "no App Store Connect key"
notary=(xcrun notarytool)
auth=(--key "$ASC_KEY_FILE" --key-id "$ASC_KEY_ID" --issuer "$ASC_ISSUER_ID")
timeout="${NOTARY_TIMEOUT:-40m}"

# A wait exits 0 on an Invalid verdict, so the status is read from the JSON.
# The id is printed before the wait, so a timed-out or killed run still leaves the resume command.
submission="$resume_id"
if [[ -z "$submission" ]]; then
  ditto -c -k --sequesterRsrc --keepParent "$app" "$work/notarize.zip"
  submitted="$("${notary[@]}" submit "$work/notarize.zip" "${auth[@]}" --output-format json)" || fail "notarytool submit failed: $submitted"
  submission="$(jq -r '.id // empty' <<<"$submitted" 2>/dev/null || true)"
  [[ -n "$submission" ]] || fail "notarytool submit returned no submission id"
  echo "notarytool: submitted id=$submission; to continue without re-signing: RESUME_NOTARY_ID=$submission SIGN_IDENTITY=developer-id NOTARIZE=1 scripts/sign.sh $app" >&2
fi
result="$("${notary[@]}" wait "$submission" "${auth[@]}" --timeout "$timeout" --output-format json || true)"
status="$(jq -r '.status // empty' <<<"$result" 2>/dev/null || true)"
echo "notarytool: id=$submission status=${status:-unknown}"
if [[ "$status" != "Accepted" ]]; then
  "${notary[@]}" log "$submission" "${auth[@]}" >&2 || true
  echo "to continue without re-signing: RESUME_NOTARY_ID=$submission SIGN_IDENTITY=developer-id NOTARIZE=1 scripts/sign.sh $app" >&2
  fail "notarization was not accepted (status: ${status:-none})"
fi

# The ticket can take a moment to reach the CDN after Accepted.
stapled=0
for attempt in 1 2 3 4 5; do
  if xcrun stapler staple "$app" >/dev/null 2>&1; then
    stapled=1
    break
  fi
  echo "stapler: ticket not available yet (attempt $attempt)" >&2
  sleep 10
done
[[ "$stapled" == 1 ]] || fail "could not staple the ticket"
"$root/scripts/verify-signature.sh" "$app" --release
