#!/usr/bin/env bash
# Says whether the Release workflow should cut a release now: prints due=true or due=false for GITHUB_OUTPUT, the
# reason on stderr. Run it at the repo root. In order: a run started by hand is due; nothing waiting is not; a
# Security fragment is due; 7 UTC calendar days since the latest release are due.
#
# With a fragment waiting, exit 1 when the latest release cannot be read, or when the newest v* tag is not its tag (a half-published release).
# EVENT is the workflow's event name. PUBLISHED_AT, RELEASE_TAG (the latest release), LATEST_TAG (the newest v* tag)
# and NOW (epoch seconds) replace what is read from GitHub, git and the clock, for the test.
set -euo pipefail

answer() { # <true|false> <reason>
  echo "release-due: $2" >&2
  echo "due=$1"
  exit 0
}

fail() {
  echo "release-due: $1" >&2
  exit 1
}

[[ "${EVENT:-}" != workflow_dispatch ]] || answer true "started by hand"

shopt -s nullglob
fragments=(.changes/unreleased/*.yaml)
[[ ${#fragments[@]} -gt 0 ]] || answer false "no fragment in .changes/unreleased"

release_tag="${RELEASE_TAG:-}"
published_at="${PUBLISHED_AT:-}"
if [[ -z "$release_tag" || -z "$published_at" ]]; then
  release="$(gh release view --json tagName,publishedAt)" || fail "cannot read the latest release"
  release_tag="$(jq -r '.tagName // empty' <<<"$release")"
  published_at="$(jq -r '.publishedAt // empty' <<<"$release")"
fi
[[ -n "$release_tag" && -n "$published_at" ]] || fail "the latest release has no tag or publish date"

latest_tag="${LATEST_TAG:-$(git for-each-ref --count=1 --sort=-v:refname --format='%(refname:short)' 'refs/tags/v*')}"
[[ "$latest_tag" == "$release_tag" ]] ||
  fail "newest tag '$latest_tag' is not the latest release '$release_tag': half-published, see docs/release.md, Release recovery"

security=(.changes/unreleased/Security-*.yaml)
[[ ${#security[@]} -eq 0 ]] || answer true "a security fix waits"

published_day="$(jq -rn --arg t "$published_at" '$t | fromdateiso8601 / 86400 | floor')" ||
  fail "cannot parse the publish date '$published_at'"
now="${NOW:-$(date +%s)}"
days=$((now / 86400 - published_day))
[[ $days -lt 7 ]] || answer true "$days days since $release_tag"
answer false "$days days since $release_tag, due at 7"
