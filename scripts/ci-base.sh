#!/usr/bin/env bash
# Prints the base of a push to master for scripts/ci-select.sh: the commit of the newest earlier push run of ci.yml on
# master whose jobs check and app both succeeded. Not the push's own "before": a prose push starts no Mac job and ends
# green, which would hide a red Mac run below it. Prints nothing (ci-select.sh then picks both jobs) when none of the
# last 20 runs qualifies or a call fails. The caller checks that the commit is an ancestor of the head.
# Needs gh with GH_TOKEN (actions: read), jq, GITHUB_REPOSITORY and GITHUB_RUN_ID.
set -uo pipefail

api="repos/${GITHUB_REPOSITORY:?}/actions"
current="${GITHUB_RUN_ID:?}"

runs="$(gh api "$api/workflows/ci.yml/runs?branch=master&event=push&per_page=20" |
  jq -r --argjson current "$current" \
    '.workflow_runs | map(select(.id < $current)) | sort_by(-.id) | .[] | "\(.id) \(.head_sha)"')" || exit 0

while read -r id sha; do
  [ -n "$id" ] || continue
  jobs="$(gh api "$api/runs/$id/jobs")" || exit 0
  if jq -e '[.jobs[] | select(.conclusion == "success") | .name] | index("check") != null and index("app") != null' \
    <<< "$jobs" > /dev/null; then
    echo "$sha"
    exit 0
  fi
done <<< "$runs"
