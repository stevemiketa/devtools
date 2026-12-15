# shellcheck shell=bash
# Messages and questions shared by every Tool. Each line starts with the
# Tool's name.

# info MESSAGE: report progress on stdout.
info() {
  printf '%s: %s\n' "${0##*/}" "$*"
}

# warn MESSAGE: report something left alone on stderr, and carry on.
warn() {
  printf '%s: warning: %s\n' "${0##*/}" "$*" >&2
}

# die MESSAGE...: report a failure on stderr, one line per MESSAGE, such as a
# Tool's usage lines, and exit non-zero.
die() {
  local message
  for message in "$@"; do
    printf '%s: %s\n' "${0##*/}" "$message" >&2
  done
  exit 1
}

# ask QUESTION: ask a yes/no question on stderr; succeed when the answer is yes.
# Echoes the answer when it doesn't come from a terminal, to keep logs readable.
ask() {
  local answer=""
  printf '%s: %s [y/N] ' "${0##*/}" "$1" >&2
  read -r answer || true
  [ -t 0 ] || printf '%s\n' "$answer" >&2
  case $answer in
    [yY] | [yY][eE][sS]) return 0 ;;
    *) return 1 ;;
  esac
}
