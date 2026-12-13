#!/usr/bin/env bats
# ./install wires the user's shell startup through ~/.dotfiles/devtools.

load helpers.bash

setup() {
  setup_sandbox
  # Where Homebrew's installer would put Homebrew, inside the sandbox. The
  # startup file looks here instead of the real /opt/homebrew, /usr/local and
  # /home/linuxbrew/.linuxbrew, so the machine's own Homebrew stays hidden.
  HOMEBREW=$BATS_TEST_TMPDIR/homebrew
  export DEVTOOLS_HOMEBREW_PREFIXES=$HOMEBREW
}

# path_after_sourcing_twice SHELL: print PATH after a SHELL session sources
# ~/.dotfiles/devtools twice, as when a startup file is reloaded.
path_after_sourcing_twice() {
  "$1" -c '. "$HOME/.dotfiles/devtools"; . "$HOME/.dotfiles/devtools"; printf "%s\n" "$PATH"'
}

# fake_brew PREFIX: fake a brew, installed in PREFIX, whose `brew shellenv`
# prints what Homebrew's Library/Homebrew/cmd/shellenv.sh prints for bash:
# nothing when PATH already starts with PREFIX/bin:PREFIX/sbin, otherwise
# exports that put them in front of PATH.
fake_brew() {
  local prefix=$1
  fake brew "$(cat <<EOF
[ "\$1" = shellenv ] || exit 1
[[ "\$PATH:" != "$prefix/bin:$prefix/sbin:"* ]] || exit 0
cat <<'SHELLENV'
export HOMEBREW_PREFIX="$prefix";
export HOMEBREW_CELLAR="$prefix/Cellar";
export HOMEBREW_REPOSITORY="$prefix/Homebrew";
export PATH="$prefix/bin:$prefix/sbin\${PATH+:\$PATH}";
[ -z "\${MANPATH-}" ] || { export MANPATH="\${MANPATH%"\${MANPATH##*[!:]}"}"; export MANPATH=":\${MANPATH#"\${MANPATH%%[!:]*}"}"; };
export INFOPATH="$prefix/share/info:\${INFOPATH:-}";
SHELLENV
EOF
)"
}

@test "install copies the repo's startup file to ~/.dotfiles/devtools, creating ~/.dotfiles, and says so" {
  export SHELL=/bin/zsh

  run -0 "$REPO/install"

  cmp "$REPO/config/devtools" "$HOME/.dotfiles/devtools"
  has_line "install: created $HOME/.dotfiles/devtools"
}

@test "re-running install overwrites an edited ~/.dotfiles/devtools with the repo's version, and says it was updated" {
  export SHELL=/bin/zsh
  "$REPO/install"
  echo 'export EDITED=1' >> "$HOME/.dotfiles/devtools"

  run -0 "$REPO/install"

  cmp "$REPO/config/devtools" "$HOME/.dotfiles/devtools"
  [ "$output" = "install: updated $HOME/.dotfiles/devtools" ]
}

@test "the startup file puts ~/bin first on PATH, once, in bash" {
  SHELL=/bin/bash "$REPO/install"

  run -0 path_after_sourcing_twice bash

  [ "$output" = "$HOME/bin:$FAKES:/usr/bin:/bin:/usr/sbin:/sbin" ]
}

@test "the startup file adds ~/.local/bin, where Claude Code installs, once it exists" {
  SHELL=/bin/bash "$REPO/install"
  mkdir -p "$HOME/.local/bin"

  run -0 path_after_sourcing_twice bash

  [ "$output" = "$HOME/bin:$HOME/.local/bin:$FAKES:/usr/bin:/bin:/usr/sbin:/sbin" ]
}

@test "the startup file loads brew shellenv when brew is on PATH, without adding Homebrew to PATH twice" {
  SHELL=/bin/bash "$REPO/install"
  fake_brew /opt/homebrew

  run -0 path_after_sourcing_twice bash

  [ "$output" = "$HOME/bin:/opt/homebrew/bin:/opt/homebrew/sbin:$FAKES:/usr/bin:/bin:/usr/sbin:/sbin" ]
}

@test "the startup file finds brew where Homebrew's installer puts it, so the next shell picks up a Homebrew the Bootstrap just installed" {
  SHELL=/bin/bash "$REPO/install"
  fake_brew "$HOMEBREW"
  mkdir -p "$HOMEBREW/bin"
  mv "$FAKES/brew" "$HOMEBREW/bin/brew"

  run -0 path_after_sourcing_twice bash

  [ "$output" = "$HOME/bin:$HOMEBREW/bin:$HOMEBREW/sbin:$FAKES:/usr/bin:/bin:/usr/sbin:/sbin" ]
}

@test "the startup file works the same in zsh, and sourcing it twice leaves each PATH entry once" {
  command -v zsh >/dev/null || skip "zsh is not installed"
  SHELL=/bin/zsh "$REPO/install"
  mkdir -p "$HOME/.local/bin"
  fake_brew /opt/homebrew

  run -0 path_after_sourcing_twice zsh

  [ "$output" = "$HOME/bin:$HOME/.local/bin:/opt/homebrew/bin:/opt/homebrew/sbin:$FAKES:/usr/bin:/bin:/usr/sbin:/sbin" ]
}
