#!/usr/bin/env bats
# scripts/index.sh: the releases it lists, the upload of engine_packs.json and the release engine-index. A stub gh
# stands for GitHub and a stub uv stands for the generator of lilbee.

load helpers

setup() {
  use_stubs gh
  SCRIPT="${REPO_ROOT}/scripts/index.sh"
  mkdir -p "${BATS_TEST_TMPDIR}/pages" "${BATS_TEST_TMPDIR}/bin"
  export STUB_GH_PAGES="${BATS_TEST_TMPDIR}/pages" GITHUB_REPOSITORY="owner/packs"
  export GITHUB_STEP_SUMMARY="${BATS_TEST_TMPDIR}/summary.md" UV_LOG="${BATS_TEST_TMPDIR}/uv.log"
  printf '%s\n' '#!/usr/bin/env bash' 'echo "$*" >> "${UV_LOG}"' 'echo "[]"' 'exit "${UV_STATUS:-0}"' \
    > "${BATS_TEST_TMPDIR}/bin/uv"
  chmod +x "${BATS_TEST_TMPDIR}/bin/uv"
  export PATH="${BATS_TEST_TMPDIR}/bin:${PATH}"
  jq -n '[{tag_name: "engine-packs-2", created_at: "2026-02-01T00:00:00Z", draft: false, prerelease: false},
          {tag_name: "engine-packs-draft", created_at: "2026-03-01T00:00:00Z", draft: true, prerelease: false},
          {tag_name: "engine-packs-pre", created_at: "2026-04-01T00:00:00Z", draft: false, prerelease: true},
          {tag_name: "toolchain-mirror", created_at: "2026-05-01T00:00:00Z", draft: false, prerelease: false}]' \
    > "${STUB_GH_PAGES}/1.json"
  jq -n '[{tag_name: "engine-packs-1", created_at: "2026-01-01T00:00:00Z", draft: false, prerelease: false}]' \
    > "${STUB_GH_PAGES}/2.json"
}

@test "the list is written from every released pack batch of every page, oldest first" {
  export STUB_GH_ALLOW_WRITE=1
  run bash "${SCRIPT}" lilbee
  [ "$status" -eq 0 ]
  [ "$(cat "${UV_LOG}")" = "run --project lilbee --locked --no-dev python lilbee/tools/gen_engine_packs.py engine-packs-1 engine-packs-2" ]
}

@test "a repository with no engine-index release gets one that is never the latest" {
  export STUB_GH_ALLOW_WRITE=1
  run bash "${SCRIPT}" lilbee
  [ "$status" -eq 0 ]
  line="$(grep '^release create' "${STUB_GH_LOG}")"
  [[ "${line}" == "release create engine-index "*"/engine_packs.json --repo owner/packs --latest=false "* ]]
}

@test "an engine-index release takes the new file in place of the old one" {
  export STUB_GH_ALLOW_WRITE=1 STUB_GH_TAG_EXISTS=1
  run bash "${SCRIPT}" lilbee
  [ "$status" -eq 0 ]
  grep -q '^release upload engine-index .*/engine_packs.json --repo owner/packs --clobber$' "${STUB_GH_LOG}"
  run grep '^release create' "${STUB_GH_LOG}"
  [ "$status" -eq 1 ]
}

@test "a generator that fails leaves the release as it is" {
  export UV_STATUS=1
  run bash "${SCRIPT}" lilbee
  [ "$status" -eq 1 ]
  run grep '^release' "${STUB_GH_LOG}"
  [ "$status" -eq 1 ]
}

@test "a repository with no pack release is refused before the generator" {
  jq -n '[]' > "${STUB_GH_PAGES}/1.json"
  jq -n '[]' > "${STUB_GH_PAGES}/2.json"
  run bash "${SCRIPT}" lilbee
  [ "$status" -eq 1 ]
  [ ! -e "${UV_LOG}" ]
}

@test "the publish job updates the list after it creates the release" {
  local workflow="${REPO_ROOT}/.github/workflows/build-packs.yml"
  [ "$(yq -r '.jobs.publish.steps[-2].name' "${workflow}")" = "Create the release and upload the wheels" ]
  [ "$(yq -r '.jobs.publish.steps[-1].run' "${workflow}")" = 'bash scripts/index.sh lilbee' ]
}
