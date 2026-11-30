#!/usr/bin/env bash
# Previews the next release: runs semantic-release --dry-run over HEAD with the commit analyzer and
# scripts/release-notes.mjs, the two plugins that decide the version and the notes. HEAD is cloned into a temp dir and
# pushed to a temp bare remote as master, so nothing is tagged, pushed or asked of GitHub. A dry run skips prepare, and
# the script fails if the fragments in .changes/unreleased/ changed. Needs npx (Node >= 22.14) and the release tags.
set -euo pipefail

root="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
# The version release.yml passes to the action as semantic_version.
version="$(sed -nE 's/^ *semantic_version: *([0-9.]+).*/\1/p' "$root/.github/workflows/release.yml")"
[[ -n "$version" ]] || { echo "release-dry: no semantic_version in release.yml" >&2; exit 1; }

work="$(mktemp -d)"
trap 'rm -rf "$work"' EXIT
git init -q --bare -b master "$work/remote.git"
git -C "$root" push -q --no-verify "$work/remote.git" HEAD:refs/heads/master
git -C "$root" push -q --no-verify "$work/remote.git" 'refs/tags/v*:refs/tags/v*'
git clone -q "$work/remote.git" "$work/tree"
# The tools cache, so changie is not downloaded again for every run.
mkdir -p "$root/.tools"
ln -s "$root/.tools" "$work/tree/.tools"

cd "$work/tree"
# CI variables would make semantic-release read the branch of the CI run instead of the clone's.
env -u CI -u GITHUB_ACTIONS npx --yes -p "semantic-release@$version" semantic-release --dry-run --no-ci \
  --repository-url "file://$work/remote.git" --branches master \
  --plugins @semantic-release/commit-analyzer ./scripts/release-notes.mjs

[[ -z "$(git status --porcelain -- .changes)" ]] || { echo "release-dry: the dry run changed .changes/" >&2; exit 1; }
echo "release-dry: .changes/unreleased/ untouched ($(find .changes/unreleased -name '*.yaml' | wc -l | tr -d ' ') fragments)"
