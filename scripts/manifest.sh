#!/usr/bin/env bash
# Add engine-manifest.json to the draft release of a pack batch, then publish the release.
#
#   bash scripts/manifest.sh <lilbee-dir> <pack-dir> <tag>
#
# A step that fails leaves the release a draft, so no batch is published without its manifest.
# GITHUB_REPOSITORY (owner/name) names the repository; GH_TOKEN (contents: write) lets gh write.

set -euo pipefail

# shellcheck source=scripts/pack_name.bash
source "$(dirname "${BASH_SOURCE[0]}")/pack_name.bash"
# shellcheck source=scripts/host.bash
source "$(dirname "${BASH_SOURCE[0]}")/host.bash"

if [ "$#" -ne 3 ] || [ -z "$1" ] || [ -z "$2" ] || [ -z "$3" ]; then
  echo "::error::usage: manifest.sh <lilbee-dir> <pack-dir> <tag>" >&2
  exit 2
fi
lilbee="$1"
packs="$2"
tag="$3"
: "${GITHUB_REPOSITORY:?GITHUB_REPOSITORY is required}"

manifest="$(mktemp -d)/engine-manifest.json"
uv run --project "${lilbee}" --locked --no-dev python "${lilbee}/tools/write_pack_manifest.py" "${tag}" "${packs}" > "${manifest}"
# A rerun by hand must not publish a part of a batch.
built="$(pack_files "${packs}" | sed 's|.*/||' | sort)"
drafted="$(gh release view "${tag}" --repo "${GITHUB_REPOSITORY}" --json assets \
  --jq '.assets[] | "\(.name) \(.digest)"' | sed '/^engine-manifest\.json /d')"
if [ "${built}" != "$(cut -d' ' -f1 <<< "${drafted}" | sort)" ]; then
  echo "::error::The draft ${tag} does not hold exactly the packs of ${packs}. It is not published."
  exit 1
fi
# Each asset has the digest of its local file.
while IFS= read -r pack; do
  sum="$(sha256_lines "${pack}")"
  if ! grep -qxF "${pack##*/} sha256:${sum%% *}" <<< "${drafted}"; then
    echo "::error::The draft ${tag} holds another digest for ${pack##*/}. It is not published."
    exit 1
  fi
done < <(pack_files "${packs}")
gh release upload "${tag}" "${manifest}" --repo "${GITHUB_REPOSITORY}"
# Another publish may have gone live since publish.sh read the releases.
# The jq expression is for gh, so the shell must not expand it.
# shellcheck disable=SC2016
live="$(gh api "repos/${GITHUB_REPOSITORY}/releases" --paginate \
  --jq '.[] | select(.draft != true) | .tag_name as $tag | .assets[] | "\(.name) \($tag)"')"
clash="$(awk 'NR == FNR { want[$1] = 1; next } $1 in want' <(printf '%s\n' "${built}") <(printf '%s\n' "${live}"))"
if [ -n "${clash}" ]; then
  while read -r name other; do
    echo "::error::The file ${name} went live in the release ${other} during this publish. The draft ${tag} is not published. Delete it."
  done <<< "${clash}"
  exit 1
fi
gh release edit "${tag}" --repo "${GITHUB_REPOSITORY}" --draft=false --latest=false
echo "Published ${tag}" >> "${GITHUB_STEP_SUMMARY:-/dev/null}"
