#!/usr/bin/env bats

load helpers.bash
setup() { setup_sandbox; }

@test "install creates ~/bin and Installs each Tool into it, as an absolute link into the clone" {
  cd "$REPO"

  run -0 ./install

  [ "$(readlink "$HOME/bin/devtools-bootstrap")" = "$REPO/bin/devtools-bootstrap" ]
  has_line "install: installed $HOME/bin/devtools-bootstrap"
}

@test "a Tool run through its ~/bin link finds the shared modules in the clone" {
  "$REPO/install"

  # The Bootstrap refuses this folder through the shared messages module.
  run -1 "$HOME/bin/devtools-bootstrap"

  [ "$output" = "devtools-bootstrap: $BATS_TEST_TMPDIR is not a git repository" ]
}

@test "install leaves a ~/bin entry with a Tool's name alone, with a warning naming it" {
  mkdir -p "$HOME/bin"
  printf '#!/bin/sh\necho mine\n' > "$HOME/bin/devtools-bootstrap"

  run -0 --separate-stderr "$REPO/install"

  [ "$(cat "$HOME/bin/devtools-bootstrap")" = "$(printf '#!/bin/sh\necho mine')" ]
  [ "$stderr" = "install: warning: $HOME/bin/devtools-bootstrap is not a devtools link, so it was left alone" ]
}

@test "re-running install changes nothing and succeeds" {
  "$REPO/install"
  before=$(ls -l "$HOME/bin")

  run -0 "$REPO/install"

  [ "$output" = "" ]
  [ "$(ls -l "$HOME/bin")" = "$before" ]
}

@test "install --uninstall removes devtools' ~/bin links and nothing else" {
  "$REPO/install"
  touch "$HOME/bin/mine"
  ln -s /elsewhere/bootstrap "$HOME/bin/other-bootstrap"

  run -0 "$REPO/install" --uninstall

  [ ! -L "$HOME/bin/devtools-bootstrap" ]
  has_line "install: removed $HOME/bin/devtools-bootstrap"
  [ "$(ls "$HOME/bin")" = "$(printf 'mine\nother-bootstrap')" ]
}

@test "install --uninstall leaves a ~/bin entry with a Tool's name alone when it isn't devtools' link" {
  mkdir -p "$HOME/bin"
  ln -s /another/clone/bin/devtools-bootstrap "$HOME/bin/devtools-bootstrap"

  run -0 "$REPO/install" --uninstall

  [ "$(readlink "$HOME/bin/devtools-bootstrap")" = "/another/clone/bin/devtools-bootstrap" ]
}

@test "install refuses an unknown argument without installing anything" {
  run -1 "$REPO/install" --bogus

  [ "$output" = "install: usage: ./install [--uninstall]" ]
  [ ! -e "$HOME/bin" ]
}

@test "make install and make uninstall are shortcuts for ./install" {
  run -0 make -C "$REPO" install
  [ "$(readlink "$HOME/bin/devtools-bootstrap")" = "$REPO/bin/devtools-bootstrap" ]

  run -0 make -C "$REPO" uninstall
  [ ! -L "$HOME/bin/devtools-bootstrap" ]
}
