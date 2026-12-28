#!/usr/bin/env bats
# What stops a publish: a draft left by an upload, a pack of DIR that the plan does not name, a second
# publish, a value of make that holds a command, and a read that fails.

load helpers
load local_setup

CPU="mistral.rs-0.9.5-1-linux-x86_64-cpu.tar.gz"
CUDA="mistral.rs-0.9.5-1-linux-x86_64-cuda.tar.gz"

setup() {
  local_setup
  DIR_IN="${BATS_TEST_TMPDIR}/in"
  mkdir "${DIR_IN}"
}

# Build the CPU cell and copy its three files into the folder of make publish.
good_pack() {
  mk pack CELL=mistralrs-linux-cpu
  cp "${PACKS}"/dist/mistralrs-linux-cpu/* "${DIR_IN}/"
}

publish_dir() {
  mk publish DIR="${DIR_IN}" SUFFIX=dir "$@"
}

refused() {  # text
  [ "$status" -ne 0 ]
  grep -qF "$1" <<< "${output}"
  [ ! -e "${STUB_GH_STATE}/engine-packs-${TODAY}-dir.release" ]
}

draft() {  # tag asset...
  local tag="$1"
  shift
  printf '%s\n' "$@" | jq -R 'select(length > 0) | {name: .}' | jq -s --arg tag "${tag}" \
    '{tag_name: $tag, draft: true, published_at: null, assets: .}' > "${STUB_GH_STATE}/${tag}.release"
}

@test "publish ships a folder with the three files of a built pack" {
  good_pack
  publish_dir
  [ "$status" -eq 0 ]
  [ "$(published_assets "engine-packs-${TODAY}-dir")" = "engine-manifest.json ${CPU} " ]
}

@test "publish refuses a pack of another version" {
  good_pack
  local other="mistral.rs-0.9.4-1-linux-x86_64-cpu.tar.gz"
  cp "${DIR_IN}/${CPU}" "${DIR_IN}/${other}"
  publish_dir
  refused "${other} is not the pack that the plan names"
}

@test "publish refuses a pack of an engine that ENGINE does not name" {
  good_pack
  printf '%s\n' '  tei:' '    pins: {}' '    cells:' \
    '      - {cell: tei-linux-cpu, build_number: 1, backend: cpu, platform: manylinux_2_34_x86_64, license: MIT}' >> "${LILBEE_REPO}/engines/cells.yml"
  commit_lilbee tei
  publish_dir ENGINE=tei
  refused "${CPU} is not the pack that the plan names for a cell of tei"
}

@test "publish refuses a pack without its digest file" {
  good_pack
  mv "${DIR_IN}/${CPU}.sha256" "${BATS_TEST_TMPDIR}/aside"
  publish_dir
  refused "${CPU} needs ${CPU}.sha256"
}

@test "publish refuses a pack that differs from its digest file" {
  good_pack
  echo changed >> "${DIR_IN}/${CPU}"
  publish_dir
  refused "${CPU} needs ${CPU}.sha256"
}

@test "publish refuses a pack without its lilbee commit file" {
  good_pack
  mv "${DIR_IN}/${CPU}.lilbee-commit" "${BATS_TEST_TMPDIR}/aside"
  publish_dir
  refused "${CPU} needs ${CPU}.sha256"
}

@test "publish refuses a pack of another lilbee commit" {
  good_pack
  echo 0000000000000000000000000000000000000000 > "${DIR_IN}/${CPU}.lilbee-commit"
  publish_dir
  refused "${CPU} needs ${CPU}.sha256"
  [[ "$output" == *"give LILBEE_REF_INPUT=<commit> of the build"* ]]
}

@test "a draft that holds a selected pack stops release, also when it holds every one" {
  draft engine-packs-old "${CPU}" "${CUDA}"
  mk release ENGINE=mistralrs
  [ "$status" -ne 0 ]
  grep -qF "${CPU} is in the draft release engine-packs-old" <<< "${output}"
  grep -qF "Check that no publish runs, then delete the draft (gh release delete engine-packs-old" <<< "${output}"
  [ ! -s "${BUILD_LOG}" ]
}

@test "release after the draft of a stopped upload is deleted publishes without a new build" {
  mk pack CELL=mistralrs-linux-cpu
  mk pack CELL=mistralrs-linux-cuda
  : > "${BUILD_LOG}"
  draft "engine-packs-${TODAY}-mistralrs" "${CPU}"
  mk release ENGINE=mistralrs
  [ "$status" -ne 0 ]
  mv "${STUB_GH_STATE}/engine-packs-${TODAY}-mistralrs.release" "${BATS_TEST_TMPDIR}/aside"
  mk release ENGINE=mistralrs
  [ "$status" -eq 0 ]
  [ ! -s "${BUILD_LOG}" ]
  [ "$(published_assets "engine-packs-${TODAY}-mistralrs")" = "engine-manifest.json ${CPU} ${CUDA} " ]
}

@test "an empty draft with the tag of the batch names the delete, not another suffix" {
  draft "engine-packs-${TODAY}-mistralrs" ""
  mk release ENGINE=mistralrs
  [ "$status" -ne 0 ]
  grep -qF "Check that no publish runs, then delete it (gh release delete engine-packs-${TODAY}-mistralrs" <<< "${output}"
  [ ! -s "${BUILD_LOG}" ]
}

@test "published.sh leaves out the assets of a draft" {
  draft engine-packs-old "${CPU}"
  GITHUB_REPOSITORY=owner/packs run bash "${PACKS}/scripts/published.sh"
  [ "$status" -eq 0 ]
  [ -z "${output}" ]
}

@test "a local publish that meets a draft names the local way out" {
  good_pack
  draft engine-packs-old "${CPU}"
  publish_dir
  refused "Check that no publish runs, then delete the draft (gh release delete engine-packs-old"
  [ -z "$(grep -F 'Re-run failed jobs' <<< "${output}")" ]
}

@test "a pack that goes live during a publish stops the draft before it goes live" {
  good_pack
  # The manifest tool runs between the upload and the last step: another publish goes live there.
  # shellcheck disable=SC2016
  tool uv 'case "$*" in *write_pack_manifest.py*)' \
    "  echo '{\"tag_name\": \"other\", \"draft\": false, \"assets\": [{\"name\": \"${CPU}\"}]}' > \"\${STUB_GH_STATE}/other.release\"" \
    '  echo "{}" ;;' \
    'esac'
  publish_dir
  [ "$status" -ne 0 ]
  grep -qF "went live in the release other" <<< "${output}"
  [ "$(jq .draft "${STUB_GH_STATE}/engine-packs-${TODAY}-dir.release")" = true ]
}

@test "no value of make runs a command" {
  good_pack
  local mark="${BATS_TEST_TMPDIR}/ran" name value
  for value in "\$\$(touch ${mark})" "\`touch ${mark}\`" "\"; touch ${mark}; \""; do
    for name in ENGINE SUFFIX DIR RUN REPO; do
      mk release ENGINE=mistralrs "${name}=${value}"
      [ ! -e "${mark}" ]
      mk publish DIR="${DIR_IN}" "${name}=${value}"
      [ ! -e "${mark}" ]
    done
    for name in DIR SUFFIX REPO LILBEE_TAG LILBEE_COMMIT; do
      mk publish-dry DIR="${DIR_IN}" "${name}=${value}"
      [ ! -e "${mark}" ]
    done
  done
}

@test "release stops when the latest release cannot be read" {
  STUB_GH_LATEST_FAIL=1 mk release ENGINE=mistralrs
  [ "$status" -ne 0 ]
  grep -qF "cannot be read: gh: HTTP 502" <<< "${output}"
  [ ! -s "${BUILD_LOG}" ]
}

@test "release stops when the repository cannot be read" {
  STUB_GH_REPO_FAIL=1 mk release ENGINE=mistralrs
  [ "$status" -ne 0 ]
  grep -qF "gh cannot read the repository" <<< "${output}"
}

@test "publish without DIR and RUN shows the usage" {
  mk publish DIR=
  [ "$status" -ne 0 ]
  grep -qF "usage: local_publish.sh" <<< "${output}"
}

@test "a tool that only one cell needs is named when it is missing" {
  # shellcheck source=scripts/local.bash
  source "${PACKS}/scripts/local.bash"
  local lacking
  lacking="$(PATH="${STUB_BIN}"; missing_for_cell mistralrs cpu "Linux x86_64" "${LILBEE_REPO}")"
  grep -qx tar <<< "${lacking}"
  [ -z "$(grep -x cargo <<< "${lacking}")" ]
}
