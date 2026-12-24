#!/usr/bin/env bash
# Take the packs of an earlier run of build-packs.yml, to publish them without a new build.
#
#   bash scripts/fetch_run.sh <run-id> <engine> <lilbee-dir> <lilbee-commit> <out-dir>
#
# <lilbee-dir> is the lilbee tree of this publish (the input lilbee_ref, else LILBEE_REF) and <lilbee-commit> its commit. The packs go to <out-dir>.
# Prints the lilbee tag and commit that built them, as "tag=" and "commit=" lines, on stdout.
# The selected cells are those that the plan of <engine> gives now. The script refuses:
#   - a run of another workflow;
#   - a run that is not a workflow_dispatch run of this repository on its default branch;
#   - a selected cell that the run did not build, or whose artifact has expired or is missing;
#   - a pack whose name is not the one that the plan gives now (source version, build number);
#   - packs that name more than one lilbee commit, or a .lilbee-commit file that holds no commit;
#   - a recipe or pin file of the engine that differs between the lilbee commit of the run and of this publish.
# The lilbee commit of the run is the one that the .lilbee-commit file of each pack names. A pack
# with no such file has the commit of LILBEE_REF at the commit of the run.
# GITHUB_REPOSITORY (owner/name) names the repository; GH_TOKEN (actions: read) lets gh read the run.

set -euo pipefail

if [ "$#" -ne 5 ]; then
  echo "::error::usage: fetch_run.sh <run-id> <engine> <lilbee-dir> <lilbee-commit> <out-dir>" >&2
  exit 2
fi
run="$1"
engine="$2"
lilbee="$3"
current="$4"
out="$5"
scripts="$(dirname "${BASH_SOURCE[0]}")"
# shellcheck source=scripts/pack_name.bash
source "${scripts}/pack_name.bash"
repo="${GITHUB_REPOSITORY:?GITHUB_REPOSITORY is required}"
workflow=".github/workflows/build-packs.yml"

refuse() {  # message
  echo "::error::$1" >&2
  exit 1
}

# How a person gives this publish the lilbee commit of the run.
same_ref() {  # commit
  echo "Give this publish the lilbee_ref of the run, $1 (with make publish: LILBEE_REF_INPUT=$1)."
}

# The git pathspecs of the recipe and pin files of an engine, in a lilbee tree. A file of tools/wheel-build
# that does not carry the name of another engine counts for every engine.
recipe_paths() {  # engine
  local other
  printf '%s\n' tools/wheel-build tools/qa engine-versions.env "engines/$1.env"
  case "$1" in
    llama) printf '%s\n' engines/llama-swap.env engines/gguf-parser.env engines/openvino.env packaging/engine-wheel ;;
    mlx) echo packaging/engine-mlx ;;
  esac
  for other in llama mistralrs tei ik mlx ovms lemonade; do
    [ "${other}" != "$1" ] || continue
    printf ":(exclude)tools/wheel-build/%s\n" "pack_${other}.sh" "${other}_*" "${other}-*" \
      "check_${other}_*" "repack_${other}.py"
  done
}

[[ "${run}" =~ ^[0-9]+$ ]] || refuse "'${run}' is not a run ID."
work="$(mktemp -d)"

gh api "repos/${repo}/actions/runs/${run}" \
  --jq '"\(.path) \(.head_sha) \(.event) \(.head_repository.full_name) \(.head_branch)"' > "${work}/run" \
  || refuse "the run ${run} of ${repo} cannot be read."
read -r path head event origin branch < "${work}/run"
[ "${path%%@*}" = "${workflow}" ] || refuse "the run ${run} is a run of ${path%%@*}, not of ${workflow}."
# A pull request can change what the workflow runs, so only a dispatch of reviewed code is taken.
default="$(gh api "repos/${repo}" --jq .default_branch)" || refuse "the default branch of ${repo} cannot be read."
[ "${event}" = workflow_dispatch ] || refuse "the run ${run} is a ${event} run, not a workflow_dispatch run."
[ "${origin}" = "${repo}" ] || refuse "the run ${run} runs the code of ${origin}, not of ${repo}."
[ "${branch}" = "${default}" ] || refuse "the run ${run} is on the branch ${branch}, not on ${default}."

GITHUB_REPOSITORY="${repo}" bash "${scripts}/published.sh" > "${work}/published.txt"
LILBEE_DIR="${lilbee}" PLAN_ROWS_FILE="${work}/rows.txt" \
  bash "${scripts}/plan.sh" "${engine}" "" "${scripts}/../cells.yml" "${work}/published.txt" > /dev/null
[ -s "${work}/rows.txt" ] || refuse "every selected cell is published, so there is nothing to publish."
GITHUB_REPOSITORY="${repo}" bash "${scripts}/draft_check.sh" "${work}/rows.txt"

gh api "repos/${repo}/actions/runs/${run}/jobs" --paginate --jq '.jobs[] | "\(.conclusion) \(.name)"' > "${work}/jobs"
# The jq expression is for gh, so the shell must not expand it.
# shellcheck disable=SC2016
gh api "repos/${repo}/actions/runs/${run}/artifacts" --paginate \
  --jq '.artifacts[] | "\(.expired) \(.name)"' > "${work}/artifacts"

# Each selected cell built, and its artifact is still there. All are checked before the first download.
# The job of a llama cell has the cell name; every other job has the id.
problems=""
: > "${work}/take"
while read -r id cell_engine _ _ archive cell <&3; do
  job="${id}"
  artifact="${cell_engine}-pack-${cell}"
  case "${cell_engine}" in
    llama) job="${cell}" ;;
    mistralrs) artifact="engine-pack-${cell}" ;;
  esac
  conclusion="$(awk -v job="${job}" '{ name = $0; sub(/^[^ ]* /, "", name) } name == job { print $1; exit }' "${work}/jobs")"
  if [ "${conclusion}" != success ]; then
    problems="${problems}The run ${run} did not build ${id} (${conclusion:-no job})."$'\n'
    continue
  fi
  case "$(awk -v name="${artifact}" '$2 == name { print $1; exit }' "${work}/artifacts")" in
    false) echo "${id} ${artifact} ${archive}" >> "${work}/take" ;;
    true) problems="${problems}The artifact ${artifact} of the run ${run} has expired. Build the packs again."$'\n' ;;
    *) problems="${problems}The run ${run} has no artifact ${artifact}."$'\n' ;;
  esac
done 3< "${work}/rows.txt"
if [ -n "${problems}" ]; then
  while IFS= read -r line; do echo "::error::${line}" >&2; done <<< "${problems%$'\n'}"
  exit 1
fi

# LILBEE_REF at the commit of the run. The input lilbee_ref of this run says nothing about that one.
gh api -H "Accept: application/vnd.github.raw" "repos/${repo}/contents/LILBEE_REF?ref=${head}" > "${work}/LILBEE_REF"
file_ref="$(LILBEE_REF_INPUT='' bash "${scripts}/lilbee_ref.sh" "${work}/LILBEE_REF")"
file_commit="$(sed -n 's/^commit=//p' <<< "${file_ref}")"

: > "${work}/commits"
while read -r id artifact archive <&3; do
  mkdir "${work}/${artifact}"
  gh run download "${run}" --repo "${repo}" --name "${artifact}" --dir "${work}/${artifact}"
  packs="$(pack_files "${work}/${artifact}" | sed 's|.*/||')"
  if [ "${packs}" != "${archive}" ]; then
    built="${file_commit}"
    [ ! -f "${work}/${artifact}/${packs}.lilbee-commit" ] \
      || built="$(tr -d '[:space:]' < "${work}/${artifact}/${packs}.lilbee-commit")"
    note=""
    if [[ "${built}" =~ ^[0-9a-f]{40}$ ]] && [ "${built}" != "${current}" ]; then
      note=" $(same_ref "${built}")"
    fi
    refuse "the run ${run} built ${packs:-no pack} for ${id}, and the plan now names ${archive}.${note}"
  fi
  commit="${file_commit}"
  if [ -f "${work}/${artifact}/${archive}.lilbee-commit" ]; then
    commit="$(tr -d '[:space:]' < "${work}/${artifact}/${archive}.lilbee-commit")"
    [[ "${commit}" =~ ^[0-9a-f]{40}$ ]] || refuse "the lilbee commit file of ${archive} holds '${commit}', which is not a commit."
  fi
  echo "${commit}" >> "${work}/commits"
done 3< "${work}/take"

built_commit="$(sort -u "${work}/commits")"
[ "$(wc -l <<< "${built_commit}")" -eq 1 ] \
  || refuse "the packs of the run ${run} name more than one lilbee commit: $(echo "${built_commit}" | tr '\n' ' ')"
built_tag="${built_commit}"
[ "${built_commit}" != "${file_commit}" ] || built_tag="$(sed -n 's/^tag=//p' <<< "${file_ref}")"
if [ "${built_commit}" != "${current}" ]; then
  git -C "${lilbee}" fetch --quiet --depth 1 "${LILBEE_REPO:-https://github.com/tobocop2/lilbee}" "${built_commit}" \
    || refuse "the lilbee commit ${built_commit} of the run ${run} cannot be fetched."
  while IFS= read -r name <&3; do
    paths=()
    while IFS= read -r path; do paths+=("${path}"); done < <(recipe_paths "${name}")
    changed="$(git -C "${lilbee}" diff --name-only "${built_commit}" "${current}" -- "${paths[@]}")"
    [ -z "${changed}" ] || refuse "the ${name} recipe or pins differ between the lilbee commit ${built_commit} of the run and ${current}, which this publish uses: $(echo "${changed}" | tr '\n' ' '). $(same_ref "${built_commit}")"
  done 3< <(cut -d' ' -f2 "${work}/rows.txt" | sort -u)
fi

mkdir -p "${out}"
while read -r id artifact archive <&3; do
  mv "${work}/${artifact}/${archive}" "${out}/"
done 3< "${work}/take"

printf 'tag=%s\ncommit=%s\n' "${built_tag}" "${built_commit}"
