#!/usr/bin/env bats
# The checks of scripts/local.bash before a build, and a computer without sha256sum.

load helpers
load local_setup

CPU="mistral.rs-0.9.5-1-linux-x86_64-cpu.tar.gz"
CUDA="mistral.rs-0.9.5-1-linux-x86_64-cuda.tar.gz"

setup() {
  local_setup
  # shellcheck source=scripts/local.bash
  source "${PACKS}/scripts/local.bash"
}

lacks() {  # engine backend host
  run missing_for_cell "$1" "$2" "$3" "${LILBEE_REPO}"
}

@test "a command that is not installed is named" {
  run require_commands git no-such-tool
  [ "$status" -ne 0 ]
  [[ "$output" == *"install these tools first: no-such-tool"* ]]
}

@test "a Docker daemon that does not answer is named" {
  tool docker 'exit 1'
  lacks tei cpu "Linux x86_64"
  [[ "$output" == *"a running Docker daemon"* ]]
  tool docker 'exit 0'
  lacks tei cpu "Linux x86_64"
  [[ "$output" != *"Docker daemon"* ]]
}

@test "an Xcode without its build tool is named" {
  tool xcodebuild 'exit 1'
  lacks tei metal "macOS arm64"
  [[ "$output" == *"the full Xcode"* ]]
  tool xcodebuild 'exit 0'
  lacks tei metal "macOS arm64"
  [[ "$output" != *"Xcode"* ]]
}

@test "a Windows Vulkan cell needs the Vulkan SDK" {
  unset VULKAN_SDK
  lacks llama vulkan "Windows x86_64"
  [[ "$output" == *"the Vulkan SDK (VULKAN_SDK)"* ]]
  VULKAN_SDK=/sdk lacks llama vulkan "Windows x86_64"
  [[ "$output" != *"Vulkan SDK"* ]]
}

@test "the mlx cell needs the uv version that lilbee pins" {
  mkdir -p "${LILBEE_REPO}/engines"
  echo 'MLX_UV_VERSION=0.9.9' > "${LILBEE_REPO}/engines/mlx.env"
  tool uv 'echo "uv 0.1.0"'
  lacks mlx metal "macOS arm64"
  [[ "$output" == *"uv 0.9.9 (the PATH has 0.1.0)"* ]]
  tool uv 'echo "uv 0.9.9"'
  lacks mlx metal "macOS arm64"
  [[ "$output" != *"uv 0.9.9"* ]]
}

@test "a LILBEE_DIR at another commit stops release before any build" {
  git clone -q "${LILBEE_REPO}" "${BATS_TEST_TMPDIR}/other"
  git -C "${BATS_TEST_TMPDIR}/other" -c user.name=t -c user.email=t@example.test -c commit.gpgsign=false \
    commit -q --allow-empty -m later
  LILBEE_DIR="${BATS_TEST_TMPDIR}/other" mk release ENGINE=mistralrs
  [ "$status" -ne 0 ]
  [[ "$output" == *"is not at commit"* ]]
  [ ! -s "${BUILD_LOG}" ]
}

@test "a LILBEE_DIR with changed files stops release before any build" {
  git clone -q "${LILBEE_REPO}" "${BATS_TEST_TMPDIR}/dirty"
  : > "${BATS_TEST_TMPDIR}/dirty/new-file"
  LILBEE_DIR="${BATS_TEST_TMPDIR}/dirty" mk release ENGINE=mistralrs
  [ "$status" -ne 0 ]
  [[ "$output" == *"has changed files"* ]]
  [ ! -s "${BUILD_LOG}" ]
}

@test "a computer with shasum and no sha256sum releases" {
  local farm="${BATS_TEST_TMPDIR}/farm" dir file name
  mkdir "${farm}"
  local IFS=:
  for dir in ${PATH}; do
    for file in "${dir}"/*; do
      name="${file##*/}"
      if [ -x "${file}" ] && [ "${name}" != sha256sum ] && [ ! -e "${farm}/${name}" ]; then
        ln -s "${file}" "${farm}/${name}"
      fi
    done
  done
  unset IFS
  PATH="${farm}" mk release ENGINE=mistralrs
  [ "$status" -eq 0 ]
  [ "$(published_assets "engine-packs-${TODAY}-mistralrs")" = "engine-manifest.json ${CPU} ${CUDA} " ]
}

@test "release publishes cells that are all built already" {
  mk pack CELL=mistralrs-linux-cpu
  mk pack CELL=mistralrs-linux-cuda
  : > "${BUILD_LOG}"
  mk release ENGINE=mistralrs
  [ "$status" -eq 0 ]
  [ ! -s "${BUILD_LOG}" ]
  [ "$(published_assets "engine-packs-${TODAY}-mistralrs")" = "engine-manifest.json ${CPU} ${CUDA} " ]
}

@test "a computer that builds no cell of the engine publishes nothing" {
  STUB_UNAME_S=FreeBSD mk release ENGINE=mistralrs
  [ "$status" -ne 0 ]
  [[ "$output" == *"there is nothing to publish"* ]]
  [ ! -e "${STUB_GH_STATE}/engine-packs-${TODAY}-mistralrs.release" ]
}

@test "each build of a release has its own TMPDIR" {
  # shellcheck disable=SC2016 # the recipe expands the variables.
  echo 'echo "${TMPDIR}" >> "${BUILD_LOG}.tmpdirs"' >> "${LILBEE_REPO}/tools/wheel-build/pack_mistralrs.sh"
  commit_lilbee tmpdir
  git -C "${LILBEE_REPO}" rev-parse HEAD > "${PACKS}/LILBEE_REF"
  mk release ENGINE=mistralrs
  [ "$status" -eq 0 ]
  [ "$(sort -u "${BUILD_LOG}.tmpdirs" | wc -l)" -eq 2 ]
}

@test "a workflow with no publish step publishes nothing" {
  mk pack CELL=mistralrs-linux-cpu
  yq -i 'del(.jobs.publish.steps[] | select(has("run")))' "${PACKS}/.github/workflows/build-packs.yml"
  mk publish DIR="${PACKS}/dist/mistralrs-linux-cpu" SUFFIX=none
  [ "$status" -ne 0 ]
  [[ "$output" == *"has no publish step"* ]]
  [ ! -e "${STUB_GH_STATE}/engine-packs-${TODAY}-none.release" ]
}
