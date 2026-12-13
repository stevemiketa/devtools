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

@test "a fake Homebrew fails to install a formula that has no bottle" {
  fake_homebrew

  run -1 brew install gh

  [ "$output" = 'Error: No available formula with the name "gh".' ]
  [ ! -e "$BREW_PREFIX/bin/gh" ]
}
