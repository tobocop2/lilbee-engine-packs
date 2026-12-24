#!/usr/bin/env bats
# scripts/manifest.sh: the manifest of a batch and the publication of its release. A stub gh stands for GitHub and a
# stub uv stands for the manifest tool of lilbee.

load helpers

ONE="tei-1.0-1-windows-x86_64-cpu.zip"
TWO="tei-1.0-1-linux-x86_64-cuda-sm80.tar.gz"

setup() {
  use_stubs gh
  SCRIPT="${REPO_ROOT}/scripts/manifest.sh"
  mkdir -p "${BATS_TEST_TMPDIR}/bin" "${BATS_TEST_TMPDIR}/packs"
  export GITHUB_REPOSITORY="owner/packs" GITHUB_STEP_SUMMARY="${BATS_TEST_TMPDIR}/summary.md"
  export UV_LOG="${BATS_TEST_TMPDIR}/uv.log" LILBEE="${BATS_TEST_TMPDIR}/lilbee"
  printf '%s\n' '#!/usr/bin/env bash' 'echo "$*" >> "${UV_LOG}"' 'exit "${WRITE_STATUS:-0}"' > "${BATS_TEST_TMPDIR}/bin/uv"
  chmod +x "${BATS_TEST_TMPDIR}/bin/uv"
  export PATH="${BATS_TEST_TMPDIR}/bin:${PATH}"
  : > "${BATS_TEST_TMPDIR}/packs/${ONE}"
  : > "${BATS_TEST_TMPDIR}/packs/${TWO}"
  export STUB_GH_ASSETS="${BATS_TEST_TMPDIR}/assets"
  # No release ships a pack of the folder.
  export STUB_GH_PAGES="${BATS_TEST_TMPDIR}/pages"
  mkdir "${STUB_GH_PAGES}"
  echo '[]' > "${STUB_GH_PAGES}/1.json"
  assets "${TWO}" "${ONE}"
}

# assets <name>...: the draft holds these assets, each with the digest of an empty file.
assets() {
  local empty
  empty="$(sha256sum < /dev/null)"
  printf '%s\n' "$@" | jq -R --arg digest "sha256:${empty%% *}" '{name: ., digest: $digest}' \
    | jq -s '{assets: .}' > "${STUB_GH_ASSETS}"
}

manifest() {
  run bash "${SCRIPT}" "${LILBEE}" "${BATS_TEST_TMPDIR}/packs" engine-packs-1
}

@test "lilbee's tool writes the manifest, which goes to the release before the release is published" {
  export STUB_GH_ALLOW_WRITE=1
  manifest
  [ "$status" -eq 0 ]
  grep -qxF "run --project ${LILBEE} --locked --no-dev python ${LILBEE}/tools/write_pack_manifest.py engine-packs-1 ${BATS_TEST_TMPDIR}/packs" "${UV_LOG}"
  [[ "$(sed -n 2p "${STUB_GH_LOG}")" == "release upload engine-packs-1 "*"/engine-manifest.json --repo owner/packs" ]]
  [ "$(sed -n 4p "${STUB_GH_LOG}")" = "release edit engine-packs-1 --repo owner/packs --draft=false --latest=false" ]
  [ "$(cat "${GITHUB_STEP_SUMMARY}")" = "Published engine-packs-1" ]
}

@test "a failed manifest upload leaves the release a draft" {
  manifest
  [ "$status" -ne 0 ]
  run grep '^release edit' "${STUB_GH_LOG}"
  [ "$status" -eq 1 ]
}

@test "a manifest that cannot be written stops the script before any call to GitHub" {
  export WRITE_STATUS=1
  manifest
  [ "$status" -eq 1 ]
  run grep '^release' "${STUB_GH_LOG}"
  [ "$status" -ne 0 ]
}

@test "a draft that lacks a pack of the folder, or holds one more, is not published" {
  export STUB_GH_ALLOW_WRITE=1
  local held
  for held in "${ONE}" "${ONE} ${TWO} tei-1.0-2-windows-x86_64-cpu.zip"; do
    # shellcheck disable=SC2086
    assets ${held}
    manifest
    [ "$status" -eq 1 ]
    [[ "$output" == *"does not hold exactly the packs of"* ]]
  done
  run grep -E '^release (upload|edit)' "${STUB_GH_LOG}"
  [ "$status" -eq 1 ]
}

@test "a draft that holds an asset that is no pack archive and no manifest is not published" {
  export STUB_GH_ALLOW_WRITE=1
  assets "${ONE}" "${TWO}" notes.txt
  manifest
  [ "$status" -eq 1 ]
  [[ "$output" == *"does not hold exactly the packs of"* ]]
  run grep -E '^release (upload|edit)' "${STUB_GH_LOG}"
  [ "$status" -eq 1 ]
}

@test "a manifest that the draft already holds is not counted as an extra asset" {
  export STUB_GH_ALLOW_WRITE=1
  assets "${ONE}" "${TWO}" engine-manifest.json
  manifest
  [ "$status" -eq 0 ]
}

@test "a draft asset whose digest differs from the local file is not published" {
  export STUB_GH_ALLOW_WRITE=1
  echo changed > "${BATS_TEST_TMPDIR}/packs/${ONE}"
  manifest
  [ "$status" -eq 1 ]
  [[ "$output" == *"holds another digest for ${ONE}"* ]]
  run grep -E '^release (upload|edit)' "${STUB_GH_LOG}"
  [ "$status" -eq 1 ]
}

@test "a missing value is refused before any call" {
  run bash "${SCRIPT}" "${LILBEE}" "${BATS_TEST_TMPDIR}/packs" ""
  [ "$status" -eq 2 ]
  [ ! -e "${UV_LOG}" ]
}

@test "the publish job writes the manifest and publishes after it creates the draft" {
  local workflow="${REPO_ROOT}/.github/workflows/build-packs.yml"
  [ "$(yq -r '.jobs.publish.steps[-2].id' "${workflow}")" = release ]
  [ "$(yq -r '.jobs.publish.steps[-1].run' "${workflow}")" = 'bash scripts/manifest.sh lilbee packs "${TAG}"' ]
  [ "$(yq -r '.jobs.publish.steps[-1].env.TAG' "${workflow}")" = '${{ steps.release.outputs.tag }}' ]
}

@test "the Windows cells install a pinned Vulkan SDK with its loader on PATH, and the NVML header of CUDA" {
  local workflow="${REPO_ROOT}/.github/workflows/build-packs.yml"
  local vulkan='.jobs.cell.steps[] | select(.name == "Install the Vulkan SDK")'
  [ "$(yq -r "${vulkan} | .with.vulkan_version" "${workflow}")" = 1.4.370.0 ]
  [ "$(yq -r "${vulkan} | .with.install_runtime" "${workflow}")" = true ]
  [[ "$(yq -r "${vulkan} | .uses" "${workflow}")" =~ @[0-9a-f]{40}$ ]]
  [[ "$(yq -r '.jobs.cell.steps[] | select(.name == "Put the Vulkan loader on PATH") | .run' "${workflow}")" == *'/runtime/x64" >> "${GITHUB_PATH}"' ]]
  local cuda='.jobs.cell.steps[] | select(.name == "Install the CUDA toolkit")'
  [[ "$(yq -r "${cuda} | .with.\"sub-packages\"" "${workflow}")" == *'"nvml_dev"'* ]]
  [[ "$(yq -r "${cuda} | .uses" "${workflow}")" =~ @[0-9a-f]{40}$ ]]
}
