# Shared test harness. Every test file starts with:
#
#   load helpers.bash
#   setup() { setup_sandbox; }
#
# Tests run the real entry points (./install, the Tools in bin/) and only
# observe them from outside. The one seam is the process boundary: external
# commands are replaced by fakes on a temporary PATH, HOME is a temporary
# folder, and Target repos are temporary git repos.

bats_require_minimum_version 1.5.0

# The devtools clone under test.
# shellcheck disable=SC2034 # used by the test files
REPO=$(cd "$BATS_TEST_DIRNAME/.." && pwd -P)

# Point HOME at an empty temporary folder and PATH at the fakes folder plus
# the system folders, so nothing installed on the real machine (Homebrew,
# nvm, ~/bin, ...) is visible. The login shell is zsh, whatever the
# developer's own is; a test sets SHELL to try another. Runs each test from a
# temporary folder.
setup_sandbox() {
  export HOME="$BATS_TEST_TMPDIR/home"
  export SHELL=/bin/zsh
  FAKES="$BATS_TEST_TMPDIR/fakes"
  CALLS="$BATS_TEST_TMPDIR/calls"
  mkdir -p "$HOME" "$FAKES" "$CALLS"
  export PATH="$FAKES:/usr/bin:/bin:/usr/sbin:/sbin"
  cd "$BATS_TEST_TMPDIR" || return
}

# fake NAME [SCRIPT]
#
# Put a fake NAME executable first on PATH. Every call is recorded (see
# `calls`), then SCRIPT runs as the fake's body with the call's arguments in
# "$@". SCRIPT is bash; it scripts the output and exit status, and defaults
# to succeeding silently:
#
#   fake brew
#   fake brew 'exit 1'
#   fake node 'echo v22.20.0'
#   fake uname 'case $1 in -s) echo Linux ;; -m) echo x86_64 ;; esac'
#
# Take scripted output from the real command's documented output, never from
# what the code under test happens to parse.
fake() {
  cat > "$FAKES/$1" <<EOF
#!/bin/bash
printf '%s\n' "$1 \$*" >> "$CALLS/$1"
${2:-}
EOF
  chmod +x "$FAKES/$1"
}

# calls NAME: print each recorded call of the fake NAME, one per line, as
# "NAME ARG...". Prints nothing when it was never called.
calls() {
  if [ -f "$CALLS/$1" ]; then
    cat "$CALLS/$1"
  fi
}

# has_line TEXT: the last `run` printed TEXT as one whole line, among others.
# shellcheck disable=SC2154 # bats' `run` sets lines and output
has_line() {
  local line
  for line in "${lines[@]}"; do
    [ "$line" = "$1" ] && return 0
  done
  printf 'no line "%s" in:\n%s\n' "$1" "$output" >&2
  return 1
}

# git_repo DIR: create an empty git repository at DIR, such as a Target repo.
# Uses the system's real git (`command -p`), even when a test fakes git.
git_repo() {
  command -p git -c init.defaultBranch=main init -q "$1"
}
