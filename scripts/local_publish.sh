#!/usr/bin/env bash
# make publish: publish a batch of packs from this computer, with the lilbee tree of LILBEE_REF, or of
# LILBEE_REF_INPUT when it is set.
#
#   bash scripts/local_publish.sh <pack-dir> <tag-suffix>
#   RUN=<run-id> ENGINE=<engine> bash scripts/local_publish.sh "" <tag-suffix>
#
# <pack-dir> holds the archives of one batch, from one or several computers, each with its .sha256 and
# .lilbee-commit files. Each archive must be the one that the plan names for a cell of ENGINE (default: all). RUN takes the packs of an
# earlier run of build-packs.yml instead (scripts/fetch_run.sh). GITHUB_REPOSITORY names the repository
# (default: tobocop2/lilbee-engine-packs). Nothing is written when a check fails.

set -euo pipefail

root="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
# shellcheck source=scripts/local.bash
source "${root}/scripts/local.bash"
# shellcheck source=scripts/pack_name.bash
source "${root}/scripts/pack_name.bash"
# shellcheck source=scripts/host.bash
source "${root}/scripts/host.bash"

[ "$#" -eq 2 ] || fail "usage: local_publish.sh <pack-dir> <tag-suffix>"
dir="$1"
export GITHUB_REPOSITORY="${GITHUB_REPOSITORY:-tobocop2/lilbee-engine-packs}"
if [ -n "${RUN:-}" ]; then
  [ -z "${dir}" ] || fail "give DIR or RUN, not both."
  [ -n "${ENGINE:-}" ] || fail "RUN needs the engine: make publish RUN=<id> ENGINE=<engine>"
  require_commands git gh uv jq yq
else
  [ -n "${dir}" ] || fail "usage: local_publish.sh <pack-dir> <tag-suffix>"
  require_commands git gh uv jq yq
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
mkdir -p "${root}/.work"
if [ -z "${RUN:-}" ]; then
  # Every cell, published or not: publish.sh names the release that holds a published one.
  rows="$(mktemp "${root}/.work/rows.XXXXXX")"
  LILBEE_DIR="${tree}" PLAN_ROWS_FILE="${rows}" \
    bash "${root}/scripts/plan.sh" "${ENGINE:-all}" "" "${root}/cells.yml" > /dev/null
  while IFS= read -r pack; do
    name="${pack##*/}"
    awk -v name="${name}" '$5 == name { found = 1 } END { exit !found }' "${rows}" \
      || fail "${name} is not the pack that the plan names for a cell of ${ENGINE:-all}: check its version and build number."
    built_pack "${dir}" "${name}" \
      || fail "${name} needs ${name}.sha256 with its digest and ${name}.lilbee-commit with the commit ${LILBEE_COMMIT}. Copy the three files from dist/<cell>/."
  done < <(pack_files "${dir}")
else
  dir="$(mktemp -d "${root}/.work/run.XXXXXX")"
  built="$(bash "${root}/scripts/fetch_run.sh" "${RUN}" "${ENGINE}" "${tree}" "${LILBEE_COMMIT}" "${dir}")"
  tag="$(sed -n 's/^tag=//p' <<< "${built}")"
  commit="$(sed -n 's/^commit=//p' <<< "${built}")"
fi
bash "${root}/scripts/publish_batch.sh" "${tree}" "${dir}" "$2" "${tag}" "${commit}"
