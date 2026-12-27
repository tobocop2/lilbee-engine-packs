# shellcheck shell=bash
# What make release and make publish share: the checks before any work, and the lilbee tree that they read.
# Source this file.

fail() {  # message
  echo "packs: $1" >&2
  exit 1
}

require_commands() {  # command...
  local name missing=""
  for name in "$@"; do
    command -v "${name}" > /dev/null || missing="${missing} ${name}"
  done
  [ -z "${missing}" ] || fail "install these tools first:${missing}"
}

# gh is logged in and may create releases in the repository.
require_write_access() {  # repository
  gh auth status > /dev/null 2>&1 || fail "gh has no login. Run: gh auth login"
  local permission
  permission="$(gh repo view "$1" --json viewerPermission --jq .viewerPermission | tr -d '\r')" \
    || fail "gh cannot read the repository $1."
  case "${permission}" in
    ADMIN | MAINTAIN | WRITE) ;;
    *) fail "your gh login has no write access to $1 (permission: ${permission:-none})." ;;
  esac
}

# The recipes and manifest.sh compare each pack with the digest that "gh release view --json assets" lists, and
# an old gh lists none. The latest release of the repository shows it; a repository with no release passes.
require_asset_digests() {  # repository
  local digest errors
  errors="$(mktemp)"
  if ! digest="$(gh release view --repo "$1" --json assets \
    --jq 'if (.assets | length) == 0 then "none" else (.assets[0].digest // "") end' 2> "${errors}" | tr -d '\r')"; then
    grep -q "release not found" "${errors}" && return 0
    fail "the latest release of $1 cannot be read: $(cat "${errors}")"
  fi
  [ -n "${digest}" ] || fail "your gh does not list the digest of a release asset. Install a newer gh: https://cli.github.com"
}

# Set LILBEE_TAG, LILBEE_COMMIT and LILBEE_FETCH_REF from LILBEE_REF_INPUT (main unless set).
load_lilbee_ref() {  # root
  local ref
  ref="$(bash "$1/scripts/lilbee_ref.sh")"
  LILBEE_TAG="$(sed -n 's/^tag=//p' <<< "${ref}")"
  LILBEE_COMMIT="$(sed -n 's/^commit=//p' <<< "${ref}")"
  LILBEE_FETCH_REF="$(sed -n 's/^ref=//p' <<< "${ref}")"
}

# Print a clean lilbee tree at LILBEE_COMMIT: LILBEE_DIR, else .work/lilbee-<commit>, fetched once.
# Call load_lilbee_ref first. No pack is built in this tree: each build gets its own (scripts/pack.sh).
lilbee_tree() {  # root
  local tree="${LILBEE_DIR:-$1/.work/lilbee-${LILBEE_COMMIT}}" fetching
  if [ -z "${LILBEE_DIR:-}" ] && [ ! -d "${tree}" ]; then
    mkdir -p "$1/.work"
    fetching="$(mktemp -d "$1/.work/fetch.XXXXXX")"
    git init --quiet "${fetching}" >&2
    git -C "${fetching}" fetch --quiet --depth 1 "${LILBEE_REPO:-https://github.com/tobocop2/lilbee}" "${LILBEE_FETCH_REF}" >&2
    git -C "${fetching}" checkout --quiet FETCH_HEAD >&2
    mv "${fetching}" "${tree}"
  fi
  [ "$(git -C "${tree}" rev-parse HEAD)" = "${LILBEE_COMMIT}" ] \
    || fail "${tree} is not at commit ${LILBEE_COMMIT} of the lilbee tag ${LILBEE_TAG}."
  [ -z "$(git -C "${tree}" status --porcelain)" ] || fail "${tree} has changed files. Use a fresh checkout."
  (cd "${tree}" && pwd)
}

# A pack of LILBEE_COMMIT, with the digest that its build wrote. Source host.bash too.
built_pack() {  # folder archive
  local want got
  [ -f "$1/$2" ] && [ -f "$1/$2.sha256" ] && [ -f "$1/$2.lilbee-commit" ] || return 1
  [ "$(tr -d '\r' < "$1/$2.lilbee-commit")" = "${LILBEE_COMMIT}" ] || return 1
  read -r want _ < "$1/$2.sha256"
  got="$(sha256_lines "$1/$2")"
  [ "${got%% *}" = "${want}" ]
}

python_312_present() {
  local name
  for name in python python3.12 python3; do
    command -v "${name}" > /dev/null || continue
    [ "$("${name}" -c 'import sys; print("%d.%d" % sys.version_info[:2])' 2> /dev/null | tr -d '\r')" != 3.12 ] || return 0
  done
  return 1
}

# Print what the build of one cell needs and this computer lacks, as words that a user can act on.
# The list follows the tool checks and the headers of the recipes in tools/wheel-build of lilbee.
missing_for_cell() {  # engine backend host lilbee-tree
  local engine="$1" backend="$2" host="$3" tree="$4" name uv_want uv_have
  local commands="git gh jq yq"
  case "${engine}:${host%% *}" in
    llama:Linux | ik:Linux) commands="${commands} docker objdump" ;;
    llama:*) commands="${commands} cmake" ;;
    tei:Linux) commands="${commands} docker qemu-x86_64-static" ;;
    tei:*) commands="${commands} rustup xcodebuild" ;;
    mistralrs:*) commands="${commands} cargo curl tar" ;;
    mlx:*) commands="${commands} uv curl zstd" ;;
    lemonade:*) commands="${commands} curl" ;;
  esac
  case "${engine}:${host%% *}" in
    llama:Linux | ovms:Linux) commands="${commands} ldd" ;;
    lemonade:Linux) commands="${commands} ldd apt-get dpkg" ;;
  esac
  if [ "${engine}:${host%% *}:${backend}" = llama:Windows:cuda ]; then commands="${commands} nvcc"; fi
  for name in ${commands}; do
    command -v "${name}" > /dev/null || echo "${name}"
  done
  python_312_present || echo "Python 3.12"
  case " ${commands} " in
    *" docker "*) ! command -v docker > /dev/null || docker info > /dev/null 2>&1 || echo "a running Docker daemon" ;;
    *" xcodebuild "*) ! command -v xcodebuild > /dev/null || xcodebuild -version > /dev/null 2>&1 || echo "the full Xcode" ;;
  esac
  # These recipes copy the runtime files of a Visual Studio install (bundle_windows_runtime.sh).
  case "${engine}:${host%% *}" in
    llama:Windows | mistralrs:Windows | ovms:Windows)
      [ -n "${VCToolsRedistDir:-}" ] \
        || [ -f "${VSWHERE:-/c/Program Files (x86)/Microsoft Visual Studio/Installer/vswhere.exe}" ] \
        || echo "Visual Studio with the C++ tools" ;;
  esac
  if [ "${engine}:${host%% *}:${backend}" = llama:Windows:vulkan ] && [ -z "${VULKAN_SDK:-}" ]; then
    echo "the Vulkan SDK (VULKAN_SDK)"
  fi
  if [ "${engine}" = mlx ] && command -v uv > /dev/null; then
    # shellcheck disable=SC1091 # the pin file of the tree; the build runs the code of that tree anyway.
    uv_want="$(. "${tree}/engines/mlx.env" && printf '%s' "${MLX_UV_VERSION:-}" | tr -d '\r')"
    uv_have="$(uv --version | awk '{print $2}')"
    [ -z "${uv_want}" ] || [ "${uv_have}" = "${uv_want}" ] || echo "uv ${uv_want} (the PATH has ${uv_have})"
  fi
}
