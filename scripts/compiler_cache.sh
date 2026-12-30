#!/usr/bin/env bash
# Keep the compiler cache of a Linux pack build between runs, as one tar file per cell on the prerelease
# compiler-cache of GITHUB_REPOSITORY:
#
#   bash scripts/compiler_cache.sh may-write <ref> <lilbee-commit>   print "true" or "false"
#   bash scripts/compiler_cache.sh restore <cell>                    set SCCACHE_DIR for the build
#   bash scripts/compiler_cache.sh pack <cell> <out-dir>             write <out-dir>/<cell>.tar from SCCACHE_DIR
#   bash scripts/compiler_cache.sh download <dir>                    get the cache artifacts of this run
#   bash scripts/compiler_cache.sh publish <dir>                     upload <dir>/compiler-cache-<cell>/<cell>.tar
#
# A recipe of lilbee turns sccache on when SCCACHE_DIR is set. sccache finds an object by a hash of the compiler, its
# arguments and its inputs, not of the commit or the build image, so a later run uses it again when those do not change.
# A missing cache, or one that is not a whole archive, gives an empty folder, and the build compiles every object.
# Only a run that may-write allows uploads to the release.

set -euo pipefail

TAG=compiler-cache
# sccache removes its oldest objects above this size.
CACHE_MIB=2000
CACHE_BYTES=$((CACHE_MIB * 1024 * 1024))
# A release asset must be smaller than 2 GiB.
ASSET_LIMIT=2147483648

# True when the run is on the main branch of this repository and builds a commit that main of lilbee holds.
may_write() {  # ref lilbee-commit
  local status=""
  if [ "$1" = refs/heads/main ]; then
    status="$(gh api "repos/tobocop2/lilbee/compare/main...$2" --jq .status)" || status=""
  fi
  case "${status}" in
    behind | identical) echo true ;;
    *) echo false ;;
  esac
}

# Unpack the cache of the cell into a new folder, and name that folder in GITHUB_ENV.
restore() {  # cell
  local dir count
  dir="$(mktemp -d "${RUNNER_TEMP:?}/sccache.XXXXXX")"
  if gh release download "${TAG}" --repo "${GITHUB_REPOSITORY:?}" --pattern "$1.tar" --output - | tar -xf - -C "${dir}"; then
    count="$(find "${dir}" -type f | wc -l | tr -d ' ')"
    echo "compiler cache: restored ${count} files of $1 from the release ${TAG}."
  else
    # The unpacked part of a broken archive is left behind.
    dir="$(mktemp -d "${RUNNER_TEMP}/sccache.XXXXXX")"
    echo "compiler cache: none for $1 (the release ${TAG} gave no whole $1.tar). The build compiles every object."
  fi
  {
    echo "SCCACHE_DIR=${dir}"
    echo "SCCACHE_CACHE_SIZE=${CACHE_MIB}M"
  } >> "${GITHUB_ENV:?}"
}

pack() {  # cell out-dir
  local file="$2/$1.tar" size
  if [ -z "$(find "${SCCACHE_DIR:?}" -type f | head -n 1)" ]; then
    echo "compiler cache: the build of $1 left no object, so there is nothing to keep."
    return 0
  fi
  mkdir -p "$2"
  # Only a whole archive gets the name that the upload takes.
  if ! tar -cf "${file}.part" -C "${SCCACHE_DIR}" .; then
    echo "::warning::compiler cache: tar could not pack $1. The release keeps the cache that it has."
    return 1
  fi
  echo "compiler cache: disk with the archive of $1: $(df -h "$2" | tail -n 1)"
  size="$(wc -c < "${file}.part" | tr -d ' ')"
  if [ "${size}" -ge "${ASSET_LIMIT}" ]; then
    echo "::warning::compiler cache: $1.tar has ${size} bytes, too large for a release asset. It is not kept."
    return 0
  fi
  if [ $((size * 10)) -ge $((CACHE_BYTES * 9)) ]; then
    echo "::warning::compiler cache: $1 has ${size} bytes, 90 % or more of its limit of ${CACHE_BYTES} bytes." \
      "sccache removes old objects above the limit, and a later build compiles them again."
  fi
  mv "${file}.part" "${file}"
  echo "compiler cache: packed $1.tar with ${size} bytes."
}

# Put each cache artifact of this run into a folder of its name. download-artifact does not do that for a single
# artifact. gh run download fails for a run with no cache artifact, so the run is asked first.
download() {  # dir
  local names
  names="$(gh api --paginate "repos/${GITHUB_REPOSITORY:?}/actions/runs/${GITHUB_RUN_ID:?}/artifacts" \
    --jq '.artifacts[].name | select(startswith("compiler-cache-"))')"
  [ -n "${names}" ] || return 0
  gh run download "${GITHUB_RUN_ID}" --repo "${GITHUB_REPOSITORY}" --pattern 'compiler-cache-*' --dir "$1"
}

# The folder has one folder for each artifact. Only the file of the artifact's own cell is taken from it.
publish() {  # dir
  local folder cell file failed=0 files=()
  shopt -s nullglob
  for folder in "$1"/compiler-cache-*/; do
    cell="${folder%/}"
    cell="${cell##*/compiler-cache-}"
    for file in "${folder}"*; do
      if [ "${file##*/}" = "${cell}.tar" ]; then
        files+=("${file}")
      else
        echo "::warning::compiler cache: the artifact of ${cell} holds ${file##*/}, which is not kept."
      fi
    done
  done
  shopt -u nullglob
  if [ "${#files[@]}" -eq 0 ]; then
    echo "compiler cache: no cache to keep."
    return 0
  fi
  if ! gh release view "${TAG}" --repo "${GITHUB_REPOSITORY:?}" > /dev/null 2>&1; then
    gh release create "${TAG}" --repo "${GITHUB_REPOSITORY}" --prerelease --latest=false --title "Compiler cache" \
      --notes "The compiler cache of the Linux engine pack builds. A build reads it and does not need it. Delete an asset to build that cell from nothing."
  fi
  for file in "${files[@]}"; do
    if gh release upload "${TAG}" "${file}" --repo "${GITHUB_REPOSITORY}" --clobber; then
      echo "compiler cache: kept ${file##*/}."
    else
      echo "::warning::compiler cache: the upload of ${file##*/} failed."
      failed=1
    fi
  done
  return "${failed}"
}

command="${1:-}"
[ "$#" -gt 0 ] && shift
case "${command}" in
  may-write) may_write "$@" ;;
  restore) restore "$@" ;;
  pack) pack "$@" ;;
  download) download "$@" ;;
  publish) publish "$@" ;;
  *) echo "usage: compiler_cache.sh may-write|restore|pack|download|publish" >&2; exit 2 ;;
esac
