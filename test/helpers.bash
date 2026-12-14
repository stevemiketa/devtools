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
# nvm, ~/bin, ...) is visible. Wherever devtools looks for a Homebrew that
# isn't on PATH, it looks in $BREW_PREFIX, a sandbox folder, instead of
# Homebrew's own prefixes (DEVTOOLS_HOMEBREW_PREFIXES). The login shell is
# zsh, whatever the developer's own is; a test sets SHELL to try another.
# Runs each test from a temporary folder.
setup_sandbox() {
  export HOME="$BATS_TEST_TMPDIR/home"
  export SHELL=/bin/zsh
  FAKES="$BATS_TEST_TMPDIR/fakes"
  CALLS="$BATS_TEST_TMPDIR/calls"
  BREW_PREFIX="$BATS_TEST_TMPDIR/homebrew"
  export DEVTOOLS_HOMEBREW_PREFIXES="$BREW_PREFIX"
  mkdir -p "$HOME" "$FAKES"
  export PATH="$FAKES:/usr/bin:/bin:/usr/sbin:/sbin"
  cd "$BATS_TEST_TMPDIR" || return
}

# fake NAME [SCRIPT]
#
# Put a fake NAME executable first on PATH. Every call is recorded in one
# call log shared by all fakes, $CALLS (see `calls`), then SCRIPT runs as the
# fake's body with the call's arguments in "$@". SCRIPT is bash; it scripts
# the output and exit status, and defaults to succeeding silently:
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
printf '%s\n' "$2 \$*" >> "$CALLS"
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
# does when FORMULA has none. `brew shellenv` prints what the real one prints
# for bash (Library/Homebrew/cmd/shellenv.sh): nothing when PATH already
# starts with Homebrew's bin and sbin, otherwise exports that put them first.
fake_homebrew() {
  lay_out_homebrew "$BREW_PREFIX"
  PATH=$BREW_PREFIX/bin:$PATH
}

# lay_out_homebrew PREFIX: lay out the fake Homebrew at PREFIX, a folder in
# $BATS_TEST_TMPDIR, without putting it on PATH.
lay_out_homebrew() {
  mkdir -p "$1/Cellar" "$BATS_TEST_TMPDIR/bottles"
  fake_in "$1/bin" brew '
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
  shellenv)
    [[ "$PATH:" != "$prefix/bin:$prefix/sbin:"* ]] || exit 0
    cat <<SHELLENV
export HOMEBREW_PREFIX="$prefix";
export HOMEBREW_CELLAR="$prefix/Cellar";
export HOMEBREW_REPOSITORY="$prefix/Homebrew";
export PATH="$prefix/bin:$prefix/sbin\${PATH+:\$PATH}";
export INFOPATH="$prefix/share/info:\${INFOPATH:-}";
SHELLENV
    ;;
esac'
}

# homebrew_installer: serve Homebrew's official installer for a fake curl
# (see `serve`). Run with bash, it installs the fake Homebrew (see
# fake_homebrew) at $BREW_PREFIX but leaves PATH alone, like the real one.
# Each run is recorded as a call of homebrew-installer (see `calls`), with
# the NONINTERACTIVE it ran with: the real one runs unattended when it's 1.
homebrew_installer() {
  local download=$BATS_TEST_TMPDIR/homebrew-download
  lay_out_homebrew "$download"
  serve https://raw.githubusercontent.com/Homebrew/install/HEAD/install.sh "
printf '%s\n' \"homebrew-installer NONINTERACTIVE=\${NONINTERACTIVE-}\" >> '$CALLS'
[ -e '$BREW_PREFIX' ] || mv '$download' '$BREW_PREFIX'"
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

# serve URL CONTENT: serve CONTENT at URL, for a fake curl to download as
# `curl -fsSL URL` does. Like the real one with -f, the fake curl fails on
# any URL that isn't served.
serve() {
  local file=$BATS_TEST_TMPDIR/web/${1#*://}
  mkdir -p "${file%/*}"
  printf '%s\n' "$2" >"$file"
  fake curl "web='$BATS_TEST_TMPDIR/web'"'
url=${!#}
if [ -f "$web/${url#*://}" ]; then
  cat "$web/${url#*://}"
else
  echo "curl: (22) The requested URL returned error: 404" >&2
  exit 22
fi'
}

# calls [NAME...]: print each recorded call of the fakes NAME..., or of every
# fake when no NAME is given, in the order they were made, one per line, as
# "NAME ARG...". Prints nothing when none was called.
calls() {
  local call name
  [ -f "$CALLS" ] || return 0
  while IFS= read -r call; do
    if [ $# -eq 0 ]; then
      printf '%s\n' "$call"
    fi
    for name in "$@"; do
      if [ "${call%% *}" = "$name" ]; then
        printf '%s\n' "$call"
      fi
    done
  done <"$CALLS"
}

# forget_calls: forget every call recorded so far, as before a re-run.
forget_calls() {
  rm -f "$CALLS"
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
