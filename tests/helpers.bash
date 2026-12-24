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

# Write stand-in engine pin files of a lilbee tree into a folder. scripts/lilbee_pins.sh reads them.
stand_in_pins() {  # folder
  mkdir -p "$1/engines"
  printf '%s\n' 'ENGINE_LLAMA_CPP_REPO=https://github.com/tobocop2/llama.cpp' 'ENGINE_LLAMA_CPP_REF=memory-1' \
    > "$1/engine-versions.env"
  printf '%s\n' 'LLAMA_PACK_REPO=ggml-org/llama.cpp' 'LLAMA_PACK_TAG=b13614' > "$1/engines/llama.env"
  printf '%s\n' 'MISTRALRS_REPO=EricLBuehler/mistral.rs' 'MISTRALRS_TAG=v0.9.5' > "$1/engines/mistralrs.env"
  printf '%s\n' 'TEI_REPO=huggingface/text-embeddings-inference' 'TEI_TAG=v1.9.4' > "$1/engines/tei.env"
  printf '%s\n' 'IK_LLAMA_REPO=ikawrakow/ik_llama.cpp' 'IK_LLAMA_COMMIT=13cffc006b82e03e4d89cbb8c7327f0255ae3d18' \
    > "$1/engines/ik.env"
  printf '%s\n' 'MLX_LM_VERSION=0.32.2' > "$1/engines/mlx.env"
  printf '%s\n' 'OVMS_VERSION=2026.4.1' > "$1/engines/ovms.env"
  printf '%s\n' 'LEMONADE_VERSION=2026.44.1' > "$1/engines/lemonade.env"
}
