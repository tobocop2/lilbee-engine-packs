#!/usr/bin/env bats
# scripts/plan.sh: the matrix of each job of build-packs.yml, from cells.yml, without the published cells.

bats_require_minimum_version 1.5.0

load helpers

setup() {
  use_stubs
  unset CELL
  SCRIPT="${REPO_ROOT}/scripts/plan.sh"
  CELLS="${REPO_ROOT}/cells.yml"
  FIXTURE="${BATS_TEST_TMPDIR}/cells.yml"
  PUBLISHED="${BATS_TEST_TMPDIR}/published.txt"
  export GITHUB_STEP_SUMMARY="${BATS_TEST_TMPDIR}/summary.md"
  : > "${PUBLISHED}"
  export LILBEE_DIR="${BATS_TEST_TMPDIR}/lilbee"
  stand_in_pins "${LILBEE_DIR}"
  cat > "${FIXTURE}" << 'EOF'
engines:
  llama:
    pins: {}
    cells:
      - {cell: win-cpu, build_number: 4, backend: cpu, platform: win_amd64, timeout: 45}
      - {cell: linux-cpu, build_number: 3, backend: cpu, platform: manylinux_2_34_x86_64, build: source}
  mistralrs:
    pins: {}
    cells:
      - {cell: mistralrs-linux, build_number: 2, backend: cuda-sm80, platform: manylinux_2_35_x86_64}
  tei:
    pins: {}
    cells:
      - {cell: tei-cpu, build_number: 1, backend: cpu, cc: '75', os: linux, platform: manylinux_2_34_x86_64}
  ik:
    pins: {PLATFORM: manylinux_2_34_x86_64}
    cells:
      - {cell: linux-cpu, build_number: 4, backend: cpu}
  mlx:
    cells:
      - {cell: macos-metal, build_number: 1, backend: metal, platform: macosx_14_0_arm64, license: MIT}
  ovms:
    cells:
      - {cell: linux-openvino, build_number: 1, backend: openvino, platform: manylinux_2_35_x86_64, license: Apache-2.0}
  lemonade:
    cells:
      - {cell: linux-npu, build_number: 1, backend: npu, platform: manylinux_2_38_x86_64, license: Apache-2.0}
EOF
}

count() {  # engine
  jq -r --arg e "$1" '.[$e] | length' <<< "$output"
}

# published <archive> <tag>: a release ships the archive.
published() {
  printf '%s %s\n' "$1" "$2" >> "${PUBLISHED}"
}

IK_PACK="ik_llama.cpp-0+git13cffc006b82-4-linux-x86_64-cpu.tar.gz"
WIN_PACK="llama.cpp-1.13614.1-4-windows-x86_64-cpu.zip"

@test "all selects every engine of the cells file" {
  run bash "${SCRIPT}" all "" "${CELLS}"
  [ "$status" -eq 0 ]
  [ "$(count llama)" -eq 9 ]
  [ "$(count mistralrs)" -eq 9 ]
  [ "$(count tei)" -eq 9 ]
  [ "$(count ik)" -eq 2 ]
  [ "$(count mlx)" -eq 1 ]
  [ "$(count ovms)" -eq 2 ]
  [ "$(count lemonade)" -eq 2 ]
  [ "$(jq -r 'keys_unsorted | join(" ")' <<< "$output")" = "llama mistralrs tei ik mlx ovms lemonade" ]
}

@test "no argument means all" {
  cd "${REPO_ROOT}"
  run bash "${SCRIPT}"
  [ "$status" -eq 0 ]
  [ "$(count llama)" -eq 9 ]
  [ "$(count tei)" -eq 9 ]
}

@test "all selects an engine that the cells file adds, which needs a pack name in the name rule" {
  yq -i '.engines.extra = .engines.tei' "${FIXTURE}"
  run --separate-stderr bash "${SCRIPT}" all "" "${FIXTURE}"
  [ "$status" -ne 0 ]
  [[ "$stderr" == *"the engine extra has no pack name in scripts/pack_name.bash"* ]]
}

@test "a name selects that engine alone" {
  run bash "${SCRIPT}" tei "" "${CELLS}"
  [ "$status" -eq 0 ]
  [ "$(count tei)" -eq 9 ]
  [ "$(count llama)" -eq 0 ]
  [ "$(count mistralrs)" -eq 0 ]
  [ "$(count ik)" -eq 0 ]
}

@test "ik runs by name" {
  run bash "${SCRIPT}" ik "" "${CELLS}"
  [ "$status" -eq 0 ]
  [ "$(count ik)" -eq 2 ]
  [ "$(count llama)" -eq 0 ]
}

@test "an unknown engine fails and names the engines of the cells file" {
  run bash "${SCRIPT}" openvino "" "${CELLS}"
  [ "$status" -eq 1 ]
  [[ "$output" == *"unknown engine 'openvino'. Use all, llama, mistralrs, tei, ik, mlx, ovms, lemonade."* ]]
}

@test "the output for a fixture is exactly the expected JSON" {
  run bash "${SCRIPT}" all "" "${FIXTURE}"
  [ "$status" -eq 0 ]
  [ "$output" = '{"llama":[{"cell":"win-cpu","build_number":4,"backend":"cpu","platform":"win_amd64","timeout":45},{"cell":"linux-cpu","build_number":3,"backend":"cpu","platform":"manylinux_2_34_x86_64","build":"source"}],"mistralrs":[{"cell":"mistralrs-linux","build_number":2,"backend":"cuda-sm80","platform":"manylinux_2_35_x86_64"}],"tei":[{"cell":"tei-cpu","build_number":1,"backend":"cpu","cc":"75","os":"linux","platform":"manylinux_2_34_x86_64"}],"ik":[{"cell":"linux-cpu","build_number":4,"backend":"cpu"}],"mlx":[{"cell":"macos-metal","build_number":1,"backend":"metal","platform":"macosx_14_0_arm64","license":"MIT"}],"ovms":[{"cell":"linux-openvino","build_number":1,"backend":"openvino","platform":"manylinux_2_35_x86_64","license":"Apache-2.0"}],"lemonade":[{"cell":"linux-npu","build_number":1,"backend":"npu","platform":"manylinux_2_38_x86_64","license":"Apache-2.0"}]}' ]
}

@test "a value that is a string in the file stays a string" {
  run bash "${SCRIPT}" tei "" "${FIXTURE}"
  [ "$status" -eq 0 ]
  [ "$(jq -r '.tei[0].cc | type' <<< "$output")" = "string" ]
}

@test "a number in the file stays a number" {
  run bash "${SCRIPT}" ik "" "${FIXTURE}"
  [ "$status" -eq 0 ]
  [ "$(jq -r '.ik[0].build_number | type' <<< "$output")" = "number" ]
}

@test "the output is one line, which a step output requires" {
  run bash "${SCRIPT}" all "" "${CELLS}"
  [ "$status" -eq 0 ]
  [ "${#lines[@]}" -eq 1 ]
}

@test "a cell name narrows the run to that cell" {
  run bash "${SCRIPT}" llama win-cpu "${FIXTURE}"
  [ "$status" -eq 0 ]
  [ "$(count llama)" -eq 1 ]
  [ "$(jq -r '.llama[0].cell' <<< "$output")" = "win-cpu" ]
}

@test "the engine name and the cell name joined by a dash select one cell" {
  run bash "${SCRIPT}" ik ik-linux-cpu "${FIXTURE}"
  [ "$status" -eq 0 ]
  [ "$(count ik)" -eq 1 ]
}

@test "a cell name that two engines share narrows each selected engine" {
  run bash "${SCRIPT}" all linux-cpu "${FIXTURE}"
  [ "$status" -eq 0 ]
  [ "$(count llama)" -eq 1 ]
  [ "$(count ik)" -eq 1 ]
  [ "$(count tei)" -eq 0 ]
}

@test "a cell that does not exist fails instead of selecting nothing" {
  run bash "${SCRIPT}" all no-such-cell "${CELLS}"
  [ "$status" -eq 1 ]
  [[ "$output" == *"no cell"*"no-such-cell"* ]]
}

@test "a cell of an engine that is not selected fails" {
  run bash "${SCRIPT}" llama tei-linux-x86_64-cpu "${CELLS}"
  [ "$status" -eq 1 ]
}

@test "the llama engine plans one OpenVINO cell" {
  run bash "${SCRIPT}" llama linux-x86_64-openvino "${CELLS}"
  [ "$status" -eq 0 ]
  [ "$(count llama)" -eq 1 ]
  [ "$(jq -c '.llama[0] | [.cell, .backend, .runner, .platform, .build_number]' <<< "$output")" = '["linux-x86_64-openvino","openvino","ubuntu-22.04","manylinux_2_34_x86_64",2]' ]
  [ "$(jq -r '.llama[0].license' <<< "$output")" = "MIT AND Apache-2.0 AND BSD-2-Clause" ]
  [ "$(jq -r '.llama[0].timeout' <<< "$output")" -eq 90 ]
}

@test "the cells keep the order of the file" {
  run bash "${SCRIPT}" llama "" "${CELLS}"
  [ "$status" -eq 0 ]
  [ "$(jq -r '.llama[0].cell' <<< "$output")" = "windows-x86_64-cpu" ]
  [ "$(jq -r '.llama[-1].cell' <<< "$output")" = "linux-x86_64-rocm" ]
}

@test "make plan prints the same JSON as the script" {
  cd "${REPO_ROOT}"
  run make --no-print-directory plan ENGINE=ik
  [ "$status" -eq 0 ]
  [ "$output" = "$(bash "${SCRIPT}" ik "" "${CELLS}")" ]
}

@test "a published cell is dropped, and stderr and the step summary name it and its release" {
  published "${IK_PACK}" engine-packs-20261119-ik
  run --separate-stderr bash "${SCRIPT}" all "" "${FIXTURE}" "${PUBLISHED}"
  [ "$status" -eq 0 ]
  [ "$(count ik)" -eq 0 ]
  [ "$(count llama)" -eq 2 ]
  [ "$(count mistralrs)" -eq 1 ]
  [ "$(count tei)" -eq 1 ]
  [[ "$stderr" == *"ik-linux-cpu: ${IK_PACK} is in the release engine-packs-20261119-ik"* ]]
  grep -qxF -- "- ik-linux-cpu: ${IK_PACK} is in the release engine-packs-20261119-ik" "${GITHUB_STEP_SUMMARY}"
}

@test "a cell one build above its published archive is kept" {
  published "${IK_PACK/-4-linux/-3-linux}" engine-packs-20261119-ik
  run --separate-stderr bash "${SCRIPT}" ik "" "${FIXTURE}" "${PUBLISHED}"
  [ "$status" -eq 0 ]
  [ "$(count ik)" -eq 1 ]
  [ -z "$stderr" ]
  [ ! -s "${GITHUB_STEP_SUMMARY}" ]
}

@test "a name that is not an archive of a cell drops nothing" {
  published "${IK_PACK}.sha256" engine-packs-1
  published "x${WIN_PACK}" engine-packs-1
  run --separate-stderr bash "${SCRIPT}" all "" "${FIXTURE}" "${PUBLISHED}"
  [ "$status" -eq 0 ]
  [ "$(count ik)" -eq 1 ]
  [ "$(count llama)" -eq 2 ]
}

@test "each engine gets the archive name of its own rule" {
  published "${WIN_PACK}" r1
  published llama.cpp-1.13614.1-3-linux-x86_64-cpu.tar.gz r1
  published mistral.rs-0.9.5-2-linux-x86_64-cuda-sm80.tar.gz r2
  published tei-1.9.4-1-linux-x86_64-cpu.tar.gz r3
  published "${IK_PACK}" r4
  published mlx-0.32.2-1-macos-arm64-metal.tar.gz r5
  published ovms-2026.4.1-1-linux-x86_64-openvino.tar.gz r6
  published lemonade-2026.44.1-1-linux-x86_64-npu.tar.gz r7
  run --separate-stderr bash "${SCRIPT}" all "" "${FIXTURE}" "${PUBLISHED}"
  [ "$status" -eq 0 ]
  [ "$output" = '{"llama":[],"mistralrs":[],"tei":[],"ik":[],"mlx":[],"ovms":[],"lemonade":[]}' ]
  [ "$(grep -c ' is in the release ' <<< "$stderr")" -eq 8 ]
}

@test "a run whose every cell is published plans no cell and does not fail" {
  run --separate-stderr bash "${SCRIPT}" ik "" "${FIXTURE}" "${PUBLISHED}"
  [ "$status" -eq 0 ]
  published "${IK_PACK}" r4
  run --separate-stderr bash "${SCRIPT}" ik "" "${FIXTURE}" "${PUBLISHED}"
  [ "$status" -eq 0 ]
  [ "$(count ik)" -eq 0 ]
}

@test "a run that names a published cell fails and asks for a new build number" {
  published "${IK_PACK}" engine-packs-20261119-ik
  run --separate-stderr bash "${SCRIPT}" ik ik-linux-cpu "${FIXTURE}" "${PUBLISHED}"
  [ "$status" -eq 1 ]
  [[ "$stderr" == *"Raise its build number."* ]]
  [[ "$stderr" == *"ik-linux-cpu: ${IK_PACK} is in the release engine-packs-20261119-ik"* ]]
  [ -z "$output" ]
}

@test "a published file that does not exist fails the plan" {
  run bash "${SCRIPT}" all "" "${FIXTURE}" "${BATS_TEST_TMPDIR}/none.txt"
  [ "$status" -ne 0 ]
}

@test "a cell with no build number fails and names the cell" {
  yq -i 'del(.engines.ik.cells[0].build_number)' "${FIXTURE}"
  run --separate-stderr bash "${SCRIPT}" all "" "${FIXTURE}"
  [ "$status" -ne 0 ]
  [[ "$stderr" == *"the cell linux-cpu of ik has no build_number"* ]]
}

@test "a cell with no platform and an engine with no PLATFORM pin fails" {
  yq -i 'del(.engines.ik.pins.PLATFORM)' "${FIXTURE}"
  run --separate-stderr bash "${SCRIPT}" ik "" "${FIXTURE}"
  [ "$status" -ne 0 ]
  [[ "$stderr" == *"the cell linux-cpu of ik has no platform"* ]]
}

@test "a lilbee tree without a pin key fails the plan" {
  : > "${LILBEE_DIR}/engines/tei.env"
  run --separate-stderr bash "${SCRIPT}" tei "" "${FIXTURE}"
  [ "$status" -ne 0 ]
  [[ "$stderr" == *"engines/tei.env has no TEI_REPO"* ]]
}

@test "a plan without LILBEE_DIR fails" {
  unset LILBEE_DIR
  run --separate-stderr bash "${SCRIPT}" all "" "${FIXTURE}"
  [ "$status" -ne 0 ]
  [[ "$stderr" == *"set LILBEE_DIR"* ]]
}

@test "a cell with a platform that no archive name has fails" {
  yq -i '.engines.tei.cells[0].platform = "linux_riscv64"' "${FIXTURE}"
  run --separate-stderr bash "${SCRIPT}" tei "" "${FIXTURE}"
  [ "$status" -ne 0 ]
  [[ "$stderr" == *"has the unknown platform linux_riscv64"* ]]
}
