#!/usr/bin/env bash
# Print each asset that a live release of the repository ships, as the file that scripts/plan.sh reads:
#
#   bash scripts/published.sh > published.txt
#
#   tei-1.9.4-1-linux-x86_64-cpu.tar.gz engine-packs-20261118
#
# One line holds the asset name and the tag of its release. The script reads every page of the
# release list. A draft ships nothing, so its assets are left out (scripts/draft_check.sh reads them).
# GITHUB_REPOSITORY (owner/name) names the repository, and GH_TOKEN lets gh read it.
# A failed read fails the script, so the plan never takes an unread list for an empty one.

set -euo pipefail

if [ -z "${GITHUB_REPOSITORY:-}" ]; then
  echo "published: GITHUB_REPOSITORY is empty." >&2
  exit 2
fi

# The jq expression is for gh, so the shell must not expand it.
# shellcheck disable=SC2016
gh api "repos/${GITHUB_REPOSITORY}/releases" --paginate \
  --jq '.[] | select(.draft != true) | .tag_name as $tag | .assets[] | "\(.name) \($tag)"'
