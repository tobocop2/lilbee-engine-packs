#!/usr/bin/env bash
# Give a published pack batch its manifest, then write the engine list that an installed lilbee reads.
#
#   bash scripts/index.sh <lilbee-dir> <wheel-dir> <tag>
#
# The manifest engine-manifest.json goes to the release <tag>. The list engine_packs.json is the record of
# <lilbee-dir> with every published manifest applied, and goes to the release engine-index. That release is
# created with --latest=false, so it is never the latest release of the repository. A release that fails a check
# stays out of the list, and the script exits with 1 after the upload. If the releases cannot be read, the script
# leaves the published list as it is and exits with 1. A second run for the same tag replaces the manifest and
# the list.
# GITHUB_REPOSITORY (owner/name) names the repository; GH_TOKEN (contents: write) lets gh write.

set -euo pipefail

if [ "$#" -ne 3 ] || [ -z "$1" ] || [ -z "$2" ] || [ -z "$3" ]; then
  echo "::error::usage: index.sh <lilbee-dir> <wheel-dir> <tag>" >&2
  exit 2
fi
lilbee="$1"
wheels="$2"
tag="$3"
: "${GITHUB_REPOSITORY:?GITHUB_REPOSITORY is required}"
index=engine-index

tool() {  # script args...
  local script="$1"
  shift
  uv run --project "${lilbee}" --locked --no-dev python "${lilbee}/tools/${script}" "$@"
}

manifest="$(mktemp -d)/engine-manifest.json"
tool write_pack_manifest.py "${tag}" "${wheels}" > "${manifest}"
# --clobber deletes the old asset before the upload, so an equal manifest stays and a failed upload puts the old one back.
old="$(mktemp -d)"
gh release download "${tag}" --repo "${GITHUB_REPOSITORY}" --pattern engine-manifest.json --dir "${old}" >/dev/null 2>&1 || true
old="${old}/engine-manifest.json"
if ! cmp -s "${old}" "${manifest}"; then
  if ! gh release upload "${tag}" "${manifest}" --repo "${GITHUB_REPOSITORY}" --clobber; then
    if [ -f "${old}" ]; then gh release upload "${tag}" "${old}" --repo "${GITHUB_REPOSITORY}" --clobber; fi
    echo "::error::the manifest of ${tag} was not uploaded" >&2
    exit 1
  fi
fi

# apply_pack_manifests.py exits with 1 both after it writes the list and when it writes nothing. The added empty
# line stays only in a list that the tool did not write.
list="${lilbee}/src/lilbee/providers/fleet/engine_packs.json"
echo >> "${list}"
status=0
tool apply_pack_manifests.py || status=$?
if [ -z "$(tail -n 1 "${list}")" ]; then
  echo "::error::the pack list was not written; ${index} is unchanged" >&2
  exit 1
fi
if gh release view "${index}" --repo "${GITHUB_REPOSITORY}" >/dev/null 2>&1; then
  gh release upload "${index}" "${list}" --repo "${GITHUB_REPOSITORY}" --clobber
else
  gh release create "${index}" "${list}" --repo "${GITHUB_REPOSITORY}" --latest=false --prerelease \
    --title "${index}" --notes "The engine packs that lilbee reads. The publish job of each pack batch writes this file."
fi
echo "Updated ${index} with ${tag}" >> "${GITHUB_STEP_SUMMARY:-/dev/null}"
exit "${status}"
