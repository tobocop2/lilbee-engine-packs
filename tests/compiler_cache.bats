#!/usr/bin/env bats
# scripts/compiler_cache.sh and the steps of build-packs.yml that keep the compiler cache of a Linux build.

load helpers

setup() {
  REPO_ROOT="$(cd "${BATS_TEST_DIRNAME}/.." && pwd)"
  SCRIPT="${REPO_ROOT}/scripts/compiler_cache.sh"
  WORKFLOW="${REPO_ROOT}/.github/workflows/build-packs.yml"
  export RUNNER_TEMP="${BATS_TEST_TMPDIR}/runner" GITHUB_ENV="${BATS_TEST_TMPDIR}/env" GITHUB_REPOSITORY=owner/packs
  export STUB_RELEASE="${BATS_TEST_TMPDIR}/release" STUB_GH_LOG="${BATS_TEST_TMPDIR}/gh.log"
  mkdir -p "${RUNNER_TEMP}" "${BATS_TEST_TMPDIR}/bin"
  : > "${GITHUB_ENV}"
  : > "${STUB_GH_LOG}"
  # The release is a folder. STUB_GH_STATUS is the answer of a compare; STUB_GH_FAIL fails that verb.
  cat > "${BATS_TEST_TMPDIR}/bin/gh" << 'STUB'
#!/usr/bin/env bash
echo "$*" >> "${STUB_GH_LOG}"
verb="$2"
[ "$1" != api ] || verb=api
[ "${STUB_GH_FAIL:-}" != "${verb}" ] || exit 1
case "$1 ${verb}" in
  "api api") echo "${STUB_GH_STATUS:-identical}" ;;
  "release view") [ -d "${STUB_RELEASE}" ] ;;
  "release create") mkdir "${STUB_RELEASE}" ;;
  "release download") while [ "$1" != --pattern ]; do shift; done; cat "${STUB_RELEASE}/$2" ;;
  "release upload")
    [ "${4##*/}" != "${STUB_GH_FAIL_ASSET:-}" ] || exit 1
    cp "$4" "${STUB_RELEASE}/" ;;
  *) echo "stub gh: unknown call $*" >&2; exit 99 ;;
esac
STUB
  chmod +x "${BATS_TEST_TMPDIR}/bin/gh"
  export PATH="${BATS_TEST_TMPDIR}/bin:${PATH}"
  unset STUB_GH_STATUS STUB_GH_FAIL STUB_GH_FAIL_ASSET SCCACHE_DIR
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
  export SCCACHE_DIR="${BATS_TEST_TMPDIR}/built"
  mkdir "${SCCACHE_DIR}"
  echo x > "${SCCACHE_DIR}/obj"
  printf '%s\n' '#!/usr/bin/env bash' 'echo 2147483648' > "${BATS_TEST_TMPDIR}/bin/wc"
  chmod +x "${BATS_TEST_TMPDIR}/bin/wc"
  run bash "${SCRIPT}" pack cell "${BATS_TEST_TMPDIR}/out"
  [ "$status" -eq 0 ]
  [[ "$output" == *"too large"* ]]
  [ ! -e "${BATS_TEST_TMPDIR}/out/cell.tar" ]
}

@test "publish makes the release once, as a prerelease that is never the latest" {
  mkdir "${BATS_TEST_TMPDIR}/caches"
  : > "${BATS_TEST_TMPDIR}/caches/a.tar"
  run bash "${SCRIPT}" publish "${BATS_TEST_TMPDIR}/caches"
  [ "$status" -eq 0 ]
  run bash "${SCRIPT}" publish "${BATS_TEST_TMPDIR}/caches"
  [ "$status" -eq 0 ]
  [ "$(grep -c '^release create compiler-cache .*--prerelease --latest=false' "${STUB_GH_LOG}")" -eq 1 ]
  grep -q '^release upload compiler-cache .*a.tar .*--clobber' "${STUB_GH_LOG}"
}

@test "an upload that fails does not stop the other uploads" {
  mkdir "${BATS_TEST_TMPDIR}/caches"
  : > "${BATS_TEST_TMPDIR}/caches/a.tar"
  : > "${BATS_TEST_TMPDIR}/caches/b.tar"
  STUB_GH_FAIL_ASSET=a.tar run bash "${SCRIPT}" publish "${BATS_TEST_TMPDIR}/caches"
  [ "$status" -ne 0 ]
  [ -e "${STUB_RELEASE}/b.tar" ]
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
    [ "$(grep -c "needs.plan.outputs.cache_write == 'true'.*true\$" <<< "${row}")" -eq 2 ]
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
  [[ "$(yq -r '.jobs."keep-cache".if' "${WORKFLOW}")" == *"cache_write == 'true'"* ]]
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
  [ "$(yq -r '.jobs."keep-cache".steps[] | select(.with.pattern) | .with.pattern' "${WORKFLOW}")" = 'compiler-cache-*' ]
}

@test "the plan decides the write from the ref of the run and the commit that it builds" {
  [ "$(yq -r '.jobs.plan.outputs.cache_write' "${WORKFLOW}")" = '${{ steps.cache.outputs.write }}' ]
  [[ "$(yq -r '.jobs.plan.steps[] | select(.id == "cache") | .run' "${WORKFLOW}")" == *'may-write "${GITHUB_REF}" "${COMMIT}"'* ]]
}
