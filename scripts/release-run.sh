#!/usr/bin/env bash
# The Release step of .github/workflows/release.yml: runs semantic-release on the checked master, and does not let a
# merge during the run cost the release. The caller has run `make cask-check` and `make check` on HEAD. When origin/master is ahead, or moves
# while semantic-release builds (it then publishes nothing, or its release commit is rejected), the new master is checked
# out, passes both and is released, RELEASE_TRIES times at most. Only a commit that passed here is released.
#
# Exit 0 means a new v* tag reached origin; version and new_release_published go to GITHUB_OUTPUT. Anything else exits
# 1 with one `::error::` line. It resets the tree, so it runs only with CI=true.
set -euo pipefail

# The versions the workflow releases with; scripts/release-dry.sh reads the first one.
SEMANTIC_RELEASE_VERSION=25.0.9
EXEC_VERSION=7.1.0
GITHUB_PLUGIN_VERSION=12.0.10
GIT_PLUGIN_VERSION=11.0.1

# What the release needs and `make check` must not see: the tokens, the keys and the signing switches.
RELEASE_ONLY=(GITHUB_TOKEN GITHUB_OUTPUT SIGN_IDENTITY NOTARIZE NOTARY_TIMEOUT SIGNING_KEYCHAIN_PATH
  APPLE_TEAM_ID APPLE_DEVELOPER_ID_PROFILE_BASE64 ASC_KEY_P8 ASC_KEY_ID ASC_ISSUER_ID SPARKLE_ED_PRIVATE_KEY)

fail() {
  echo "::error::release: $1"
  exit 1
}

# The v* tags on origin, one name per line.
remote_tags() {
  git ls-remote --tags --refs origin 'v*' | sed 's|.*refs/tags/||' | sort
}

master_moved() { # <checked sha>
  git fetch -q --tags origin master || fail "nothing published: cannot fetch origin/master"
  [[ "$(git rev-parse FETCH_HEAD)" != "$1" ]]
}

reset_to() { # <sha>
  git reset -q --hard "$1"
  git clean -qfd
}

check() {
  local unset_args=() name
  for name in "${RELEASE_ONLY[@]}"; do unset_args+=(-u "$name"); done
  env "${unset_args[@]}" make cask-check check
}

semantic_release() {
  npx --yes \
    -p "semantic-release@$SEMANTIC_RELEASE_VERSION" \
    -p "@semantic-release/exec@$EXEC_VERSION" \
    -p "@semantic-release/github@$GITHUB_PLUGIN_VERSION" \
    -p "@semantic-release/git@$GIT_PLUGIN_VERSION" \
    semantic-release
}

main() {
  [[ "${CI:-}" == true ]] || fail "runs only in CI: it resets the tree"

  local tries="${RELEASE_TRIES:-4}" try checked before after published status
  checked="$(git rev-parse HEAD)"

  for ((try = 1; try <= tries; try++)); do
    if master_moved "$checked"; then
      checked="$(git rev-parse FETCH_HEAD)"
      echo "release: try $try of $tries: master moved, checking $checked"
      reset_to "$checked"
      check || fail "nothing published: make cask-check check failed on the new master $checked"
      # It may have moved again during the check.
      ! master_moved "$checked" || continue
    fi

    reset_to "$checked"
    before="$(remote_tags)" || fail "nothing published: cannot list the tags on origin"
    status=0
    semantic_release || status=$?
    # On its own: inside <( ) a failed listing would read as "no new tag".
    after="$(remote_tags)" || fail "cannot list the tags on origin: see the log for what was published"
    published="$(comm -13 <(echo "$before") <(echo "$after") | tail -n 1)"

    if [[ -n "$published" ]]; then
      [[ $status -eq 0 ]] ||
        fail "half-published: $published is tagged and semantic-release failed, see docs/release.md, Release recovery"
      if [[ -n "${GITHUB_OUTPUT:-}" ]]; then
        printf 'new_release_published=true\nnew_release_version=%s\n' "${published#v}" >>"$GITHUB_OUTPUT"
      fi
      echo "release: published $published"
      return
    fi

    master_moved "$checked" ||
      fail "nothing published: semantic-release exited $status and master did not move, its log is above"
    echo "release: try $try of $tries: nothing published, master moved during the run"
  done

  fail "nothing published: master moved during each of $tries tries"
}

main "$@"
