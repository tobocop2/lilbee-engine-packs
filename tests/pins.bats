#!/usr/bin/env bats
# The workflow names no pin and no image. The cells, the pins and the image are in the lilbee tree that a
# run checks out: engines/cells.yml and engine-pins.json.

load helpers

setup() {
  use_stubs
  WORKFLOW="${REPO_ROOT}/.github/workflows/build-packs.yml"
}

absent() {  # text...
  local text
  for text in "$@"; do
    run grep -F "${text}" "${WORKFLOW}"
    [ "$status" -eq 1 ]
  done
}

env_keys() {  # job
  yq -r ".jobs.$1.env | keys | @json" "${WORKFLOW}"
}

@test "the workflow names no build pin" {
  absent MACOSX_DEPLOYMENT_TARGET MISTRALRS_CHAT_MODEL CARGO_ABOUT_VERSION RUSTC_VERSION CUDA_VERSION CUDA_PACKAGE_SUFFIX
  [ "$(yq -r 'has("env")' "${WORKFLOW}")" = false ]
}

@test "the workflow names no ik source" {
  absent UPSTREAM_REPO UPSTREAM_COMMIT ikawrakow/
}

@test "each build job sets only its token, its tree and its cell" {
  local job
  for job in cell ovms lemonade; do
    [ "$(env_keys "${job}")" = '["GH_TOKEN","LILBEE_DIR","CELL"]' ]
  done
  for job in tei ik mlx; do
    [ "$(env_keys "${job}")" = '["LILBEE_DIR","CELL"]' ]
  done
}

@test "the workflow names no image, so every cell builds in the image of the list" {
  absent quay.io/
}
