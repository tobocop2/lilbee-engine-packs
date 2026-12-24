# shellcheck shell=bash
# What differs between computers: the system name of a platform and the sha256 tool. Source this file.

# The system and machine of this computer, in the words of the pack messages.
this_host() {
  case "$(uname -s)" in
    Linux) echo "Linux $(uname -m)" ;;
    Darwin) echo "macOS $(uname -m)" ;;
    MINGW* | MSYS* | CYGWIN*) echo "Windows $(uname -m)" ;;
    *) echo "$(uname -s) $(uname -m)" ;;
  esac
}

# The computer that builds a platform. Fails for a platform that no computer builds.
host_for_platform() {  # platform
  case "$1" in
    manylinux_*_x86_64) echo "Linux x86_64" ;;
    macosx_*_arm64) echo "macOS arm64" ;;
    win_amd64) echo "Windows x86_64" ;;
    *) return 1 ;;
  esac
}

# "<digest>  <file>" for each file, as sha256sum writes it. macOS has shasum and no sha256sum.
sha256_lines() {  # file...
  if command -v sha256sum > /dev/null; then
    sha256sum -- "$@"
  else
    shasum -a 256 -- "$@"
  fi
}
