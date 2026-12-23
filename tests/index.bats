#!/usr/bin/env bats
# scripts/index.sh: the manifest of a batch and the engine list in the release engine-index. A stub gh stands for
# GitHub and a stub uv stands for the manifest tools of lilbee.

load helpers

setup() {
  use_stubs gh
  SCRIPT="${REPO_ROOT}/scripts/index.sh"
  mkdir -p "${BATS_TEST_TMPDIR}/pages" "${BATS_TEST_TMPDIR}/bin" "${BATS_TEST_TMPDIR}/packs"
  export STUB_GH_PAGES="${BATS_TEST_TMPDIR}/pages" GITHUB_REPOSITORY="owner/packs"
  export GITHUB_STEP_SUMMARY="${BATS_TEST_TMPDIR}/summary.md" UV_LOG="${BATS_TEST_TMPDIR}/uv.log"
  export LILBEE="${BATS_TEST_TMPDIR}/lilbee"
  export LIST="${LILBEE}/src/lilbee/providers/fleet/engine_packs.json"
  mkdir -p "$(dirname "${LIST}")"
  printf '[]\n' > "${LIST}"
  printf '%s\n' '#!/usr/bin/env bash' 'echo "$*" >> "${UV_LOG}"' \
    'case "$*" in *apply_pack_manifests.py*)' \
    '[ -n "${APPLY_UNREADABLE:-}" ] && exit 1; printf "[]\n" > "${LIST}"; exit "${APPLY_STATUS:-0}" ;;' \
    '*write_pack_manifest.py*) echo new-manifest ;; esac' \
    'exit "${WRITE_STATUS:-0}"' \
    > "${BATS_TEST_TMPDIR}/bin/uv"
  chmod +x "${BATS_TEST_TMPDIR}/bin/uv"
  export PATH="${BATS_TEST_TMPDIR}/bin:${PATH}"
}

index() {
  run bash "${SCRIPT}" "${LILBEE}" "${BATS_TEST_TMPDIR}/packs" engine-packs-1
}

@test "the manifest of the batch is written by lilbee's tool and uploaded to the batch release" {
  export STUB_GH_ALLOW_WRITE=1
  index
  [ "$status" -eq 0 ]
  grep -qxF "run --project ${LILBEE} --locked --no-dev python ${LILBEE}/tools/write_pack_manifest.py engine-packs-1 ${BATS_TEST_TMPDIR}/packs" "${UV_LOG}"
  grep -q '^release upload engine-packs-1 .*/engine-manifest.json --repo owner/packs --clobber$' "${STUB_GH_LOG}"
  grep -qxF "run --project ${LILBEE} --locked --no-dev python ${LILBEE}/tools/apply_pack_manifests.py" "${UV_LOG}"
}

@test "a manifest that the release already holds stays as it is" {
  export STUB_GH_ALLOW_WRITE=1 STUB_GH_MANIFEST="${BATS_TEST_TMPDIR}/published.json"
  echo new-manifest > "${STUB_GH_MANIFEST}"
  index
  [ "$status" -eq 0 ]
  run grep '^release upload engine-packs-1 ' "${STUB_GH_LOG}"
  [ "$status" -eq 1 ]
}

@test "a failed manifest upload puts the old manifest back and writes no list" {
  export STUB_GH_ALLOW_WRITE=1 STUB_GH_UPLOAD_FAIL_ONCE=1 STUB_GH_MANIFEST="${BATS_TEST_TMPDIR}/published.json"
  echo old-manifest > "${STUB_GH_MANIFEST}"
  index
  [ "$status" -eq 1 ]
  [ "$(grep -c '^release upload engine-packs-1 .*/engine-manifest.json ' "${STUB_GH_LOG}")" -eq 2 ]
  run grep 'engine-index' "${STUB_GH_LOG}"
  [ "$status" -eq 1 ]
}

@test "a repository with no engine-index release gets one that is never the latest" {
  export STUB_GH_ALLOW_WRITE=1
  index
  [ "$status" -eq 0 ]
  line="$(grep '^release create' "${STUB_GH_LOG}")"
  [[ "${line}" == "release create engine-index ${LIST} --repo owner/packs --latest=false --prerelease "* ]]
}

@test "an engine-index release takes the new list in place of the old one" {
  export STUB_GH_ALLOW_WRITE=1 STUB_GH_TAG_EXISTS=1
  index
  [ "$status" -eq 0 ]
  grep -qxF "release upload engine-index ${LIST} --repo owner/packs --clobber" "${STUB_GH_LOG}"
  run grep '^release create' "${STUB_GH_LOG}"
  [ "$status" -eq 1 ]
}

@test "a release that fails a check still updates the list, and the script fails" {
  export STUB_GH_ALLOW_WRITE=1 STUB_GH_TAG_EXISTS=1 APPLY_STATUS=1
  index
  [ "$status" -eq 1 ]
  grep -q '^release upload engine-index ' "${STUB_GH_LOG}"
}

@test "releases that cannot be read leave the published list as it is" {
  export STUB_GH_ALLOW_WRITE=1 STUB_GH_TAG_EXISTS=1 APPLY_UNREADABLE=1
  index
  [ "$status" -eq 1 ]
  run grep 'engine-index' "${STUB_GH_LOG}"
  [ "$status" -eq 1 ]
}

@test "a manifest that cannot be written stops the script before any upload" {
  export WRITE_STATUS=1
  index
  [ "$status" -eq 1 ]
  run grep '^release' "${STUB_GH_LOG}"
  [ "$status" -eq 1 ]
}

@test "a missing value is refused before any call" {
  run bash "${SCRIPT}" "${LILBEE}" "${BATS_TEST_TMPDIR}/packs" ""
  [ "$status" -eq 2 ]
  [ ! -e "${UV_LOG}" ]
}

@test "the publish job writes the manifest and the list after it creates the release" {
  local workflow="${REPO_ROOT}/.github/workflows/build-packs.yml"
  [ "$(yq -r '.jobs.publish.steps[-2].id' "${workflow}")" = release ]
  [ "$(yq -r '.jobs.publish.steps[-1].run' "${workflow}")" = 'bash scripts/index.sh lilbee packs "${TAG}"' ]
  [ "$(yq -r '.jobs.publish.steps[-1].env.TAG' "${workflow}")" = '${{ steps.release.outputs.tag }}' ]
}

@test "the repair workflow downloads the wheels of the tag and runs the same script" {
  local workflow="${REPO_ROOT}/.github/workflows/engine-index.yml"
  [ "$(yq -r '.on | keys | join(" ")' "${workflow}")" = workflow_dispatch ]
  [ "$(yq -o=json -I=0 '.jobs.index.permissions' "${workflow}")" = '{"contents":"write"}' ]
  [ "$(yq -r '.jobs.index.env.TAG' "${workflow}")" = '${{ inputs.tag }}' ]
  [ "$(yq -r '.jobs.index.steps[] | select(.id == "pin") | .run' "${workflow}")" = 'bash scripts/lilbee_ref.sh >> "$GITHUB_OUTPUT"' ]
  [ "$(yq -r '.jobs.index.steps[] | select(.with.repository == "tobocop2/lilbee") | .with.ref' "${workflow}")" = '${{ steps.pin.outputs.ref }}' ]
  [ "$(yq -r '.jobs.index.steps[-2].run' "${workflow}")" = 'gh release download "${TAG}" --repo "${GITHUB_REPOSITORY}" --pattern '"'"'*.whl'"'"' --dir packs' ]
  [ "$(yq -r '.jobs.index.steps[-1].run' "${workflow}")" = 'bash scripts/index.sh lilbee packs "${TAG}"' ]
}

@test "the two writers of the engine list share one concurrency group that cancels no run" {
  local workflows="${REPO_ROOT}/.github/workflows"
  local want='{"group":"engine-index","cancel-in-progress":false}'
  [ "$(yq -o=json -I=0 '.jobs.publish.concurrency' "${workflows}/build-packs.yml")" = "${want}" ]
  [ "$(yq -o=json -I=0 '.jobs.index.concurrency' "${workflows}/engine-index.yml")" = "${want}" ]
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
