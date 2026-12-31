#!/usr/bin/env bash
# Exits 0 when everything this tree changed since the merge base with origin/master is something no build, lint or test
# of the app reads (prose, or the website with its own `make site-check`): `make check-fast` then has nothing to compile. Anything else, an empty diff, an unknown base or a failing git
# call exits 1 (run the gate). The generated pages docs/cli.md and docs/settings.md are not prose here: docs-check
# compares them with the built CLI. CI never calls this: basalt-changed.json picks its Mac jobs, with its own list.
set -euo pipefail

cd "$(git rev-parse --show-toplevel)"
base="$(git merge-base HEAD origin/master 2>/dev/null || git merge-base HEAD master 2>/dev/null)" || exit 1

changed="$({ git diff --no-renames --name-only "$base"; git ls-files --others --exclude-standard; } | sort -u)"
[ -n "$changed" ] || exit 1

while IFS= read -r path; do
  case "$path" in
    # AgentDocsTests reads docs/usage.md.
    docs/cli.md | docs/settings.md | docs/usage.md) exit 1 ;;
    docs/*.md | docs/plan/* | docs/images/*) ;;
    AGENTS.md | CHANGELOG.md | REVIEW.md | LICENSE | .changes/*) ;;
    site/* | .github/workflows/site.yml) ;;
    *) exit 1 ;;
  esac
done <<< "$changed"
