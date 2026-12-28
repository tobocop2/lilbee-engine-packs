#!/usr/bin/env bats
# scripts/lilbee_ref.sh: the lilbee tag or commit that the input lilbee_ref names, and its commit.

load helpers

setup() {
  use_stubs git
  unset LILBEE_REPO LILBEE_DEV LILBEE_REF_INPUT
  SCRIPT="${REPO_ROOT}/scripts/lilbee_ref.sh"
  TAG_SHA="1111111111111111111111111111111111111111"
  COMMIT_SHA="2222222222222222222222222222222222222222"
}

@test "a commit is its own ref, tag and commit, with no network call" {
  LILBEE_REF_INPUT="${COMMIT_SHA}" run bash "${SCRIPT}"
  [ "$status" -eq 0 ]
  [ "$output" = "ref=${COMMIT_SHA}
tag=${COMMIT_SHA}
commit=${COMMIT_SHA}" ]
  [ ! -s "${STUB_GIT_LOG}" ]
}

@test "a lightweight tag gives its own sha as the commit" {
  export LILBEE_REF_INPUT=engine-packs-pin-9
  export STUB_GIT_OUTPUT="${TAG_SHA}	refs/tags/engine-packs-pin-9"
  run bash "${SCRIPT}"
  [ "$status" -eq 0 ]
  [ "${lines[0]}" = "ref=refs/tags/engine-packs-pin-9" ]
  [ "${lines[1]}" = "tag=engine-packs-pin-9" ]
  [ "${lines[2]}" = "commit=${TAG_SHA}" ]
}

@test "an annotated tag gives the peeled commit, not the tag object" {
  export LILBEE_REF_INPUT=engine-packs-pin-9
  export STUB_GIT_OUTPUT="${TAG_SHA}	refs/tags/engine-packs-pin-9
${COMMIT_SHA}	refs/tags/engine-packs-pin-9^{}"
  run bash "${SCRIPT}"
  [ "$status" -eq 0 ]
  [ "${lines[2]}" = "commit=${COMMIT_SHA}" ]
}

@test "the script asks the lilbee repository for the tag and its peeled form" {
  export LILBEE_REF_INPUT=engine-packs-pin-9
  export STUB_GIT_OUTPUT="${TAG_SHA}	refs/tags/engine-packs-pin-9"
  run bash "${SCRIPT}"
  [ "$status" -eq 0 ]
  [ "$(cat "${STUB_GIT_LOG}")" = "ls-remote --exit-code --tags https://github.com/tobocop2/lilbee refs/tags/engine-packs-pin-9 refs/tags/engine-packs-pin-9^{}" ]
}

@test "white space around the name is dropped" {
  export LILBEE_REF_INPUT=$'  engine-packs-pin-9  \n'
  export STUB_GIT_OUTPUT="${TAG_SHA}	refs/tags/engine-packs-pin-9"
  run bash "${SCRIPT}"
  [ "$status" -eq 0 ]
  [ "${lines[1]}" = "tag=engine-packs-pin-9" ]
}

@test "a name that is not a tag name fails before any network call" {
  export LILBEE_REF_INPUT='not a tag/name'
  run bash "${SCRIPT}"
  [ "$status" -eq 1 ]
  [[ "$output" == *"must hold main, one lilbee tag name or a commit"* ]]
  [ ! -s "${STUB_GIT_LOG}" ]
}

@test "a tag that does not exist fails with the name in the message" {
  export LILBEE_REF_INPUT=engine-packs-pin-99
  export STUB_GIT_RC=2
  run bash "${SCRIPT}"
  [ "$status" -eq 1 ]
  [[ "$output" == *"engine-packs-pin-99"*"does not exist"* ]]
}

@test "an answer that holds no commit fails" {
  export LILBEE_REF_INPUT=engine-packs-pin-9
  export STUB_GIT_OUTPUT="not-a-sha	refs/tags/engine-packs-pin-9"
  run bash "${SCRIPT}"
  [ "$status" -eq 1 ]
  [[ "$output" == *"does not resolve to a commit"* ]]
}

@test "LILBEE_REPO names another repository to ask" {
  export LILBEE_REF_INPUT=engine-packs-pin-9
  export STUB_GIT_OUTPUT="${TAG_SHA}	refs/tags/engine-packs-pin-9"
  LILBEE_REPO=https://example.test/fork run bash "${SCRIPT}"
  [ "$status" -eq 0 ]
  [[ "$(cat "${STUB_GIT_LOG}")" == *"https://example.test/fork"* ]]
}

@test "with no input the head of main is the ref, the tag and the commit" {
  export STUB_GIT_OUTPUT="${TAG_SHA}	refs/heads/main"
  local value
  for value in '' '   ' main; do
    LILBEE_REF_INPUT="${value}" run bash "${SCRIPT}"
    [ "$status" -eq 0 ]
    [ "$output" = "ref=${TAG_SHA}
tag=${TAG_SHA}
commit=${TAG_SHA}" ]
  done
  [ "$(sort -u "${STUB_GIT_LOG}")" = "ls-remote --exit-code --heads https://github.com/tobocop2/lilbee refs/heads/main" ]
}

@test "a main that cannot be read fails" {
  export STUB_GIT_RC=2
  run bash "${SCRIPT}"
  [ "$status" -eq 1 ]
  [[ "$output" == *"the branch main of https://github.com/tobocop2/lilbee cannot be read."* ]]
}

@test "a tag in the input is taken without the white space around it" {
  export STUB_GIT_OUTPUT="${TAG_SHA}	refs/tags/engine-packs-pin-9"
  LILBEE_REF_INPUT=' engine-packs-pin-9 ' run bash "${SCRIPT}"
  [ "$status" -eq 0 ]
  [ "${lines[1]}" = "tag=engine-packs-pin-9" ]
  [ "${lines[2]}" = "commit=${TAG_SHA}" ]
}

@test "an input lilbee_ref that is not a tag name fails and names the input" {
  LILBEE_REF_INPUT='not a/name' run bash "${SCRIPT}"
  [ "$status" -eq 1 ]
  [ "$output" = "lilbee_ref: the input lilbee_ref must hold main, one lilbee tag name or a commit" ]
  [ ! -s "${STUB_GIT_LOG}" ]
}

@test "an input lilbee_ref with white space inside it is refused" {
  local value
  for value in 'v0 1' $'11111111111111111111\n11111111111111111111' $'engine-packs\tpin-9'; do
    LILBEE_REF_INPUT="${value}" run bash "${SCRIPT}"
    [ "$status" -eq 1 ]
    [ "$output" = "lilbee_ref: the input lilbee_ref must hold main, one lilbee tag name or a commit" ]
  done
  [ ! -s "${STUB_GIT_LOG}" ]
}

@test "an input lilbee_ref that names no tag fails and names the input" {
  export STUB_GIT_RC=2
  LILBEE_REF_INPUT=engine-packs-pin-99 run bash "${SCRIPT}"
  [ "$status" -eq 1 ]
  [[ "$output" == *"engine-packs-pin-99 named in the input lilbee_ref does not exist"* ]]
}

@test "the workflow has the input lilbee_ref, main by default, and only the pin step reads it" {
  local workflow="${REPO_ROOT}/.github/workflows/build-packs.yml" readers
  [ "$(yq -r '.on.workflow_dispatch.inputs.lilbee_ref | .type + " [" + .default + "]"' "${workflow}")" = 'string [main]' ]
  [ "$(yq -r '.jobs.plan.steps[] | select(.id == "pin") | .env.LILBEE_REF_INPUT' "${workflow}")" = '${{ inputs.lilbee_ref }}' ]
  [ "$(grep -c 'inputs.lilbee_ref' "${workflow}")" -eq 1 ]
  readers='[.jobs[].steps[] | select((.run // "") | test("scripts/pack\\.sh"))]'
  [ "$(yq -r "${readers} | length" "${workflow}")" -eq 7 ]
  [ "$(yq -r "${readers} | map(.env.LILBEE_REF_INPUT // \"none\") | unique | .[]" "${workflow}")" = '${{ needs.plan.outputs.lilbee_commit }}' ]
  [ "$(yq -r '[.jobs[].steps[] | select(.with.repository == "tobocop2/lilbee") | .with.ref] | unique | join(" ")' "${workflow}")" = '${{ steps.pin.outputs.commit }} ${{ needs.plan.outputs.lilbee_commit }}' ]
}
