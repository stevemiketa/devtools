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

# The developer's own Node, found before the sandbox hides it. The fake node
# (see node_script) runs Node scripts with it, such as lib/evaluation.mjs.
REAL_NODE=$(command -v node || true)

# Point HOME at an empty temporary folder and PATH at the fakes folder plus
# the system folders, so nothing installed on the real machine (Homebrew,
# nvm, ~/bin, ...) is visible. Wherever devtools looks for a Homebrew that
# isn't on PATH, it looks in $BREW_PREFIX, a sandbox folder, instead of
# Homebrew's own prefixes (DEVTOOLS_HOMEBREW_PREFIXES). The login shell is
# zsh, whatever the developer's own is; a test sets SHELL to try another.
# The XDG and uv folder settings would point outside the sandbox, so they're
# unset, and so is CI, which ./check acts on. TMPDIR is an empty sandbox
# folder, so a test can see what a Tool leaves behind there. Runs each test
# from a temporary folder.
setup_sandbox() {
  export HOME="$BATS_TEST_TMPDIR/home"
  export SHELL=/bin/zsh
  unset XDG_STATE_HOME XDG_BIN_HOME XDG_DATA_HOME UV_INSTALL_DIR UV_TOOL_BIN_DIR CI
  export TMPDIR="$BATS_TEST_TMPDIR/tmp"
  FAKES="$BATS_TEST_TMPDIR/fakes"
  CALLS="$BATS_TEST_TMPDIR/calls"
  BREW_PREFIX="$BATS_TEST_TMPDIR/homebrew"
  export DEVTOOLS_HOMEBREW_PREFIXES="$BREW_PREFIX"
  mkdir -p "$HOME" "$FAKES" "$TMPDIR"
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

# publishes SOURCE NAME...: the source SOURCE, a GitHub owner/repo,
# publishes the skills NAME..., each a folder holding a SKILL.md, in a fake
# GitHub that the fake skills package (see npm_script) and the fake git (see
# git_script) read. Like a push, it moves SOURCE's default branch to a new
# commit (see commit_of).
publishes() {
  local repo=$BATS_TEST_TMPDIR/github/$1 name
  for name in "${@:2}"; do
    mkdir -p "$repo/skills/$name"
    printf -- '---\nname: %s\ndescription: The %s skill.\n---\n' "$name" "$name" \
      >"$repo/skills/$name/SKILL.md"
  done
  pushed "$1"
}

# pushed SOURCE: SOURCE's default branch moves to a new commit, as after a
# push of whatever a test changed in the fake GitHub's copy of it.
pushed() {
  local repo=$BATS_TEST_TMPDIR/github/$1 pushes=1
  mkdir -p "$repo/.git"
  [ ! -f "$repo/.git/pushes" ] || pushes=$(($(cat "$repo/.git/pushes") + 1))
  echo "$pushes" >"$repo/.git/pushes"
  printf 'push %s of %s' "$pushes" "$1" | command -p git hash-object --stdin >"$repo/.git/HEAD"
}

# commit_of SOURCE: print the full SHA of the commit at the tip of SOURCE's
# default branch in the fake GitHub.
commit_of() {
  cat "$BATS_TEST_TMPDIR/github/$1/.git/HEAD"
}

# in_store SOURCE NAME...: SOURCE publishes the skills NAME..., and the Skill
# store already holds them, put there by `npx skills add SOURCE -g -a codex
# --skill NAME...`, around devtools-skill: each skill's folder is in
# ~/.agents/skills, and the skills CLI's global lock records it at SOURCE's
# commit now, but not pinned to it. The lock is written as skills@1.10.1
# writes it, with JSON.stringify, every object's keys sorted and indented by
# two spaces, in $XDG_STATE_HOME/skills/.skill-lock.json when XDG_STATE_HOME
# is set, and in ~/.agents/.skill-lock.json otherwise.
in_store() {
  local name lock=$HOME/.agents/.skill-lock.json
  [ -z "${XDG_STATE_HOME:-}" ] || lock=$XDG_STATE_HOME/skills/.skill-lock.json
  publishes "$@"
  mkdir -p "$HOME/.agents/skills" "${lock%/*}"
  for name in "${@:2}"; do
    rm -rf "${HOME:?}/.agents/skills/$name"
    cp -R "$BATS_TEST_TMPDIR/github/$1/skills/$name" "$HOME/.agents/skills/$name"
  done
  "$REAL_NODE" -e '
    const fs = require("fs");
    const [lock, source, commit, ...names] = process.argv.slice(1);
    const json = fs.existsSync(lock) ? JSON.parse(fs.readFileSync(lock, "utf8")) : { dismissed: {}, skills: {}, version: 3 };
    for (const name of names) {
      json.skills[name] = {
        commit,
        installedAt: "2026-12-13T22:19:22.993Z",
        skillFolderHash: "00b896d811adffad747c7ca30078d909d60c7f93",
        skillPath: `skills/${name}/SKILL.md`,
        source,
        sourceType: "github",
        sourceUrl: `https://github.com/${source}.git`,
        updatedAt: "2026-12-13T22:19:22.993Z",
      };
    }
    const sorted = (value) =>
      value === null || typeof value !== "object" || Array.isArray(value)
        ? value
        : Object.fromEntries(Object.keys(value).sort().map((key) => [key, sorted(value[key])]));
    fs.writeFileSync(lock, `${JSON.stringify(sorted(json), null, 2)}\n`);' \
    "$lock" "$1" "$(commit_of "$1")" "${@:2}"
}

# offline: the fake GitHub can't be reached, so git ls-remote, npm and the
# skills package's fetch all fail.
offline() {
  touch "$BATS_TEST_TMPDIR/offline"
}

# online: the fake GitHub can be reached again.
online() {
  rm -f "$BATS_TEST_TMPDIR/offline"
}

# Fakes for devtools-skill ------------------------------------------------------
#
# devtools-skill pins a source with git, fetches and Installs it with
# the skills package's JS API (installed with npm, run by Node through
# lib/evaluation.mjs), and Evaluates each skill with SkillSpector (installed
# with uv). Each is faked at the process boundary by a script below, for
# `fake`, `fake_in`, `formula` or `bottle`:
#
#   formula git 2.54.0 git "$(git_script)"
#   formula node 26.4.0 node "$(node_script)"
#   formula node 26.4.0 npm "$(npm_script)"
#   fake_in "$HOME/.local/bin" uv "$(uv_script)"
#   fake_in "$HOME/.local/bin" skillspector "$(skillspector_script 2.13.8)"
#
# The real lib/evaluation.mjs runs, under the real Node, against a fake
# skills package (test/fakes/skills) that fetches from the fake GitHub (see
# `publishes`). SkillSpector's reports are scripted per skill, with and
# without a baseline of Accepted findings (see skillspector_reports,
# skillspector_reports_with_baseline, skillspector_fails and
# while_scanning), and a skill with none scripted gets a clean one.

# git_script: the script for a fake git 2.54.0. `git ls-remote URL HEAD`
# answers from the fake GitHub, as the real one answers from GitHub on a
# machine with no git credentials: a missing repo makes it prompt for a
# username, unless GIT_TERMINAL_PROMPT=0. Everything else runs the system's
# real git (`command -p`, as git_repo does), so that a Tool can work on a
# Target repo.
git_script() {
  printf 'sandbox=%q\n' "$BATS_TEST_TMPDIR"
  cat <<'EOF'
case $1 in
  --version) echo "git version 2.54.0" ;;
  ls-remote)
    if [ $# -ne 3 ] || [ "$3" != HEAD ]; then
      echo "fake git: only ls-remote URL HEAD is faked" >&2
      exit 1
    fi
    url=$2 repo=""
    # GitHub matches owner/repo without regard to case.
    want=$(printf '%s' "${url#https://github.com/}" | tr '[:upper:]' '[:lower:]')
    want=${want%.git}
    for dir in "$sandbox/github"/*/*; do
      have=$(printf '%s' "${dir#"$sandbox/github/"}" | tr '[:upper:]' '[:lower:]')
      [ "$have" != "$want" ] || repo=$dir
    done
    if [ -e "$sandbox/offline" ]; then
      echo "fatal: unable to access '$url/': Could not resolve host: github.com" >&2
      exit 128
    elif [ -z "$repo" ] && [ "${GIT_TERMINAL_PROMPT:-}" = 0 ]; then
      echo "fatal: could not read Username for 'https://github.com': terminal prompts disabled" >&2
      exit 128
    elif [ -z "$repo" ]; then
      # The real one asks on the terminal, and fails without one.
      printf "Username for 'https://github.com': " >&2
      echo "fatal: could not read Username for 'https://github.com': Device not configured" >&2
      exit 128
    fi
    printf '%s\tHEAD\n' "$(cat "$repo/.git/HEAD")"
    ;;
  *) command -p git "$@" ;;
esac
EOF
}

# node_script [VERSION]: the script for a fake node at VERSION, 26.4.0 by
# default, which runs everything but --version with the developer's real
# Node (see REAL_NODE).
node_script() {
  printf 'node=%q\nversion=%q\n' "$REAL_NODE" "${1:-26.4.0}"
  cat <<'EOF'
case $1 in
  --version) echo "v$version" ;;
  *)
    if [ -z "$node" ]; then
      echo "fake node: the tests run Node scripts with the real Node, and none is on PATH" >&2
      exit 1
    fi
    exec "$node" "$@"
    ;;
esac
EOF
}

# npm_script: the script for a fake npm. Like `npm install --prefix DIR
# [--save-exact] [--ignore-scripts] [--no-audit] [--no-fund]
# [--no-update-notifier] skills@1.10.1`, it installs the skills package into
# DIR/node_modules/skills, but the fake one (test/fakes/skills), and adds it
# to DIR/package.json: exactly, with --save-exact, or else as ^1.10.1. It
# fails as npm does for any other version, or while offline.
npm_script() {
  printf 'package=%q\nsandbox=%q\ncalls=%q\n' "$REPO/test/fakes/skills" "$BATS_TEST_TMPDIR" "$CALLS"
  cat <<'EOF'
if [ "${1:-}" != install ]; then
  echo "fake npm: only npm install is faked" >&2
  exit 1
fi
shift
prefix=$PWD range=^ spec=""
while [ $# -gt 0 ]; do
  case $1 in
    --prefix) prefix=$2 && shift ;;
    --save-exact) range="" ;;
    --ignore-scripts | --no-audit | --no-fund | --no-update-notifier) ;;
    -*) echo "fake npm: unexpected option $1" >&2 && exit 1 ;;
    *) spec=$1 ;;
  esac
  shift
done
if [ -e "$sandbox/offline" ]; then
  printf '%s\n' "npm error code ENOTFOUND" "npm error syscall getaddrinfo" "npm error errno ENOTFOUND" \
    "npm error network request to https://registry.npmjs.org/skills failed, reason: getaddrinfo ENOTFOUND registry.npmjs.org" >&2
  exit 1
elif [ "$spec" != skills@1.10.1 ]; then
  printf '%s\n' "npm error code ETARGET" "npm error notarget No matching version found for $spec." >&2
  exit 1
fi
mkdir -p "$prefix/node_modules"
rm -rf "$prefix/node_modules/skills"
cp -R "$package" "$prefix/node_modules/skills"
printf '{ "sandbox": "%s", "calls": "%s" }\n' "$sandbox" "$calls" >"$prefix/node_modules/skills/dist/sandbox.json"
printf '{\n  "dependencies": {\n    "skills": "%s1.10.1"\n  }\n}\n' "$range" >"$prefix/package.json"
printf '\nadded 4 packages in 1s\n'
EOF
}

# uv_script: the script for a fake uv. Its --version prints what the real
# one's does. Like `uv tool install [--python VERSION] NAME==VERSION`, it
# installs the package NAME at VERSION from the fake PyPI (see
# skillspector_on_pypi), and fails as uv does when PyPI has no such version.
# It puts the package's commands where the real one does (`uv tool dir
# --bin`): in UV_TOOL_BIN_DIR, or else XDG_BIN_HOME, or else
# XDG_DATA_HOME/../bin, or else ~/.local/bin.
uv_script() {
  printf 'pypi=%q\n' "$BATS_TEST_TMPDIR/pypi"
  cat <<'EOF'
case $1 in
  --version) echo "uv 0.9.18 (2f41f5b33 2025-12-16)" ;;
  tool)
    requirement=${!#}
    package=$pypi/${requirement/==//}
    if [ ! -d "$package" ]; then
      echo "  × No solution found when resolving dependencies:" >&2
      echo "  ╰─▶ Because there is no version of $requirement and you require $requirement, we can conclude that your requirements are unsatisfiable." >&2
      exit 1
    fi
    if [ -n "${UV_TOOL_BIN_DIR:-}" ]; then
      bin=$UV_TOOL_BIN_DIR
    elif [ -n "${XDG_BIN_HOME:-}" ]; then
      bin=$XDG_BIN_HOME
    elif [ -n "${XDG_DATA_HOME:-}" ]; then
      bin=$XDG_DATA_HOME/../bin
    else
      bin=$HOME/.local/bin
    fi
    mkdir -p "$bin"
    cp "$package"/* "$bin"
    ;;
esac
EOF
}

# uv_installer: serve uv's official installer for a fake curl (see `serve`).
# Run with bash, it installs uv (see uv_script) but leaves PATH alone, like
# the real one. It puts uv where the real one does: in UV_INSTALL_DIR, or
# else XDG_BIN_HOME, or else XDG_DATA_HOME/../bin, or else ~/.local/bin.
# Unless UV_NO_MODIFY_PATH is set to something other than 0, it also edits
# the shell startup files to add ~/.local/bin to PATH, as the real one does.
# Each run is recorded as a call of uv-installer (see `calls`), with the
# UV_NO_MODIFY_PATH it ran with.
uv_installer() {
  local download=$BATS_TEST_TMPDIR/uv-download
  fake_in "$download" uv "$(uv_script)"
  serve https://astral.sh/uv/install.sh "
printf '%s\n' \"uv-installer UV_NO_MODIFY_PATH=\${UV_NO_MODIFY_PATH-}\" >> '$CALLS'
if [ -n \"\${UV_INSTALL_DIR:-}\" ]; then
  bin=\$UV_INSTALL_DIR
elif [ -n \"\${XDG_BIN_HOME:-}\" ]; then
  bin=\$XDG_BIN_HOME
elif [ -n \"\${XDG_DATA_HOME:-}\" ]; then
  bin=\$XDG_DATA_HOME/../bin
else
  bin=\$HOME/.local/bin
fi
mkdir -p \"\$bin\"
mv '$download/uv' \"\$bin/uv\"
if [ \"\${UV_NO_MODIFY_PATH:-0}\" = 0 ]; then
  for file in .profile .zshrc; do
    printf '%s\n' '. \"\$HOME/.local/bin/env\"' >> \"\$HOME/\$file\"
  done
fi"
}

# skillspector_on_pypi VERSION: PyPI publishes SkillSpector at VERSION, for
# the fake uv to install (see uv_script).
skillspector_on_pypi() {
  fake_in "$BATS_TEST_TMPDIR/pypi/skillspector/$1" skillspector "$(skillspector_script "$1")"
}

# skillspector_script VERSION: the script for a fake SkillSpector at
# VERSION. Its --version prints what the real one's does. Like
# `skillspector scan FOLDER --no-llm [--baseline BASELINE] --format json
# --output FILE`, it writes its JSON report on the skill in FOLDER to FILE,
# prints where, and exits 1 when the risk score is above 50, 2 when the scan
# failed, and 0 otherwise. The report is the one scripted for the skill (see
# skillspector_reports), or else a clean one; with a BASELINE, the one
# scripted for a scan with a baseline, if any (see
# skillspector_reports_with_baseline). It fails as the real one does when
# FOLDER, BASELINE or FILE's folder is missing.
#
# Like `skillspector baseline FOLDER --no-llm [--reason TEXT] -o FILE`, it
# writes a baseline to FILE, in SkillSpector's YAML, that Accepts each
# finding of the report a scan would write, with the reason TEXT, and prints
# where and how many. It fails as the real one does when the scan would, and
# warns when the analysis is incomplete.
skillspector_script() {
  printf 'version=%q\nscripted=%q\nnode=%q\n' "$1" "$BATS_TEST_TMPDIR/skillspector" "$REAL_NODE"
  printf 'clean=%q\n' "$(skillspector_report 0 complete)"
  cat <<'EOF'
case $1 in
  --version) echo "SkillSpector v$version" && exit ;;
  scan | baseline) command=$1 && shift ;;
  *) echo "fake skillspector: only --version, scan and baseline are faked" >&2 && exit 1 ;;
esac
folder="" output="" format="" llm=1 baseline="" reason="Accepted finding (auto-generated baseline)" reasoned=""
while [ $# -gt 0 ]; do
  case $1 in
    --no-llm) llm="" ;;
    --format | -f) format=$2 && shift ;;
    --output | -o) output=$2 && shift ;;
    --baseline | -b) baseline=$2 && shift ;;
    --reason) reason=$2 reasoned=1 && shift ;;
    -*) echo "fake skillspector: unexpected option $1" >&2 && exit 1 ;;
    *) folder=$1 ;;
  esac
  shift
done
if [ "$command" = scan ] && { [ -n "$llm" ] || [ "$format" != json ] || [ -z "$output" ] || [ -n "$reasoned" ]; }; then
  echo "fake skillspector: only scan FOLDER --no-llm [--baseline FILE] --format json --output FILE is faked" >&2
  exit 1
elif [ "$command" = baseline ] && { [ -n "$llm" ] || [ -n "$format$baseline" ] || [ -z "$output" ]; }; then
  echo "fake skillspector: only baseline FOLDER --no-llm [--reason TEXT] -o FILE is faked" >&2
  exit 1
elif [ ! -d "$folder" ]; then
  echo "Error: Input path does not exist: $folder" >&2
  exit 2
fi
case $output in
  */*) parent=${output%/*} ;;
  *) parent=. ;;
esac
if [ ! -d "${parent:-/}" ]; then
  echo "Error: Output directory does not exist: $parent" >&2
  exit 2
fi
skill=${folder%/}
skill=$scripted/${skill##*/}
report=$skill
if [ -n "$baseline" ]; then
  if [ ! -e "$baseline" ]; then
    echo "Error: Baseline file not found: $baseline" >&2
    exit 2
  fi
  [ ! -f "$skill.baseline.json" ] || report=$skill.baseline
fi
[ ! -f "$skill.during" ] || . "$skill.during"
if [ -f "$skill.error" ]; then
  cat "$skill.error" >&2
  exit 2
fi
if [ "$command" = baseline ]; then
  if [ -f "$skill.json" ]; then cat "$skill.json"; else printf '%s\n' "$clean"; fi |
    "$node" -e '
      const fs = require("fs");
      const { createHash } = require("crypto");
      const [version, reason, output] = process.argv.slice(1);
      const report = JSON.parse(fs.readFileSync(0, "utf8"));
      const completeness = report.analysis_completeness;
      if (!reason.trim()) {
        console.error("Error: baseline fingerprint reason must be non-empty");
        process.exit(2);
      }
      if (report.execution_successful === false || completeness.status === "failed") {
        console.error("Error: Cannot generate baseline because scan execution failed. Run \x27skillspector scan\x27 to inspect analysis completeness, resolve the failures, and retry.");
        process.exit(2);
      }
      if (!completeness.is_complete) {
        console.error("Warning: Scan analysis is incomplete; the baseline accepts only observed findings and coverage gaps remain.");
      }
      // As yaml.safe_dump writes a string, roughly: anything but printable
      // ASCII in double quotes; in single quotes what would read as another
      // type or as YAML syntax; else plain.
      const scalar = (s) =>
        !/^[\x20-\x7e]*$/.test(s)
          ? JSON.stringify(s)
          : s === "" || /^[\s?:,\[\]{}#&*!|>\x27"%@`]|^- |\s$|: |:$| #/.test(s) ||
              /^(true|false|yes|no|on|off|y|n|null|~|[-+]?[0-9][0-9_.:eE+-]*)$/i.test(s)
            ? `\x27${s.replaceAll("\x27", "\x27\x27")}\x27`
            : s;
      const hashes = new Set();
      let fingerprints = "";
      for (const issue of report.issues) {
        const { file, start_line: line } = issue.location;
        const hash = createHash("sha256").update(JSON.stringify([version, file, issue.id, line, issue.finding])).digest("hex");
        if (hashes.has(hash)) continue;
        hashes.add(hash);
        fingerprints += `- hash: sha256:${hash}\n  rule_id: ${scalar(issue.id)}\n  file: ${scalar(file)}\n  reason: ${scalar(reason.trim())}\n`;
      }
      fs.writeFileSync(
        output,
        "# SkillSpector baseline — findings listed here are suppressed on future scans.\n" +
          "# Edit \x27reason\x27 fields and add glob \x27rules\x27 as needed. See docs/SUPPRESSION.md.\n" +
          `version: 2\nscanner_version: ${version}\nrules: []\n` +
          (fingerprints ? `fingerprints:\n${fingerprints}` : "fingerprints: []\n"),
        { mode: 0o600 },
      );
      console.log(`Wrote baseline with ${report.issues.length} suppressed finding(s) to: ${output}`);
    ' "$version" "$reason" "$output"
  exit
fi
if [ -f "$report.json" ]; then
  cp "$report.json" "$output"
else
  printf '%s\n' "$clean" >"$output"
fi
chmod 600 "$output"
echo "Report saved to: $output"
[ ! -f "$report.status" ] || exit "$(cat "$report.status")"
EOF
}

# skillspector_reports NAME SCORE STATUS [FINDING...]: SkillSpector's scan of
# the skill NAME (its folder's name, which `publishes` makes its name)
# reports the risk score SCORE, an analysis whose status is STATUS
# (complete, complete_with_caveats, partial or failed), and the findings
# FINDING..., each "RULE SEVERITY FILE:LINE MATCHED TEXT":
#
#   skillspector_reports to-questionnaire 17 complete 'AR1 HIGH SKILL.md:42 always answer'
#
# The rest of the report, and the scan's exit status, follow from these as
# they do in SkillSpector (see skillspector_report).
skillspector_reports() {
  local scripted=$BATS_TEST_TMPDIR/skillspector status=0
  mkdir -p "$scripted"
  skillspector_report "${@:2}" >"$scripted/$1.json"
  if [ "$3" = failed ]; then
    status=2
  elif [ "$2" -gt 50 ]; then
    status=1
  fi
  echo "$status" >"$scripted/$1.status"
}

# skillspector_reports_with_baseline NAME SCORE STATUS [FINDING...]: like
# skillspector_reports, but for a scan of the skill NAME with a --baseline:
# what it reports once the baseline's findings are Accepted.
skillspector_reports_with_baseline() {
  skillspector_reports "$1.baseline" "${@:2}"
}

# skillspector_fails NAME MESSAGE: SkillSpector can't scan the skill NAME: it
# prints "Error: MESSAGE" and exits 2 without writing a report, as for a
# limit it hits or a path it won't read.
skillspector_fails() {
  mkdir -p "$BATS_TEST_TMPDIR/skillspector"
  printf 'Error: %s\n' "$2" >"$BATS_TEST_TMPDIR/skillspector/$1.error"
}

# skillspector_writes NAME CONTENT: SkillSpector's scan of the skill NAME
# exits 0, but its report is CONTENT, such as one cut short.
skillspector_writes() {
  mkdir -p "$BATS_TEST_TMPDIR/skillspector"
  printf '%s\n' "$2" >"$BATS_TEST_TMPDIR/skillspector/$1.json"
}

# while_scanning NAME SCRIPT: while SkillSpector scans the skill NAME, SCRIPT
# (bash) runs, such as an upstream push or the user pressing Ctrl-C. $PPID is
# the Tool that ran SkillSpector.
while_scanning() {
  mkdir -p "$BATS_TEST_TMPDIR/skillspector"
  printf '%s\n' "$2" >"$BATS_TEST_TMPDIR/skillspector/$1.during"
}

# skillspector_report SCORE STATUS [FINDING...]: print a report of
# `skillspector scan --format json` (SkillSpector 2.13.8, nodes/report.py),
# with the risk score SCORE, an analysis whose status is STATUS and the
# findings FINDING... (see skillspector_reports). The rest follows from
# these as in SkillSpector: the score's band is its severity (81 and above
# CRITICAL, 51 HIGH, 21 MEDIUM, else LOW); a LOW band recommends SAFE, a
# MEDIUM one CAUTION, and the others DO_NOT_INSTALL; an incomplete analysis
# never recommends SAFE, but CAUTION instead; and max_issue_severity is the
# highest finding's severity, or NONE.
skillspector_report() {
  local score=$1 status=$2 band recommendation highest=NONE rank=0 complete=false
  local successful=true finding rule severity where text issues="" separator="" n=0 r
  shift 2
  if [ "$score" -ge 81 ]; then
    band=CRITICAL
  elif [ "$score" -ge 51 ]; then
    band=HIGH
  elif [ "$score" -ge 21 ]; then
    band=MEDIUM
  else
    band=LOW
  fi
  case $band in
    LOW) recommendation=SAFE ;;
    MEDIUM) recommendation=CAUTION ;;
    *) recommendation=DO_NOT_INSTALL ;;
  esac
  case $status in
    complete | complete_with_caveats) complete=true ;;
    failed) successful=false ;;
  esac
  [ "$complete" = true ] || [ "$recommendation" != SAFE ] || recommendation=CAUTION
  for finding in "$@"; do
    read -r rule severity where text <<<"$finding"
    case $severity in LOW) r=1 ;; MEDIUM) r=2 ;; HIGH) r=3 ;; CRITICAL) r=4 ;; esac
    if [ "$r" -gt "$rank" ]; then
      rank=$r highest=$severity
    fi
    n=$((n + 1))
    text=${text//\\/\\\\}
    text=${text//\"/\\\"}
    issues="$issues$separator$(printf '    {
      "id": "%s",
      "finding_id": "finding-%s",
      "category": "Scripted",
      "pattern": "Scripted pattern",
      "severity": "%s",
      "confidence": 0.7,
      "location": { "file": "%s", "start_line": %s, "end_line": %s },
      "finding": "%s",
      "explanation": "A scripted finding.",
      "remediation": "Review it.",
      "code_snippet": "%s",
      "intent": null,
      "tags": ["Scripted"],
      "evidence": {},
      "match_fingerprint": "%064d",
      "occurrences": [ { "file": "%s", "start_line": %s, "end_line": %s } ],
      "surface": "instructions"
    }' "$rule" "$n" "$severity" "${where%:*}" "${where##*:}" "${where##*:}" "$text" "$text" "$n" \
      "${where%:*}" "${where##*:}" "${where##*:}")"
    separator=$',\n'
  done
  cat <<EOF
{
  "skill": { "name": "scanned", "source": "scanned", "scanned_at": "2026-12-14T21:05:11.123456+00:00" },
  "risk_assessment": { "score": $score, "severity": "$band", "recommendation": "$recommendation", "max_issue_severity": "$highest" },
  "components": [ { "path": "SKILL.md", "type": "markdown", "lines": 4, "executable": false, "size_bytes": 64 } ],
  "structured_summaries": [],
  "issues": [
$issues
  ],
  "suppressed_count": 0,
  "suppressed": [],
  "metadata": { "has_executable_scripts": false, "skillspector_version": "2.13.8", "llm_requested": false, "llm_available": false, "meta_analysis_applied": false, "inference_usage": [], "filtering_mode": "heuristic" },
  "execution_successful": $successful,
  "analysis_completeness": {
    "total_components": 1, "scanned_components": 1, "coverage_percent": 100.0,
    "is_complete": $complete, "status": "$status", "execution_successful": $successful,
    "fully_inspected_files": 1, "partially_inspected_files": 0, "entirely_uninspected_files": 0,
    "ledger_exceptions": [], "scope_exclusions": [], "analyzer_statuses": [], "references": [], "limitations": []
  }
}
EOF
}

# devtools-skill's Requirements, present ----------------------------------------
#
# Each of devtools-skill's Requirements, which the Bootstrap's include,
# present at a version it accepts, with the fakes above. has_git and
# has_node need fake_homebrew first.

# has_git: git 2.54.0, from Homebrew, which works on Target repos.
has_git() { formula git 2.54.0 git "$(git_script)"; }

# has_node: Node 26.4.0, with npx and npm, as Homebrew's node formula
# provides them.
has_node() {
  formula node 26.4.0 node "$(node_script)"
  formula node 26.4.0 npx 'echo 11.6.2'
  formula node 26.4.0 npm "$(npm_script)"
}

# has_uv: uv in ~/.local/bin, where its official installer puts it.
has_uv() {
  fake_in "$HOME/.local/bin" uv "$(uv_script)"
  PATH=$HOME/.local/bin:$PATH
}

# has_skillspector [VERSION]: SkillSpector at VERSION, by default the one
# devtools pins, in ~/.local/bin, where `uv tool install` puts its command.
has_skillspector() {
  fake_in "$HOME/.local/bin" skillspector "$(skillspector_script "${1:-2.13.8}")"
  PATH=$HOME/.local/bin:$PATH
}

# skill_requirements_present: all of devtools-skill's Requirements are
# present: Homebrew, git, Node, uv and SkillSpector.
skill_requirements_present() {
  fake_homebrew
  has_git
  has_node
  has_uv
  has_skillspector
}

# skills_package_installed: the skills package is in ~/.local/share/devtools
# already, installed by devtools-skill on an earlier run (see npm_script),
# whatever npm is on PATH now.
skills_package_installed() {
  fake_in "$BATS_TEST_TMPDIR/earlier-npm" npm "$(npm_script)"
  "$BATS_TEST_TMPDIR/earlier-npm/npm" install --prefix "$HOME/.local/share/devtools" --save-exact skills@1.10.1 >/dev/null
  forget_calls
}

# copy_clone: copy the devtools clone under test to $CLONE, a sandbox
# folder, for a test to run the Tools from there, so that the Accepted
# findings they write into the clone's config/, and the ones they read from
# there, are the test's own.
copy_clone() {
  CLONE=$BATS_TEST_TMPDIR/devtools
  mkdir "$CLONE"
  cp -R "$REPO/bin" "$REPO/lib" "$CLONE"
  CLONE=$(cd "$CLONE" && pwd -P)
}

# stored NAME [FIELD]: print the field FIELD of the skill NAME's entry
# in the skills package's global lock, or the whole entry, as JSON, without
# FIELD; or nothing when there is none. Reads the lock as JSON, with the real
# Node.
stored() {
  local lock=$HOME/.agents/.skill-lock.json
  [ -z "${XDG_STATE_HOME:-}" ] || lock=$XDG_STATE_HOME/skills/.skill-lock.json
  [ -f "$lock" ] || return 0
  "$REAL_NODE" -e '
    const [lock, name, field] = process.argv.slice(1);
    const entry = JSON.parse(require("fs").readFileSync(lock, "utf8")).skills[name];
    const value = field === undefined ? entry && JSON.stringify(entry) : entry?.[field];
    if (value !== undefined) console.log(value);' "$lock" "$@"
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
