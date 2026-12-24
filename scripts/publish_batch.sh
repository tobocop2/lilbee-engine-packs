#!/usr/bin/env bash
# Run the publish steps of build-packs.yml on this computer. The publish job is their one home: this script
# runs each of its run steps that has no condition, except the check of the build jobs, in the order of the job.
#
#   bash scripts/publish_batch.sh <lilbee-dir> <pack-dir> <tag-suffix> <lilbee-tag> <lilbee-commit>
#
# A step runs in a folder that holds scripts/, lilbee/ and packs/, as on the runner. The env values that the
# steps read are set here: SUFFIX, LILBEE_TAG, LILBEE_COMMIT and TAG, the tag output of the release step.
# A step that fails stops the rest. GITHUB_REPOSITORY, PRERELEASE and GITHUB_STEP_SUMMARY are those of publish.sh.

set -euo pipefail

if [ "$#" -ne 5 ]; then
  echo "usage: publish_batch.sh <lilbee-dir> <pack-dir> <tag-suffix> <lilbee-tag> <lilbee-commit>" >&2
  exit 2
fi
root="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
workflow="${root}/.github/workflows/build-packs.yml"
steps='[.jobs.publish.steps[] | select(has("run") and (has("if") | not) and (.run | contains("needs_ok") | not))]'

stage="$(mktemp -d)"
ln -s "${root}/scripts" "${stage}/scripts"
ln -s "$(cd "$1" && pwd)" "${stage}/lilbee"
ln -s "$(cd "$2" && pwd)" "${stage}/packs"
export PUBLISH_LOCAL=1 SUFFIX="$3" LILBEE_TAG="$4" LILBEE_COMMIT="$5" TAG=""

count="$(yq -r "${steps} | length" "${workflow}")"
[ "${count}" -gt 0 ] || { echo "publish_batch: ${workflow} has no publish step." >&2; exit 1; }
for ((i = 0; i < count; i++)); do
  yq -r "${steps} | .[${i}].run" "${workflow}" | tr -d '\r' > "${stage}/step.sh"
  : > "${stage}/output"
  (cd "${stage}" && GITHUB_OUTPUT="${stage}/output" bash -eo pipefail step.sh)
  tag="$(sed -n 's/^tag=//p' "${stage}/output")"
  [ -z "${tag}" ] || export TAG="${tag}"
done
