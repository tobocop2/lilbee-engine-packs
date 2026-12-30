#!/usr/bin/env bats
# scripts/compiler_cache.sh and the steps of build-packs.yml that keep the compiler cache of a Linux build.

load helpers

setup() {
  REPO_ROOT="$(cd "${BATS_TEST_DIRNAME}/.." && pwd)"
  SCRIPT="${REPO_ROOT}/scripts/compiler_cache.sh"
  WORKFLOW="${REPO_ROOT}/.github/workflows/build-packs.yml"
  # The whole condition of each step that saves a cache. With no status function, GitHub also needs every step
  # before it to have succeeded.
  SAVE_IF="\${{ env.SCCACHE_DIR != '' && needs.plan.outputs.cache_write == 'true' }}"
  export RUNNER_TEMP="${BATS_TEST_TMPDIR}/runner" GITHUB_ENV="${BATS_TEST_TMPDIR}/env" GITHUB_REPOSITORY=owner/packs
  export STUB_RELEASE="${BATS_TEST_TMPDIR}/release" STUB_GH_LOG="${BATS_TEST_TMPDIR}/gh.log"
  export GITHUB_RUN_ID=42
  mkdir -p "${RUNNER_TEMP}" "${BATS_TEST_TMPDIR}/bin"
  : > "${GITHUB_ENV}"
  : > "${STUB_GH_LOG}"
  # The release is a folder. STUB_GH_STATUS is the answer of a compare; STUB_GH_ARTIFACTS names the artifacts of the run; STUB_GH_FAIL fails that verb.
  cat > "${BATS_TEST_TMPDIR}/bin/gh" << 'STUB'
#!/usr/bin/env bash
echo "$*" >> "${STUB_GH_LOG}"
verb="$2"
[ "$1" != api ] || verb=api
[ "${STUB_GH_FAIL:-}" != "${verb}" ] || exit 1
case "$1 ${verb}" in
  "api api")
    case "$*" in
      */artifacts*)
        printf '%s\n' ${STUB_GH_ARTIFACTS:-} | jq -R 'select(. != "") | {name: .}' | jq -s '{artifacts: .}' |
          jq -r "${@: -1}" ;;
      *) echo "${STUB_GH_STATUS:-identical}" ;;
    esac ;;
  "run download") ;;
  "release view") [ -d "${STUB_RELEASE}" ] ;;
  "release create") mkdir "${STUB_RELEASE}" ;;
  "release download")
    while [ "$1" != --pattern ]; do shift; done
    cat "${STUB_RELEASE}/$2" && exit "${STUB_GH_DOWNLOAD_RC:-0}" ;;
  "release upload")
    [ "${4##*/}" != "${STUB_GH_FAIL_ASSET:-}" ] || exit 1
    cp "$4" "${STUB_RELEASE}/" ;;
  *) echo "stub gh: unknown call $*" >&2; exit 99 ;;
esac
STUB
  chmod +x "${BATS_TEST_TMPDIR}/bin/gh"
  export PATH="${BATS_TEST_TMPDIR}/bin:${PATH}"
  unset STUB_GH_STATUS STUB_GH_FAIL STUB_GH_FAIL_ASSET STUB_GH_DOWNLOAD_RC STUB_GH_ARTIFACTS SCCACHE_DIR
}

# One file in the folder of the artifact of a cell, as the keep job downloads it.
artifact() {  # cell [file] [content]
  mkdir -p "${BATS_TEST_TMPDIR}/caches/compiler-cache-$1"
  echo "${3:-}" > "${BATS_TEST_TMPDIR}/caches/compiler-cache-$1/${2:-$1.tar}"
}

# A build that left one object, and a wc that reports the given size for its archive.
built_with_size() {  # bytes
  export SCCACHE_DIR="${BATS_TEST_TMPDIR}/built"
  mkdir -p "${SCCACHE_DIR}"
  echo x > "${SCCACHE_DIR}/obj"
  printf '%s\n' '#!/usr/bin/env bash' "echo $1" > "${BATS_TEST_TMPDIR}/bin/wc"
  chmod +x "${BATS_TEST_TMPDIR}/bin/wc"
}

# The jobs that upload a compiler cache.
cache_jobs() {
  yq -r '.jobs | to_entries[] | select([.value.steps[] | .with.name // "" | select(test("^compiler-cache-"))] | length > 0) | .key' \
    "${WORKFLOW}"
}

# The words of the run of one step of a job that calls scripts/compiler_cache.sh with a verb.
call_of() {  # job verb
  yq -r ".jobs.\"$1\".steps[] | .run // \"\" | select(test(\"compiler_cache.sh $2 \"))" "${WORKFLOW}"
}

cache_dir() { sed -n 's/^SCCACHE_DIR=//p' "${GITHUB_ENV}"; }

# A release that holds the cache of one cell, with one object.
release_with_cache() {  # cell
  mkdir -p "${STUB_RELEASE}" "${BATS_TEST_TMPDIR}/kept/0/1"
  echo object > "${BATS_TEST_TMPDIR}/kept/0/1/obj"
  tar -cf "${STUB_RELEASE}/$1.tar" -C "${BATS_TEST_TMPDIR}/kept" .
}

@test "only a run of main that builds a commit of lilbee main may write the cache" {
  local status_of ref want
  for row in refs/heads/main:identical:true refs/heads/main:behind:true refs/heads/main:ahead:false \
    refs/heads/main:diverged:false refs/heads/topic:identical:false refs/tags/v1:identical:false \
    refs/pull/1/merge:behind:false; do
    IFS=: read -r ref status_of want <<< "${row}"
    STUB_GH_STATUS="${status_of}" run bash "${SCRIPT}" may-write "${ref}" abc
    [ "$status" -eq 0 ]
    [ "$output" = "${want}" ] || { echo "${row}: ${output}"; return 1; }
  done
}

@test "a compare that fails does not allow a write" {
  STUB_GH_FAIL=api run bash "${SCRIPT}" may-write refs/heads/main abc
  [ "$status" -eq 0 ]
  [ "$output" = false ]
}

@test "restore unpacks the cache of the cell and names its folder and size limit" {
  release_with_cache ik-linux-x86_64-cpu
  run bash "${SCRIPT}" restore ik-linux-x86_64-cpu
  [ "$status" -eq 0 ]
  [[ "$output" == *"restored 1 files of ik-linux-x86_64-cpu"* ]]
  [ "$(cat "$(cache_dir)/0/1/obj")" = object ]
  grep -qx 'SCCACHE_CACHE_SIZE=2000M' "${GITHUB_ENV}"
}

@test "a missing cache gives an empty folder and says that the build compiles every object" {
  mkdir "${STUB_RELEASE}"
  run bash "${SCRIPT}" restore tei-linux-x86_64-cpu
  [ "$status" -eq 0 ]
  [[ "$output" == *"none for tei-linux-x86_64-cpu"* ]]
  [ -d "$(cache_dir)" ]
  [ -z "$(ls -A "$(cache_dir)")" ]
}

@test "a cache that is cut short gives an empty folder, with nothing of the archive" {
  mkdir -p "${STUB_RELEASE}" "${BATS_TEST_TMPDIR}/kept"
  echo object > "${BATS_TEST_TMPDIR}/kept/first"
  head -c 100000 /dev/zero > "${BATS_TEST_TMPDIR}/kept/second"
  tar -cf "${STUB_RELEASE}/cell.tar" -C "${BATS_TEST_TMPDIR}/kept" first second
  # The cut is inside the second object, after the whole first one.
  head -c 50000 "${STUB_RELEASE}/cell.tar" > "${STUB_RELEASE}/cut"
  mv "${STUB_RELEASE}/cut" "${STUB_RELEASE}/cell.tar"
  run bash "${SCRIPT}" restore cell
  [ "$status" -eq 0 ]
  [[ "$output" == *"none for cell"* ]]
  [ -z "$(ls -A "$(cache_dir)")" ]
}

@test "a cache that is no archive gives an empty folder" {
  mkdir "${STUB_RELEASE}"
  echo "<html>error</html>" > "${STUB_RELEASE}/cell.tar"
  run bash "${SCRIPT}" restore cell
  [ "$status" -eq 0 ]
  [ -z "$(ls -A "$(cache_dir)")" ]
}

@test "a download that fails behind a whole archive gives an empty folder" {
  release_with_cache cell
  STUB_GH_DOWNLOAD_RC=1 run bash "${SCRIPT}" restore cell
  [ "$status" -eq 0 ]
  [[ "$output" == *"none for cell"* ]]
  [ -z "$(ls -A "$(cache_dir)")" ]
}

@test "a pack that tar cannot finish leaves no archive that the upload takes" {
  built_with_size 100
  # tar writes a part of the archive and then fails, as on a full disk.
  printf '%s\n' '#!/usr/bin/env bash' 'echo part > "$2"' 'exit 2' > "${BATS_TEST_TMPDIR}/bin/tar"
  chmod +x "${BATS_TEST_TMPDIR}/bin/tar"
  run bash "${SCRIPT}" pack cell "${BATS_TEST_TMPDIR}/out"
  [ "$status" -ne 0 ]
  [[ "$output" == *"::warning::"*"could not pack cell"* ]]
  [ -z "$(find "${BATS_TEST_TMPDIR}/out" -name '*.tar')" ]
}

@test "pack warns when a cache is at 90 % of its limit, with the cell, the size and the limit" {
  built_with_size 1887436800
  run bash "${SCRIPT}" pack cell "${BATS_TEST_TMPDIR}/out"
  [ "$status" -eq 0 ]
  [[ "$output" == *"::warning::compiler cache: cell has 1887436800 bytes, 90 % or more of its limit of 2097152000 bytes."* ]]
  [ -f "${BATS_TEST_TMPDIR}/out/cell.tar" ]
}

@test "pack does not warn below 90 % of the limit" {
  built_with_size 1887436799
  run bash "${SCRIPT}" pack cell "${BATS_TEST_TMPDIR}/out"
  [ "$status" -eq 0 ]
  [[ "$output" != *"::warning::"* ]]
  [ -f "${BATS_TEST_TMPDIR}/out/cell.tar" ]
}

@test "pack prints the disk use with the archive on it" {
  built_with_size 100
  run bash "${SCRIPT}" pack cell "${BATS_TEST_TMPDIR}/out"
  [ "$status" -eq 0 ]
  [[ "$output" == *"disk with the archive of cell: "*"%"* ]]
}

@test "pack writes the archive that restore reads" {
  export SCCACHE_DIR="${BATS_TEST_TMPDIR}/built"
  mkdir -p "${SCCACHE_DIR}/a"
  echo compiled > "${SCCACHE_DIR}/a/obj"
  run bash "${SCRIPT}" pack cell "${BATS_TEST_TMPDIR}/out"
  [ "$status" -eq 0 ]
  mkdir "${STUB_RELEASE}"
  cp "${BATS_TEST_TMPDIR}/out/cell.tar" "${STUB_RELEASE}/"
  run bash "${SCRIPT}" restore cell
  [ "$(cat "$(cache_dir)/a/obj")" = compiled ]
}

@test "pack writes no archive for a build that left no object" {
  export SCCACHE_DIR="${BATS_TEST_TMPDIR}/built"
  mkdir "${SCCACHE_DIR}"
  run bash "${SCRIPT}" pack cell "${BATS_TEST_TMPDIR}/out"
  [ "$status" -eq 0 ]
  [ ! -e "${BATS_TEST_TMPDIR}/out/cell.tar" ]
}

@test "pack keeps no archive that is too large for a release asset" {
  built_with_size 2147483648
  run bash "${SCRIPT}" pack cell "${BATS_TEST_TMPDIR}/out"
  [ "$status" -eq 0 ]
  [[ "$output" == *"too large"* ]]
  [ -z "$(find "${BATS_TEST_TMPDIR}/out" -name '*.tar')" ]
}

@test "publish takes from each artifact only the file of its own cell" {
  artifact a a.tar own-a
  artifact a b.tar from-a
  artifact b b.tar own-b
  artifact c other.tar from-c
  run bash "${SCRIPT}" publish "${BATS_TEST_TMPDIR}/caches"
  [ "$status" -eq 0 ]
  [ "$(cat "${STUB_RELEASE}/a.tar")" = own-a ]
  [ "$(cat "${STUB_RELEASE}/b.tar")" = own-b ]
  [ "$(ls "${STUB_RELEASE}" | sort | tr '\n' ' ')" = "a.tar b.tar " ]
  [[ "$output" == *"::warning::compiler cache: the artifact of a holds b.tar"* ]]
  [[ "$output" == *"::warning::compiler cache: the artifact of c holds other.tar"* ]]
}

@test "publish makes the release once, as a prerelease that is never the latest" {
  artifact a
  run bash "${SCRIPT}" publish "${BATS_TEST_TMPDIR}/caches"
  [ "$status" -eq 0 ]
  run bash "${SCRIPT}" publish "${BATS_TEST_TMPDIR}/caches"
  [ "$status" -eq 0 ]
  [ "$(grep -c '^release create compiler-cache .*--prerelease --latest=false' "${STUB_GH_LOG}")" -eq 1 ]
  grep -q '^release upload compiler-cache .*a.tar .*--clobber' "${STUB_GH_LOG}"
}

@test "an upload that fails does not stop the other uploads" {
  artifact a
  artifact b
  STUB_GH_FAIL_ASSET=a.tar run bash "${SCRIPT}" publish "${BATS_TEST_TMPDIR}/caches"
  [ "$status" -ne 0 ]
  [ -e "${STUB_RELEASE}/b.tar" ]
}

@test "download takes the cache artifacts of this run, each into a folder of its name" {
  STUB_GH_ARTIFACTS='engine-pack-a compiler-cache-a' run bash "${SCRIPT}" download caches
  [ "$status" -eq 0 ]
  grep -qx "run download 42 --repo owner/packs --pattern compiler-cache-\* --dir caches" "${STUB_GH_LOG}"
  grep -q '^api --paginate repos/owner/packs/actions/runs/42/artifacts ' "${STUB_GH_LOG}"
}

@test "a run with no cache artifact downloads nothing and does not fail" {
  STUB_GH_ARTIFACTS=engine-pack-a run bash "${SCRIPT}" download caches
  [ "$status" -eq 0 ]
  run grep -c '^run download' "${STUB_GH_LOG}"
  [ "$output" = 0 ]
}

@test "a list of artifacts that cannot be read fails the download" {
  STUB_GH_FAIL=api run bash "${SCRIPT}" download caches
  [ "$status" -ne 0 ]
}

@test "publish with no cache makes no release" {
  mkdir "${BATS_TEST_TMPDIR}/caches"
  run bash "${SCRIPT}" publish "${BATS_TEST_TMPDIR}/caches"
  [ "$status" -eq 0 ]
  [ ! -s "${STUB_GH_LOG}" ]
}

@test "the Linux llama, tei and ik builds restore the cache before the build" {
  local job os names
  for job in cell tei ik; do
    names="$(yq -r ".jobs.${job}.steps[] | .name // .uses" "${WORKFLOW}")"
    [ "$(grep -nx 'Restore the compiler cache' <<< "${names}" | cut -d: -f1)" -lt \
      "$(grep -nx 'Build and check the pack' <<< "${names}" | cut -d: -f1)" ]
    os="$(yq -r ".jobs.${job}.steps[] | select(.name == \"Restore the compiler cache\") | .if" "${WORKFLOW}")"
    [[ "${os}" == *"linux"* || "${os}" == *"Linux"* ]]
  done
}

@test "a job with no Linux compile gets no cache" {
  local job count=0
  for job in mistralrs mlx ovms lemonade; do
    run yq -r ".jobs.${job}.steps[] | .run // \"\"" "${WORKFLOW}"
    [[ "$output" != *compiler_cache* ]]
    count=$((count + 1))
  done
  [ "${count}" -eq 4 ]
}

@test "a build saves its cache only when the plan allows a write, and a failed save fails nothing" {
  local job row
  for job in cell tei ik; do
    row="$(yq -r ".jobs.${job}.steps[] | select(.name == \"Pack the compiler cache\" or
      (.uses // \"\" | test(\"upload-artifact\")) and (.with.name | test(\"^compiler-cache-\")))
      | [.if, .[\"continue-on-error\"]] | @tsv" "${WORKFLOW}")"
    [ "$(wc -l <<< "${row}")" -eq 2 ]
    [ "$(grep -cxF "${SAVE_IF}"$'\t'true <<< "${row}")" -eq 2 ]
    [ "$(yq -r ".jobs.${job}.steps[] | select(.name == \"Restore the compiler cache\") | .[\"continue-on-error\"]" \
      "${WORKFLOW}")" = true ]
    # Without this, the upload of a second attempt of the job fails on the name of the first one.
    [ "$(yq -r ".jobs.${job}.steps[] | select(.with.name // \"\" | test(\"^compiler-cache-\")) | .with.overwrite" \
      "${WORKFLOW}")" = true ]
  done
}

@test "only the job that keeps the cache may write releases besides the publish job" {
  [ "$(yq -r '[.jobs | to_entries[] | select(.value.permissions.contents == "write") | .key] | sort | join(",")' \
    "${WORKFLOW}")" = keep-cache,publish ]
  [ "$(yq -r '.permissions.contents' "${WORKFLOW}")" = read ]
  [ "$(yq -r '.jobs."keep-cache"."continue-on-error"' "${WORKFLOW}")" = true ]
}

@test "the keep job takes the caches and no pack, and the publish job takes no cache" {
  local names pattern
  names="$(yq -r '.jobs[].steps[] | select(.uses // "" | test("upload-artifact")) | .with.name' "${WORKFLOW}")"
  pattern="$(yq -r '.jobs.publish.steps[] | select(.with.pattern) | .with.pattern' "${WORKFLOW}")"
  [ "$(grep -c '^compiler-cache-' <<< "${names}")" -eq 3 ]
  run grep -c '^compiler-cache-.*-pack-' <<< "${names}"
  [ "$output" = 0 ]
  [ "${pattern}" = '*-pack-*' ]
  [ -n "$(call_of keep-cache download)" ]
}

@test "the keep job runs after every job that makes a cache, also when one of them fails" {
  local job needs ran="" count=0
  needs="$(yq -r '.jobs."keep-cache".needs[]' "${WORKFLOW}")"
  grep -qx plan <<< "${needs}"
  for job in $(cache_jobs); do
    grep -qx "${job}" <<< "${needs}"
    ran+="needs.${job}.result != 'skipped' || "
    count=$((count + 1))
  done
  [ "${count}" -eq 3 ]
  [ "$(yq -r '.jobs."keep-cache".if' "${WORKFLOW}")" = \
    "\${{ !cancelled() && needs.plan.outputs.cache_write == 'true' && (${ran% || }) }}" ]
}

@test "every step that calls gh through the cache script or for the caches has the token" {
  local job step token count=0
  while read -r job step token; do
    [ "${token}" = '${{github.token}}' ] || { echo "no token: ${job} step ${step}"; return 1; }
    count=$((count + 1))
  done < <(yq -r '.jobs | to_entries[] | .key as $job | (.value.env.GH_TOKEN // "none") as $shared
    | .value.steps | to_entries[] | select(.value.run // "" | test("compiler_cache.sh (may-write|restore|download|publish)"))
    | $job + " " + (.key | tostring) + " " + ((.value.env.GH_TOKEN // $shared) | sub(" ", ""))' "${WORKFLOW}")
  # may-write, three restores, and the download and the upload of the keep job.
  [ "${count}" -eq 6 ]
}

@test "the keep job downloads where it publishes from, and may read the artifacts" {
  local -a download publish
  read -ra download <<< "$(call_of keep-cache download)"
  read -ra publish <<< "$(call_of keep-cache publish)"
  [ "${download[${#download[@]} - 1]}" = "${publish[${#publish[@]} - 1]}" ]
  [ "$(yq -r '.jobs."keep-cache".permissions.actions' "${WORKFLOW}")" = read ]
}

@test "the keep job leaves no token in its checkout" {
  [ "$(yq -r '[.jobs."keep-cache".steps[] | select(.uses // "" | test("checkout")) | .with."persist-credentials"] | join(",")' \
    "${WORKFLOW}")" = false ]
}

@test "the restore step of a cell has a time limit and runs on Linux only" {
  local job guard
  for job in cell:runner.os:Linux tei:matrix.os:linux ik:runner.os:Linux; do
    IFS=: read -r job guard os <<< "${job}"
    [ "$(yq -r ".jobs.${job}.steps[] | select(.id == \"restore\") | .if" "${WORKFLOW}")" = "${guard} == '${os}'" ]
    [ "$(yq -r ".jobs.${job}.steps[] | select(.id == \"restore\") | .\"timeout-minutes\"" "${WORKFLOW}")" -gt 0 ]
  done
}

@test "a restore that fails or reaches its time limit says so" {
  local job limit step="${BATS_TEST_TMPDIR}/say.sh"
  for job in cell tei ik; do
    limit="$(yq -r ".jobs.${job}.steps[] | select(.id == \"restore\") | .\"timeout-minutes\"" "${WORKFLOW}")"
    yq -r ".jobs.${job}.steps[] | select(.if == \"steps.restore.outcome == 'failure'\") | .run" "${WORKFLOW}" > "${step}"
    CELL="the-${job}-cell" run bash -e "${step}"
    [ "$status" -eq 0 ]
    [[ "$output" == "::warning::"*"the-${job}-cell"*"time limit of ${limit} minutes"* ]]
  done
}

@test "the restore, the pack, the artifact and its upload of a cell name the same cell and folder" {
  local job name cell folder path on_runner='${RUNNER_TEMP}' in_workflow='${{ runner.temp }}'
  local -a restore pack
  for job in cell tei ik; do
    read -ra restore <<< "$(call_of "${job}" restore)"
    read -ra pack <<< "$(call_of "${job}" pack)"
    cell="$(yq -r ".jobs.${job}.env.CELL" "${WORKFLOW}")"
    name="$(yq -r ".jobs.${job}.steps[] | .with.name // \"\" | select(test(\"^compiler-cache-\"))" "${WORKFLOW}")"
    path="$(yq -r ".jobs.${job}.steps[] | select(.with.name // \"\" | test(\"^compiler-cache-\")) | .with.path" "${WORKFLOW}")"
    [ "${#restore[@]}" -eq 4 ]
    [ "${#pack[@]}" -eq 5 ]
    [ "${restore[3]}" = "${pack[3]}" ]
    [ "${restore[3]}" = '"${CELL}"' ]
    [ "${name}" = "compiler-cache-${cell}" ]
    folder="${pack[4]//\"/}"
    [ "${path}" = "${folder/"${on_runner}"/${in_workflow}}/*.tar" ]
  done
}

@test "a cell saves only after a successful build that left a cache folder" {
  local job pack upload
  for job in cell tei ik; do
    pack="$(yq -r ".jobs.${job}.steps[] | select(.name == \"Pack the compiler cache\") | .if" "${WORKFLOW}")"
    upload="$(yq -r ".jobs.${job}.steps[] | select(.with.name // \"\" | test(\"^compiler-cache-\")) | .if" "${WORKFLOW}")"
    [ "${pack}" = "${SAVE_IF}" ]
    [ "${upload}" = "${SAVE_IF}" ]
    [ "$(yq -r "[.jobs.${job}.steps[] | select(.name == \"Pack the compiler cache\" or
      (.with.name // \"\" | test(\"^compiler-cache-\"))) | .\"timeout-minutes\" | select(. > 0)] | length" "${WORKFLOW}")" -eq 2 ]
  done
}

@test "the plan decides the write from the ref of the run and the commit that it builds" {
  [ "$(yq -r '.jobs.plan.outputs.cache_write' "${WORKFLOW}")" = '${{ steps.cache.outputs.write }}' ]
  [[ "$(yq -r '.jobs.plan.steps[] | select(.id == "cache") | .run' "${WORKFLOW}")" == *'may-write "${GITHUB_REF}" "${COMMIT}"'* ]]
}
