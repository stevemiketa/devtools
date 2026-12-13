# shellcheck shell=bash
# Messages shared by every Tool. Each line starts with the Tool's name.

# info MESSAGE: report progress on stdout.
info() {
  printf '%s: %s\n' "${0##*/}" "$*"
}

# warn MESSAGE: report something left alone on stderr, and carry on.
warn() {
  printf '%s: warning: %s\n' "${0##*/}" "$*" >&2
}

# die MESSAGE: report a failure on stderr and exit non-zero.
die() {
  printf '%s: %s\n' "${0##*/}" "$*" >&2
  exit 1
}
