# Shared test harness. Every test file starts with:
#
#   load helpers.bash
#   setup() { setup_sandbox; }
#
# Tests run the real entry points (./install, ./check, the Tools in bin/)
# and only observe them from outside. The main seam is the process boundary:
# external commands are replaced by fakes on a temporary PATH, HOME is a
# temporary folder, and Target repos are temporary git repos.
#
# The one other seam is DEVTOOLS_HOMEBREW_PREFIXES (see setup_sandbox).
# Homebrew's installer puts brew in fixed folders, such as /opt/homebrew,
# which can't be faked through PATH, so devtools looks wherever this says
# instead.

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
# XDG_STATE_HOME would point outside the sandbox, and colour settings change
# what the skills CLI prints, so they're unset. Runs each test from a
# temporary folder.
setup_sandbox() {
  export HOME="$BATS_TEST_TMPDIR/home"
  export SHELL=/bin/zsh
  unset XDG_STATE_HOME CI FORCE_COLOR NO_COLOR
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

# homebrew_installer [SCRIPT]: serve Homebrew's official installer for a
# fake curl (see `serve`). Run with bash, it installs the fake Homebrew (see
# fake_homebrew) at $BREW_PREFIX but leaves PATH alone, like the real one.
# Each run is recorded as a call of homebrew-installer (see `calls`), with
# the NONINTERACTIVE it ran with: the real one runs unattended when it's 1.
# SCRIPT, bash, runs as part of the installer, for what else it installs,
# such as the Command Line Tools on macOS.
homebrew_installer() {
  local download=$BATS_TEST_TMPDIR/homebrew-download
  lay_out_homebrew "$download"
  serve https://raw.githubusercontent.com/Homebrew/install/HEAD/install.sh "
printf '%s\n' \"homebrew-installer NONINTERACTIVE=\${NONINTERACTIVE-}\" >> '$CALLS'
${1:-}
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

# publishes SOURCE NAME...: the Skill source SOURCE, a GitHub owner/repo,
# publishes the skills NAME..., each a folder holding a SKILL.md, in a fake
# GitHub that the fake skills CLI (see npx_runs_skills) reads.
publishes() {
  local name
  for name in "${@:2}"; do
    mkdir -p "$BATS_TEST_TMPDIR/github/$1/skills/$name"
    printf -- '---\nname: %s\ndescription: The %s skill.\n---\n' "$name" "$name" \
      >"$BATS_TEST_TMPDIR/github/$1/skills/$name/SKILL.md"
  done
}

# in_store SOURCE NAME...: SOURCE publishes the skills NAME..., and the Skill
# store already holds them, Installed from SOURCE by the skills CLI.
in_store() {
  publishes "$@"
  "$(skills_cli)" --yes skills@1.10.1 add "$1" -g -a codex --skill "${@:2}" -y >/dev/null
}

# offline [--after-listing]: the fake GitHub can't be reached, so the skills
# CLI can't clone a Skill source to list or Install its skills. With
# --after-listing, it goes offline only once a source has been listed.
offline() {
  if [ "${1:-}" = --after-listing ]; then
    touch "$BATS_TEST_TMPDIR/offline-after-listing"
  else
    touch "$BATS_TEST_TMPDIR/offline"
  fi
}

# online: the fake GitHub can be reached again.
online() {
  rm -f "$BATS_TEST_TMPDIR/offline" "$BATS_TEST_TMPDIR/offline-after-listing"
}

# npx_runs_skills: the script for a fake npx (see `fake`) that runs
# `npx --yes skills@1.10.1 add ...` with the fake skills CLI:
#
#   fake npx "$(npx_runs_skills)"
npx_runs_skills() {
  printf 'exec %q "$@"\n' "$(skills_cli)"
}

# skills_cli: create the fake skills CLI if it isn't there yet, and print its
# path. It takes npx's arguments, `--yes skills@1.10.1 add SOURCE ...`, and
# fails on anything else. Like skills@1.10.1, it clones SOURCE from the fake
# GitHub (see `publishes` and `offline`), then either lists its skills
# (--list) or Installs the named ones into the Skill store at
# ~/.agents/skills (-g -a codex --skill NAME... -y), overwriting any already
# there, and records each one's source in its global lock. Its output and lock
# follow skills@1.10.1's, captured in a sandbox HOME.
skills_cli() {
  local cli=$BATS_TEST_TMPDIR/skills-cli
  if [ ! -f "$cli" ]; then
    cat >"$cli" <<'EOF'
#!/bin/bash
sandbox=${0%/*}
case "$1 $2 $3" in
  "--yes skills@1.10.1 add") shift 3 ;;
  *) echo "fake npx: unexpected call: npx $*" >&2; exit 1 ;;
esac
repo=$1 list="" global="" agent="" yes="" skills=""
shift
while [ $# -gt 0 ]; do
  case $1 in
    --list) list=1 ;;
    -g) global=1 ;;
    -a) agent=$2; shift ;;
    --skill)
      # A list option: it takes every word up to the next option.
      while [ $# -gt 1 ] && [ "${2#-}" = "$2" ]; do skills="$skills $2"; shift; done
      ;;
    -y) yes=1 ;;
    *) echo "fake skills: unexpected argument: $1" >&2; exit 1 ;;
  esac
  shift
done

# Colours, as the CLI picks them when stdout isn't a terminal: skill names
# when CI or FORCE_COLOR is set and NO_COLOR isn't; its own glyphs whenever
# FORCE_COLOR is set.
bar='│' on='' off=''
if [ -z "$NO_COLOR" ] && [ -n "$CI$FORCE_COLOR" ]; then on=$'\033[36m' off=$'\033[39m'; fi
if [ -n "$FORCE_COLOR" ]; then bar=$'\033[90m│\033[39m'; fi

printf '\n┌   skills \n%s\n\033[?25l%s\n' "$bar" "$bar"
printf '◇  Source: https://github.com/%s.git\n\033[?25h\033[?25l%s\n' "$repo" "$bar"
if [ -e "$sandbox/offline" ] || [ ! -d "$sandbox/github/$repo" ]; then
  printf '■  Failed to clone repository\n%s  Failed to clone https://github.com/%s.git\n%s\n└  Installation failed\n\n' "$bar" "$repo" "$bar"
  exit 1
fi
published=$sandbox/github/$repo/skills
printf '◒  Cloning repository…\033[1G\033[J◇  Repository cloned\n\033[?25h\n%s\n' "$bar"

if [ -n "$list" ]; then
  printf '◇  Available Skills\nGeneral\n'
  for dir in "$published"/*/; do
    name=${dir%/} && name=${name##*/}
    printf '%s\n%s    %s%s%s\n%s\n%s      The %s skill.\n' "$bar" "$bar" "$on" "$name" "$off" "$bar" "$bar" "$name"
  done
  printf '\n%s\n└  Use --skill <name> to install specific skills\n\n' "$bar"
  if [ -e "$sandbox/offline-after-listing" ]; then
    mv "$sandbox/offline-after-listing" "$sandbox/offline"
  fi
  exit 0
fi

if [ -z "$global" ] || [ "$agent" != codex ] || [ -z "$yes" ]; then
  echo "fake skills: only add SOURCE -g -a codex --skill NAME... -y is faked" >&2
  exit 1
fi
store=$HOME/.agents/skills
if [ -n "$XDG_STATE_HOME" ]; then
  lock=$XDG_STATE_HOME/skills/.skill-lock.json
else
  lock=$HOME/.agents/.skill-lock.json
fi
# The lock's entries, one file each, so that the lock can be written whole.
entries=$sandbox/lock-entries$lock
[ -f "$lock" ] || rm -rf "$entries"
mkdir -p "$store" "$entries" "${lock%/*}"
installed=""
for name in $skills; do
  # Names the source doesn't publish are ignored.
  [ -d "$published/$name" ] || continue
  rm -rf "${store:?}/$name"
  cp -R "$published/$name" "$store/$name"
  printf '    "%s": {\n      "commit": "dc4eb4d7e5e8c7a6720fb10d7823984ad11b49bf",\n      "installedAt": "2026-12-13T22:19:22.993Z",\n      "skillFolderHash": "00b896d811adffad747c7ca30078d909d60c7f93",\n      "skillPath": "skills/%s/SKILL.md",\n      "source": "%s",\n      "sourceType": "github",\n      "sourceUrl": "https://github.com/%s.git",\n      "updatedAt": "2026-12-13T22:19:22.993Z"\n    }' \
    "$name" "$name" "$repo" "$repo" >"$entries/$name"
  installed="$installed $name"
done
if [ -z "$installed" ]; then
  printf '■  [SKILLS_NO_MATCHING_SKILLS] No matching skills found for:%s\n' "$skills"
  exit 1
fi
{
  printf '{\n  "dismissed": {},\n  "skills": {\n'
  separator=""
  for entry in "$entries"/*; do
    printf '%s' "$separator"
    cat "$entry"
    separator=$',\n'
  done
  printf '\n  },\n  "version": 3\n}\n'
} >"$lock"
printf '◇  Installation complete\n%s\n' "$bar"
for name in $installed; do
  printf '%s  ✓ %s (copied)\n%s    → ~/.agents/skills/%s\n' "$bar" "$name" "$bar" "$name"
done
printf '%s\n└  Done!  Review skills before use; they run with full agent permissions.\n\n' "$bar"
EOF
    chmod +x "$cli"
  fi
  printf '%s\n' "$cli"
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
