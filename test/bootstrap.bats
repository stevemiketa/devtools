#!/usr/bin/env bats
# The Bootstrap: validate the Target repo, ensure the Requirements, Install
# missing skills into the Skill store, and run setup there last.

load helpers.bash

setup() {
  setup_sandbox
  # Every Requirement starts missing, even where the system has its own copy.
  hide brew git node npx gh claude
  # mattpocock/skills publishes two skills, and the Skill store already holds
  # both, so there are no skills to Install unless a test says otherwise.
  in_store mattpocock/skills grill-me tdd
}

bootstrap() {
  "$REPO/bin/bootstrap" "$@"
}

# Each of the Bootstrap's Requirements, present at a version it accepts. The
# fakes print each command's real `--version` output, and npx runs the fake
# skills CLI. has_git, has_node and has_gh need fake_homebrew first.
has_git() { formula git 2.54.0 git 'echo "git version 2.54.0"'; }
has_node() {
  formula node 26.4.0 node 'echo v26.4.0'
  formula node 26.4.0 npx "$(npx_runs_skills)"
}
has_gh() {
  formula gh 2.95.0 gh 'echo "gh version 2.95.0 (2026-06-17)"; echo "https://github.com/cli/cli/releases/tag/v2.95.0"'
}
# has_claude [SCRIPT]: Claude Code, in ~/.local/bin, where its official
# installer puts it. Anything but --version starts a session, which the fake
# records (see `sessions`) before running SCRIPT, the session's outcome. A
# session succeeds by default.
has_claude() {
  local log
  printf -v log %q "$CALLS/claude-sessions"
  fake_in "$HOME/.local/bin" claude '
case $1 in
  --version) echo "2.1.311 (Claude Code)"; exit ;;
esac
printf "in %s: claude%s\n" "$(pwd -P)" "$(printf " %q" "$@")" >> '"$log"'
'"${1:-}"
  PATH=$HOME/.local/bin:$PATH
}

# sessions: print each Claude Code session the Bootstrap started, one per
# line, as "in DIR: claude ARG...", where DIR is the session's working
# directory (with symlinks resolved) and each ARG is quoted as the shell
# would need it.
sessions() {
  if [ -f "$CALLS/claude-sessions" ]; then
    cat "$CALLS/claude-sessions"
  fi
}

# node_from_nvm VERSION: Node at VERSION, installed by nvm rather than
# Homebrew, first on PATH. Its folder is $NVM_BIN.
node_from_nvm() {
  NVM_BIN=$HOME/.nvm/versions/node/v$1/bin
  fake_in "$NVM_BIN" node "echo v$1"
  fake_in "$NVM_BIN" npx "$(npx_runs_skills)"
  PATH=$NVM_BIN:$PATH
}

# Bottles for the fake Homebrew to install.
node_bottle() {
  bottle node 26.4.0 node 'echo v26.4.0'
  bottle node 26.4.0 npx "$(npx_runs_skills)"
}
gh_bottle() {
  bottle gh 2.95.0 gh 'echo "gh version 2.95.0 (2026-06-17)"; echo "https://github.com/cli/cli/releases/tag/v2.95.0"'
}

# requirements_present: all of the Bootstrap's Requirements are present.
requirements_present() {
  fake_homebrew
  has_git
  has_node
  has_gh
  has_claude
}

@test "bootstrap refuses a target that isn't a git repository, before checking any Requirement" {
  requirements_present
  mkdir plain

  run -1 bootstrap plain

  [ "$output" = "bootstrap: plain is not a git repository" ]
  [ -z "$(ls "$CALLS")" ]
}

@test "with no argument, bootstrap targets the current directory" {
  requirements_present
  git_repo repo
  mkdir plain

  cd repo
  run -0 bootstrap

  cd ../plain
  run -1 bootstrap
  [ "$output" = "bootstrap: $BATS_TEST_TMPDIR/plain is not a git repository" ]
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
  [ "$output" = "bootstrap: usage: bootstrap [TARGET] [--yes]" ]

  run -1 bootstrap repo repo
  [ "$output" = "bootstrap: usage: bootstrap [TARGET] [--yes]" ]

  [ -z "$(ls "$CALLS")" ]
}

@test "the missing Requirements are listed together and the user is asked once; declining installs nothing" {
  fake_homebrew
  has_git
  git_repo repo

  run -1 bootstrap repo <<<n

  [ "$output" = "$(printf '%s\n' \
    "bootstrap: missing Requirements to install: Node 22.20 or later, gh, Claude Code" \
    "bootstrap: continue? [y/N] n" \
    "bootstrap: stopped without installing anything")" ]
  [ "$(brew_changes)" = "" ]
}

@test "answering yes once installs every missing Requirement through Homebrew" {
  fake_homebrew
  has_git
  has_claude
  node_bottle
  gh_bottle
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
  git_repo repo

  run -0 bootstrap repo --yes </dev/null

  [ "$output" = "$(printf '%s\n' \
    "bootstrap: missing Requirements to install: Node 22.20 or later, gh" \
    "bootstrap: installing Node" \
    "bootstrap: installing gh")" ]
  [ "$(brew_changes)" = "$(printf '%s\n' "brew install node" "brew install gh")" ]
}

@test "a failed install stops the run with a clear message, and a re-run resumes where it stopped" {
  fake_homebrew
  has_git
  has_claude
  node_bottle # but none for gh, so installing gh fails
  git_repo repo

  run -1 bootstrap repo --yes

  [ "$output" = "$(printf '%s\n' \
    "bootstrap: missing Requirements to install: Node 22.20 or later, gh" \
    "bootstrap: installing Node" \
    "bootstrap: installing gh" \
    'Error: No available formula with the name "gh".' \
    "bootstrap: brew install gh failed")" ]

  gh_bottle
  rm "$CALLS/brew"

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
  bottle git 2.54.0 git 'echo "git version 2.54.0"'
  git_repo repo

  run -0 bootstrap repo --yes

  [ "$(brew_changes)" = "brew install git" ]
}

@test "missing Homebrew stops the run, because installing it isn't supported yet" {
  fake git 'echo "git version 2.54.0 (Apple Git-157)"'
  fake node 'echo v26.4.0'
  fake npx 'echo 11.17.0'
  fake gh 'echo "gh version 2.95.0 (2026-06-17)"'
  has_claude
  git_repo repo

  run -1 bootstrap repo --yes

  [ "$output" = "$(printf '%s\n' \
    "bootstrap: missing Requirements to install: Homebrew" \
    "bootstrap: installing Homebrew" \
    "bootstrap: installing Homebrew isn't supported yet. Install it from https://brew.sh, then run bootstrap again.")" ]
}

@test "missing Claude Code stops the run, because installing it isn't supported yet" {
  fake_homebrew
  has_git
  has_node
  has_gh
  git_repo repo

  run -1 bootstrap repo --yes

  [ "$output" = "$(printf '%s\n' \
    "bootstrap: missing Requirements to install: Claude Code" \
    "bootstrap: installing Claude Code" \
    "bootstrap: installing Claude Code isn't supported yet. Install it with 'curl -fsSL https://claude.ai/install.sh | bash', then run bootstrap again.")" ]
  [ "$(brew_changes)" = "" ]
}

@test "Requirements found on PATH at their required version are left alone, even outside Homebrew" {
  fake_homebrew
  has_git
  has_gh
  has_claude
  node_from_nvm 22.20.0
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
  bottle node@22 22.21.0 node 'echo v22.21.0'
  bottle node@22 22.21.0 npx "$(npx_runs_skills)"
  git_repo repo

  run -0 bootstrap repo --yes

  [ "$output" = "$(printf '%s\n' \
    "bootstrap: too-old Requirements to upgrade with Homebrew: node at $BREW_PREFIX/bin/node is version 22.10.0, but 22.20 or later is required" \
    "bootstrap: upgrading Node")" ]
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
  git_repo repo

  run -1 bootstrap repo --yes

  [ "$output" = "$(printf '%s\n' \
    "bootstrap: too-old Requirements to upgrade with Homebrew: node at $BREW_PREFIX/bin/node is version 20.11.0, but 22.20 or later is required" \
    "bootstrap: upgrading Node" \
    "bootstrap: node at $BREW_PREFIX/bin/node is version 20.19.5, but 22.20 or later is required, even after upgrading it")" ]
}

@test "a Requirement still missing after installing it stops the run" {
  # brew succeeds, but what it installs isn't on PATH.
  fake brew 'case $1 in --version) echo "Homebrew 7.0.21" ;; esac'
  fake git 'echo "git version 2.54.0"'
  fake node 'echo v26.4.0'
  fake npx 'echo 11.17.0'
  has_claude
  git_repo repo

  run -1 bootstrap repo --yes

  [ "$output" = "$(printf '%s\n' \
    "bootstrap: missing Requirements to install: gh" \
    "bootstrap: installing gh" \
    "bootstrap: gh still isn't on PATH, even after installing it")" ]
}

@test "a too-old Requirement that Homebrew didn't install stops the run, naming the command, path, version found and version required" {
  fake_homebrew
  has_git
  has_gh
  has_claude
  node_from_nvm 22.19.0
  git_repo repo

  run -1 bootstrap repo --yes

  [ "$output" = "bootstrap: node at $NVM_BIN/node is version 22.19.0, but 22.20 or later is required. Homebrew didn't install it, so upgrade it yourself, then run bootstrap again." ]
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
  git_repo repo

  run -1 bootstrap repo --yes

  [ "$output" = "bootstrap: node at $BREW_PREFIX/bin/node is version 20.11.0, but 22.20 or later is required. Homebrew didn't install it, so upgrade it yourself, then run bootstrap again." ]
  [ "$(brew_changes)" = "" ]
}

# Skill store ------------------------------------------------------------------

@test "a Skill store already holding every skill the Skill source publishes gets nothing Installed" {
  requirements_present
  git_repo repo

  run -0 bootstrap repo

  [ "$output" = "" ]
  [ "$(calls npx)" = "npx --yes skills@1.10.1 add mattpocock/skills --list" ]
}

@test "an empty Skill store gets every skill the Skill source publishes, Installed by the pinned skills CLI for Codex" {
  requirements_present
  rm -rf "$HOME/.agents"
  git_repo repo

  run -0 bootstrap repo

  has_line "bootstrap: installing skills from mattpocock/skills: grill-me, tdd"
  [ "$(calls npx)" = "$(printf '%s\n' \
    "npx --yes skills@1.10.1 add mattpocock/skills --list" \
    "npx --yes skills@1.10.1 add mattpocock/skills -g -a codex --skill grill-me tdd -y")" ]
  [ "$(ls "$HOME/.agents/skills")" = "$(printf '%s\n' grill-me tdd)" ]
}

@test "a Skill store holding some of the Skill source's skills gets only the missing ones, and the ones it holds are left unchanged" {
  requirements_present
  publishes mattpocock/skills to-prd zoom-out
  touch "$HOME/.agents/skills/tdd/MARKER.md"
  git_repo repo

  run -0 bootstrap repo

  [ "$(calls npx)" = "$(printf '%s\n' \
    "npx --yes skills@1.10.1 add mattpocock/skills --list" \
    "npx --yes skills@1.10.1 add mattpocock/skills -g -a codex --skill to-prd zoom-out -y")" ]
  [ -f "$HOME/.agents/skills/tdd/MARKER.md" ]
}

@test "a skill that the Skill source published since the last run is Installed on re-run, and update is never run" {
  requirements_present
  git_repo repo
  run -0 bootstrap repo
  publishes mattpocock/skills to-prd

  run -0 bootstrap repo

  [ "$(calls npx)" = "$(printf '%s\n' \
    "npx --yes skills@1.10.1 add mattpocock/skills --list" \
    "npx --yes skills@1.10.1 add mattpocock/skills --list" \
    "npx --yes skills@1.10.1 add mattpocock/skills -g -a codex --skill to-prd -y")" ]
}

@test "a skill in the Skill store that the skills CLI didn't Install from the Skill source is left alone, with a warning" {
  requirements_present
  publishes mattpocock/skills to-prd
  # The user's own to-prd, which the skills CLI's global lock doesn't record.
  mkdir "$HOME/.agents/skills/to-prd"
  git_repo repo

  run -0 bootstrap repo

  [ "$output" = "bootstrap: warning: $HOME/.agents/skills/to-prd wasn't installed from mattpocock/skills, so it's left alone" ]
  [ "$(calls npx)" = "npx --yes skills@1.10.1 add mattpocock/skills --list" ]
}

@test "with XDG_STATE_HOME set, the skills CLI's global lock is read from there" {
  requirements_present
  export XDG_STATE_HOME=$HOME/.local/state
  rm -rf "$HOME/.agents"
  in_store mattpocock/skills grill-me tdd
  git_repo repo

  run -0 bootstrap repo

  [ "$output" = "" ]
  [ "$(calls npx)" = "npx --yes skills@1.10.1 add mattpocock/skills --list" ]
}

@test "a Skill source that can't be listed stops the Bootstrap non-zero, with the skills CLI's error, and Installs nothing" {
  requirements_present
  publishes mattpocock/skills to-prd
  offline
  git_repo repo

  run -1 bootstrap repo

  has_line "■  Failed to clone repository"
  [ "${lines[${#lines[@]}-1]}" = "bootstrap: couldn't list the skills in mattpocock/skills" ]
  [ "$(calls npx)" = "npx --yes skills@1.10.1 add mattpocock/skills --list" ]
}

@test "a failed Install stops the Bootstrap non-zero, and a re-run Installs what's still missing" {
  requirements_present
  publishes mattpocock/skills to-prd
  offline --after-listing
  git_repo repo

  run -1 bootstrap repo

  has_line "■  Failed to clone repository"
  [ "${lines[${#lines[@]}-1]}" = "bootstrap: installing skills from mattpocock/skills failed" ]
  [ ! -e "$HOME/.agents/skills/to-prd" ]

  online
  run -0 bootstrap repo

  [ -d "$HOME/.agents/skills/to-prd" ]
}

@test "a listing with no skill names the Bootstrap can read stops it, rather than Installing nothing" {
  requirements_present
  publishes mattpocock/skills to-prd
  # FORCE_COLOR makes the skills CLI colour its own │ glyphs, even with NO_COLOR.
  export FORCE_COLOR=1
  git_repo repo

  run -1 bootstrap repo

  [ "${lines[${#lines[@]}-1]}" = "bootstrap: found no skill names in the skills CLI's listing of mattpocock/skills" ]
  [ "$(calls npx)" = "npx --yes skills@1.10.1 add mattpocock/skills --list" ]
}

@test "skill names are read from the listing even when CI is set, which makes the skills CLI colour them" {
  requirements_present
  publishes mattpocock/skills to-prd
  export CI=true
  git_repo repo

  run -0 bootstrap repo

  [ "$(calls npx | tail -n 1)" = "npx --yes skills@1.10.1 add mattpocock/skills -g -a codex --skill to-prd -y" ]
}

@test "skills are Installed once the Requirements are ensured, with the Node that step installed" {
  fake_homebrew
  has_git
  has_gh
  has_claude
  node_bottle
  publishes mattpocock/skills to-prd
  git_repo repo

  run -0 bootstrap repo --yes

  [ "${lines[0]}" = "bootstrap: missing Requirements to install: Node 22.20 or later" ]
  [ "${lines[1]}" = "bootstrap: installing Node" ]
  [ "${lines[2]}" = "bootstrap: installing skills from mattpocock/skills: to-prd" ]
  [ "$(calls npx | tail -n 1)" = "npx --yes skills@1.10.1 add mattpocock/skills -g -a codex --skill to-prd -y" ]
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
    'bootstrap: skipping setup: repo/AGENTS.md already has a "## Agent skills" section' \
    'bootstrap: to run setup yourself: cd repo && claude "/setup-matt-pocock-skills"')" ]
  [ "$(sessions)" = "" ]
}

@test "in a Target repo whose CLAUDE.md has an Agent skills section, bootstrap skips setup and says how to run it yourself" {
  requirements_present
  git_repo repo
  printf '%s\n' "# CLAUDE.md" "" "## Agent skills" "" "### Issue tracker" > repo/CLAUDE.md

  run -0 bootstrap repo

  [ "$output" = "$(printf '%s\n' \
    'bootstrap: skipping setup: repo/CLAUDE.md already has a "## Agent skills" section' \
    'bootstrap: to run setup yourself: cd repo && claude "/setup-matt-pocock-skills"')" ]
  [ "$(sessions)" = "" ]
}

@test "a failed setup session stops the Bootstrap with a non-zero exit and a clear message" {
  fake_homebrew
  has_git
  has_node
  has_gh
  has_claude 'exit 1'
  git_repo repo

  run -1 bootstrap repo

  [ "$output" = 'bootstrap: setup failed: claude "/setup-matt-pocock-skills" exited with status 1' ]
}

@test "setup runs after every other step, so its session finds what the run installed" {
  fake_homebrew
  has_git
  has_node
  gh_bottle
  publishes mattpocock/skills to-prd
  # The setup skill uses gh and the skills, which this run installs.
  has_claude 'gh --version > /dev/null && [ -d "$HOME/.agents/skills/to-prd" ]'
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
  git_repo repo

  run -1 bootstrap repo --yes

  [ "$(sessions)" = "" ]
}
