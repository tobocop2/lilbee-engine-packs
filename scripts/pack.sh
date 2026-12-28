#!/usr/bin/env bash
# Build and check one cell into dist/<id>/:
#
#   bash scripts/pack.sh <id>
#
# <id> is the cell name, or the engine name and the cell name joined by a dash (ik-linux-x86_64-cpu).
# The script gets the lilbee tree of LILBEE_REF_INPUT (scripts/lilbee_ref.sh: main unless set), reads the
# cell from engines/cells.yml of that tree and the version pins of its engine from engine-pins.json,
# exports them, and runs tools/wheel-build/pack_<engine>.sh of the tree with OUT set to the output folder.
# It exits 2 when this computer cannot build the cell. It fails when the output folder holds another
# pack archive than the one file that scripts/pack_name.bash names for the cell.
#
#   LILBEE_DIR    a lilbee checkout to build in. It must be clean and at the commit of LILBEE_REF_INPUT.
#                 Without it, the script fetches that commit into a new folder under .work/.
#   LILBEE_DEV=1  builds in LILBEE_DIR as it is, for a recipe that is not committed. The output goes to dist-dev/.
#
# The script needs git, jq, yq, and what the recipe of the engine needs. It deletes nothing.

set -euo pipefail

# The mode of each file in the checkout goes into the pack.
umask 022

id="${1:?usage: pack.sh <id>}"
root="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"

fail() {  # status message
  echo "pack: $2" >&2
  exit "$1"
}

if [ "${LILBEE_DEV:-0}" = 1 ]; then
  [ -n "${LILBEE_DIR:-}" ] || fail 1 "LILBEE_DEV=1 needs LILBEE_DIR, the lilbee checkout to build in."
  tree="${LILBEE_DIR}"
  dist="dist-dev"
else
  ref="$(bash "${root}/scripts/lilbee_ref.sh")"
  tag="$(sed -n 's/^tag=//p' <<< "${ref}")"
  fetch_ref="$(sed -n 's/^ref=//p' <<< "${ref}")"
  commit="$(sed -n 's/^commit=//p' <<< "${ref}")"
  if [ -n "${LILBEE_DIR:-}" ]; then
    tree="${LILBEE_DIR}"
  else
    mkdir -p "${root}/.work"
    tree="$(mktemp -d "${root}/.work/lilbee-${commit}.XXXXXX")"
    git init --quiet "${tree}"
    git -C "${tree}" fetch --quiet --depth 1 "${LILBEE_REPO:-https://github.com/tobocop2/lilbee}" "${fetch_ref}"
    git -C "${tree}" checkout --quiet FETCH_HEAD
  fi
  [ "$(git -C "${tree}" rev-parse HEAD)" = "${commit}" ] || fail 1 "${tree} is not at commit ${commit} of the lilbee tag ${tag}."
  changed="$(git -C "${tree}" status --porcelain && git -C "${tree}" status --porcelain --ignored -- packaging)"
  [ -z "${changed}" ] || fail 1 "${tree} has files that the lilbee tag ${tag} does not hold. Use a fresh checkout:
${changed}"
  dist=dist
fi

cells="${tree}/engines/cells.yml"
engines="$(yq -r '.engines | @json' "${cells}" | tr -d '\r')"
found="$(jq -c --arg id "${id}" '[to_entries[] | .key as $engine | .value as $value | $value.cells[]
  | select(.cell == $id or ($engine + "-" + .cell) == $id)
  | {engine: $engine, cell: ., pins: $value.pins, keys: ([$value.cells[] | keys[]] | unique),
     id: (if .cell | startswith($engine + "-") then .cell else $engine + "-" + .cell end)}]' <<< "${engines}" | tr -d '\r')"
case "$(jq 'length' <<< "${found}" | tr -d '\r')" in
  1) ;;
  0) fail 1 "no cell in ${cells} has the id '${id}'." ;;
  *) fail 1 "'${id}' names more than one cell. Use one of: $(jq -r 'map(.id) | join(", ")' <<< "${found}" | tr -d '\r')." ;;
esac
selected="$(jq -c '.[0]' <<< "${found}" | tr -d '\r')"
id="$(jq -r '.id' <<< "${selected}" | tr -d '\r')"
engine="$(jq -r '.engine' <<< "${selected}" | tr -d '\r')"
platform="$(jq -r '.cell.platform // .pins.PLATFORM // ""' <<< "${selected}" | tr -d '\r')"
# shellcheck source=scripts/host.bash
source "${root}/scripts/host.bash"
want="$(host_for_platform "${platform}")" || fail 1 "cell ${id} has the platform '${platform}', which no computer builds."
host="$(this_host)"
if [ "${host}" != "${want}" ]; then
  fail 2 "cell ${id} needs ${want}; this computer is ${host}. Build it on GitHub: gh workflow run build-packs.yml -f engine=${engine} -f publish=false"
fi
out="${root}/${dist}/${id}"

# The name that scripts/plan.sh looks up in the releases to skip a published cell. The recipe must write it.
# shellcheck source=scripts/pack_name.bash
source "${root}/scripts/pack_name.bash"
lilbee_pins="$(jq -c . "${tree}/engine-pins.json" | tr -d '\r')"
selected="$(jq -c --argjson lilbee "${lilbee_pins}" '.pins += $lilbee[.engine]' <<< "${selected}" | tr -d '\r')"
archive="$(jq -r "${PACK_NAME_JQ}"' .pins as $pins | .cell | pack_name($engine; $pins)' \
  --arg engine "${engine}" <<< "${selected}" | tr -d '\r')"

# A key that only other cells of the engine have is empty, as it is in a job matrix.
# CC names the C compiler and OS the operating system in many tools, so those keys keep other names.
contract="$(jq -r '
  def name: {license: "LICENSE_TERMS", cc: "CUDA_CC"}[.] // ascii_upcase;
  (.keys - ["cell", "runner", "timeout", "os"]) as $keys
  | ([$keys[] | {key: name, value: ""}] | from_entries)
    + .pins
    + ([.cell | to_entries[] | select(.key as $key | $keys | index($key)) | {key: (.key | name), value}] | from_entries)
  | to_entries[] | "\(.key)=\(.value)"' <<< "${selected}" | tr -d '\r')"
while IFS= read -r pair; do
  export "${pair%%=*}=${pair#*=}"
done <<< "${contract}"
MANYLINUX_IMAGE="$(yq -r '.manylinux_image' "${cells}" | tr -d '\r')"
export MANYLINUX_IMAGE
# The host as GitHub names it, which a runner sets. Without it the recipes read uname, and the llama build
# of lilbee knows no "Darwin".
export RUNNER_OS="${RUNNER_OS:-${host%% *}}"

recipe="tools/wheel-build/pack_${engine}.sh"
[ -f "${tree}/${recipe}" ] || fail 1 "the lilbee tree ${tree} has no ${recipe}."
if [ -d "${out}" ] && [ -n "$(ls -A "${out}")" ]; then
  fail 1 "${out} holds files of an earlier build. Move them away."
fi
mkdir -p "${out}"
(cd "${tree}" && OUT="${out}" bash "${recipe}")

shopt -s nullglob
built=("${out}"/*.tar.gz "${out}"/*.zip)
shopt -u nullglob
if [ "${#built[@]}" -ne 1 ] || [ "${built[0]}" != "${out}/${archive}" ]; then
  fail 1 "the recipe of ${id} wrote [${built[*]##*/}], and the plan names ${archive}, so a run would not skip the cell once it is published. Correct the cell or scripts/pack_name.bash."
fi

# sha256_lines puts -- before the names.
# shellcheck disable=SC2035
(cd "${out}" && sha256_lines *)
# make release takes a pack as built when the lilbee commit beside it is the commit that it builds.
if [ "${LILBEE_DEV:-0}" != 1 ]; then printf '%s\n' "${commit}" > "${out}/${archive}.lilbee-commit"; fi
