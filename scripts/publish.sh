#!/usr/bin/env bash
# Create the draft release of an engine-pack batch and upload its packs. manifest.sh publishes it.
#
#   bash scripts/publish.sh [--dry-run] <pack-dir> <tag-suffix> <lilbee-tag> <lilbee-commit>
#
# The tag is engine-packs-<UTC date>[-<tag-suffix>]. The script refuses a tag that exists, a pack
# directory without an engine archive (a directory that does not exist is the same case: the
# download step makes no folder when no artifact matches), and an archive name that any release already ships.
# One file name holds one pack: the record of a later release replaces the digest of an earlier one.
# Only the engine archives (scripts/pack_name.bash) are uploaded, not the .sha256 or gfx files.
# An archive of 2 GiB or more is refused: GitHub takes no release asset of that size.
#
# <tag-suffix> must be present and may be empty. The other three values must not be empty.
# GITHUB_REPOSITORY (owner/name) names the repository; GH_TOKEN (contents: write) lets gh write.
# PRERELEASE=true creates the release as a prerelease in the same call. Any other value, or none, does not.
# --dry-run reads the releases, prints the tag, the asset names and the notes, and makes no write call.

set -euo pipefail

# shellcheck source=scripts/pack_name.bash
source "$(dirname "${BASH_SOURCE[0]}")/pack_name.bash"

dry_run=0
if [ "${1:-}" = "--dry-run" ]; then
  dry_run=1
  shift
fi

if [ "$#" -ne 4 ]; then
  echo "::error::usage: publish.sh [--dry-run] <pack-dir> <tag-suffix> <lilbee-tag> <lilbee-commit>" >&2
  exit 2
fi
dir="$1"
suffix="$2"
lilbee_tag="$3"
lilbee_commit="$4"

refuse_empty() {
  if [ -z "$2" ]; then
    echo "::error::publish.sh: $1 is empty." >&2
    exit 2
  fi
}
refuse_empty "the pack directory" "${dir}"
refuse_empty "the lilbee tag" "${lilbee_tag}"
refuse_empty "the lilbee commit" "${lilbee_commit}"
refuse_empty "GITHUB_REPOSITORY" "${GITHUB_REPOSITORY:-}"

tag="$(release_tag "${suffix}")"
notes="Engine packs built from lilbee tag ${lilbee_tag} (commit ${lilbee_commit})."

# The way out of a draft that an earlier run left. publish_batch.sh sets PUBLISH_LOCAL.
advice() {  # draft-tag
  if [ "${PUBLISH_LOCAL:-}" = 1 ]; then
    echo "Check that no publish runs, then delete the draft (gh release delete $1 --repo ${GITHUB_REPOSITORY} --yes) and run the same command again."
  else
    echo 'Check that no other publish runs, then delete the draft and use "Re-run failed jobs": it takes the same artifacts, with no new build, while the run keeps them.'
  fi
}

if draft="$(gh release view "${tag}" --repo "${GITHUB_REPOSITORY}" --json isDraft --jq .isDraft 2>/dev/null)"; then
  if [ "${draft}" = true ]; then
    echo "::error::The release ${tag} is a draft of an earlier run. $(advice "${tag}")"
  else
    echo "::error::The release ${tag} exists. Give the batch a new tag_suffix."
  fi
  exit 1
fi
packs=()
while IFS= read -r pack; do packs+=("${pack}"); done < <(pack_files "${dir}")
[ "${#packs[@]}" -gt 0 ] || { echo "::error::No engine pack was built."; exit 1; }
for pack in "${packs[@]}"; do
  if [ "$(wc -c < "${pack}")" -ge 2147483648 ]; then
    echo "::error::The file $(basename "${pack}") is 2 GiB or more. A release asset must be smaller."
    exit 1
  fi
done
# One file name holds one pack: the record of a later release replaces the digest of an earlier one.
# Each line: the asset name, true for a draft, the tag of the release.
# The jq expression is for gh, so the shell must not expand it.
# shellcheck disable=SC2016
assets="$(gh api "repos/${GITHUB_REPOSITORY}/releases" --paginate \
  --jq '.[] | .tag_name as $tag | (.draft // false) as $draft | .assets[] | "\(.name) \($draft) \($tag)"')"
clash=0
for pack in "${packs[@]}"; do
  name="$(basename "${pack}")"
  held="$(awk -v name="${name}" '$1 == name { print $2, $3; exit }' <<< "${assets}")"
  [ -n "${held}" ] || continue
  if [ "${held%% *}" = true ]; then
    echo "::error::The file ${name} is already an asset of a release, the draft ${held#* }. $(advice "${held#* }")"
  else
    echo "::error::The file ${name} is already an asset of a release. Raise its build number."
  fi
  clash=1
done
[ "${clash}" -eq 0 ] || exit 1

if [ "${dry_run}" -eq 1 ]; then
  echo "dry run: no release is created"
  echo "tag: ${tag}"
  for pack in "${packs[@]}"; do
    echo "asset: $(basename "${pack}")"
  done
  echo "notes: ${notes}"
  exit 0
fi

prerelease_flag=()
if [ "${PRERELEASE:-false}" = "true" ]; then
  prerelease_flag=(--prerelease)
fi

gh release create "${tag}" "${packs[@]}" --repo "${GITHUB_REPOSITORY}" --draft --latest=false \
  ${prerelease_flag[@]+"${prerelease_flag[@]}"} --title "${tag}" --notes "${notes}"
echo "tag=${tag}" >> "${GITHUB_OUTPUT:-/dev/null}"
echo "Created the draft ${tag}" >> "${GITHUB_STEP_SUMMARY:-/dev/null}"
