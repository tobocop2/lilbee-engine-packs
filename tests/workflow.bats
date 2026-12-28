#!/usr/bin/env bats
# Values of build-packs.yml that the recipes of lilbee depend on.

load helpers

setup() {
  use_stubs
  WORKFLOW="${REPO_ROOT}/.github/workflows/build-packs.yml"
}

# The runner names the Microsoft runtime notice with these letters, and a lowercase copy finds no file there.
NOTICE=NOTICE-MICROSOFT-VC-RUNTIME

@test "the ik job may run for 350 minutes, because its source build passes the default limit" {
  [ "$(yq -r '.jobs.ik."timeout-minutes"' "${WORKFLOW}")" = 350 ]
}

@test "the workflow writes the Microsoft notice name in one casing" {
  local any exact
  any="$(grep -oi "${NOTICE}" "${WORKFLOW}" | wc -l)"
  exact="$(grep -o "${NOTICE}" "${WORKFLOW}" | wc -l)"
  [ "${any}" -eq "${exact}" ]
}

@test "the workflow names no transient branch of lilbee" {
  run grep -F 'fix/llama-pack-licences' "${WORKFLOW}"
  [ "$status" -eq 1 ]
}

@test "every CUDA version that the workflow names is 12.4, the floor of the driver" {
  local versions
  versions="$(grep -oE "cuda(-|_dash=|: ')[0-9]+[.-][0-9]+" "${WORKFLOW}" | grep -oE '[0-9]+[.-][0-9]+$' | tr - . | sort -u)"
  [ "${versions}" = 12.4 ]
}

@test "the workflow overrides no compute floor of a recipe" {
  local code name
  code="$(sed 's/#.*//' "${WORKFLOW}")"
  [ -n "${code}" ]
  for name in CUDA_ARCHITECTURES CUDAARCHS GGML_NATIVE=ON; do
    run grep -F "${name}" <<< "${code}"
    [ "$status" -eq 1 ]
  done
}
