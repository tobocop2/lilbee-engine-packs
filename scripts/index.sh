#!/usr/bin/env bash
# Give a published pack batch its manifest, then write the engine list that an installed lilbee reads.
#
#   bash scripts/index.sh <lilbee-dir> <wheel-dir> <tag>
#
# The manifest engine-manifest.json goes to the release <tag>. The list engine_packs.json is the record of
# <lilbee-dir> with every published manifest applied, and goes to the release engine-index. That release is
# created with --latest=false, so it is never the latest release of the repository. A release that fails a check
# stays out of the list, and the script exits with 1 after the upload.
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
gh release upload "${tag}" "${manifest}" --repo "${GITHUB_REPOSITORY}"

status=0
tool apply_pack_manifests.py || status=$?
list="${lilbee}/src/lilbee/providers/fleet/engine_packs.json"
if gh release view "${index}" --repo "${GITHUB_REPOSITORY}" >/dev/null 2>&1; then
  gh release upload "${index}" "${list}" --repo "${GITHUB_REPOSITORY}" --clobber
else
  gh release create "${index}" "${list}" --repo "${GITHUB_REPOSITORY}" --latest=false \
    --title "${index}" --notes "The engine packs that lilbee reads. The publish job of each pack batch writes this file."
fi
echo "Updated ${index} with ${tag}" >> "${GITHUB_STEP_SUMMARY:-/dev/null}"
exit "${status}"
