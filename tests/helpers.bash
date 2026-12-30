#!/usr/bin/env bash
# Shared setup for the bats tests of the pack scripts.

# Find the repository root and put the stubs in front of the real tools.
# A test lists the stubs it needs: use_stubs git
# A value of the shell does not reach a stub: the test sets each one it uses.
use_stubs() {
  unset "${!STUB_@}"
  REPO_ROOT="$(cd "${BATS_TEST_DIRNAME}/.." && pwd)"
  STUB_BIN="${BATS_TEST_TMPDIR}/bin"
  STUB_GIT_LOG="${BATS_TEST_TMPDIR}/git.log"
  STUB_GH_LOG="${BATS_TEST_TMPDIR}/gh.log"
  export STUB_GIT_LOG STUB_GH_LOG
  : > "${STUB_GIT_LOG}"
  : > "${STUB_GH_LOG}"
  mkdir -p "${STUB_BIN}"
  local tool
  for tool in "$@"; do
    ln -s "${REPO_ROOT}/tests/stubs/${tool}" "${STUB_BIN}/${tool}"
  done
  PATH="${STUB_BIN}:${PATH}"
}

# Write a copy of build-packs.yml without the compiler cache steps, which tests/compiler_cache.bats covers, and
# print its path. The tests of the build jobs then pin the steps that build and publish a pack.
without_cache_steps() {
  local copy="${BATS_TEST_TMPDIR}/build-packs.yml"
  yq 'del(.jobs[].steps[] | select(((.name // "") | test("compiler cache"))
    or ((.with.name // "") | test("^compiler-cache-")) or ((.id // "") == "cache")))' \
    "${REPO_ROOT}/.github/workflows/build-packs.yml" > "${copy}"
  echo "${copy}"
}

# Write a stand-in engine-pins.json of a lilbee tree into a folder.
stand_in_pins() {  # folder
  mkdir -p "$1"
  cat > "$1/engine-pins.json" <<'JSON'
{
  "llama": {"UPSTREAM_REPO": "tobocop2/llama.cpp", "UPSTREAM_TAG": "memory-1", "PACK_VERSION": "1.13614.1"},
  "mistralrs": {"MISTRALRS_REPO": "EricLBuehler/mistral.rs", "MISTRALRS_TAG": "v0.9.5", "PACK_VERSION": "0.9.5"},
  "tei": {"TEI_REPO": "huggingface/text-embeddings-inference", "TEI_TAG": "v1.9.4", "WHEEL_VERSION": "1.9.4", "PACK_VERSION": "1.9.4"},
  "ik": {"UPSTREAM_REPO": "ikawrakow/ik_llama.cpp", "UPSTREAM_COMMIT": "13cffc006b82e03e4d89cbb8c7327f0255ae3d18", "PACK_VERSION": "0+git13cffc006b82"},
  "mlx": {"PACK_VERSION": "0.32.2"},
  "ovms": {"PACK_VERSION": "2026.4.1"},
  "lemonade": {"PACK_VERSION": "2026.44.1"}
}
JSON
}
