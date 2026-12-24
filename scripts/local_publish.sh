#!/usr/bin/env bash
# make publish: publish a batch of packs from this computer, with the lilbee tree of LILBEE_REF.
#
#   bash scripts/local_publish.sh <pack-dir> <tag-suffix>
#   RUN=<run-id> ENGINE=<engine> bash scripts/local_publish.sh "" <tag-suffix>
#
# <pack-dir> holds the archives of one batch, from one or several computers. RUN takes the packs of an
# earlier run of build-packs.yml instead (scripts/fetch_run.sh). GITHUB_REPOSITORY names the repository
# (default: tobocop2/lilbee-engine-packs). Nothing is written when a check fails.

set -euo pipefail

root="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
# shellcheck source=scripts/local.bash
source "${root}/scripts/local.bash"
# shellcheck source=scripts/pack_name.bash
source "${root}/scripts/pack_name.bash"

[ "$#" -eq 2 ] || fail "usage: local_publish.sh <pack-dir> <tag-suffix>"
dir="$1"
export GITHUB_REPOSITORY="${GITHUB_REPOSITORY:-tobocop2/lilbee-engine-packs}"
if [ -n "${RUN:-}" ]; then
  [ -z "${dir}" ] || fail "give DIR or RUN, not both."
  [ -n "${ENGINE:-}" ] || fail "RUN needs the engine: make publish RUN=<id> ENGINE=<engine>"
  require_commands git gh uv jq yq
else
  [ -n "${dir}" ] || fail "usage: local_publish.sh <pack-dir> <tag-suffix>"
  require_commands git gh uv yq
fi
require_write_access "${GITHUB_REPOSITORY}"
require_asset_digests "${GITHUB_REPOSITORY}"
if [ -z "${RUN:-}" ]; then
  [ -n "$(pack_files "${dir}")" ] || fail "${dir} holds no engine pack archive."
fi

load_lilbee_ref "${root}"
tree="$(lilbee_tree "${root}")"
tag="${LILBEE_TAG}"
commit="${LILBEE_COMMIT}"
if [ -n "${RUN:-}" ]; then
  mkdir -p "${root}/.work"
  dir="$(mktemp -d "${root}/.work/run.XXXXXX")"
  built="$(bash "${root}/scripts/fetch_run.sh" "${RUN}" "${ENGINE}" "${tree}" "${LILBEE_COMMIT}" "${dir}")"
  tag="$(sed -n 's/^tag=//p' <<< "${built}")"
  commit="$(sed -n 's/^commit=//p' <<< "${built}")"
fi
bash "${root}/scripts/publish_batch.sh" "${tree}" "${dir}" "$2" "${tag}" "${commit}"
