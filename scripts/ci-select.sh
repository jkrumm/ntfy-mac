#!/usr/bin/env bash
# Picks the Mac jobs of .github/workflows/ci.yml for one push or pull request. Prints "check=true|false" and
# "app=true|false" for $GITHUB_OUTPUT.
#   ci-select.sh <base> <head>   the files changed between the two commits
#   ci-select.sh --paths         the same choice for a file list on stdin
# A base that is zero, unknown or not an ancestor of the head, an empty diff and a failing git call all pick both jobs,
# and so does any path not listed below.
set -uo pipefail

check=false
app=false

both() { check=true app=true; }

select_paths() {
  local path seen=false
  while IFS= read -r path || [ -n "$path" ]; do
    [ -n "$path" ] || continue
    seen=true
    case "$path" in
      # Generated from the CLI: docs-check (check job) compares them with the built one.
      docs/cli.md | docs/settings.md | llms.txt) check=true ;;
      docs/*.md | docs/plan.yaml | docs/plan/* | docs/images/*) ;;
      AGENTS.md | README.md | CHANGELOG.md | REVIEW.md | LICENSE) ;;
      .changes/unreleased/* | .changes/[0-9]*.md) ;;
      tests/*) check=true ;;
      *) both ;;
    esac
  done
  [ "$seen" = true ] || both
}

if [ "${1:-}" = --paths ]; then
  select_paths
else
  base="${1:-}" head="${2:-}"
  # --no-renames: a file moved out of Sources/ counts with its old path too.
  if [ -n "$base" ] && [ -n "$head" ] && git merge-base --is-ancestor "$base" "$head" 2> /dev/null &&
    changed="$(git diff --no-renames --name-only "$base" "$head" --)"; then
    select_paths <<< "$changed"
  else
    both
  fi
fi

printf 'check=%s\napp=%s\n' "$check" "$app"
