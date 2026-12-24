#!/usr/bin/env bash
# Print the source pins of each engine, read from the pin files of a lilbee tree, as one line of JSON:
#
#   bash scripts/lilbee_pins.sh <lilbee-dir>
#
#   {"llama":{"UPSTREAM_REPO":...,"UPSTREAM_TAG":...,"PACK_VERSION":...},"mistralrs":{...},...}
#
# The keys of each engine are the variables that its recipe reads, and PACK_VERSION, the version in the
# archive name. A pin file or a key that is missing fails.

set -euo pipefail

dir="${1:?usage: lilbee_pins.sh <lilbee-dir>}"

pin() {  # file key
  local value
  value="$(sed -n "s/^$2=//p" "${dir}/$1" | tr -d '\r')" || exit 1
  if [ -z "${value}" ]; then
    echo "lilbee_pins: ${dir}/$1 has no $2." >&2
    exit 1
  fi
  printf '%s\n' "${value}"
}

llama_repo="$(pin engine-versions.env ENGINE_LLAMA_CPP_REPO)"
llama_repo="${llama_repo#https://github.com/}"
llama_ref="$(pin engine-versions.env ENGINE_LLAMA_CPP_REF)"
llama_release="$(pin engines/llama.env LLAMA_PACK_TAG)"
if ! [[ "${llama_release}" =~ ^b[0-9]+$ ]]; then
  echo "lilbee_pins: LLAMA_PACK_TAG '${llama_release}' is not a llama.cpp release tag." >&2
  exit 1
fi
mistralrs_repo="$(pin engines/mistralrs.env MISTRALRS_REPO)"
mistralrs_tag="$(pin engines/mistralrs.env MISTRALRS_TAG)"
tei_repo="$(pin engines/tei.env TEI_REPO)"
tei_tag="$(pin engines/tei.env TEI_TAG)"
ik_repo="$(pin engines/ik.env IK_LLAMA_REPO)"
ik_commit="$(pin engines/ik.env IK_LLAMA_COMMIT)"
mlx_version="$(pin engines/mlx.env MLX_LM_VERSION)"
ovms_version="$(pin engines/ovms.env OVMS_VERSION)"
lemonade_version="$(pin engines/lemonade.env LEMONADE_VERSION)"

jq -cn \
  --arg llama_repo "${llama_repo%.git}" --arg llama_ref "${llama_ref}" --arg llama_version "1.${llama_release#b}.1" \
  --arg mistralrs_repo "${mistralrs_repo}" --arg mistralrs_tag "${mistralrs_tag}" \
  --arg tei_repo "https://github.com/${tei_repo}.git" --arg tei_tag "${tei_tag}" \
  --arg ik_repo "${ik_repo}" --arg ik_commit "${ik_commit}" \
  --arg mlx_version "${mlx_version}" --arg ovms_version "${ovms_version}" \
  --arg lemonade_version "${lemonade_version}" \
  '{llama: {UPSTREAM_REPO: $llama_repo, UPSTREAM_TAG: $llama_ref, PACK_VERSION: $llama_version},
    mistralrs: {MISTRALRS_REPO: $mistralrs_repo, MISTRALRS_TAG: $mistralrs_tag,
      PACK_VERSION: ($mistralrs_tag | ltrimstr("v"))},
    tei: {TEI_REPO: $tei_repo, TEI_TAG: $tei_tag, WHEEL_VERSION: ($tei_tag | ltrimstr("v")),
      PACK_VERSION: ($tei_tag | ltrimstr("v"))},
    ik: {UPSTREAM_REPO: $ik_repo, UPSTREAM_COMMIT: $ik_commit, PACK_VERSION: ("0+git" + $ik_commit[:12])},
    mlx: {PACK_VERSION: $mlx_version},
    ovms: {PACK_VERSION: $ovms_version},
    lemonade: {PACK_VERSION: $lemonade_version}}' | tr -d '\r'
