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
  fake_in "$FAKES" "$@"
}

# fake_in DIR NAME [SCRIPT]: like `fake`, but put the fake in DIR (created if
# missing) instead of first on PATH, such as a version manager's folder:
#
#   fake_in "$HOME/.nvm/versions/node/v22.20.0/bin" node 'echo v22.20.0'
fake_in() {
  mkdir -p "$1"
  cat > "$1/$2" <<EOF
#!/bin/bash
printf '%s\n' "$2 \$*" >> "$CALLS/$2"
${3:-}
EOF
  chmod +x "$1/$2"
}

# hide NAME...: hide the system's own NAME commands, so that only fakes can
# provide them. The system folders stay on PATH for everything else, but
# through one folder of links to their commands, minus each NAME. Use it for
# commands the system may have, such as git everywhere and gh on GitHub's
# Ubuntu runner. Call it before appending anything to PATH; prepending is fine.
hide() {
  local system=$BATS_TEST_TMPDIR/system dir name
  if [ ! -d "$system" ]; then
    mkdir "$system"
    # In PATH order, so the first copy of a name wins, as on PATH.
    for dir in /usr/bin /bin /usr/sbin /sbin; do
      ln -s "$dir"/* "$system" 2>/dev/null || true
    done
    PATH=${PATH%:/usr/bin:/bin:/usr/sbin:/sbin}:$system
  fi
  for name in "$@"; do
    rm -f "$system/$name"
  done
}

# fake_homebrew: put a fake Homebrew first on PATH, laid out like the real
# one at $BREW_PREFIX (a sandbox folder): `brew` in $BREW_PREFIX/bin, and
# each installed formula in $BREW_PREFIX/Cellar/FORMULA/VERSION with its
# commands linked into $BREW_PREFIX/bin. It answers --version, --prefix and
# --cellar. `brew install FORMULA` and `brew upgrade FORMULA` replace FORMULA
# in the Cellar with its bottle (see `bottle`), and fail the way the real one
# does when FORMULA has none.
fake_homebrew() {
  BREW_PREFIX=$BATS_TEST_TMPDIR/homebrew
  mkdir -p "$BREW_PREFIX/Cellar" "$BATS_TEST_TMPDIR/bottles"
  fake_in "$BREW_PREFIX/bin" brew '
prefix=${0%/bin/brew}
pour() {
  local bottle version command
  for bottle in "${prefix%/*}/bottles/$1"/*; do :; done
  if [ ! -d "$bottle" ]; then
    echo "Error: No available formula with the name \"$1\"." >&2
    return 1
  fi
  version=${bottle##*/}
  rm -rf "$prefix/Cellar/$1"
  mkdir -p "$prefix/Cellar/$1"
  cp -R "$bottle" "$prefix/Cellar/$1/$version"
  for command in "$prefix/Cellar/$1/$version/bin"/*; do
    ln -sfn "../Cellar/$1/$version/bin/${command##*/}" "$prefix/bin/${command##*/}"
  done
}
case $1 in
  --version) echo "Homebrew 7.0.21" ;;
  --prefix) echo "$prefix" ;;
  --cellar) echo "$prefix/Cellar" ;;
  install | upgrade)
    shift
    for formula in "$@"; do pour "$formula" || exit 1; done
    ;;
esac'
  PATH=$BREW_PREFIX/bin:$PATH
}

# formula FORMULA VERSION NAME [SCRIPT]: FORMULA is installed in the fake
# Homebrew at VERSION and provides the command NAME, a fake running SCRIPT.
# Call it once per command the formula provides.
formula() {
  fake_in "$BREW_PREFIX/Cellar/$1/$2/bin" "$3" "${4:-}"
  ln -sfn "../Cellar/$1/$2/bin/$3" "$BREW_PREFIX/bin/$3"
}

# bottle FORMULA VERSION NAME [SCRIPT]: FORMULA at VERSION is available for
# the fake Homebrew to install or upgrade to, and provides the command NAME,
# a fake running SCRIPT. Call it once per command the formula provides.
bottle() {
  fake_in "$BATS_TEST_TMPDIR/bottles/$1/$2/bin" "$3" "${4:-}"
}

# brew_changes: print each recorded brew call that installed or upgraded
# something, leaving out calls that only asked brew a question.
brew_changes() {
  calls brew | while IFS= read -r call; do
    case $call in
      "brew install "* | "brew upgrade "*) echo "$call" ;;
    esac
  done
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
