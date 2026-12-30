#!/usr/bin/env bash
# Release-notes gate: a branch with a feat or fix commit under the product paths must add a changie fragment under
# .changes/unreleased/. A commit that needs no release note says so with the trailer "Changelog: none" (a fix for a
# bug that never shipped, or a change nobody using the app can notice).
#
# usage: scripts/check-fragment.sh [base-ref]   (default origin/master; run inside the repo to check)
# A pull request with no base ref to compare fails. A push to master leaves an empty range, so the release backstops
# it: scripts/release-notes.mjs refuses a release with no fragment.
set -euo pipefail

BASE_REF="${1:-origin/master}"

# What someone who uses ntfy-mac can notice: the app, the CLI and the installers. Not tests, test fakes or the UI
# snapshot harness.
PRODUCT_PATHS=(
  App Sources install.sh packaging
  ':(exclude)App/Sources/Snapshots' ':(exclude)Sources/NtfyTesting'
)

if ! git rev-parse --verify --quiet "$BASE_REF^{commit}" >/dev/null; then
  if [[ "${GITHUB_EVENT_NAME:-}" == pull_request ]]; then
    echo "check-fragment: $BASE_REF not found on a pull request; check out the full history (fetch-depth: 0)" >&2
    exit 1
  fi
  echo "check-fragment: $BASE_REF not found; gate skipped" >&2
  exit 0
fi
base="$(git merge-base "$BASE_REF" HEAD)"

offenders=()
while IFS= read -r commit; do
  [[ -n "$commit" ]] || continue
  subject="$(git log -1 --format=%s "$commit")"
  [[ "$subject" =~ ^(feat|fix)(\([^\)]*\))?!?: ]] || continue
  # No pipe into grep -q: under pipefail an early exit of grep would fail the pipeline.
  message="$(git log -1 --format=%B "$commit")"
  grep -qix 'Changelog: none' <<<"$message" && continue
  [[ -n "$(git diff-tree --no-commit-id --name-only -r "$commit" -- "${PRODUCT_PATHS[@]}")" ]] || continue
  offenders+=("$(git log -1 --format='%h %s' "$commit")")
done < <(git log --no-merges --format=%H "$base..HEAD")

if [[ ${#offenders[@]} -eq 0 ]]; then
  exit 0
fi

# lead.md is the release lead, not a change.
added="$(git diff --no-renames --name-only --diff-filter=A "$base" HEAD -- '.changes/unreleased/*.yaml')"
if [[ -n "$added" ]]; then
  exit 0
fi

{
  echo "check-fragment: feat/fix commits change the product, and the branch adds no release-note fragment:"
  printf '  %s\n' "${offenders[@]}"
  echo "Write one sentence for the user of the app and commit the fragment with the change:"
  echo "  \"\$(scripts/tools.sh changie)\" new --kind <Added|Changed|Fixed|Removed|Security> --body \"<sentence>\" --interactive=false"
  echo "A change with no user-visible effect carries the trailer 'Changelog: none' in its commit message."
} >&2
exit 1
