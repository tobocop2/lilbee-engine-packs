#!/usr/bin/env bats
# make publish RUN=<id> and the from_run input: the packs of an earlier run are published without a build.

load helpers
load local_setup

CPU="mistral.rs-0.9.5-1-linux-x86_64-cpu.tar.gz"
CUDA="mistral.rs-0.9.5-1-linux-x86_64-cuda.tar.gz"
MAC="mistral.rs-0.9.5-1-macos-arm64-metal.tar.gz"
WIN="mistral.rs-0.9.5-1-windows-x86_64-cpu.zip"

setup() {
  local_setup
  export STUB_GH_RUN="${BATS_TEST_TMPDIR}/run"
  mkdir -p "${STUB_GH_RUN}/files"
  jq -n '{path: ".github/workflows/build-packs.yml", head_sha: "abc123", event: "workflow_dispatch",
    head_repository: {full_name: "tobocop2/lilbee-engine-packs"}, head_branch: "main"}' > "${STUB_GH_RUN}/run.json"
  echo "${COMMIT}" > "${STUB_GH_RUN}/LILBEE_REF"
  local cell name jobs='[]' artifacts='[]'
  for cell in "mistralrs-linux-cpu ${CPU}" "mistralrs-linux-cuda ${CUDA}" "mistralrs-mac ${MAC}" "mistralrs-win ${WIN}"; do
    name="${cell#* }"
    cell="${cell%% *}"
    mkdir "${STUB_GH_RUN}/files/engine-pack-${cell}"
    echo "${name}" > "${STUB_GH_RUN}/files/engine-pack-${cell}/${name}"
    echo sum > "${STUB_GH_RUN}/files/engine-pack-${cell}/${name}.sha256"
    jobs="$(jq -c --arg name "${cell}" '. + [{name: $name, conclusion: "success"}]' <<< "${jobs}")"
    artifacts="$(jq -c --arg name "engine-pack-${cell}" '. + [{name: $name, expired: false}]' <<< "${artifacts}")"
  done
  jq -n --argjson jobs "${jobs}" '{jobs: $jobs}' > "${STUB_GH_RUN}/jobs.json"
  jq -n --argjson artifacts "${artifacts}" '{artifacts: $artifacts}' > "${STUB_GH_RUN}/artifacts.json"
}

publish_run() {
  mk publish RUN=77 ENGINE=mistralrs SUFFIX=again "$@"
}

refused() {  # text
  [ "$status" -ne 0 ]
  [[ "$output" == *"$1"* ]]
  [ -z "$(find "${STUB_GH_STATE}" -name '*.release')" ]
}

change() {  # file jq-filter
  jq "$2" "${STUB_GH_RUN}/$1" > "${STUB_GH_RUN}/$1.new"
  mv "${STUB_GH_RUN}/$1.new" "${STUB_GH_RUN}/$1"
}

# A new commit of lilbee that changes one file, named by LILBEE_REF. The run stays on the first commit.
next_commit() {  # file
  mkdir -p "$(dirname "${LILBEE_REPO}/$1")"
  echo "# changed" >> "${LILBEE_REPO}/$1"
  commit_lilbee next
  git -C "${LILBEE_REPO}" rev-parse HEAD > "${PACKS}/LILBEE_REF"
}

@test "the packs of the run are published with no build, after the same checks" {
  publish_run
  [ "$status" -eq 0 ]
  [ ! -s "${BUILD_LOG}" ]
  [ "$(published_assets "engine-packs-${TODAY}-again")" = "engine-manifest.json ${CPU} ${CUDA} ${MAC} ${WIN} " ]
  grep -q "licences.py archives" "${UV_LOG}"
}

@test "only the cells that are not published are taken" {
  jq -n --arg name "${CPU}" '{tag_name: "old", draft: false, assets: [{name: $name}]}' > "${STUB_GH_STATE}/old.release"
  publish_run
  [ "$status" -eq 0 ]
  [ "$(published_assets "engine-packs-${TODAY}-again")" = "engine-manifest.json ${CUDA} ${MAC} ${WIN} " ]
}

@test "a run is refused when every selected cell is published" {
  jq -n --arg cpu "${CPU}" --arg cuda "${CUDA}" --arg mac "${MAC}" --arg win "${WIN}" \
    '{tag_name: "old", draft: false, assets: [{name: $cpu}, {name: $cuda}, {name: $mac}, {name: $win}]}' \
    > "${STUB_GH_STATE}/old.release"
  publish_run
  [ "$status" -ne 0 ]
  [[ "$output" == *"there is nothing to publish"* ]]
}

@test "a draft that holds a selected pack stops a publish of a run before a download" {
  jq -n --arg name "${CPU}" '{tag_name: "engine-packs-old", draft: true, published_at: null, assets: [{name: $name}]}' \
    > "${STUB_GH_STATE}/old.release"
  publish_run
  [ "$status" -ne 0 ]
  grep -qF "${CPU} is in the draft release engine-packs-old" <<< "${output}"
  grep -qF "Check that no publish runs" <<< "${output}"
  [ -z "$(grep -F 'run download' "${STUB_GH_LOG}")" ]
}

@test "a value that is not a run ID is refused" {
  mk publish RUN=latest ENGINE=mistralrs
  refused "is not a run ID"
}

@test "a run of another workflow is refused" {
  change run.json '.path = ".github/workflows/check.yml"'
  publish_run
  refused "not of .github/workflows/build-packs.yml"
}

@test "a run whose build of a selected cell failed is refused" {
  change jobs.json '.jobs[1].conclusion = "failure"'
  publish_run
  refused "did not build mistralrs-linux-cuda (failure)"
}

@test "a run without a job of a selected cell is refused" {
  change jobs.json 'del(.jobs[2])'
  publish_run
  refused "did not build mistralrs-mac (no job)"
}

@test "an expired artifact is refused" {
  change artifacts.json '.artifacts[0].expired = true'
  publish_run
  refused "engine-pack-mistralrs-linux-cpu of the run 77 has expired"
}

@test "a missing artifact is refused" {
  change artifacts.json 'del(.artifacts[3])'
  publish_run
  refused "has no artifact engine-pack-mistralrs-win"
}

@test "a pack whose name the plan does not give now is refused" {
  sed -i.bak 's/cell: mistralrs-mac, build_number: 1/cell: mistralrs-mac, build_number: 2/' "${PACKS}/cells.yml"
  publish_run
  refused "the plan now names mistral.rs-0.9.5-2-macos-arm64-metal.tar.gz"
  [[ "$output" != *"LILBEE_REF_INPUT"* ]]
}

@test "a pack of another lilbee commit with another name is refused with the lilbee_ref to give" {
  other_commit docs/readme.md
  built_at "${OTHER}"
  sed -i.bak 's/cell: mistralrs-mac, build_number: 1/cell: mistralrs-mac, build_number: 2/' "${PACKS}/cells.yml"
  publish_run
  refused "Give this publish the lilbee_ref of the run, ${OTHER} (with make publish: LILBEE_REF_INPUT=${OTHER})."
}

# A new commit of lilbee that changes one file. LILBEE_REF keeps the first commit.
other_commit() {  # file
  next_commit "$1"
  OTHER="$(cat "${PACKS}/LILBEE_REF")"
  echo "${COMMIT}" > "${PACKS}/LILBEE_REF"
}

# Each pack of the run says which lilbee commit built it, as scripts/pack.sh writes it.
built_at() {  # commit
  local pack
  for pack in "${STUB_GH_RUN}"/files/*/*.tar.gz "${STUB_GH_RUN}"/files/*/*.zip; do
    echo "$1" > "${pack}.lilbee-commit"
  done
}

@test "the notes name the commit that the packs name, not LILBEE_REF of the run" {
  other_commit docs/readme.md
  built_at "${OTHER}"
  publish_run
  [ "$status" -eq 0 ]
  grep -qF "(commit ${OTHER})" "${STUB_GH_STATE}/engine-packs-${TODAY}-again.notes"
}

@test "a recipe that differs between the commit of the packs and LILBEE_REF is refused" {
  other_commit tools/wheel-build/pack_mistralrs.sh
  built_at "${OTHER}"
  publish_run
  refused "the mistralrs recipe or pins differ"
  [[ "$output" == *"Give this publish the lilbee_ref of the run, ${OTHER} (with make publish: LILBEE_REF_INPUT=${OTHER})."* ]]
}

@test "packs of two lilbee commits are refused" {
  other_commit docs/readme.md
  built_at "${COMMIT}"
  echo "${OTHER}" > "${STUB_GH_RUN}/files/engine-pack-mistralrs-win/${WIN}.lilbee-commit"
  publish_run
  refused "the packs of the run 77 name more than one lilbee commit"
}

@test "a commit file that holds no commit is refused" {
  built_at "not-a-commit"
  publish_run
  refused "is not a commit"
}

@test "the input lilbee_ref of this run does not change the commit of the earlier run" {
  other_commit docs/readme.md
  LILBEE_REF_INPUT="${OTHER}" publish_run
  [ "$status" -eq 0 ]
  grep -qF "(commit ${COMMIT})" "${STUB_GH_STATE}/engine-packs-${TODAY}-again.notes"
}

@test "the notes name the lilbee commit of the run when no recipe or pin file differs" {
  next_commit docs/readme.md
  next_commit tools/wheel-build/pack_tei.sh
  publish_run
  [ "$status" -eq 0 ]
  grep -qF "(commit ${COMMIT})" "${STUB_GH_STATE}/engine-packs-${TODAY}-again.notes"
}

@test "a recipe of the engine that differs is refused" {
  next_commit tools/wheel-build/pack_mistralrs.sh
  publish_run
  refused "the mistralrs recipe or pins differ"
}

@test "a shared recipe file that differs is refused" {
  next_commit tools/wheel-build/pack_common.sh
  publish_run
  refused "tools/wheel-build/pack_common.sh"
}

@test "a pin file of the engine that differs is refused" {
  next_commit engines/mistralrs.env
  publish_run
  refused "engines/mistralrs.env"
}

@test "RUN needs the engine and takes no DIR" {
  mk publish RUN=77
  refused "RUN needs the engine"
  publish_run DIR="${BATS_TEST_TMPDIR}"
  refused "give DIR or RUN"
}

@test "with from_run the plan gives every build job no cell, and the publish job takes the packs of that run" {
  workflow="${REPO_ROOT}/.github/workflows/build-packs.yml"
  yq -r '.jobs.plan.steps[] | select(.id == "plan") | .run' "${workflow}" > "${BATS_TEST_TMPDIR}/plan.sh"
  cd "${PACKS}"
  : > published.txt
  git clone -q "${LILBEE_REPO}" lilbee
  local from
  for from in 77 ""; do
    : > "${BATS_TEST_TMPDIR}/output"
    FROM_RUN="${from}" ENGINE=mistralrs LILBEE_DIR=lilbee GITHUB_OUTPUT="${BATS_TEST_TMPDIR}/output" \
      run bash -e "${BATS_TEST_TMPDIR}/plan.sh"
    [ "$status" -eq 0 ]
    grep -qx "any=true" "${BATS_TEST_TMPDIR}/output"
    if [ -n "${from}" ]; then
      grep -qx 'mistralrs=\[\]' "${BATS_TEST_TMPDIR}/output"
    else
      grep -q '^mistralrs=\[{' "${BATS_TEST_TMPDIR}/output"
    fi
  done
  [ "$(yq '.jobs.plan.steps[] | select(.id == "plan") | .env.FROM_RUN' "${workflow}")" = '${{ inputs.from_run }}' ]
  [ "$(yq '.jobs.publish.steps[] | select(.id == "earlier") | .if' "${workflow}")" = "inputs.from_run != ''" ]
  [ "$(yq '.jobs.publish.steps[] | select(.uses == "actions/download-artifact@v8") | .if' "${workflow}")" = "inputs.from_run == ''" ]
  [ "$(yq '[.jobs[].steps[] | select(.uses == "actions/upload-artifact@v7") | .with."retention-days"] | unique | .[]' "${workflow}")" = 30 ]
}

# The run block of the step, run as the workflow runs it.
@test "the from_run step fills the pack folder and gives the tag and commit of the run" {
  workflow="${REPO_ROOT}/.github/workflows/build-packs.yml"
  yq -r '.jobs.publish.steps[] | select(.id == "earlier") | .run' "${workflow}" > "${BATS_TEST_TMPDIR}/step.sh"
  git clone -q "${LILBEE_REPO}" "${PACKS}/lilbee"
  cd "${PACKS}"
  FROM_RUN=77 ENGINE=mistralrs LILBEE_COMMIT="${COMMIT}" GITHUB_REPOSITORY=tobocop2/lilbee-engine-packs \
    GITHUB_OUTPUT="${BATS_TEST_TMPDIR}/output" run bash "${BATS_TEST_TMPDIR}/step.sh"
  [ "$status" -eq 0 ]
  [ "$(cat "${BATS_TEST_TMPDIR}/output")" = "tag=${COMMIT}"$'\n'"commit=${COMMIT}" ]
  [ -f "packs/${CPU}" ]
}

@test "the from_run step keeps the tag of LILBEE_REF when the packs name its commit" {
  workflow="${REPO_ROOT}/.github/workflows/build-packs.yml"
  yq -r '.jobs.publish.steps[] | select(.id == "earlier") | .run' "${workflow}" > "${BATS_TEST_TMPDIR}/step.sh"
  git -C "${LILBEE_REPO}" tag pin-1
  echo pin-1 > "${STUB_GH_RUN}/LILBEE_REF"
  built_at "${COMMIT}"
  git clone -q "${LILBEE_REPO}" "${PACKS}/lilbee"
  cd "${PACKS}"
  FROM_RUN=77 ENGINE=mistralrs LILBEE_COMMIT="${COMMIT}" GITHUB_REPOSITORY=tobocop2/lilbee-engine-packs \
    GITHUB_OUTPUT="${BATS_TEST_TMPDIR}/output" run bash "${BATS_TEST_TMPDIR}/step.sh"
  [ "$status" -eq 0 ]
  [ "$(cat "${BATS_TEST_TMPDIR}/output")" = "tag=pin-1"$'\n'"commit=${COMMIT}" ]
}

@test "the from_run step gives the commit of the packs as the tag when LILBEE_REF names another" {
  workflow="${REPO_ROOT}/.github/workflows/build-packs.yml"
  yq -r '.jobs.publish.steps[] | select(.id == "earlier") | .run' "${workflow}" > "${BATS_TEST_TMPDIR}/step.sh"
  git -C "${LILBEE_REPO}" tag pin-1
  echo pin-1 > "${STUB_GH_RUN}/LILBEE_REF"
  other_commit docs/readme.md
  built_at "${OTHER}"
  git clone -q "${LILBEE_REPO}" "${PACKS}/lilbee"
  cd "${PACKS}"
  FROM_RUN=77 ENGINE=mistralrs LILBEE_COMMIT="${OTHER}" GITHUB_REPOSITORY=tobocop2/lilbee-engine-packs \
    GITHUB_OUTPUT="${BATS_TEST_TMPDIR}/output" run bash "${BATS_TEST_TMPDIR}/step.sh"
  [ "$status" -eq 0 ]
  [ "$(cat "${BATS_TEST_TMPDIR}/output")" = "tag=${OTHER}"$'\n'"commit=${OTHER}" ]
}

@test "a run that cannot be read is refused" {
  mv "${STUB_GH_RUN}/run.json" "${STUB_GH_RUN}/run.gone"
  publish_run
  refused "cannot be read"
}

@test "a run of a lilbee commit that cannot be fetched is refused" {
  echo 0000000000000000000000000000000000000000 > "${STUB_GH_RUN}/LILBEE_REF"
  publish_run
  refused "cannot be fetched"
}

@test "a run of a pull request is refused" {
  change run.json '.event = "pull_request"'
  publish_run
  refused "is a pull_request run, not a workflow_dispatch run"
}

@test "a run of a fork is refused" {
  change run.json '.head_repository.full_name = "stranger/lilbee-engine-packs"'
  publish_run
  refused "runs the code of stranger/lilbee-engine-packs"
}

@test "a run of another branch is refused" {
  change run.json '.head_branch = "feat/x"'
  publish_run
  refused "is on the branch feat/x, not on main"
}

# The outputs of the plan job, as the workflow names them, from the output of its plan step.
needs_of_plan() {  # from-run
  local workflow="${REPO_ROOT}/.github/workflows/build-packs.yml" key value outputs='{}' job jobs
  : > "${BATS_TEST_TMPDIR}/output"
  FROM_RUN="$1" ENGINE=mistralrs LILBEE_DIR=lilbee GITHUB_OUTPUT="${BATS_TEST_TMPDIR}/output" \
    bash -e "${BATS_TEST_TMPDIR}/plan.sh"
  while read -r key value; do
    [[ "${value}" == *steps.plan.outputs.* ]] || continue
    value="${value#*steps.plan.outputs.}"
    value="${value%% *}"
    value="$(sed -n "s/^${value}=//p" "${BATS_TEST_TMPDIR}/output")"
    [ -n "${value}" ] || continue
    outputs="$(jq -c --arg key "${key}" --arg value "${value}" '.[$key] = $value' <<< "${outputs}")"
  done < <(yq -r '.jobs.plan.outputs | to_entries[] | "\(.key) \(.value)"' "${workflow}")
  jobs="$(yq -r '.jobs.publish.needs[] | select(. != "plan")' "${workflow}")"
  needs="$(jq -cn --argjson outputs "${outputs}" '{plan: {result: "success", outputs: $outputs}}')"
  for job in ${jobs}; do
    needs="$(jq -c --arg job "${job}" '.[$job] = {result: "skipped"}' <<< "${needs}")"
  done
}

@test "the publish job of a from_run run passes the check of the build jobs" {
  yq -r '.jobs.plan.steps[] | select(.id == "plan") | .run' "${REPO_ROOT}/.github/workflows/build-packs.yml" \
    > "${BATS_TEST_TMPDIR}/plan.sh"
  cd "${PACKS}"
  : > published.txt
  git clone -q "${LILBEE_REPO}" lilbee
  needs_of_plan 77
  run bash "${REPO_ROOT}/scripts/needs_ok.sh" "${needs}"
  [ "$status" -eq 0 ]
  # The same empty plan without from_run is still refused.
  run bash "${REPO_ROOT}/scripts/needs_ok.sh" "$(jq -c 'del(.plan.outputs.from_run) | .plan.outputs.mistralrs = "[]"' <<< "${needs}")"
  [ "$status" -ne 0 ]
  grep -q "the plan gives no job a cell" <<< "${output}"
}
