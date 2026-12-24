#!/usr/bin/env bash
# make release: build the unpublished cells of an engine that this computer can build, then publish them.
#
#   bash scripts/release.sh <engine> [tag-suffix]
#
# <engine> is an engine of cells.yml, or all. The suffix is the engine name by default.
# A cell is built when dist/<id>/ holds its archive, a matching .sha256 file and the lilbee commit of
# LILBEE_REF. A built cell is not built again. A cell that needs another system is named, and the batch
# ships without it: the next run ships it. A failed build publishes nothing.
# Every check of the logins and the tools runs before the first build.

set -euo pipefail
umask 022

root="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
# shellcheck source=scripts/local.bash
source "${root}/scripts/local.bash"
# shellcheck source=scripts/host.bash
source "${root}/scripts/host.bash"
# shellcheck source=scripts/pack_name.bash
source "${root}/scripts/pack_name.bash"

engine="${1:-}"
[ -n "${engine}" ] || fail "name an engine: make release ENGINE=<engine>"
suffix="${2:-${engine}}"
export GITHUB_REPOSITORY="${GITHUB_REPOSITORY:-tobocop2/lilbee-engine-packs}"

require_commands git gh jq yq uv
require_write_access "${GITHUB_REPOSITORY}"
require_asset_digests "${GITHUB_REPOSITORY}"

load_lilbee_ref "${root}"
tree="$(lilbee_tree "${root}")"
mkdir -p "${root}/.work"
work="$(mktemp -d "${root}/.work/release.XXXXXX")"

# The plan of the workflow: no cell whose archive a release ships, and no licence that lilbee refuses.
bash "${root}/scripts/published.sh" > "${work}/published.txt"
LILBEE_DIR="${tree}" PLAN_ROWS_FILE="${work}/rows.txt" \
  bash "${root}/scripts/plan.sh" "${engine}" "" "${root}/cells.yml" "${work}/published.txt" > "${work}/plan.json"
uv run --project "${tree}" --locked --no-dev python "${tree}/tools/check_pack_licences.py" terms "${work}/plan.json"

# A built pack of this lilbee commit, with the digest that its build wrote.
built() {  # folder archive
  local want got
  [ -f "$1/$2" ] && [ -f "$1/$2.sha256" ] && [ -f "$1/.lilbee-commit" ] || return 1
  [ "$(cat "$1/.lilbee-commit")" = "${LILBEE_COMMIT}" ] || return 1
  read -r want _ < "$1/$2.sha256"
  got="$(sha256_lines "$1/$2")"
  [ "${got%% *}" = "${want}" ]
}

host="$(this_host)"
ready=()
todo=()
elsewhere=()
missing=""
while read -r id cell_engine backend platform archive _; do
  needs="$(host_for_platform "${platform}")" || fail "cell ${id} has the platform '${platform}', which no computer builds."
  if built "${root}/dist/${id}" "${archive}"; then
    echo "release: ${id} is built already."
    ready+=("${root}/dist/${id}/${archive}")
  elif [ "${needs}" != "${host}" ]; then
    elsewhere+=("${id} needs ${needs}")
  else
    todo+=("${id} ${archive}")
    lacks="$(missing_for_cell "${cell_engine}" "${backend}" "${host}" "${tree}" | tr '\n' ',')"
    [ -z "${lacks}" ] || missing="${missing}  ${id}: ${lacks%,}"$'\n'
  fi
done < "${work}/rows.txt"

report_elsewhere() {
  [ "${#elsewhere[@]}" -gt 0 ] || return 0
  echo "release: this computer is ${host}. These cells are not built here:"
  printf '  %s\n' "${elsewhere[@]}"
}

if [ "$(wc -l < "${work}/rows.txt")" -eq 0 ]; then
  echo "release: every selected cell is published. There is nothing to build or publish."
  exit 0
fi
report_elsewhere
[ -z "${missing}" ] || fail "install what these cells need, then run the command again. Nothing was built.
${missing%$'\n'}"
# publish.sh refuses a tag that exists. Refuse it here, before hours of builds.
tag="$(release_tag "${suffix}")"
if gh release view "${tag}" --repo "${GITHUB_REPOSITORY}" --json isDraft > /dev/null 2>&1; then
  fail "the release ${tag} exists. Nothing was built. Give this batch another suffix: make release ENGINE=${engine} SUFFIX=<suffix>"
fi

failed=()
for item in ${todo[@]+"${todo[@]}"}; do
  id="${item%% *}"
  archive="${item#* }"
  # A stopped or older build leaves files that pack.sh does not overwrite. They are kept, out of the way.
  if [ -d "${root}/dist/${id}" ] && [ -n "$(ls -A "${root}/dist/${id}")" ]; then
    aside="$(mktemp -d "${root}/dist/${id}.old.XXXXXX")"
    mv "${root}/dist/${id}" "${aside}/"
    echo "release: moved the files of an earlier build of ${id} to ${aside}."
  fi
  # LILBEE_DIR serves one build only, and a development build is never published.
  # A recipe refuses its scratch folder of an earlier build, so each build gets a new TMPDIR.
  scratch="$(mktemp -d "${work}/tmp.XXXXXX")"
  if env -u LILBEE_DIR -u LILBEE_DEV TMPDIR="${scratch}" bash "${root}/scripts/pack.sh" "${id}" \
    && built "${root}/dist/${id}" "${archive}"; then
    ready+=("${root}/dist/${id}/${archive}")
  else
    failed+=("${id}")
  fi
done

if [ "${#failed[@]}" -gt 0 ]; then
  echo "release: these cells did not build:" >&2
  printf '  %s\n' "${failed[@]}" >&2
  fail "nothing is published. Correct the cause and run the command again: the built cells are kept."
fi
[ "${#ready[@]}" -gt 0 ] || fail "no pack of ${engine} is built on this computer, so there is nothing to publish."

mkdir "${work}/packs"
for pack in "${ready[@]}"; do
  ln "${pack}" "${work}/packs/" 2> /dev/null || cp "${pack}" "${work}/packs/"
done
bash "${root}/scripts/local_publish.sh" "${work}/packs" "${suffix}"
report_elsewhere
