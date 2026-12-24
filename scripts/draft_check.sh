#!/usr/bin/env bash
# Stop when a draft release holds the archive of a selected cell: an upload that did not finish.
#
#   bash scripts/draft_check.sh <rows-file>
#
# <rows-file> is the PLAN_ROWS_FILE of scripts/plan.sh. GITHUB_REPOSITORY (owner/name) names the repository;
# GH_TOKEN (contents: write) lets gh list the drafts.

set -euo pipefail

repo="${GITHUB_REPOSITORY:?GITHUB_REPOSITORY is required}"
# The jq expression is for gh, so the shell must not expand it.
# shellcheck disable=SC2016
drafts="$(gh api "repos/${repo}/releases" --paginate \
  --jq '.[] | select(.draft == true) | .tag_name as $tag | .assets[] | "\(.name) \($tag)"')"
held="$(awk 'NR == FNR { want[$5] = 1; next } $1 in want' "$1" <(printf '%s\n' "${drafts}"))"
[ -n "${held}" ] || exit 0
while read -r name tag; do
  echo "::error::${name} is in the draft release ${tag}, which is not published. Check that no publish runs, then delete the draft (gh release delete ${tag} --repo ${repo} --yes) and run again." >&2
done <<< "${held}"
exit 1
