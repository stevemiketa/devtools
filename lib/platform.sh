# shellcheck shell=bash
# The platforms devtools runs on, told apart in this one place. Needs
# lib/messages.sh.

# platform: print the platform this runs on:
#
#   macos        macOS, on Apple Silicon or Intel
#   apt-get      Linux with apt-get, such as Debian and Ubuntu
#   dnf          Linux with dnf, such as Fedora and RHEL
#   unsupported  any other Linux distro, or any other operating system
platform() {
  case $(uname -s) in
    Darwin) echo macos ;;
    Linux)
      if command -v apt-get >/dev/null; then
        echo apt-get
      elif command -v dnf >/dev/null; then
        echo dnf
      else
        echo unsupported
      fi
      ;;
    *) echo unsupported ;;
  esac
}

# ensure_supported_platform: stop the Tool, through die, when the platform
# is unsupported.
ensure_supported_platform() {
  local os supported="${0##*/} runs only on macOS, and on Linux with apt-get or dnf."
  [ "$(platform)" = unsupported ] || return 0
  os=$(uname -s)
  case $os in
    Linux) die "a Linux distro without apt-get or dnf is unsupported. $supported" ;;
    *) die "$os is unsupported. $supported" ;;
  esac
}
