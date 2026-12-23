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
  printf '%s\n' '#!/usr/bin/env bash' 'echo "$*" >> "${UV_LOG}"' \
    'case "$*" in *apply_pack_manifests.py*) exit "${APPLY_STATUS:-0}" ;; esac' 'exit "${WRITE_STATUS:-0}"' \
    > "${BATS_TEST_TMPDIR}/bin/uv"
  chmod +x "${BATS_TEST_TMPDIR}/bin/uv"
  export PATH="${BATS_TEST_TMPDIR}/bin:${PATH}"
}

index() {
  run bash "${SCRIPT}" lilbee "${BATS_TEST_TMPDIR}/packs" engine-packs-1
}

@test "the manifest of the batch is written by lilbee's tool and uploaded to the batch release" {
  export STUB_GH_ALLOW_WRITE=1
  index
  [ "$status" -eq 0 ]
  grep -qxF "run --project lilbee --locked --no-dev python lilbee/tools/write_pack_manifest.py engine-packs-1 ${BATS_TEST_TMPDIR}/packs" "${UV_LOG}"
  grep -q '^release upload engine-packs-1 .*/engine-manifest.json --repo owner/packs$' "${STUB_GH_LOG}"
  grep -qxF "run --project lilbee --locked --no-dev python lilbee/tools/apply_pack_manifests.py" "${UV_LOG}"
}

@test "a repository with no engine-index release gets one that is never the latest" {
  export STUB_GH_ALLOW_WRITE=1
  index
  [ "$status" -eq 0 ]
  line="$(grep '^release create' "${STUB_GH_LOG}")"
  [[ "${line}" == "release create engine-index lilbee/src/lilbee/providers/fleet/engine_packs.json --repo owner/packs --latest=false "* ]]
}

@test "an engine-index release takes the new list in place of the old one" {
  export STUB_GH_ALLOW_WRITE=1 STUB_GH_TAG_EXISTS=1
  index
  [ "$status" -eq 0 ]
  grep -qxF 'release upload engine-index lilbee/src/lilbee/providers/fleet/engine_packs.json --repo owner/packs --clobber' "${STUB_GH_LOG}"
  run grep '^release create' "${STUB_GH_LOG}"
  [ "$status" -eq 1 ]
}

@test "a release that fails a check still updates the list, and the script fails" {
  export STUB_GH_ALLOW_WRITE=1 STUB_GH_TAG_EXISTS=1 APPLY_STATUS=1
  index
  [ "$status" -eq 1 ]
  grep -q '^release upload engine-index ' "${STUB_GH_LOG}"
}

@test "a manifest that cannot be written stops the script before any upload" {
  export WRITE_STATUS=1
  index
  [ "$status" -eq 1 ]
  run grep '^release' "${STUB_GH_LOG}"
  [ "$status" -eq 1 ]
}

@test "a missing value is refused before any call" {
  run bash "${SCRIPT}" lilbee "${BATS_TEST_TMPDIR}/packs" ""
  [ "$status" -eq 2 ]
  [ ! -e "${UV_LOG}" ]
}

@test "the publish job writes the manifest and the list after it creates the release" {
  local workflow="${REPO_ROOT}/.github/workflows/build-packs.yml"
  [ "$(yq -r '.jobs.publish.steps[-2].id' "${workflow}")" = release ]
  [ "$(yq -r '.jobs.publish.steps[-1].run' "${workflow}")" = 'bash scripts/index.sh lilbee packs "${TAG}"' ]
  [ "$(yq -r '.jobs.publish.steps[-1].env.TAG' "${workflow}")" = '${{ steps.release.outputs.tag }}' ]
}
