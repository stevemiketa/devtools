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
