#!/usr/bin/env bash
# Keep the compiler cache of a Linux pack build between runs, as one tar file per cell on the prerelease
# compiler-cache of GITHUB_REPOSITORY:
#
#   bash scripts/compiler_cache.sh may-write <ref> <lilbee-commit>   print "true" or "false"
#   bash scripts/compiler_cache.sh restore <cell>                    set SCCACHE_DIR for the build
#   bash scripts/compiler_cache.sh pack <cell> <out-dir>             write <out-dir>/<cell>.tar from SCCACHE_DIR
#   bash scripts/compiler_cache.sh publish <dir>                     upload each <dir>/*.tar
#
# A recipe of lilbee turns sccache on when SCCACHE_DIR is set. sccache keys each object on its source, arguments and
# compiler, so an object of another commit or build image is not reused. A missing or broken cache gives an empty
# folder, and the build compiles every object. Only a run that may-write allows uploads to the release.

set -euo pipefail

TAG=compiler-cache
# A release asset must be smaller than 2 GiB. sccache removes its oldest objects above this size.
CACHE_SIZE=2000M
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
    echo "SCCACHE_CACHE_SIZE=${CACHE_SIZE}"
  } >> "${GITHUB_ENV:?}"
}

pack() {  # cell out-dir
  local file="$2/$1.tar" size
  if [ -z "$(find "${SCCACHE_DIR:?}" -type f | head -n 1)" ]; then
    echo "compiler cache: the build of $1 left no object, so there is nothing to keep."
    return 0
  fi
  mkdir -p "$2"
  tar -cf "${file}" -C "${SCCACHE_DIR}" .
  size="$(wc -c < "${file}" | tr -d ' ')"
  if [ "${size}" -ge "${ASSET_LIMIT}" ]; then
    mv "${file}" "${file}.too-large"
    echo "::warning::compiler cache: $1.tar has ${size} bytes, too large for a release asset. It is not kept."
    return 0
  fi
  echo "compiler cache: packed $1.tar with ${size} bytes."
}

publish() {  # dir
  local file failed=0
  shopt -s nullglob
  local files=("$1"/*.tar)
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
  publish) publish "$@" ;;
  *) echo "usage: compiler_cache.sh may-write|restore|pack|publish" >&2; exit 2 ;;
esac
