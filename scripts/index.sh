#!/usr/bin/env bash
# Write engine_packs.json, the engine list that an installed lilbee reads, and upload it to the release engine-index.
#
#   bash scripts/index.sh <lilbee-dir>
#
# The list holds the wheels of every engine-packs-* release that is not a draft or a prerelease. The generator of
# <lilbee-dir> writes it, so the rows have the form that its lilbee reads. The release engine-index is created with
# --latest=false, so it is never the latest release of the repository.
# GITHUB_REPOSITORY (owner/name) names the repository; GH_TOKEN (contents: write) lets gh write.

set -euo pipefail

if [ "$#" -ne 1 ] || [ -z "$1" ]; then
  echo "::error::usage: index.sh <lilbee-dir>" >&2
  exit 2
fi
lilbee="$1"
: "${GITHUB_REPOSITORY:?GITHUB_REPOSITORY is required}"
index=engine-index

# Oldest first: the generator keeps the wheel of the later release when two releases hold one file name.
releases="$(gh api "repos/${GITHUB_REPOSITORY}/releases" --paginate --jq '.[]
  | select((.draft or .prerelease) | not) | select(.tag_name | startswith("engine-packs-"))
  | "\(.created_at) \(.tag_name)"')"
tags=()
while read -r _ tag; do
  if [ -n "${tag}" ]; then tags+=("${tag}"); fi
done <<< "$(sort <<< "${releases}")"
if [ "${#tags[@]}" -eq 0 ]; then
  echo "::error::index.sh: no engine-packs release to list." >&2
  exit 1
fi

out="$(mktemp -d)/engine_packs.json"
uv run --project "${lilbee}" --locked --no-dev python "${lilbee}/tools/gen_engine_packs.py" "${tags[@]}" > "${out}"

if gh release view "${index}" --repo "${GITHUB_REPOSITORY}" >/dev/null 2>&1; then
  gh release upload "${index}" "${out}" --repo "${GITHUB_REPOSITORY}" --clobber
else
  gh release create "${index}" "${out}" --repo "${GITHUB_REPOSITORY}" --latest=false \
    --title "${index}" --notes "The engine packs that lilbee reads. The publish job of each pack batch writes this file."
fi
echo "Updated ${index} from ${#tags[@]} releases" >> "${GITHUB_STEP_SUMMARY:-/dev/null}"
