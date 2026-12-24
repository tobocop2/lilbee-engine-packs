#!/usr/bin/env bats
# scripts/lilbee_ref.sh: the lilbee tag or commit that LILBEE_REF names, and its commit.

load helpers

setup() {
  use_stubs git
  unset LILBEE_REPO LILBEE_DEV
  SCRIPT="${REPO_ROOT}/scripts/lilbee_ref.sh"
  REF_FILE="${BATS_TEST_TMPDIR}/LILBEE_REF"
  TAG_SHA="1111111111111111111111111111111111111111"
  COMMIT_SHA="2222222222222222222222222222222222222222"
}

@test "a commit is its own ref, tag and commit, with no network call" {
  printf '%s\n' "${COMMIT_SHA}" > "${REF_FILE}"
  run bash "${SCRIPT}" "${REF_FILE}"
  [ "$status" -eq 0 ]
  [ "$output" = "ref=${COMMIT_SHA}
tag=${COMMIT_SHA}
commit=${COMMIT_SHA}" ]
  [ ! -s "${STUB_GIT_LOG}" ]
}

@test "a lightweight tag gives its own sha as the commit" {
  printf 'engine-packs-pin-9\n' > "${REF_FILE}"
  export STUB_GIT_OUTPUT="${TAG_SHA}	refs/tags/engine-packs-pin-9"
  run bash "${SCRIPT}" "${REF_FILE}"
  [ "$status" -eq 0 ]
  [ "${lines[0]}" = "ref=refs/tags/engine-packs-pin-9" ]
  [ "${lines[1]}" = "tag=engine-packs-pin-9" ]
  [ "${lines[2]}" = "commit=${TAG_SHA}" ]
}

@test "an annotated tag gives the peeled commit, not the tag object" {
  printf 'engine-packs-pin-9\n' > "${REF_FILE}"
  export STUB_GIT_OUTPUT="${TAG_SHA}	refs/tags/engine-packs-pin-9
${COMMIT_SHA}	refs/tags/engine-packs-pin-9^{}"
  run bash "${SCRIPT}" "${REF_FILE}"
  [ "$status" -eq 0 ]
  [ "${lines[2]}" = "commit=${COMMIT_SHA}" ]
}

@test "the script asks the lilbee repository for the tag and its peeled form" {
  printf 'engine-packs-pin-9\n' > "${REF_FILE}"
  export STUB_GIT_OUTPUT="${TAG_SHA}	refs/tags/engine-packs-pin-9"
  run bash "${SCRIPT}" "${REF_FILE}"
  [ "$status" -eq 0 ]
  [ "$(cat "${STUB_GIT_LOG}")" = "ls-remote --exit-code --tags https://github.com/tobocop2/lilbee refs/tags/engine-packs-pin-9 refs/tags/engine-packs-pin-9^{}" ]
}

@test "white space around the name is dropped" {
  printf '  engine-packs-pin-9  \n\n' > "${REF_FILE}"
  export STUB_GIT_OUTPUT="${TAG_SHA}	refs/tags/engine-packs-pin-9"
  run bash "${SCRIPT}" "${REF_FILE}"
  [ "$status" -eq 0 ]
  [ "${lines[1]}" = "tag=engine-packs-pin-9" ]
}

@test "a name that is not a tag name fails before any network call" {
  printf 'not a tag/name\n' > "${REF_FILE}"
  run bash "${SCRIPT}" "${REF_FILE}"
  [ "$status" -eq 1 ]
  [[ "$output" == *"must hold one lilbee tag name"* ]]
  [ ! -s "${STUB_GIT_LOG}" ]
}

@test "a tag that does not exist fails with the name in the message" {
  printf 'engine-packs-pin-99\n' > "${REF_FILE}"
  export STUB_GIT_RC=2
  run bash "${SCRIPT}" "${REF_FILE}"
  [ "$status" -eq 1 ]
  [[ "$output" == *"engine-packs-pin-99"*"does not exist"* ]]
}

@test "an answer that holds no commit fails" {
  printf 'engine-packs-pin-9\n' > "${REF_FILE}"
  export STUB_GIT_OUTPUT="not-a-sha	refs/tags/engine-packs-pin-9"
  run bash "${SCRIPT}" "${REF_FILE}"
  [ "$status" -eq 1 ]
  [[ "$output" == *"does not resolve to a commit"* ]]
}

@test "LILBEE_REPO names another repository to ask" {
  printf 'engine-packs-pin-9\n' > "${REF_FILE}"
  export STUB_GIT_OUTPUT="${TAG_SHA}	refs/tags/engine-packs-pin-9"
  LILBEE_REPO=https://example.test/fork run bash "${SCRIPT}" "${REF_FILE}"
  [ "$status" -eq 0 ]
  [[ "$(cat "${STUB_GIT_LOG}")" == *"https://example.test/fork"* ]]
}

@test "the LILBEE_REF file of this repository holds a tag name or a commit" {
  [[ "$(tr -d '[:space:]' < "${REPO_ROOT}/LILBEE_REF")" =~ ^[A-Za-z0-9._-]+$ ]]
}

@test "the input lilbee_ref wins over the file" {
  printf 'engine-packs-pin-9\n' > "${REF_FILE}"
  LILBEE_REF_INPUT="${COMMIT_SHA}" run bash "${SCRIPT}" "${REF_FILE}"
  [ "$status" -eq 0 ]
  [ "${lines[2]}" = "commit=${COMMIT_SHA}" ]
  [ ! -s "${STUB_GIT_LOG}" ]
}

@test "a tag in the input lilbee_ref is looked up as a tag of the file is" {
  printf '%s\n' "${COMMIT_SHA}" > "${REF_FILE}"
  export STUB_GIT_OUTPUT="${TAG_SHA}	refs/tags/engine-packs-pin-9"
  LILBEE_REF_INPUT=' engine-packs-pin-9 ' run bash "${SCRIPT}" "${REF_FILE}"
  [ "$status" -eq 0 ]
  [ "${lines[1]}" = "tag=engine-packs-pin-9" ]
  [ "${lines[2]}" = "commit=${TAG_SHA}" ]
}

@test "an input lilbee_ref that is not a tag name fails and names the input" {
  printf '%s\n' "${COMMIT_SHA}" > "${REF_FILE}"
  LILBEE_REF_INPUT='not a/name' run bash "${SCRIPT}" "${REF_FILE}"
  [ "$status" -eq 1 ]
  [ "$output" = "lilbee_ref: the input lilbee_ref must hold one lilbee tag name or commit" ]
  [ ! -s "${STUB_GIT_LOG}" ]
}

@test "an input lilbee_ref with white space inside it is refused" {
  printf '%s\n' "${COMMIT_SHA}" > "${REF_FILE}"
  local value
  for value in 'v0 1' $'11111111111111111111\n11111111111111111111' $'engine-packs\tpin-9'; do
    LILBEE_REF_INPUT="${value}" run bash "${SCRIPT}" "${REF_FILE}"
    [ "$status" -eq 1 ]
    [ "$output" = "lilbee_ref: the input lilbee_ref must hold one lilbee tag name or commit" ]
  done
  [ ! -s "${STUB_GIT_LOG}" ]
}

@test "an input lilbee_ref that names no tag fails and names the input" {
  printf '%s\n' "${COMMIT_SHA}" > "${REF_FILE}"
  export STUB_GIT_RC=2
  LILBEE_REF_INPUT=engine-packs-pin-99 run bash "${SCRIPT}" "${REF_FILE}"
  [ "$status" -eq 1 ]
  [[ "$output" == *"engine-packs-pin-99 named in the input lilbee_ref does not exist"* ]]
}

@test "the workflow has the input lilbee_ref, empty by default, and each step that reads LILBEE_REF gets it" {
  local workflow="${REPO_ROOT}/.github/workflows/build-packs.yml" readers
  [ "$(yq -r '.on.workflow_dispatch.inputs.lilbee_ref | .type + " [" + .default + "]"' "${workflow}")" = 'string []' ]
  readers='[.jobs[].steps[] | select((.run // "") | test("scripts/(pack|lilbee_ref)\\.sh"))]'
  [ "$(yq -r "${readers} | length" "${workflow}")" -eq 8 ]
  [ "$(yq -r "${readers} | map(.env.LILBEE_REF_INPUT // \"none\") | unique | .[]" "${workflow}")" = '${{ inputs.lilbee_ref }}' ]
}
