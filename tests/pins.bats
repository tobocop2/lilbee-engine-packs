#!/usr/bin/env bats
# cells.yml holds the build pins that lilbee does not own and the build image. The source and version pins are in the
# pin files of lilbee only. A second copy that differs would build one version and test another.
#
#   PINS_TREE  a lilbee tree whose pin files the tests read, in place of the stand-in (make test-lilbee sets it)

load helpers

setup() {
  use_stubs
  CELLS="${REPO_ROOT}/cells.yml"
  WORKFLOW="${REPO_ROOT}/.github/workflows/build-packs.yml"
}

pin() {  # engine key
  yq -r ".engines.$1.pins.$2" "${CELLS}"
}

# The keys of the pin files of the tree, and the keys that scripts/lilbee_pins.sh makes from them.
lilbee_keys() {
  local tree="${PINS_TREE:-}"
  if [ -z "${tree}" ]; then
    tree="${BATS_TEST_TMPDIR}/lilbee"
    stand_in_pins "${tree}"
  fi
  {
    cat "${tree}/engine-versions.env" "${tree}"/engines/*.env | sed -n 's/^\([A-Z0-9_]*\)=.*/\1/p'
    bash "${REPO_ROOT}/scripts/lilbee_pins.sh" "${tree}" | jq -r '.[] | keys[]'
  } | sort -u
}

@test "cells.yml holds no key that lilbee holds in a pin file" {
  local held own
  held="$(lilbee_keys)"
  [[ "${held}" == *TEI_TAG* ]]
  own="$(yq -r '.engines | @json' "${CELLS}" | jq -r '.[].pins // {} | keys[]' | sort -u)"
  [ -n "${own}" ]
  run comm -12 <(printf '%s\n' "${held}") <(printf '%s\n' "${own}")
  [ "$status" -eq 0 ]
  [ -z "$output" ]
}

@test "the llama pins are in cells.yml only" {
  [[ "$(pin llama MACOSX_DEPLOYMENT_TARGET)" =~ ^[0-9]+\.[0-9]+$ ]]
  run grep -F MACOSX_DEPLOYMENT_TARGET "${WORKFLOW}"
  [ "$status" -eq 1 ]
  [ "$(yq -r 'has("env")' "${WORKFLOW}")" = false ]
  [ "$(yq -r '.jobs.cell.env | keys | @json' "${WORKFLOW}")" = '["GH_TOKEN","LILBEE_DIR","CELL"]' ]
}

@test "the mistralrs pins are in cells.yml only" {
  local key
  for key in MISTRALRS_CHAT_MODEL CARGO_ABOUT_VERSION; do
    [[ "$(pin mistralrs "${key}")" =~ [0-9A-Za-z] ]]
    [ "$(pin mistralrs "${key}")" != null ]
    run grep -F "${key}" "${WORKFLOW}"
    [ "$status" -eq 1 ]
  done
  [ "$(pin mistralrs MACOSX_DEPLOYMENT_TARGET)" = "$(pin llama MACOSX_DEPLOYMENT_TARGET)" ]
}

@test "the tei pins are in cells.yml only" {
  local key
  for key in RUSTC_VERSION CUDA_VERSION CUDA_PACKAGE_SUFFIX; do
    [[ "$(pin tei "${key}")" =~ [0-9A-Za-z] ]]
    [ "$(pin tei "${key}")" != null ]
    run grep -F "${key}" "${WORKFLOW}"
    [ "$status" -eq 1 ]
  done
  [ "$(yq -r '.jobs.tei.env | keys | @json' "${WORKFLOW}")" = '["LILBEE_DIR","CELL"]' ]
  [ "$(pin tei MACOSX_DEPLOYMENT_TARGET)" = "$(pin llama MACOSX_DEPLOYMENT_TARGET)" ]
}

@test "the ik platform is in cells.yml, and the workflow names no ik source" {
  [[ "$(pin ik PLATFORM)" =~ ^manylinux_ ]]
  local key
  for key in UPSTREAM_REPO UPSTREAM_COMMIT ikawrakow/; do
    run grep -F "${key}" "${WORKFLOW}"
    [ "$status" -eq 1 ]
  done
  [ "$(yq -r '.jobs.ik.env | keys | @json' "${WORKFLOW}")" = '["LILBEE_DIR","CELL"]' ]
}

@test "the one mlx cell is the macOS 14 Metal cell" {
  [ "$(yq -r '.jobs.mlx.env | keys | @json' "${WORKFLOW}")" = '["LILBEE_DIR","CELL"]' ]
  [ "$(yq -r '.engines.mlx.cells | length' "${CELLS}")" -eq 1 ]
  [ "$(yq -r '.engines.mlx.cells[0] | [.backend, .platform, .runner] | join(" ")' "${CELLS}")" = "metal macosx_14_0_arm64 macos-15" ]
}

@test "the ovms cells are the Linux and Windows OpenVINO cells" {
  [ "$(yq -r '.jobs.ovms.env | keys | @json' "${WORKFLOW}")" = '["GH_TOKEN","LILBEE_DIR","CELL"]' ]
  [ "$(yq -r '.engines.ovms.cells | length' "${CELLS}")" -eq 2 ]
  [ "$(yq -r '.engines.ovms.cells[0] | [.cell, .backend, .platform, .runner] | join(" ")' "${CELLS}")" = "linux-x86_64-openvino openvino manylinux_2_35_x86_64 ubuntu-22.04" ]
  [ "$(yq -r '.engines.ovms.cells[1] | [.cell, .backend, .platform, .runner] | join(" ")' "${CELLS}")" = "windows-x86_64-openvino openvino win_amd64 windows-2022" ]
  [ "$(yq -r '.engines.ovms.cells[1].license' "${CELLS}")" = "$(yq -r '.engines.ovms.cells[0].license' "${CELLS}") AND LicenseRef-Microsoft-VC-Runtime" ]
}

@test "the lemonade cells are the Linux and Windows npu cells" {
  [ "$(yq -r '.jobs.lemonade.env | keys | @json' "${WORKFLOW}")" = '["GH_TOKEN","LILBEE_DIR","CELL"]' ]
  [ "$(yq -r '.engines.lemonade.cells | length' "${CELLS}")" -eq 2 ]
  [ "$(yq -r '.engines.lemonade.cells[0] | [.cell, .backend, .platform, .runner] | join(" ")' "${CELLS}")" = "linux-x86_64-npu npu manylinux_2_38_x86_64 ubuntu-24.04" ]
  [ "$(yq -r '.engines.lemonade.cells[1] | [.cell, .backend, .platform, .runner] | join(" ")' "${CELLS}")" = "windows-x86_64-npu npu win_amd64 windows-2022" ]
  [ "$(yq -r '.engines.lemonade.cells[1].license' "${CELLS}")" = "$(yq -r '.engines.lemonade.cells[0].license' "${CELLS}")" ]
}

@test "the workflow names no image, so every cell builds in the image of cells.yml" {
  run grep -F 'quay.io/' "${WORKFLOW}"
  [ "$status" -eq 1 ]
}

@test "the image names a digest" {
  [[ "$(yq -r '.manylinux_image' "${CELLS}")" =~ @sha256:[0-9a-f]{64}$ ]]
}
