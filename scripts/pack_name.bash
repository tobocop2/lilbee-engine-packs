# shellcheck shell=bash
# The name of the pack archive of a cell. scripts/plan.sh, pack.sh, publish.sh and manifest.sh source this file.
#
#   jq "${PACK_NAME_JQ}"' pack_name($engine; $pins)'    with the cell as the input
#
# The name is <engine>-<version>-<build>-<platform>-<backend>.tar.gz (.zip for Windows), as
# tools/wheel-build/pack_archive.py of lilbee writes it:
#   engine    the engine name of lilbee, from the table below
#   version   the PACK_VERSION pin (engine-pins.json of lilbee)
#   build     the build_number of the cell
#   platform  from the platform of the cell, else the PLATFORM pin of the engine
#   backend   the backend of the cell
# A new engine adds its name to the table. pack.sh fails when a recipe writes another name,
# so the rule cannot drift from the recipes without a red build.
# The dollar signs are jq variables (SC2016), and the scripts that source the file read the value (SC2034).
# shellcheck disable=SC2016,SC2034
PACK_NAME_JQ='
def pack_name($engine; $pins):
  ({llama: "llama.cpp", mistralrs: "mistral.rs", tei: "tei", ik: "ik_llama.cpp", mlx: "mlx",
    ovms: "ovms", lemonade: "lemonade"}[$engine]
    // error("the engine \($engine) has no pack name in scripts/pack_name.bash")) as $name
  | ($pins.PACK_VERSION // error("the engine \($engine) has no PACK_VERSION pin")) as $version
  | (.build_number // error("the cell \(.cell) of \($engine) has no build_number")) as $build
  | (.backend // error("the cell \(.cell) of \($engine) has no backend")) as $backend
  | (.platform // $pins.PLATFORM // error("the cell \(.cell) of \($engine) has no platform")) as $tag
  | (if ($tag | test("^manylinux_[0-9]+_[0-9]+_x86_64$")) then "linux-x86_64"
     elif ($tag | test("^macosx_[0-9]+_[0-9]+_arm64$")) then "macos-arm64"
     elif $tag == "win_amd64" then "windows-x86_64"
     else error("the cell \(.cell) of \($engine) has the unknown platform \($tag)")
     end) as $platform
  | "\($name)-\($version)-\($build)-\($platform)-\($backend)."
    + (if $platform == "windows-x86_64" then "zip" else "tar.gz" end);
'

# The tag of the release of a batch.
release_tag() {  # [suffix]
  echo "engine-packs-$(date -u +%Y%m%d)${1:+-$1}"
}

# Print the path of each engine pack archive of a folder, one per line. A folder that does not exist has none.
pack_files() {  # folder
  local file
  for file in "$1"/*.tar.gz "$1"/*.zip; do
    [ -e "${file}" ] || continue
    case "${file##*/}" in
      llama.cpp-* | ik_llama.cpp-* | mistral.rs-* | tei-* | mlx-* | ovms-* | lemonade-*) printf '%s\n' "${file}" ;;
    esac
  done
}
