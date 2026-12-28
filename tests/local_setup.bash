# shellcheck shell=bash
# A packs checkout for the tests of make release and make publish: the real scripts and Makefile beside
# a git repository that stands in for lilbee with its cells and pins, and stubs for GitHub and for the build tools.
# Source after helpers.

sha_of() {  # file
  if command -v sha256sum > /dev/null; then sha256sum < "$1"; else shasum -a 256 < "$1"; fi | cut -d' ' -f1
}

commit_lilbee() {  # message
  git -C "${LILBEE_REPO}" add -A
  git -C "${LILBEE_REPO}" -c user.name=t -c user.email=t@example.test -c commit.gpgsign=false commit -q -m "$1"
}

tool() {  # name line...
  local name="$1"
  shift
  printf '%s\n' '#!/usr/bin/env bash' "$@" > "${STUB_BIN}/${name}"
  chmod +x "${STUB_BIN}/${name}"
}

local_setup() {
  use_stubs gh uname
  PACKS="${BATS_TEST_TMPDIR}/packs"
  mkdir -p "${PACKS}/.github/workflows"
  cp -R "${REPO_ROOT}/scripts" "${REPO_ROOT}/Makefile" "${PACKS}/"
  # make publish reads the publish steps from the workflow.
  cp "${REPO_ROOT}/.github/workflows/build-packs.yml" "${PACKS}/.github/workflows/"
  export LILBEE_REPO="${BATS_TEST_TMPDIR}/lilbee-origin"
  mkdir -p "${LILBEE_REPO}/tools/wheel-build" "${LILBEE_REPO}/engines"
  cat > "${LILBEE_REPO}/engines/cells.yml" <<'YML'
manylinux_image: quay.io/pypa/x@sha256:abc
engines:
  mistralrs:
    pins: {}
    cells:
      - {cell: mistralrs-linux-cpu, build_number: 1, backend: cpu, platform: manylinux_2_34_x86_64, license: MIT}
      - {cell: mistralrs-linux-cuda, build_number: 1, backend: cuda, platform: manylinux_2_34_x86_64, license: MIT}
      - {cell: mistralrs-mac, build_number: 1, backend: metal, platform: macosx_14_0_arm64, license: MIT}
      - {cell: mistralrs-win, build_number: 1, backend: cpu, platform: win_amd64, license: MIT}
YML
  stand_in_pins "${LILBEE_REPO}"
  cat > "${LILBEE_REPO}/tools/wheel-build/pack_mistralrs.sh" <<'SH'
echo "${BACKEND} ${PLATFORM}" >> "${BUILD_LOG}"
[ "${BACKEND}" != "${FAIL_BACKEND:-}" ] || exit 7
case "${PLATFORM}" in
  manylinux_*) system=linux-x86_64 ;;
  macosx_*) system=macos-arm64 ;;
esac
name="mistral.rs-0.9.5-${BUILD_NUMBER}-${system}-${BACKEND}.tar.gz"
echo "${name}" > "${OUT}/${name}"
if command -v sha256sum > /dev/null; then sum="$(sha256sum < "${OUT}/${name}")"; else sum="$(shasum -a 256 < "${OUT}/${name}")"; fi
echo "${sum%% *}  ${name}" > "${OUT}/${name}.sha256"
SH
  echo 'dist/' > "${LILBEE_REPO}/.gitignore"
  git -C "${LILBEE_REPO}" init -q -b main
  commit_lilbee first
  # shellcheck disable=SC2034 # the tests read it.
  COMMIT="$(git -C "${LILBEE_REPO}" rev-parse HEAD)"

  export STUB_GH_STATE="${BATS_TEST_TMPDIR}/releases" STUB_GH_ALLOW_WRITE=1
  mkdir -p "${STUB_GH_STATE}"
  export BUILD_LOG="${BATS_TEST_TMPDIR}/build.log" UV_LOG="${BATS_TEST_TMPDIR}/uv.log"
  : > "${BUILD_LOG}"
  : > "${UV_LOG}"
  # uv stands for the two licence screens and the manifest tool of lilbee. The stub expands the variables.
  # shellcheck disable=SC2016
  tool uv 'echo "$*" >> "${UV_LOG}"' \
    'case "$*" in *"licences.py ${UV_REFUSE:-none}"*) echo "licence refused" >&2; exit 1 ;; esac' \
    'case "$*" in *write_pack_manifest.py*) echo "{}" ;; esac'
  tool cargo 'exit 0'
  tool curl 'exit 0'
  tool python 'echo 3.12'
  unset LILBEE_DIR LILBEE_DEV LILBEE_REF_INPUT GITHUB_OUTPUT GITHUB_STEP_SUMMARY PRERELEASE RUN ENGINE SUFFIX DIR REPO MAKEFLAGS MFLAGS MAKELEVEL
  # shellcheck disable=SC2034 # the tests read it.
  TODAY="$(date -u +%Y%m%d)"
}

# make in the packs checkout, with the gh of the stubs.
mk() {
  run make -s --no-print-directory -C "${PACKS}" "$@"
}

published_assets() {  # tag
  jq -r '.assets[].name' "${STUB_GH_STATE}/$1.release" | sort | tr '\n' ' '
}
