#!/usr/bin/env bats
# make release and make publish, from the Makefile to the releases of the stand-in gh.

load helpers
load local_setup

CPU="mistral.rs-0.9.5-1-linux-x86_64-cpu.tar.gz"
CUDA="mistral.rs-0.9.5-1-linux-x86_64-cuda.tar.gz"
MAC="mistral.rs-0.9.5-1-macos-arm64-metal.tar.gz"

setup() {
  local_setup
}

no_release() {
  [ -z "$(find "${STUB_GH_STATE}" -name '*.release')" ]
}

@test "release builds the cells of this computer, names the others and publishes the batch under the engine name" {
  mk release ENGINE=mistralrs
  [ "$status" -eq 0 ]
  [[ "$output" == *"mistralrs-mac needs macOS arm64"* ]]
  [[ "$output" == *"mistralrs-win needs Windows x86_64"* ]]
  [ "$(published_assets "engine-packs-${TODAY}-mistralrs")" = "engine-manifest.json ${CPU} ${CUDA} " ]
  [ "$(jq -r .draft "${STUB_GH_STATE}/engine-packs-${TODAY}-mistralrs.release")" = false ]
  grep -qF "commit ${COMMIT}" "${STUB_GH_STATE}/engine-packs-${TODAY}-mistralrs.notes"
  [ "$(wc -l < "${BUILD_LOG}")" -eq 2 ]
}

@test "a main that moves during release changes nothing: every cell builds at one commit" {
  # shellcheck disable=SC2016 # the recipe expands LILBEE_REPO.
  echo 'git -C "${LILBEE_REPO}" -c user.name=t -c user.email=t@example.test -c commit.gpgsign=false commit -q --allow-empty -m moved' \
    >> "${LILBEE_REPO}/tools/wheel-build/pack_mistralrs.sh"
  commit_lilbee mover
  local first
  first="$(git -C "${LILBEE_REPO}" rev-parse HEAD)"
  mk release ENGINE=mistralrs
  [ "$status" -eq 0 ]
  [ "$(git -C "${LILBEE_REPO}" rev-parse HEAD)" != "${first}" ]
  [ "$(sort -u "${PACKS}"/dist/*/*.lilbee-commit)" = "${first}" ]
  grep -qF "commit ${first}" "${STUB_GH_STATE}/engine-packs-${TODAY}-mistralrs.notes"
}

@test "publish-dry with no tag and no commit names the head of main" {
  mk pack CELL=mistralrs-linux-cpu
  [ "$status" -eq 0 ]
  mk publish-dry DIR=dist/mistralrs-linux-cpu SUFFIX=x
  [ "$status" -eq 0 ]
  [[ "$output" == *"commit ${COMMIT}"* ]]
  no_release
}

@test "the licence screen of the plan runs before the build, and the pack check before the release" {
  mk release ENGINE=mistralrs
  [ "$status" -eq 0 ]
  [ "$(grep -o 'licences.py [a-z]*\|write_pack_manifest.py' "${UV_LOG}" | tr '\n' ' ')" = "licences.py terms licences.py archives write_pack_manifest.py " ]
}

@test "a refused licence term stops release before any build" {
  export UV_REFUSE=terms
  mk release ENGINE=mistralrs
  [ "$status" -ne 0 ]
  [ ! -s "${BUILD_LOG}" ]
  no_release
}

@test "a refused pack stops release before any write" {
  export UV_REFUSE=archives
  mk release ENGINE=mistralrs
  [ "$status" -ne 0 ]
  no_release
}

@test "a published cell is not built again, and the next computer ships the rest" {
  mk release ENGINE=mistralrs
  [ "$status" -eq 0 ]
  : > "${BUILD_LOG}"
  STUB_UNAME_S=Darwin STUB_UNAME_M=arm64 mk release ENGINE=mistralrs SUFFIX=mac
  [ "$status" -eq 0 ]
  [ "$(cat "${BUILD_LOG}")" = "metal macosx_14_0_arm64" ]
  [ "$(published_assets "engine-packs-${TODAY}-mac")" = "engine-manifest.json ${MAC} " ]
}

@test "a release of the same tag stops release before any build" {
  mk release ENGINE=mistralrs
  [ "$status" -eq 0 ]
  : > "${BUILD_LOG}"
  STUB_UNAME_S=Darwin STUB_UNAME_M=arm64 mk release ENGINE=mistralrs
  [ "$status" -ne 0 ]
  [[ "$output" == *"engine-packs-${TODAY}-mistralrs exists"* ]]
  [ ! -s "${BUILD_LOG}" ]
}

@test "with every cell published, release builds and publishes nothing" {
  mk release ENGINE=mistralrs
  STUB_UNAME_S=Darwin STUB_UNAME_M=arm64 mk release ENGINE=mistralrs SUFFIX=mac
  jq -n '{tag_name: "w", draft: false, assets: [{name: "mistral.rs-0.9.5-1-windows-x86_64-cpu.zip"}]}' \
    > "${STUB_GH_STATE}/w.release"
  : > "${BUILD_LOG}"
  mk release ENGINE=mistralrs SUFFIX=again
  [ "$status" -eq 0 ]
  [[ "$output" == *"every selected cell is published"* ]]
  [ ! -s "${BUILD_LOG}" ]
  [ ! -e "${STUB_GH_STATE}/engine-packs-${TODAY}-again.release" ]
}

@test "a failed cell publishes nothing, and the next run builds only that cell" {
  FAIL_BACKEND=cuda mk release ENGINE=mistralrs
  [ "$status" -ne 0 ]
  [[ "$output" == *"mistralrs-linux-cuda"* ]]
  [[ "$output" == *"LILBEE_REF_INPUT=${COMMIT}: the built cells are kept"* ]]
  no_release
  : > "${BUILD_LOG}"
  mk release ENGINE=mistralrs
  [ "$status" -eq 0 ]
  [ "$(cat "${BUILD_LOG}")" = "cuda manylinux_2_34_x86_64" ]
  [ "$(published_assets "engine-packs-${TODAY}-mistralrs")" = "engine-manifest.json ${CPU} ${CUDA} " ]
}

@test "a pack of another lilbee commit is built again, and its files are kept aside" {
  mk pack CELL=mistralrs-linux-cpu
  [ "$status" -eq 0 ]
  echo note > "${LILBEE_REPO}/note"
  commit_lilbee second
  : > "${BUILD_LOG}"
  mk release ENGINE=mistralrs
  [ "$status" -eq 0 ]
  [ "$(wc -l < "${BUILD_LOG}")" -eq 2 ]
  [ -f "$(echo "${PACKS}"/dist/mistralrs-linux-cpu.old.*/mistralrs-linux-cpu/"${CPU}")" ]
}

@test "a pack that changed after its build is built again" {
  mk pack CELL=mistralrs-linux-cpu
  echo damaged >> "${PACKS}/dist/mistralrs-linux-cpu/${CPU}"
  : > "${BUILD_LOG}"
  mk release ENGINE=mistralrs
  [ "$status" -eq 0 ]
  grep -qx "cpu manylinux_2_34_x86_64" "${BUILD_LOG}"
}

@test "release does not build into a LILBEE_DIR a second time, and ignores LILBEE_DEV" {
  git clone -q "${LILBEE_REPO}" "${BATS_TEST_TMPDIR}/tree"
  LILBEE_DIR="${BATS_TEST_TMPDIR}/tree" LILBEE_DEV=1 mk release ENGINE=mistralrs
  [ "$status" -eq 0 ]
  [ -z "$(git -C "${BATS_TEST_TMPDIR}/tree" status --porcelain --ignored)" ]
  [ ! -e "${PACKS}/dist-dev" ]
}

@test "without a gh login, release stops before any work" {
  STUB_GH_NO_AUTH=1 mk release ENGINE=mistralrs
  [ "$status" -ne 0 ]
  [[ "$output" == *"gh auth login"* ]]
  [ ! -s "${BUILD_LOG}" ]
  [ ! -e "${PACKS}/.work" ]
}

@test "without write access, release stops before any work" {
  STUB_GH_PERMISSION=READ mk release ENGINE=mistralrs
  [ "$status" -ne 0 ]
  [[ "$output" == *"no write access"* ]]
  [ ! -s "${BUILD_LOG}" ]
}

@test "a gh that lists no asset digest stops release and publish before any work" {
  STUB_GH_NO_DIGEST=1 mk release ENGINE=mistralrs
  [ "$status" -ne 0 ]
  [[ "$output" == *"Install a newer gh"* ]]
  [ ! -s "${BUILD_LOG}" ]
  STUB_GH_NO_DIGEST=1 mk publish DIR="${BATS_TEST_TMPDIR}"
  [[ "$output" == *"Install a newer gh"* ]]
}

@test "a missing tool is named with its cell before any build" {
  tool python 'echo 3.11'
  tool python3.12 'echo 3.11'
  tool python3 'echo 3.11'
  mk release ENGINE=mistralrs
  [ "$status" -ne 0 ]
  [[ "$output" == *"mistralrs-linux-cpu: Python 3.12"* ]]
  [ ! -s "${BUILD_LOG}" ]
}

@test "on Windows, a missing Visual Studio is named before any build" {
  export VSWHERE="${BATS_TEST_TMPDIR}/vswhere.exe"
  unset VCToolsRedistDir
  STUB_UNAME_S=MINGW64_NT mk release ENGINE=mistralrs
  [ "$status" -ne 0 ]
  [[ "$output" == *"mistralrs-win: Visual Studio with the C++ tools"* ]]
  [ ! -s "${BUILD_LOG}" ]
  : > "${VSWHERE}"
  STUB_UNAME_S=MINGW64_NT mk release ENGINE=mistralrs
  [[ "$output" != *"Visual Studio"* ]]
}

@test "release asks for an engine, also when the environment has one in the Makefile default" {
  mk release
  [ "$status" -ne 0 ]
  [[ "$output" == *"make release ENGINE="* ]]
  [ ! -s "${BUILD_LOG}" ]
}

@test "publish takes packs of two computers from one folder" {
  mk pack CELL=mistralrs-linux-cpu
  STUB_UNAME_S=Darwin STUB_UNAME_M=arm64 mk pack CELL=mistralrs-mac
  mkdir "${BATS_TEST_TMPDIR}/both"
  cp "${PACKS}/dist/mistralrs-linux-cpu/${CPU}"* "${PACKS}/dist/mistralrs-mac/${MAC}"* "${BATS_TEST_TMPDIR}/both/"
  mk publish DIR="${BATS_TEST_TMPDIR}/both" SUFFIX=two
  [ "$status" -eq 0 ]
  [ "$(published_assets "engine-packs-${TODAY}-two")" = "engine-manifest.json ${CPU} ${MAC} " ]
  # The publish step runs beside a packs/ link to the folder, as on the runner.
  grep -q "licences.py archives packs$" "${UV_LOG}"
}

@test "publish stops without a login, without write access and without a pack" {
  mkdir "${BATS_TEST_TMPDIR}/empty"
  STUB_GH_NO_AUTH=1 mk publish DIR="${BATS_TEST_TMPDIR}/empty"
  [[ "$output" == *"gh auth login"* ]]
  STUB_GH_PERMISSION=TRIAGE mk publish DIR="${BATS_TEST_TMPDIR}/empty"
  [[ "$output" == *"no write access"* ]]
  mk publish DIR="${BATS_TEST_TMPDIR}/empty"
  [ "$status" -ne 0 ]
  [[ "$output" == *"holds no engine pack archive"* ]]
  no_release
}
