#!/usr/bin/env bats
# ./check (make check): ensure the Requirements of developing devtools, then
# lint and test.

load helpers.bash

setup() {
  setup_sandbox
  # Lint and the tests start missing, even where the system has its own
  # copy, such as shellcheck on GitHub's Ubuntu runner. Node starts present,
  # as on GitHub's runners, unless a test says otherwise.
  hide shellcheck bats node npx npm
  fake node "$NODE"
  fake npm "$NPM"
  # Run as on a developer's machine, even when CI runs the tests.
  unset CI
}

check() {
  "$REPO/check" "$@"
}

# The fakes print each command's real `--version` output, and otherwise
# succeed silently, as when lint and the tests pass.
SHELLCHECK='case $1 in --version) printf "%s\n" "ShellCheck - shell script analysis tool" "version: 0.11.0" "license: GNU General Public License, version 3" "website: https://www.shellcheck.net" ;; esac'
BATS='case $1 in --version) echo "Bats 1.13.0" ;; esac'
NODE='case $1 in --version) echo v26.4.0 ;; esac'
NPM='case $1 in --version) echo 11.6.2 ;; esac'

# Bottles of shellcheck, bats-core and Node for the fake Homebrew to install.
shellcheck_bottle() { bottle shellcheck 0.11.0 shellcheck "$SHELLCHECK"; }
bats_bottle() { bottle bats-core 1.13.0 bats "$BATS"; }
node_bottle() {
  bottle node 26.4.0 node "$NODE"
  bottle node 26.4.0 npm "$NPM"
}

# work NAME: print each recorded call of the fake NAME that did some work,
# leaving out calls that only asked for its version.
work() {
  calls "$1" | while IFS= read -r call; do
    [ "$call" = "$1 --version" ] || echo "$call"
  done
}

@test "with shellcheck and bats-core missing, check lists them, asks once, installs them through Homebrew, then lints and tests" {
  fake_homebrew
  shellcheck_bottle
  bats_bottle

  run -0 check <<<y

  [ "$output" = "$(printf '%s\n' \
    "check: missing Requirements to install: shellcheck 0.11 or later, bats-core 1.5 or later" \
    "check: continue? [y/N] y" \
    "check: installing shellcheck" \
    "check: installing bats-core")" ]
  [ "$(brew_changes)" = "$(printf '%s\n' "brew install shellcheck" "brew install bats-core")" ]
  [ -n "$(work shellcheck)" ]
  [ "$(work bats)" = "bats test" ]
}

@test "with Node missing too, check installs it through Homebrew, as the tests run Node scripts" {
  rm "$FAKES/node" "$FAKES/npm"
  fake_homebrew
  shellcheck_bottle
  bats_bottle
  node_bottle

  run -0 check --yes </dev/null

  [ "$output" = "$(printf '%s\n' \
    "check: missing Requirements to install: shellcheck 0.11 or later, bats-core 1.5 or later, Node 20 or later" \
    "check: installing shellcheck" \
    "check: installing bats-core" \
    "check: installing Node")" ]
  [ "$(brew_changes)" = "$(printf '%s\n' "brew install shellcheck" "brew install bats-core" "brew install node")" ]
  [ "$(work bats)" = "bats test" ]
}

@test "declining installs nothing, and check stops before lint and tests" {
  fake_homebrew
  shellcheck_bottle
  bats_bottle

  run -1 check <<<n

  [ "$output" = "$(printf '%s\n' \
    "check: missing Requirements to install: shellcheck 0.11 or later, bats-core 1.5 or later" \
    "check: continue? [y/N] n" \
    "check: stopped without installing anything")" ]
  [ "$(brew_changes)" = "" ]
  [ "$(work shellcheck)$(work bats)" = "" ]
}

@test "check --yes installs the missing Requirements without asking" {
  fake_homebrew
  shellcheck_bottle
  bats_bottle

  run -0 check --yes </dev/null

  [ "$output" = "$(printf '%s\n' \
    "check: missing Requirements to install: shellcheck 0.11 or later, bats-core 1.5 or later" \
    "check: installing shellcheck" \
    "check: installing bats-core")" ]
  [ "$(brew_changes)" = "$(printf '%s\n' "brew install shellcheck" "brew install bats-core")" ]
}

@test "in CI, check installs only what's missing, without asking" {
  export CI=true
  fake_homebrew
  # As on GitHub's Ubuntu runner: shellcheck comes with the system, bats-core doesn't.
  fake shellcheck "$SHELLCHECK"
  bats_bottle

  run -0 check </dev/null

  [ "$output" = "$(printf '%s\n' \
    "check: missing Requirements to install: bats-core 1.5 or later" \
    "check: installing bats-core")" ]
  [ "$(brew_changes)" = "brew install bats-core" ]
}

@test "with shellcheck and bats-core present, check installs nothing and asks nothing, then lints and tests" {
  fake_homebrew
  formula shellcheck 0.11.0 shellcheck "$SHELLCHECK"
  formula bats-core 1.13.0 bats "$BATS"

  run -0 check </dev/null

  [ "$output" = "" ]
  [ "$(brew_changes)" = "" ]
  [ -n "$(work shellcheck)" ]
  [ "$(work bats)" = "bats test" ]
}

@test "with shellcheck and bats-core present and no Homebrew, check needs no Homebrew, so it installs nothing and asks nothing, then lints and tests" {
  hide brew
  # As from a version manager or the distro's packages, not Homebrew.
  fake shellcheck "$SHELLCHECK"
  fake bats "$BATS"

  run -0 check </dev/null

  [ "$output" = "" ]
  [ -n "$(work shellcheck)" ]
  [ "$(work bats)" = "bats test" ]
}

@test "check ensures Homebrew first when it has to install a Requirement through it" {
  hide brew
  # Whether Homebrew can be installed depends on the machine, so pin one
  # where it can.
  fake uname 'case $1 in -s) echo Darwin ;; -m) echo arm64 ;; esac'
  fake sudo
  homebrew_installer
  shellcheck_bottle
  bats_bottle

  run -0 check <<<y

  [ "$output" = "$(printf '%s\n' \
    "check: missing Requirements to install: Homebrew, shellcheck 0.11 or later, bats-core 1.5 or later" \
    "check: continue? [y/N] y" \
    "check: installing Homebrew" \
    "check: installing shellcheck" \
    "check: installing bats-core")" ]
  [ "$(calls homebrew-installer)" = "homebrew-installer NONINTERACTIVE=1" ]
  [ "$(brew_changes)" = "$(printf '%s\n' "brew install shellcheck" "brew install bats-core")" ]
}

@test "on an unsupported operating system, check stops before asking, installing, linting or testing, even with Homebrew" {
  fake uname 'case $1 in -s) echo FreeBSD ;; -m) echo amd64 ;; esac'
  fake_homebrew
  shellcheck_bottle
  bats_bottle

  run -1 check <<<y

  [ "$output" = "check: FreeBSD is unsupported. check runs only on macOS, and on Linux with apt-get or dnf." ]
  [ "$(brew_changes)" = "" ]
  [ "$(work shellcheck)$(work bats)" = "" ]
}

@test "check refuses an unknown option, before checking any Requirement" {
  fake_homebrew
  formula shellcheck 0.11.0 shellcheck "$SHELLCHECK"
  formula bats-core 1.13.0 bats "$BATS"

  run -1 check --bogus

  [ "$output" = "check: usage: ./check [--yes]" ]
  [ -z "$(calls)" ]
}
