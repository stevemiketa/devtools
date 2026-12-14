#!/usr/bin/env bats
# The test harness itself: the helpers every other test file relies on.

load helpers.bash
setup() { setup_sandbox; }

@test "a fake records each call's arguments, in order" {
  fake brew

  brew install gh
  brew upgrade node

  [ "$(calls brew)" = "$(printf 'brew install gh\nbrew upgrade node')" ]
}

@test "calls of several fakes, or of every fake, are listed in the order they were made" {
  fake sudo
  fake curl
  fake uname

  sudo -v
  uname -s
  curl -fsSL https://example.com/install.sh
  sudo apt-get update

  [ "$(calls sudo curl)" = "$(printf '%s\n' \
    "sudo -v" \
    "curl -fsSL https://example.com/install.sh" \
    "sudo apt-get update")" ]
  [ "$(calls)" = "$(printf '%s\n' \
    "sudo -v" \
    "uname -s" \
    "curl -fsSL https://example.com/install.sh" \
    "sudo apt-get update")" ]
}

@test "forget_calls forgets every call recorded so far" {
  fake brew
  brew install gh

  forget_calls
  brew install node

  [ "$(calls)" = "brew install node" ]
}

@test "a fake returns scripted output, chosen by its arguments, in place of the real command" {
  fake uname 'case $1 in -s) echo Linux ;; -m) echo aarch64 ;; esac'

  run -0 uname -s
  [ "$output" = "Linux" ]

  run -0 uname -m
  [ "$output" = "aarch64" ]
}

@test "a fake returns a scripted exit status" {
  fake brew 'echo "Error: No formulae found" >&2; exit 1'

  run -1 brew install nonexistent

  [ "$output" = "Error: No formulae found" ]
}

@test "the sandbox hides the real HOME and anything installed outside the system folders" {
  [ "$HOME" = "$BATS_TEST_TMPDIR/home" ]
  [ -z "$(ls -A "$HOME")" ]
  [ -z "$(command -v brew)" ]
}

@test "git_repo creates a real git repository, even while git is faked" {
  fake git

  git_repo target

  [ -d target/.git ]
  [ "$(calls git)" = "" ]
}

@test "hide makes the system's own copy of a command unfindable, and leaves the rest of the system and fakes alone" {
  hide git brew
  fake brew

  [ -z "$(command -v git)" ]
  [ "$(command -v brew)" = "$FAKES/brew" ]
  [ -n "$(command -v ls)" ]
}

@test "a fake Homebrew reports its version, prefix and Cellar" {
  fake_homebrew

  [ "$(brew --version)" = "Homebrew 7.0.21" ]
  [ "$(brew --prefix)" = "$BREW_PREFIX" ]
  [ "$(brew --cellar)" = "$BREW_PREFIX/Cellar" ]
}

@test "a fake Homebrew installs a bottle into its Cellar and links it into its bin, like the real one" {
  fake_homebrew
  bottle gh 2.95.0 gh 'echo "gh version 2.95.0 (2026-06-17)"'

  run -0 brew install gh

  [ "$(readlink "$BREW_PREFIX/bin/gh")" = "../Cellar/gh/2.95.0/bin/gh" ]
  [ "$(gh --version)" = "gh version 2.95.0 (2026-06-17)" ]
}

@test "a fake Homebrew upgrades an installed formula to its bottle" {
  fake_homebrew
  formula node@22 22.10.0 node 'echo v22.10.0'
  bottle node@22 22.21.0 node 'echo v22.21.0'
  [ "$(node --version)" = "v22.10.0" ]

  run -0 brew upgrade node@22

  [ "$(node --version)" = "v22.21.0" ]
  [ ! -e "$BREW_PREFIX/Cellar/node@22/22.10.0" ]
}

@test "a fake curl downloads what is served at a URL, and fails like the real one on any other URL" {
  serve https://example.com/install.sh 'echo installed'

  run -0 curl -fsSL https://example.com/install.sh
  [ "$output" = "echo installed" ]

  run -22 curl -fsSL https://example.com/missing.sh
  [ "$output" = "curl: (22) The requested URL returned error: 404" ]
}

@test "Homebrew's fake official installer installs the fake Homebrew at its prefix without putting it on PATH, and records how it ran" {
  homebrew_installer

  NONINTERACTIVE=1 /bin/bash -c "$(curl -fsSL https://raw.githubusercontent.com/Homebrew/install/HEAD/install.sh)"

  [ -z "$(command -v brew)" ]
  [ "$("$BREW_PREFIX/bin/brew" --version)" = "Homebrew 7.0.21" ]
  [ "$(calls homebrew-installer)" = "homebrew-installer NONINTERACTIVE=1" ]
}

@test "a fake Homebrew's shellenv puts it first on PATH, like the real one's" {
  homebrew_installer
  /bin/bash -c "$(curl -fsSL https://raw.githubusercontent.com/Homebrew/install/HEAD/install.sh)"

  eval "$("$BREW_PREFIX/bin/brew" shellenv bash)"

  [ "$(command -v brew)" = "$BREW_PREFIX/bin/brew" ]
  [ "$HOMEBREW_PREFIX" = "$BREW_PREFIX" ]
  [ "$PATH" = "$BREW_PREFIX/bin:$BREW_PREFIX/sbin:$FAKES:/usr/bin:/bin:/usr/sbin:/sbin" ]
}

@test "a fake Homebrew fails to install a formula that has no bottle" {
  fake_homebrew

  run -1 brew install gh

  [ "$output" = 'Error: No available formula with the name "gh".' ]
  [ ! -e "$BREW_PREFIX/bin/gh" ]
}

@test "a fake skills CLI lists a Skill source's skills, one name line each, and installs nothing" {
  publishes mattpocock/skills grill-me tdd
  fake npx "$(npx_runs_skills)"

  run -0 npx --yes skills@1.10.1 add mattpocock/skills --list

  has_line "│    grill-me"
  has_line "│      The grill-me skill."
  has_line "│    tdd"
  [ ! -e "$HOME/.agents" ]
}

@test "a fake skills CLI colours skill names when CI is set, unless NO_COLOR is, like the real one" {
  publishes mattpocock/skills tdd
  fake npx "$(npx_runs_skills)"

  run -0 env CI=true npx --yes skills@1.10.1 add mattpocock/skills --list
  has_line $'│    \e[36mtdd\e[39m'

  run -0 env CI=true NO_COLOR=1 npx --yes skills@1.10.1 add mattpocock/skills --list
  has_line "│    tdd"
}

@test "a fake skills CLI installs skills into the Skill store and records their source in its global lock" {
  publishes mattpocock/skills grill-me tdd
  fake npx "$(npx_runs_skills)"

  run -0 npx --yes skills@1.10.1 add mattpocock/skills -g -a codex --skill tdd -y

  [ "$(ls "$HOME/.agents/skills")" = "tdd" ]
  [ -f "$HOME/.agents/skills/tdd/SKILL.md" ]
  # As skills@1.10.1 writes it, for a skill outside any plugin.
  [ "$(cat "$HOME/.agents/.skill-lock.json")" = '{
  "dismissed": {},
  "skills": {
    "tdd": {
      "commit": "dc4eb4d7e5e8c7a6720fb10d7823984ad11b49bf",
      "installedAt": "2026-12-13T22:19:22.993Z",
      "skillFolderHash": "00b896d811adffad747c7ca30078d909d60c7f93",
      "skillPath": "skills/tdd/SKILL.md",
      "source": "mattpocock/skills",
      "sourceType": "github",
      "sourceUrl": "https://github.com/mattpocock/skills.git",
      "updatedAt": "2026-12-13T22:19:22.993Z"
    }
  },
  "version": 3
}' ]
}

@test "a fake skills CLI keeps its global lock under XDG_STATE_HOME when that's set, like the real one" {
  publishes mattpocock/skills tdd
  fake npx "$(npx_runs_skills)"
  export XDG_STATE_HOME=$HOME/state

  run -0 npx --yes skills@1.10.1 add mattpocock/skills -g -a codex --skill tdd -y

  [ -f "$HOME/state/skills/.skill-lock.json" ]
  [ -d "$HOME/.agents/skills/tdd" ]
  [ ! -e "$HOME/.agents/.skill-lock.json" ]
}

@test "a fake skills CLI fails to clone a Skill source while offline" {
  publishes mattpocock/skills tdd
  fake npx "$(npx_runs_skills)"
  offline

  run -1 npx --yes skills@1.10.1 add mattpocock/skills --list

  has_line "■  Failed to clone repository"
}
