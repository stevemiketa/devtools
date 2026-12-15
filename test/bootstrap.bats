#!/usr/bin/env bats
# The Bootstrap: validate the Target repo, ensure the Requirements, Install
# missing skills into the Skill store through devtools-skill, which Evaluates
# them first, Link them into the Target repo, remove the Target repo's links
# to skills gone from the store and the global Claude Code links that
# duplicate the Linked ones, and run setup there last.

load helpers.bash

setup() {
  setup_sandbox
  # Every Requirement starts missing, even where the system has its own copy.
  # Installers, package managers and the machine's own platform are only
  # what a test fakes, so nothing ever runs against the real machine.
  hide brew git node npx npm gh claude uv skillspector sudo curl apt-get dnf sysctl
  # The machine is an Apple Silicon Mac unless a test says otherwise.
  on_apple_silicon
  # mattpocock/skills publishes two skills, and the Skill store already holds
  # both, so there are no skills to Install unless a test says otherwise.
  in_store mattpocock/skills grill-me tdd
  skills_package_installed
  # The Bootstrap runs from a copy of the clone under test, as devtools-skill
  # does in test/skill.bats, so that the Accepted findings its devtools-skill
  # reads from the clone's config/ are the sandbox's own.
  CLONE=$BATS_TEST_TMPDIR/devtools
  mkdir "$CLONE"
  cp -R "$REPO/bin" "$REPO/lib" "$CLONE"
  CLONE=$(cd "$CLONE" && pwd -P)
}

bootstrap() {
  "$CLONE/bin/devtools-bootstrap" "$@"
}

# The Bootstrap Installs skills by running the real bin/devtools-skill, so
# that Tool's Requirements are faked as in test/skill.bats: git pins a Skill
# source from the fake GitHub, Node runs lib/evaluation.mjs with the fake
# skills package, and SkillSpector Evaluates each skill (see the fakes for
# devtools-skill in helpers.bash).

# skills_package_installed: the skills package is in ~/.local/share/devtools
# already, installed by devtools-skill on an earlier run (see npm_script).
skills_package_installed() {
  fake_in "$BATS_TEST_TMPDIR/earlier-npm" npm "$(npm_script)"
  "$BATS_TEST_TMPDIR/earlier-npm/npm" install --prefix "$HOME/.local/share/devtools" --save-exact skills@1.10.1 >/dev/null
  forget_calls
}

# Each of the Bootstrap's Requirements, present at a version it accepts. The
# fakes print each command's real `--version` output, git works on the
# Target repo (see git_script), and node runs Node scripts (see
# node_script). has_git, has_node and has_gh need fake_homebrew first.
has_git() { formula git 2.54.0 git "$(git_script)"; }
# has_node: Node, with npx and npm, as Homebrew's node formula provides them.
has_node() {
  formula node 26.4.0 node "$(node_script)"
  formula node 26.4.0 npx 'echo 11.6.2'
  formula node 26.4.0 npm "$(npm_script)"
}
has_gh() {
  formula gh 2.95.0 gh 'echo "gh version 2.95.0 (2026-06-17)"; echo "https://github.com/cli/cli/releases/tag/v2.95.0"'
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
# has_claude [SCRIPT]: Claude Code, in ~/.local/bin, where its official
# installer puts it (see fake_claude).
has_claude() {
  fake_claude "$HOME/.local/bin" "${1:-}"
  PATH=$HOME/.local/bin:$PATH
}

# fake_claude DIR [SCRIPT]: a fake claude in DIR. Anything but --version
# starts a session, which the fake records (see `sessions`) before running
# SCRIPT, the session's outcome. A session succeeds by default.
fake_claude() {
  local log
  printf -v log %q "$BATS_TEST_TMPDIR/claude-sessions"
  fake_in "$1" claude '
case $1 in
  --version) echo "2.1.311 (Claude Code)"; exit ;;
esac
printf "in %s: claude%s\n" "$(pwd -P)" "$(printf " %q" "$@")" >> '"$log"'
'"${2:-}"
}

# sessions: print each Claude Code session the Bootstrap started, one per
# line, as "in DIR: claude ARG...", where DIR is the session's working
# directory (with symlinks resolved) and each ARG is quoted as the shell
# would need it.
sessions() {
  if [ -f "$BATS_TEST_TMPDIR/claude-sessions" ]; then
    cat "$BATS_TEST_TMPDIR/claude-sessions"
  fi
}

# claude_installer: serve Claude Code's official installer for a fake curl
# (see `serve`). Run with bash, it installs claude (see fake_claude) in
# ~/.local/bin but leaves PATH alone, like the real one. Each run is
# recorded as a call of claude-installer (see `calls`).
claude_installer() {
  local download=$BATS_TEST_TMPDIR/claude-download
  fake_claude "$download"
  serve https://claude.ai/install.sh "
printf '%s\n' claude-installer >> '$CALLS'
mkdir -p \"\$HOME/.local/bin\"
mv '$download/claude' \"\$HOME/.local/bin/claude\""
}

# node_from_nvm VERSION: Node at VERSION, installed by nvm rather than
# Homebrew, first on PATH. Its folder is $NVM_BIN.
node_from_nvm() {
  NVM_BIN=$HOME/.nvm/versions/node/v$1/bin
  fake_in "$NVM_BIN" node "$(node_script "$1")"
  fake_in "$NVM_BIN" npx 'echo 10.9.3'
  fake_in "$NVM_BIN" npm "$(npm_script)"
  PATH=$NVM_BIN:$PATH
}

# Bottles for the fake Homebrew to install.
git_bottle() { bottle git 2.54.0 git "$(git_script)"; }
node_bottle() {
  bottle node 26.4.0 node "$(node_script)"
  bottle node 26.4.0 npx 'echo 11.6.2'
  bottle node 26.4.0 npm "$(npm_script)"
}
gh_bottle() {
  bottle gh 2.95.0 gh 'echo "gh version 2.95.0 (2026-06-17)"; echo "https://github.com/cli/cli/releases/tag/v2.95.0"'
}

# The machine, as `uname -s` and `uname -m` report it.
on_apple_silicon() { fake uname 'case $1 in -s) echo Darwin ;; -m) echo arm64 ;; esac'; }
on_linux() { fake uname 'case $1 in -s) echo Linux ;; -m) echo x86_64 ;; esac'; }
# `sysctl -n sysctl.proc_translated` prints 1 in a process that Rosetta
# translates, and 0 in a native one.
on_intel_mac() {
  fake uname 'case $1 in -s) echo Darwin ;; -m) echo x86_64 ;; esac'
  fake sysctl '[ "$2" = sysctl.proc_translated ] && echo 0'
}
# Under Rosetta, an Apple Silicon Mac's uname reports an Intel one.
on_apple_silicon_under_rosetta() {
  fake uname 'case $1 in -s) echo Darwin ;; -m) echo x86_64 ;; esac'
  fake sysctl '[ "$2" = sysctl.proc_translated ] && echo 1'
}

# installs_the_rest_with_homebrew: bottles for every Requirement except
# Homebrew and Claude Code, which their own installers install.
installs_the_rest_with_homebrew() {
  git_bottle
  node_bottle
  gh_bottle
}

# brings_git_with_it: print a script that puts a working git (see
# git_script) on PATH, where the system's own would be, for a fake that
# installs git as a side effect, such as Homebrew's installer bringing the
# Command Line Tools.
brings_git_with_it() {
  fake_in "$BATS_TEST_TMPDIR/system-git" git "$(git_script)"
  printf 'cp %q %q\n' "$BATS_TEST_TMPDIR/system-git/git" "$FAKES/git"
}

# sudo_runs_commands: a fake sudo that, after `sudo -v`, runs the command
# it's given, with any NAME=VALUE before it in its environment, as the real
# one does.
sudo_runs_commands() {
  fake sudo '[ "$1" = -v ] || exec env "$@"'
}

# package_manager NAME: a fake Linux package manager NAME, apt-get or dnf,
# that brings a working git with it whenever it installs git (see
# brings_git_with_it).
package_manager() {
  fake "$1" "case \" \$* \" in *' git '*) $(brings_git_with_it) ;; esac"
}

# ignored_by REPO PATH: print the ignore file through which git ignores PATH
# in the git repository REPO, as the system's real git reports it, or nothing
# when git doesn't ignore PATH.
ignored_by() {
  local rule
  rule=$(command -p git -C "$1" check-ignore -v "$2") || return 0
  printf '%s\n' "${rule%%:*}"
}

# requirements_present: all of the Bootstrap's Requirements are present.
requirements_present() {
  fake_homebrew
  has_git
  has_node
  has_uv
  has_skillspector
  has_gh
  has_claude
}

@test "bootstrap refuses a target that isn't a git repository, before checking any Requirement" {
  requirements_present
  mkdir -p plain/sub

  run -1 bootstrap plain
  [ "$output" = "devtools-bootstrap: plain is not a git repository" ]

  run -1 bootstrap plain/sub
  [ "$output" = "devtools-bootstrap: plain/sub is not a git repository" ]

  run -1 bootstrap missing
  [ "$output" = "devtools-bootstrap: missing is not a git repository" ]

  [ -z "$(calls)" ]
}

@test "from a folder inside a git repository, bootstrap with no argument targets the repository's top folder" {
  requirements_present
  git_repo repo
  mkdir -p repo/src/lib
  top=$(cd repo && pwd -P)
  cd repo/src/lib

  run -0 bootstrap

  [ "$(readlink "$top/.claude/skills/tdd")" = "$HOME/.agents/skills/tdd" ]
  [ ! -e "$top/src/lib/.claude" ]
  [ "$(sessions)" = "in $top: claude /setup-matt-pocock-skills" ]
}

@test "bootstrap PATH, with PATH a folder inside a git worktree, targets the worktree's top folder, where .git is a file" {
  requirements_present
  git_repo main
  command -p git -C main -c user.name=Test -c user.email=test@example.com -c commit.gpgsign=false \
    commit -q --allow-empty -m init
  command -p git -C main worktree add -q ../worktree
  mkdir -p worktree/src
  top=$(cd worktree && pwd -P)

  run -0 bootstrap worktree/src

  [ "$(readlink "$top/.claude/skills/tdd")" = "$HOME/.agents/skills/tdd" ]
  [ ! -e "$top/src/.claude" ]
  [ "$(sessions)" = "in $top: claude /setup-matt-pocock-skills" ]
}

@test "with no argument, bootstrap targets the current directory" {
  requirements_present
  git_repo repo
  mkdir plain

  cd repo
  run -0 bootstrap

  cd ../plain
  run -1 bootstrap
  [ "$output" = "devtools-bootstrap: $BATS_TEST_TMPDIR/plain is not a git repository" ]
}

@test "bootstrap PATH targets PATH, wherever it runs from" {
  requirements_present
  git_repo repo
  mkdir plain
  cd plain

  run -0 bootstrap ../repo
}

@test "bootstrap refuses an unknown option or a second target, before checking any Requirement" {
  requirements_present
  git_repo repo

  run -1 bootstrap repo --bogus
  [ "$output" = "devtools-bootstrap: usage: devtools-bootstrap [TARGET] [--yes]" ]

  run -1 bootstrap repo repo
  [ "$output" = "devtools-bootstrap: usage: devtools-bootstrap [TARGET] [--yes]" ]

  [ -z "$(calls)" ]
}

@test "the missing Requirements are listed together and the user is asked once; declining installs nothing" {
  fake_homebrew
  has_git
  uv_installer
  skillspector_on_pypi 2.13.8
  git_repo repo

  run -1 bootstrap repo <<<n

  [ "$output" = "$(printf '%s\n' \
    "devtools-bootstrap: missing Requirements to install: Node 22.20 or later, uv, SkillSpector 2.13.8 or later, gh, Claude Code" \
    "devtools-bootstrap: continue? [y/N] n" \
    "devtools-bootstrap: stopped without installing anything")" ]
  [ "$(brew_changes)" = "" ]
  [ "$(calls curl uv-installer uv)" = "" ]
}

@test "uv and SkillSpector, which devtools-skill needs, are Requirements of the Bootstrap too: its one confirmation installs them, and devtools-skill then finds them present" {
  fake_homebrew
  has_git
  has_node
  has_gh
  has_claude
  uv_installer
  skillspector_on_pypi 2.13.8
  publishes mattpocock/skills to-prd
  commit=$(commit_of mattpocock/skills)
  git_repo repo

  # One answer only: devtools-skill asking again would read no answer, and stop.
  run -0 bootstrap repo <<<y

  [ "$output" = "$(printf '%s\n' \
    "devtools-bootstrap: missing Requirements to install: uv, SkillSpector 2.13.8 or later" \
    "devtools-bootstrap: continue? [y/N] y" \
    "devtools-bootstrap: installing uv" \
    "devtools-bootstrap: installing SkillSpector" \
    "devtools-skill: Evaluating skills from mattpocock/skills at $commit: to-prd" \
    "devtools-skill: installing skills from mattpocock/skills: to-prd")" ]
  [ "$(calls uv-installer uv)" = "$(printf '%s\n' \
    "uv-installer UV_NO_MODIFY_PATH=1" \
    "uv --version" \
    "uv tool install --python 3.13 skillspector==2.13.8" \
    "uv --version")" ]
  [ ! -e "$HOME/.zshrc" ]
  # The SkillSpector the Bootstrap installed Evaluated to-prd.
  [ "$(calls skillspector | grep -c '^skillspector scan ')" -eq 1 ]
  [ -d "$HOME/.agents/skills/to-prd" ]
}

@test "answering yes once installs every missing Requirement through Homebrew" {
  fake_homebrew
  has_git
  has_claude
  node_bottle
  gh_bottle
  has_uv
  has_skillspector
  git_repo repo

  run -0 bootstrap repo <<<y

  [ "$(brew_changes)" = "$(printf '%s\n' "brew install node" "brew install gh")" ]
}

@test "--yes installs the missing Requirements without asking" {
  fake_homebrew
  has_git
  has_claude
  node_bottle
  gh_bottle
  has_uv
  has_skillspector
  git_repo repo

  run -0 bootstrap repo --yes </dev/null

  [ "$output" = "$(printf '%s\n' \
    "devtools-bootstrap: missing Requirements to install: Node 22.20 or later, gh" \
    "devtools-bootstrap: installing Node" \
    "devtools-bootstrap: installing gh")" ]
  [ "$(brew_changes)" = "$(printf '%s\n' "brew install node" "brew install gh")" ]
}

@test "a failed install stops the run with a clear message, and a re-run resumes where it stopped" {
  fake_homebrew
  has_git
  has_claude
  node_bottle # but none for gh, so installing gh fails
  has_uv
  has_skillspector
  git_repo repo

  run -1 bootstrap repo --yes

  [ "$output" = "$(printf '%s\n' \
    "devtools-bootstrap: missing Requirements to install: Node 22.20 or later, gh" \
    "devtools-bootstrap: installing Node" \
    "devtools-bootstrap: installing gh" \
    'Error: No available formula with the name "gh".' \
    "devtools-bootstrap: brew install gh failed")" ]

  gh_bottle
  forget_calls

  run -0 bootstrap repo --yes

  [ "$(brew_changes)" = "brew install gh" ]
}

@test "a command that is found but can't report its version counts as missing, like macOS's git stub" {
  # Before the developer tools are installed, macOS's /usr/bin/git only asks
  # to install them.
  fake git 'echo "xcode-select: note: No developer tools were found, requesting install." >&2; exit 1'
  fake_homebrew
  has_node
  has_gh
  has_claude
  git_bottle
  has_uv
  has_skillspector
  git_repo repo

  run -0 bootstrap repo --yes

  [ "$(brew_changes)" = "brew install git" ]
}

@test "on a Mac without Homebrew, Homebrew's official installer runs unattended after sudo -v, and brew installs the rest in the same run" {
  on_apple_silicon
  fake sudo
  homebrew_installer
  installs_the_rest_with_homebrew
  has_claude
  has_uv
  has_skillspector
  git_repo repo

  run -0 bootstrap repo --yes

  [ "$(calls sudo curl homebrew-installer)" = "$(printf '%s\n' \
    "sudo -v" \
    "curl -fsSL https://raw.githubusercontent.com/Homebrew/install/HEAD/install.sh" \
    "homebrew-installer NONINTERACTIVE=1")" ]
  [ "$(brew_changes)" = "$(printf '%s\n' "brew install git" "brew install node" "brew install gh")" ]
}

@test "on a Mac, git that came with the Command Line Tools, which Homebrew's installer installs, is skipped rather than installed again" {
  # Until the Command Line Tools are installed, macOS's /usr/bin/git only
  # asks to install them.
  fake git 'echo "xcode-select: note: No developer tools were found, requesting install." >&2; exit 1'
  fake sudo
  homebrew_installer "$(brings_git_with_it)"
  installs_the_rest_with_homebrew
  has_claude
  has_uv
  has_skillspector
  git_repo repo

  run -0 bootstrap repo --yes

  [ "$output" = "$(printf '%s\n' \
    "devtools-bootstrap: missing Requirements to install: Homebrew, git, Node 22.20 or later, gh" \
    "devtools-bootstrap: installing Homebrew" \
    "devtools-bootstrap: skipping git: it's present now" \
    "devtools-bootstrap: installing Node" \
    "devtools-bootstrap: installing gh")" ]
  [ "$(brew_changes)" = "$(printf '%s\n' "brew install node" "brew install gh")" ]
}

@test "on Debian or Ubuntu without Homebrew, sudo apt-get installs Homebrew's prerequisites, then Homebrew's installer runs, and git from apt-get isn't installed again" {
  on_linux
  package_manager apt-get
  sudo_runs_commands
  homebrew_installer
  installs_the_rest_with_homebrew
  has_claude
  has_uv
  has_skillspector
  git_repo repo

  run -0 bootstrap repo --yes

  [ "$(calls sudo curl homebrew-installer)" = "$(printf '%s\n' \
    "sudo -v" \
    "sudo apt-get update" \
    "sudo DEBIAN_FRONTEND=noninteractive apt-get install -y build-essential procps curl file git" \
    "curl -fsSL https://raw.githubusercontent.com/Homebrew/install/HEAD/install.sh" \
    "homebrew-installer NONINTERACTIVE=1")" ]
  has_line "devtools-bootstrap: skipping git: it's present now"
  [ "$(brew_changes)" = "$(printf '%s\n' "brew install node" "brew install gh")" ]
}

@test "on Fedora or RHEL without Homebrew, sudo dnf installs Homebrew's prerequisites, git included, then Homebrew's installer runs, and git from dnf isn't installed again" {
  on_linux
  package_manager dnf
  sudo_runs_commands
  homebrew_installer
  installs_the_rest_with_homebrew
  has_claude
  has_uv
  has_skillspector
  git_repo repo

  run -0 bootstrap repo --yes

  [ "$(calls sudo curl homebrew-installer)" = "$(printf '%s\n' \
    "sudo -v" \
    "sudo dnf -y group install development-tools" \
    "sudo dnf -y install procps-ng curl file git" \
    "curl -fsSL https://raw.githubusercontent.com/Homebrew/install/HEAD/install.sh" \
    "homebrew-installer NONINTERACTIVE=1")" ]
  has_line "devtools-bootstrap: skipping git: it's present now"
  [ "$(brew_changes)" = "$(printf '%s\n' "brew install node" "brew install gh")" ]
}

@test "an unsupported operating system stops the run before asking or installing anything, whether or not Homebrew is present" {
  fake uname 'case $1 in -s) echo FreeBSD ;; -m) echo amd64 ;; esac'
  fake sudo
  homebrew_installer
  installs_the_rest_with_homebrew
  git_repo repo

  run -1 bootstrap repo <<<y
  [ "$output" = "devtools-bootstrap: FreeBSD is unsupported. devtools-bootstrap runs only on macOS, and on Linux with apt-get or dnf." ]

  fake_homebrew
  run -1 bootstrap repo <<<y
  [ "$output" = "devtools-bootstrap: FreeBSD is unsupported. devtools-bootstrap runs only on macOS, and on Linux with apt-get or dnf." ]

  [ "$(calls sudo curl homebrew-installer)" = "" ]
  [ "$(brew_changes)" = "" ]
}

@test "a Linux distro with neither apt-get nor dnf is unsupported, and the run stops before asking or installing anything, whether or not Homebrew is present" {
  on_linux
  fake sudo
  homebrew_installer
  installs_the_rest_with_homebrew
  git_repo repo

  run -1 bootstrap repo <<<y
  [ "$output" = "devtools-bootstrap: a Linux distro without apt-get or dnf is unsupported. devtools-bootstrap runs only on macOS, and on Linux with apt-get or dnf." ]

  fake_homebrew
  run -1 bootstrap repo <<<y
  [ "$output" = "devtools-bootstrap: a Linux distro without apt-get or dnf is unsupported. devtools-bootstrap runs only on macOS, and on Linux with apt-get or dnf." ]

  [ "$(calls sudo curl homebrew-installer)" = "" ]
  [ "$(brew_changes)" = "" ]
}

@test "an Intel Mac without Homebrew stops the run before asking or installing anything, as Homebrew can no longer be installed there" {
  on_intel_mac
  fake sudo
  homebrew_installer
  git_repo repo

  run -1 bootstrap repo <<<y

  [ "$output" = "devtools-bootstrap: Homebrew is missing, and it can no longer be installed on Intel Macs: its installer supports only Apple Silicon." ]
  [ "$(calls sudo curl homebrew-installer)" = "" ]
}

@test "an Intel Mac with Homebrew stays supported, and installs missing Requirements through it as usual" {
  on_intel_mac
  fake_homebrew
  has_git
  has_node
  gh_bottle
  has_claude
  has_uv
  has_skillspector
  git_repo repo

  run -0 bootstrap repo --yes

  [ "$(brew_changes)" = "brew install gh" ]
}

@test "on Apple Silicon in a shell that Rosetta translates, a missing Homebrew stops the run before asking, saying to run again from a native arm64 terminal" {
  on_apple_silicon_under_rosetta
  fake sudo
  homebrew_installer
  git_repo repo

  run -1 bootstrap repo <<<y

  [ "$output" = "devtools-bootstrap: Homebrew is missing, and this shell runs under Rosetta, where Homebrew's installer takes this Mac for an Intel Mac and refuses it. Run devtools-bootstrap again from a native arm64 terminal." ]
  [ "$(calls sudo curl homebrew-installer)" = "" ]
}

@test "on a Mac, missing Claude Code is installed with its official installer, and claude is found later in the same run" {
  on_apple_silicon
  fake_homebrew
  has_git
  has_node
  has_gh
  claude_installer
  has_uv
  has_skillspector
  git_repo repo

  run -0 bootstrap repo --yes

  [ "$(calls curl claude-installer claude)" = "$(printf '%s\n' \
    "curl -fsSL https://claude.ai/install.sh" \
    "claude-installer" \
    "claude --version" \
    "claude /setup-matt-pocock-skills")" ]
  [ "$(brew_changes)" = "" ]
}

@test "on Linux, missing Claude Code is installed with its official installer too, and claude is found later in the same run" {
  on_linux
  fake apt-get
  fake_homebrew
  has_git
  has_node
  has_gh
  claude_installer
  has_uv
  has_skillspector
  git_repo repo

  run -0 bootstrap repo --yes

  [ "$(calls curl claude-installer claude)" = "$(printf '%s\n' \
    "curl -fsSL https://claude.ai/install.sh" \
    "claude-installer" \
    "claude --version" \
    "claude /setup-matt-pocock-skills")" ]
  [ "$(brew_changes)" = "" ]
}

@test "on a fresh Mac, one confirmation installs Homebrew, then the rest, uv and SkillSpector among them, then Claude Code, and gh is never logged in" {
  on_apple_silicon
  fake sudo
  homebrew_installer
  installs_the_rest_with_homebrew
  uv_installer
  skillspector_on_pypi 2.13.8
  claude_installer
  git_repo repo

  run -0 bootstrap repo <<<y

  [ "$output" = "$(printf '%s\n' \
    "devtools-bootstrap: missing Requirements to install: Homebrew, git, Node 22.20 or later, uv, SkillSpector 2.13.8 or later, gh, Claude Code" \
    "devtools-bootstrap: continue? [y/N] y" \
    "devtools-bootstrap: installing Homebrew" \
    "devtools-bootstrap: installing git" \
    "devtools-bootstrap: installing Node" \
    "devtools-bootstrap: installing uv" \
    "devtools-bootstrap: installing SkillSpector" \
    "devtools-bootstrap: installing gh" \
    "devtools-bootstrap: installing Claude Code")" ]
  [ "$(calls gh)" = "gh --version" ]
}

@test "on a fresh Linux machine, declining the one confirmation runs no installer and no package manager" {
  on_linux
  fake apt-get
  fake sudo
  homebrew_installer
  claude_installer
  git_repo repo

  run -1 bootstrap repo <<<n

  [ "$output" = "$(printf '%s\n' \
    "devtools-bootstrap: missing Requirements to install: Homebrew, git, Node 22.20 or later, uv, SkillSpector 2.13.8 or later, gh, Claude Code" \
    "devtools-bootstrap: continue? [y/N] n" \
    "devtools-bootstrap: stopped without installing anything")" ]
  [ "$(calls sudo curl)" = "" ]
}

@test "when sudo -v fails, the run stops before any package manager or Homebrew's installer runs" {
  on_linux
  fake apt-get
  fake sudo '[ "$1" = -v ] && { echo "sudo: 3 incorrect password attempts" >&2; exit 1; }'
  homebrew_installer
  has_claude
  has_uv
  has_skillspector
  git_repo repo

  run -1 bootstrap repo --yes

  [ "$output" = "$(printf '%s\n' \
    "devtools-bootstrap: missing Requirements to install: Homebrew, git, Node 22.20 or later, gh" \
    "devtools-bootstrap: installing Homebrew" \
    "sudo: 3 incorrect password attempts" \
    "devtools-bootstrap: installing Homebrew needs sudo")" ]
  [ "$(calls sudo curl homebrew-installer)" = "sudo -v" ]
}

@test "an official installer that can't be downloaded stops the run with a clear message" {
  fake_homebrew
  has_git
  has_node
  has_gh
  fake curl 'echo "curl: (6) Could not resolve host: claude.ai" >&2; exit 6'
  has_uv
  has_skillspector
  git_repo repo

  run -1 bootstrap repo --yes

  [ "$output" = "$(printf '%s\n' \
    "devtools-bootstrap: missing Requirements to install: Claude Code" \
    "devtools-bootstrap: installing Claude Code" \
    "curl: (6) Could not resolve host: claude.ai" \
    "devtools-bootstrap: couldn't download Claude Code's installer from https://claude.ai/install.sh")" ]
}

@test "a failing official installer stops the run with a clear message" {
  on_apple_silicon
  fake sudo
  serve https://raw.githubusercontent.com/Homebrew/install/HEAD/install.sh \
    'echo "Insufficient permissions to install Homebrew to \"/opt/homebrew\"" >&2; exit 1'
  has_claude
  has_uv
  has_skillspector
  git_repo repo

  run -1 bootstrap repo --yes

  [ "$output" = "$(printf '%s\n' \
    "devtools-bootstrap: missing Requirements to install: Homebrew, git, Node 22.20 or later, gh" \
    "devtools-bootstrap: installing Homebrew" \
    'Insufficient permissions to install Homebrew to "/opt/homebrew"' \
    "devtools-bootstrap: Homebrew's installer failed")" ]
}

@test "Requirements found on PATH at their required version are left alone, even outside Homebrew" {
  fake_homebrew
  has_git
  has_gh
  has_claude
  node_from_nvm 22.20.0
  has_uv
  has_skillspector
  git_repo repo

  run -0 bootstrap repo --yes

  [ "$output" = "" ]
  [ "$(brew_changes)" = "" ]
}

@test "a too-old Requirement that Homebrew installed is upgraded with brew upgrade of its formula" {
  fake_homebrew
  has_git
  has_gh
  has_claude
  formula node@22 22.10.0 node 'echo v22.10.0'
  formula node@22 22.10.0 npx 'echo 10.9.3'
  bottle node@22 22.21.0 node "$(node_script 22.21.0)"
  bottle node@22 22.21.0 npx 'echo 10.9.4'
  bottle node@22 22.21.0 npm "$(npm_script)"
  has_uv
  has_skillspector
  git_repo repo

  run -0 bootstrap repo --yes

  [ "$output" = "$(printf '%s\n' \
    "devtools-bootstrap: too-old Requirements to upgrade with Homebrew: node at $BREW_PREFIX/bin/node is version 22.10.0, but 22.20 or later is required" \
    "devtools-bootstrap: upgrading Node")" ]
  [ "$(brew_changes)" = "brew upgrade node@22" ]
  [ "$(node --version)" = "v22.21.0" ]
}

@test "a Requirement still too old after upgrading it stops the run" {
  # brew upgrade keeps node@20 at Node 20.
  fake_homebrew
  has_git
  has_gh
  has_claude
  formula node@20 20.11.0 node 'echo v20.11.0'
  formula node@20 20.11.0 npx 'echo 10.2.4'
  bottle node@20 20.19.5 node 'echo v20.19.5'
  bottle node@20 20.19.5 npx 'echo 10.8.2'
  has_uv
  has_skillspector
  git_repo repo

  run -1 bootstrap repo --yes

  [ "$output" = "$(printf '%s\n' \
    "devtools-bootstrap: too-old Requirements to upgrade with Homebrew: node at $BREW_PREFIX/bin/node is version 20.11.0, but 22.20 or later is required" \
    "devtools-bootstrap: upgrading Node" \
    "devtools-bootstrap: node at $BREW_PREFIX/bin/node is version 20.19.5, but 22.20 or later is required, even after upgrading it")" ]
}

@test "a Requirement still missing after installing it stops the run" {
  # brew succeeds, but what it installs isn't on PATH.
  fake brew 'case $1 in --version) echo "Homebrew 7.0.21" ;; esac'
  fake git 'echo "git version 2.54.0"'
  fake node 'echo v26.4.0'
  fake npx 'echo 11.17.0'
  has_claude
  has_uv
  has_skillspector
  git_repo repo

  run -1 bootstrap repo --yes

  [ "$output" = "$(printf '%s\n' \
    "devtools-bootstrap: missing Requirements to install: gh" \
    "devtools-bootstrap: installing gh" \
    "devtools-bootstrap: gh still isn't on PATH, even after installing it")" ]
}

@test "a too-old Requirement that Homebrew didn't install stops the run, naming the command, path, version found and version required" {
  fake_homebrew
  has_git
  has_gh
  has_claude
  node_from_nvm 22.19.0
  has_uv
  has_skillspector
  git_repo repo

  run -1 bootstrap repo --yes

  [ "$output" = "devtools-bootstrap: node at $NVM_BIN/node is version 22.19.0, but 22.20 or later is required. Homebrew didn't install it, so upgrade it yourself, then run devtools-bootstrap again." ]
  [ "$(brew_changes)" = "" ]
}

@test "a too-old Requirement in Homebrew's prefix but outside its Cellar isn't Homebrew's, so the run stops" {
  # As with Node's own installer on an Intel Mac, where Homebrew's prefix is
  # /usr/local, which other installers share.
  fake_homebrew
  has_git
  has_gh
  has_claude
  fake_in "$BREW_PREFIX/bin" node 'echo v20.11.0'
  fake_in "$BREW_PREFIX/bin" npx 'echo 10.2.4'
  has_uv
  has_skillspector
  git_repo repo

  run -1 bootstrap repo --yes

  [ "$output" = "devtools-bootstrap: node at $BREW_PREFIX/bin/node is version 20.11.0, but 22.20 or later is required. Homebrew didn't install it, so upgrade it yourself, then run devtools-bootstrap again." ]
  [ "$(brew_changes)" = "" ]
}

# Skill store ------------------------------------------------------------------

# clone_with_devtools_skill [SCRIPT]: a copy of the devtools clone at
# ./clone, whose bin/devtools-skill is a fake (see `fake`) running SCRIPT, to
# see how the Bootstrap in that clone runs it.
clone_with_devtools_skill() {
  mkdir clone
  cp -R "$REPO/bin" "$REPO/lib" clone/
  fake_in clone/bin devtools-skill "${1:-}"
}

@test "for each Skill source, bootstrap runs devtools-skill install from its own clone, never one on PATH, passing --yes through" {
  requirements_present
  clone_with_devtools_skill
  # Another devtools-skill, first on PATH, which would stop the Bootstrap.
  fake devtools-skill 'exit 1'
  git_repo repo

  run -0 clone/bin/devtools-bootstrap repo

  [ "$(calls devtools-skill)" = "devtools-skill install mattpocock/skills" ]

  forget_calls
  run -0 clone/bin/devtools-bootstrap repo --yes

  [ "$(calls devtools-skill)" = "devtools-skill install mattpocock/skills --yes" ]
}

@test "any exit from devtools-skill but 0 or 3, such as an interrupted one's, stops the Bootstrap before Linking" {
  requirements_present
  git_repo repo

  for status in 2 130; do
    rm -rf clone
    clone_with_devtools_skill "exit $status"

    run -1 clone/bin/devtools-bootstrap repo

    [ "$output" = "devtools-bootstrap: installing skills from mattpocock/skills failed" ]
    [ ! -e repo/.claude ]
    [ "$(sessions)" = "" ]
  done
}

# scanned: print the folder of each skill that SkillSpector scanned, in
# order, one per line.
scanned() {
  calls skillspector | while read -r _ command folder _; do
    [ "$command" != scan ] || printf '%s\n' "$folder"
  done
}

@test "a Skill store already holding every skill the Skill source publishes gets nothing Evaluated or Installed" {
  requirements_present
  git_repo repo

  run -0 bootstrap repo

  [ "$output" = "" ]
  [ "$(scanned)" = "" ]
  [ "$(calls skills.installSkills)" = "" ]
}

@test "an empty Skill store gets every skill the Skill source publishes, each Evaluated by devtools-skill, then Installed from the pinned fetch it was Evaluated in, never by npx skills add" {
  requirements_present
  rm -rf "$HOME/.agents"
  commit=$(commit_of mattpocock/skills)
  git_repo repo

  run -0 bootstrap repo

  [ "$output" = "$(printf '%s\n' \
    "devtools-skill: Evaluating skills from mattpocock/skills at $commit: grill-me, tdd" \
    "devtools-skill: installing skills from mattpocock/skills: grill-me, tdd")" ]
  read -r _ fetch _ <<<"$(calls skills.installSkills)"
  [ "$(scanned)" = "$(printf '%s\n' "$fetch/skills/grill-me" "$fetch/skills/tdd")" ]
  [ "$(ls "$HOME/.agents/skills")" = "$(printf '%s\n' grill-me tdd)" ]
  [ "$(stored tdd source)" = mattpocock/skills ]
  [ "$(stored tdd commit)" = "$commit" ]
  [ "$(calls npx)" = "" ]
}

@test "a Skill store holding some of the Skill source's skills gets only the missing ones, and the ones it holds are left unchanged" {
  requirements_present
  publishes mattpocock/skills to-prd zoom-out
  commit=$(commit_of mattpocock/skills)
  touch "$HOME/.agents/skills/tdd/MARKER.md"
  git_repo repo

  run -0 bootstrap repo

  [ "$output" = "$(printf '%s\n' \
    "devtools-skill: Evaluating skills from mattpocock/skills at $commit: to-prd, zoom-out" \
    "devtools-skill: installing skills from mattpocock/skills: to-prd, zoom-out")" ]
  [ -f "$HOME/.agents/skills/tdd/MARKER.md" ]
}

@test "a skill that the Skill source published since the last run is Installed on re-run, and the skills already in the store are never Updated" {
  requirements_present
  git_repo repo
  run -0 bootstrap repo
  cp "$HOME/.agents/skills/tdd/SKILL.md" stored.md
  installed_at=$(stored tdd commit)
  # Upstream changes tdd, and publishes to-prd.
  echo 'Changed upstream.' >>github/mattpocock/skills/skills/tdd/SKILL.md
  publishes mattpocock/skills to-prd
  commit=$(commit_of mattpocock/skills)

  run -0 bootstrap repo

  [ "$output" = "$(printf '%s\n' \
    "devtools-skill: Evaluating skills from mattpocock/skills at $commit: to-prd" \
    "devtools-skill: installing skills from mattpocock/skills: to-prd")" ]
  cmp "$HOME/.agents/skills/tdd/SKILL.md" stored.md
  [ "$(stored tdd commit)" = "$installed_at" ]
}

@test "a skill in the Skill store that wasn't Installed from the Skill source is left alone, with devtools-skill's warning" {
  requirements_present
  publishes mattpocock/skills to-prd
  # The user's own to-prd, which the skills package's global lock doesn't record.
  mkdir "$HOME/.agents/skills/to-prd"
  git_repo repo

  run -0 bootstrap repo

  [ "$output" = "devtools-skill: warning: $HOME/.agents/skills/to-prd wasn't installed from mattpocock/skills, so it's left alone" ]
  [ "$(calls skills.installSkills)" = "" ]
  [ -z "$(ls -A "$HOME/.agents/skills/to-prd")" ]
}

@test "with XDG_STATE_HOME set, the skills package's global lock is read from there" {
  requirements_present
  export XDG_STATE_HOME=$HOME/.local/state
  rm -rf "$HOME/.agents"
  in_store mattpocock/skills grill-me tdd
  git_repo repo

  run -0 bootstrap repo

  [ "$output" = "" ]
  [ "$(calls skills.installSkills)" = "" ]
}

@test "a Skill source that can't be reached stops the Bootstrap non-zero before Linking, with devtools-skill's error, and a re-run Installs what's still missing" {
  requirements_present
  publishes mattpocock/skills to-prd
  offline
  mkdir -p "$HOME/.claude/skills"
  ln -s ../../.agents/skills/tdd "$HOME/.claude/skills/tdd"
  git_repo repo

  run -1 bootstrap repo

  [ "$output" = "$(printf '%s\n' \
    "fatal: unable to access 'https://github.com/mattpocock/skills.git/': Could not resolve host: github.com" \
    "devtools-skill: couldn't find mattpocock/skills's default branch on GitHub" \
    "devtools-bootstrap: installing skills from mattpocock/skills failed")" ]
  [ ! -e "$HOME/.agents/skills/to-prd" ]
  [ ! -e repo/.claude ]
  [ -L "$HOME/.claude/skills/tdd" ]
  [ "$(sessions)" = "" ]

  online
  run -0 bootstrap repo

  [ "$(readlink repo/.claude/skills/to-prd)" = "$HOME/.agents/skills/to-prd" ]
  [ ! -e "$HOME/.claude/skills/tdd" ]
  [ -n "$(sessions)" ]
}

@test "a skill that devtools-skill Refuses doesn't stop the Bootstrap: it warns, Links the skills that were Installed, removes their global links, runs setup, and exits 0" {
  requirements_present
  publishes mattpocock/skills to-prd zoom-out
  skillspector_reports zoom-out 27 complete 'PI3 MEDIUM SKILL.md:30 show instruction'
  mkdir -p "$HOME/.claude/skills"
  ln -s ../../.agents/skills/tdd "$HOME/.claude/skills/tdd"
  git_repo repo
  target=$(cd repo && pwd -P)

  run -0 bootstrap repo

  # devtools-skill says why, then the Bootstrap carries on.
  has_line "devtools-skill: warning: Refused zoom-out: risk score 27, CAUTION, highest severity MEDIUM, analysis complete"
  has_line "devtools-skill: installing skills from mattpocock/skills: to-prd"
  has_line "devtools-bootstrap: warning: carrying on without the skills from mattpocock/skills that were Refused"
  [ ! -e "$HOME/.agents/skills/zoom-out" ]
  [ "$(ls repo/.claude/skills)" = "$(printf '%s\n' grill-me tdd to-prd)" ]
  [ "$(ignored_by repo .claude/skills/to-prd)" = .git/info/exclude ]
  has_line "devtools-bootstrap: removed the global link $HOME/.claude/skills/tdd, so that Claude Code doesn't show tdd twice"
  [ "$(sessions)" = "in $target: claude /setup-matt-pocock-skills" ]
}

@test "a skill that SkillSpector can't Evaluate stops the Bootstrap non-zero before Linking, and nothing from that Skill source is Installed" {
  requirements_present
  publishes mattpocock/skills to-prd zoom-out
  commit=$(commit_of mattpocock/skills)
  skillspector_fails zoom-out "Skill has 5001 files, more than the limit of 5000"
  git_repo repo

  run -1 bootstrap repo

  [ "$output" = "$(printf '%s\n' \
    "devtools-skill: Evaluating skills from mattpocock/skills at $commit: to-prd, zoom-out" \
    "Error: Skill has 5001 files, more than the limit of 5000" \
    "devtools-skill: SkillSpector couldn't Evaluate zoom-out, so nothing from mattpocock/skills is Installed" \
    "devtools-bootstrap: installing skills from mattpocock/skills failed")" ]
  [ ! -e "$HOME/.agents/skills/to-prd" ]
  [ ! -e repo/.claude ]
  [ "$(sessions)" = "" ]
}

@test "skills are Installed once the Requirements are ensured, with the Node that step installed" {
  fake_homebrew
  has_git
  has_gh
  has_claude
  node_bottle
  publishes mattpocock/skills to-prd
  commit=$(commit_of mattpocock/skills)
  has_uv
  has_skillspector
  git_repo repo

  run -0 bootstrap repo --yes

  [ "$output" = "$(printf '%s\n' \
    "devtools-bootstrap: missing Requirements to install: Node 22.20 or later" \
    "devtools-bootstrap: installing Node" \
    "devtools-skill: Evaluating skills from mattpocock/skills at $commit: to-prd" \
    "devtools-skill: installing skills from mattpocock/skills: to-prd")" ]
  [ -d "$HOME/.agents/skills/to-prd" ]
}

# Linking ----------------------------------------------------------------------

@test "each skill from the Skill source, Installed this run or before, gets an absolute link in the Target repo's .claude/skills into the Skill store" {
  requirements_present
  publishes mattpocock/skills to-prd
  git_repo repo

  run -0 bootstrap repo

  [ "$(ls repo/.claude/skills)" = "$(printf '%s\n' grill-me tdd to-prd)" ]
  [ "$(readlink repo/.claude/skills/grill-me)" = "$HOME/.agents/skills/grill-me" ]
  [ "$(readlink repo/.claude/skills/tdd)" = "$HOME/.agents/skills/tdd" ]
  [ "$(readlink repo/.claude/skills/to-prd)" = "$HOME/.agents/skills/to-prd" ]
}

@test "skills in the Skill store that aren't from a Skill source, such as find-skills, aren't Linked" {
  requirements_present
  in_store vercel-labs/skills find-skills
  # The user's own skill, which the skills CLI's global lock doesn't record.
  mkdir "$HOME/.agents/skills/my-skill"
  git_repo repo

  run -0 bootstrap repo

  [ "$(ls repo/.claude/skills)" = "$(printf '%s\n' grill-me tdd)" ]
}

@test "each link is ignored through the Target repo's .git/info/exclude, and no .gitignore is created or changed" {
  requirements_present
  git_repo repo
  printf '%s\n' node_modules/ >repo/.gitignore

  run -0 bootstrap repo

  [ "$(ignored_by repo .claude/skills/grill-me)" = .git/info/exclude ]
  [ "$(ignored_by repo .claude/skills/tdd)" = .git/info/exclude ]
  [ "$(cat repo/.gitignore)" = node_modules/ ]
  [ "$(cd repo && find . -path ./.git -prune -o -print | LC_ALL=C sort)" = "$(printf '%s\n' \
    . ./.claude ./.claude/skills ./.claude/skills/grill-me ./.claude/skills/tdd ./.gitignore)" ]
}

@test "a re-run changes nothing: no new links, in the Target repo or the Skill store, and no exclude line twice" {
  requirements_present
  git_repo repo
  run -0 bootstrap repo
  files=$(find repo/.claude "$HOME/.agents" | LC_ALL=C sort)
  exclude=$(cat repo/.git/info/exclude)

  run -0 bootstrap repo

  [ "$output" = "" ]
  [ "$(find repo/.claude "$HOME/.agents" | LC_ALL=C sort)" = "$files" ]
  [ "$(cat repo/.git/info/exclude)" = "$exclude" ]
}

@test "the Target repo's own exclude rules stay whole, even a last line without a newline" {
  requirements_present
  git_repo repo
  printf 'secrets.txt' >repo/.git/info/exclude

  run -0 bootstrap repo

  [ "$(ignored_by repo secrets.txt)" = .git/info/exclude ]
  [ "$(ignored_by repo .claude/skills/grill-me)" = .git/info/exclude ]
}

@test "a Target repo without an exclude file gets one, as with git init --template=" {
  requirements_present
  git_repo repo
  rm -r repo/.git/info

  run -0 bootstrap repo

  [ "$(ignored_by repo .claude/skills/grill-me)" = .git/info/exclude ]
}

@test "a Target repo that is a git worktree, where .git is a file, has its links ignored through its repository's exclude file" {
  requirements_present
  git_repo main
  command -p git -C main -c user.name=Test -c user.email=test@example.com -c commit.gpgsign=false \
    commit -q --allow-empty -m init
  command -p git -C main worktree add -q ../worktree

  run -0 bootstrap worktree

  [ -f worktree/.git ]
  [ "$(ignored_by worktree .claude/skills/grill-me)" = "$(cd main && pwd -P)/.git/info/exclude" ]
}

@test "a skill's name taken in the Target repo by a folder or a link elsewhere is left alone, with a warning, and the other skills are still Linked" {
  requirements_present
  publishes mattpocock/skills to-prd
  git_repo repo
  mkdir -p repo/.claude/skills/grill-me elsewhere
  echo "The repo's own grill-me." >repo/.claude/skills/grill-me/SKILL.md
  ln -s "$BATS_TEST_TMPDIR/elsewhere" repo/.claude/skills/tdd

  run -0 bootstrap repo

  has_line "devtools-bootstrap: warning: repo/.claude/skills/grill-me isn't a link into the Skill store, so it's left alone and grill-me isn't Linked"
  has_line "devtools-bootstrap: warning: repo/.claude/skills/tdd isn't a link into the Skill store, so it's left alone and tdd isn't Linked"
  [ "$(cat repo/.claude/skills/grill-me/SKILL.md)" = "The repo's own grill-me." ]
  [ "$(readlink repo/.claude/skills/tdd)" = "$BATS_TEST_TMPDIR/elsewhere" ]
  [ -z "$(ls -A elsewhere)" ]
  [ "$(ignored_by repo .claude/skills/grill-me)" = "" ]
  [ "$(ignored_by repo .claude/skills/tdd)" = "" ]
  [ "$(readlink repo/.claude/skills/to-prd)" = "$HOME/.agents/skills/to-prd" ]
}

@test "a skill already linked into the Skill store another way, such as by a relative link, is kept as it is and still ignored" {
  requirements_present
  git_repo repo
  mkdir -p repo/.claude/skills
  ln -s ../../../home/.agents/skills/tdd repo/.claude/skills/tdd

  run -0 bootstrap repo

  [ "$output" = "" ]
  [ "$(readlink repo/.claude/skills/tdd)" = ../../../home/.agents/skills/tdd ]
  [ "$(ignored_by repo .claude/skills/tdd)" = .git/info/exclude ]
}

@test "the Target repo's own skills stay in .claude/skills alongside the links, and aren't ignored" {
  requirements_present
  git_repo repo
  mkdir -p repo/.claude/skills/my-skill
  echo "The repo's own skill." >repo/.claude/skills/my-skill/SKILL.md

  run -0 bootstrap repo

  [ ! -L repo/.claude/skills ]
  [ "$(ls repo/.claude/skills)" = "$(printf '%s\n' grill-me my-skill tdd)" ]
  [ "$(cat repo/.claude/skills/my-skill/SKILL.md)" = "The repo's own skill." ]
  [ "$(ignored_by repo .claude/skills/my-skill/SKILL.md)" = "" ]
}

@test "global Claude Code links into the Skill store for Linked skills are removed and reported, and everything else there is left alone" {
  requirements_present
  in_store vercel-labs/skills find-skills
  git_repo repo
  mkdir -p "$HOME/.claude/skills/my-skill" elsewhere
  ln -s ../../.agents/skills/grill-me "$HOME/.claude/skills/grill-me"
  ln -s "$HOME/.agents/skills/tdd" "$HOME/.claude/skills/tdd"
  ln -s ../../.agents/skills/find-skills "$HOME/.claude/skills/find-skills"
  ln -s "$BATS_TEST_TMPDIR/elsewhere" "$HOME/.claude/skills/other"

  run -0 bootstrap repo

  [ "$output" = "$(printf '%s\n' \
    "devtools-bootstrap: removed the global link $HOME/.claude/skills/grill-me, so that Claude Code doesn't show grill-me twice" \
    "devtools-bootstrap: removed the global link $HOME/.claude/skills/tdd, so that Claude Code doesn't show tdd twice")" ]
  [ "$(ls "$HOME/.claude/skills")" = "$(printf '%s\n' find-skills my-skill other)" ]
  [ "$(ls "$HOME/.agents/skills")" = "$(printf '%s\n' find-skills grill-me tdd)" ]
}

@test "a global Claude Code link for a skill the Target repo doesn't Link, because its name is taken there, is left alone" {
  requirements_present
  git_repo repo
  mkdir -p repo/.claude/skills/tdd "$HOME/.claude/skills"
  echo "The repo's own tdd." >repo/.claude/skills/tdd/SKILL.md
  ln -s ../../.agents/skills/grill-me "$HOME/.claude/skills/grill-me"
  ln -s ../../.agents/skills/tdd "$HOME/.claude/skills/tdd"

  run -0 bootstrap repo

  has_line "devtools-bootstrap: removed the global link $HOME/.claude/skills/grill-me, so that Claude Code doesn't show grill-me twice"
  [ "$(readlink "$HOME/.claude/skills/tdd")" = ../../.agents/skills/tdd ]
  [ "$(ls "$HOME/.claude/skills")" = tdd ]
}

# Links to skills gone from the Skill store ------------------------------------

@test "a link into the Skill store whose skill is gone from it is removed and reported, and the other links stay" {
  requirements_present
  git_repo repo
  # Linked by an earlier run, as Linking links: old-skill has since gone.
  mkdir -p repo/.claude/skills
  ln -s "$HOME/.agents/skills/old-skill" repo/.claude/skills/old-skill

  run -0 bootstrap repo

  [ "$output" = "devtools-bootstrap: removed the link repo/.claude/skills/old-skill, as old-skill is no longer in the Skill store" ]
  [ ! -L repo/.claude/skills/old-skill ]
  [ "$(ls repo/.claude/skills)" = "$(printf '%s\n' grill-me tdd)" ]
}

@test "a link into the Skill store written another way, such as a relative link, is removed too when its skill is gone" {
  requirements_present
  git_repo repo
  mkdir -p repo/.claude/skills
  ln -s ../../../home/.agents/skills/old-skill repo/.claude/skills/old-skill
  ln -s "$HOME/.agents/skills/retired/" repo/.claude/skills/retired

  run -0 bootstrap repo

  [ ${#lines[@]} -eq 2 ]
  has_line "devtools-bootstrap: removed the link repo/.claude/skills/old-skill, as old-skill is no longer in the Skill store"
  has_line "devtools-bootstrap: removed the link repo/.claude/skills/retired, as retired is no longer in the Skill store"
  [ "$(ls repo/.claude/skills)" = "$(printf '%s\n' grill-me tdd)" ]
}

@test "a link into the Skill store whose skill is still there is kept, even to a skill that Linking doesn't Link, such as find-skills" {
  requirements_present
  in_store vercel-labs/skills find-skills
  git_repo repo
  mkdir -p repo/.claude/skills
  ln -s "$HOME/.agents/skills/find-skills" repo/.claude/skills/find-skills
  ln -s ../../../home/.agents/skills/tdd repo/.claude/skills/tdd

  run -0 bootstrap repo

  [ "$output" = "" ]
  [ "$(readlink repo/.claude/skills/find-skills)" = "$HOME/.agents/skills/find-skills" ]
  [ "$(readlink repo/.claude/skills/tdd)" = ../../../home/.agents/skills/tdd ]
}

@test "links elsewhere, even ones that lead nowhere, and the repo's own folders and files in .claude/skills are left alone" {
  requirements_present
  git_repo repo
  mkdir -p repo/.claude/skills/my-skill elsewhere
  echo "The repo's own skill." >repo/.claude/skills/my-skill/SKILL.md
  echo "The repo's notes." >repo/.claude/skills/notes.txt
  ln -s "$BATS_TEST_TMPDIR/elsewhere" repo/.claude/skills/other
  # A copy of a Skill store somewhere else isn't the Skill store.
  ln -s "$BATS_TEST_TMPDIR/backup/.agents/skills/old-skill" repo/.claude/skills/old-skill

  run -0 bootstrap repo

  [ "$output" = "" ]
  [ "$(ls repo/.claude/skills)" = "$(printf '%s\n' grill-me my-skill notes.txt old-skill other tdd)" ]
  [ "$(cat repo/.claude/skills/my-skill/SKILL.md)" = "The repo's own skill." ]
  [ "$(cat repo/.claude/skills/notes.txt)" = "The repo's notes." ]
  [ "$(readlink repo/.claude/skills/other)" = "$BATS_TEST_TMPDIR/elsewhere" ]
  [ "$(readlink repo/.claude/skills/old-skill)" = "$BATS_TEST_TMPDIR/backup/.agents/skills/old-skill" ]
}

@test "a removed link's line in the exclude file is kept, and is the one used when its skill comes back" {
  requirements_present
  git_repo repo
  mkdir -p repo/.claude/skills
  ln -s "$HOME/.agents/skills/to-prd" repo/.claude/skills/to-prd
  printf '%s\n' /.claude/skills/to-prd >>repo/.git/info/exclude

  run -0 bootstrap repo

  [ ! -L repo/.claude/skills/to-prd ]
  [ "$(grep -cxF /.claude/skills/to-prd repo/.git/info/exclude)" = 1 ]

  # The Skill source publishes to-prd again, and devtools-skill Installs it.
  publishes mattpocock/skills to-prd
  run -0 bootstrap repo

  has_line "devtools-skill: installing skills from mattpocock/skills: to-prd"
  [ "$(stored to-prd source)" = mattpocock/skills ]
  [ "$(readlink repo/.claude/skills/to-prd)" = "$HOME/.agents/skills/to-prd" ]
  [ "$(grep -cxF /.claude/skills/to-prd repo/.git/info/exclude)" = 1 ]
  [ "$(ignored_by repo .claude/skills/to-prd)" = .git/info/exclude ]
}

@test "in a Target repo that is a git worktree, where .git is a file, a link to a skill gone from the Skill store is removed, and its exclude line kept" {
  requirements_present
  git_repo main
  command -p git -C main -c user.name=Test -c user.email=test@example.com -c commit.gpgsign=false \
    commit -q --allow-empty -m init
  command -p git -C main worktree add -q ../worktree
  mkdir -p worktree/.claude/skills
  ln -s "$HOME/.agents/skills/old-skill" worktree/.claude/skills/old-skill
  printf '%s\n' /.claude/skills/old-skill >>main/.git/info/exclude

  run -0 bootstrap worktree

  [ -f worktree/.git ]
  [ "$output" = "devtools-bootstrap: removed the link worktree/.claude/skills/old-skill, as old-skill is no longer in the Skill store" ]
  [ ! -L worktree/.claude/skills/old-skill ]
  [ "$(grep -cxF /.claude/skills/old-skill main/.git/info/exclude)" = 1 ]
}

@test "links to skills gone from the Skill store are removed after Linking and before setup" {
  fake_homebrew
  has_git
  has_node
  has_gh
  # The setup session finds the link gone.
  has_claude '[ ! -L .claude/skills/old-skill ]'
  has_uv
  has_skillspector
  git_repo repo
  mkdir -p repo/.claude/skills/grill-me
  echo "The repo's own grill-me." >repo/.claude/skills/grill-me/SKILL.md
  ln -s "$HOME/.agents/skills/old-skill" repo/.claude/skills/old-skill

  run -0 bootstrap repo

  [ "$output" = "$(printf '%s\n' \
    "devtools-bootstrap: warning: repo/.claude/skills/grill-me isn't a link into the Skill store, so it's left alone and grill-me isn't Linked" \
    "devtools-bootstrap: removed the link repo/.claude/skills/old-skill, as old-skill is no longer in the Skill store")" ]
  [ -n "$(sessions)" ]
}

@test "a re-run with no link left to remove changes nothing, and prints nothing for this step" {
  requirements_present
  git_repo repo
  mkdir -p repo/.claude/skills
  ln -s "$HOME/.agents/skills/old-skill" repo/.claude/skills/old-skill
  run -0 bootstrap repo
  [ -n "$output" ]
  files=$(find repo/.claude "$HOME/.agents" | LC_ALL=C sort)
  exclude=$(cat repo/.git/info/exclude)

  run -0 bootstrap repo

  [ "$output" = "" ]
  [ "$(find repo/.claude "$HOME/.agents" | LC_ALL=C sort)" = "$files" ]
  [ "$(cat repo/.git/info/exclude)" = "$exclude" ]
}

# Setup ------------------------------------------------------------------------

@test "in a Target repo that isn't set up, bootstrap runs the setup skill in a Claude Code session there" {
  requirements_present
  git_repo repo
  target=$(cd repo && pwd -P)
  mkdir elsewhere
  cd elsewhere

  run -0 bootstrap ../repo

  [ "$(sessions)" = "in $target: claude /setup-matt-pocock-skills" ]
}

@test "an AGENTS.md or CLAUDE.md without an Agent skills section doesn't count as set up, so bootstrap runs setup" {
  requirements_present
  git_repo repo
  target=$(cd repo && pwd -P)
  printf '%s\n' "# AGENTS.md" "" "### Agent skills" > repo/AGENTS.md
  printf '%s\n' "# CLAUDE.md" "" "## Agent skills setup" "" "Setup adds ## Agent skills to AGENTS.md." > repo/CLAUDE.md

  run -0 bootstrap repo

  [ "$(sessions)" = "in $target: claude /setup-matt-pocock-skills" ]
}

@test "in a Target repo whose AGENTS.md has an Agent skills section, bootstrap skips setup and says how to run it yourself" {
  requirements_present
  git_repo repo
  printf '%s\n' "# AGENTS.md" "" "## Agent skills" "" "### Issue tracker" > repo/AGENTS.md

  run -0 bootstrap repo

  [ "$output" = "$(printf '%s\n' \
    'devtools-bootstrap: skipping setup: repo/AGENTS.md already has a "## Agent skills" section' \
    'devtools-bootstrap: to run setup yourself: cd repo && claude "/setup-matt-pocock-skills"')" ]
  [ "$(sessions)" = "" ]
}

@test "in a Target repo whose CLAUDE.md has an Agent skills section, bootstrap skips setup and says how to run it yourself" {
  requirements_present
  git_repo repo
  printf '%s\n' "# CLAUDE.md" "" "## Agent skills" "" "### Issue tracker" > repo/CLAUDE.md

  run -0 bootstrap repo

  [ "$output" = "$(printf '%s\n' \
    'devtools-bootstrap: skipping setup: repo/CLAUDE.md already has a "## Agent skills" section' \
    'devtools-bootstrap: to run setup yourself: cd repo && claude "/setup-matt-pocock-skills"')" ]
  [ "$(sessions)" = "" ]
}

@test "a failed setup session stops the Bootstrap with a non-zero exit and a clear message" {
  fake_homebrew
  has_git
  has_node
  has_gh
  has_claude 'exit 1'
  has_uv
  has_skillspector
  git_repo repo

  run -1 bootstrap repo

  [ "$output" = 'devtools-bootstrap: setup failed: claude "/setup-matt-pocock-skills" exited with status 1' ]
}

@test "setup runs after every other step, so its session finds what the run installed" {
  fake_homebrew
  has_git
  has_node
  gh_bottle
  publishes mattpocock/skills to-prd
  mkdir -p "$HOME/.claude/skills"
  ln -s ../../.agents/skills/tdd "$HOME/.claude/skills/tdd"
  # The setup skill uses gh and the skills, which this run installs and
  # Links into the Target repo, where the session runs, and Claude Code
  # shows each skill once.
  has_claude 'gh --version > /dev/null && [ -d "$HOME/.agents/skills/to-prd" ] &&
    [ -L .claude/skills/to-prd ] && [ ! -L "$HOME/.claude/skills/tdd" ]'
  has_uv
  has_skillspector
  git_repo repo

  run -0 bootstrap repo --yes

  [ "$(brew_changes)" = "brew install gh" ]
  [ -n "$(sessions)" ]
}

@test "a step that fails before setup stops the run, so no setup session starts" {
  fake_homebrew
  has_git
  has_node
  has_claude # but no bottle for gh, so installing gh fails
  has_uv
  has_skillspector
  git_repo repo

  run -1 bootstrap repo --yes

  [ "$(sessions)" = "" ]
}
