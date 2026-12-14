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
  run -0 "$REPO/install"

  cmp "$REPO/config/devtools" "$HOME/.dotfiles/devtools"
  has_line "install: created $HOME/.dotfiles/devtools"
}

@test "re-running install overwrites an edited ~/.dotfiles/devtools with the repo's version, and says it was updated" {
  "$REPO/install"
  echo 'export EDITED=1' >> "$HOME/.dotfiles/devtools"

  run -0 "$REPO/install"

  cmp "$REPO/config/devtools" "$HOME/.dotfiles/devtools"
  [ "$output" = "install: updated $HOME/.dotfiles/devtools" ]
}

@test "the startup file puts ~/bin first on PATH, once, in bash" {
  "$REPO/install"

  run -0 path_after_sourcing_twice bash

  [ "$output" = "$HOME/bin:$FAKES:/usr/bin:/bin:/usr/sbin:/sbin" ]
}

@test "the startup file adds ~/.local/bin, where Claude Code installs, once it exists" {
  "$REPO/install"
  mkdir -p "$HOME/.local/bin"

  run -0 path_after_sourcing_twice bash

  [ "$output" = "$HOME/bin:$HOME/.local/bin:$FAKES:/usr/bin:/bin:/usr/sbin:/sbin" ]
}

@test "the startup file loads brew shellenv when brew is on PATH, without adding Homebrew to PATH twice" {
  "$REPO/install"
  fake_brew /opt/homebrew

  run -0 path_after_sourcing_twice bash

  [ "$output" = "$HOME/bin:/opt/homebrew/bin:/opt/homebrew/sbin:$FAKES:/usr/bin:/bin:/usr/sbin:/sbin" ]
}

@test "the startup file finds brew where Homebrew's installer puts it, so the next shell picks up a Homebrew the Bootstrap just installed" {
  "$REPO/install"
  fake_brew "$HOMEBREW"
  mkdir -p "$HOMEBREW/bin"
  mv "$FAKES/brew" "$HOMEBREW/bin/brew"

  run -0 path_after_sourcing_twice bash

  [ "$output" = "$HOME/bin:$HOMEBREW/bin:$HOMEBREW/sbin:$FAKES:/usr/bin:/bin:/usr/sbin:/sbin" ]
}

@test "the startup file leaves PATH entries the user repeated alone, and still adds none of its own or Homebrew's twice" {
  "$REPO/install"
  mkdir -p "$HOME/.local/bin"
  fake_brew /opt/homebrew
  # The user's own PATH lists /usr/bin twice.
  PATH=$PATH:/usr/bin

  run -0 path_after_sourcing_twice bash

  [ "$output" = "$HOME/bin:$HOME/.local/bin:/opt/homebrew/bin:/opt/homebrew/sbin:$FAKES:/usr/bin:/bin:/usr/sbin:/sbin:/usr/bin" ]
}

@test "the startup file works the same in zsh, and sourcing it twice leaves each PATH entry once" {
  command -v zsh >/dev/null || skip "zsh is not installed"
  "$REPO/install"
  mkdir -p "$HOME/.local/bin"
  fake_brew /opt/homebrew

  run -0 path_after_sourcing_twice zsh

  [ "$output" = "$HOME/bin:$HOME/.local/bin:/opt/homebrew/bin:/opt/homebrew/sbin:$FAKES:/usr/bin:/bin:/usr/sbin:/sbin" ]
}

@test "for zsh, install creates ~/.zshrc with the marked source line, and never creates a bash startup file" {
  SHELL=/bin/zsh run -0 "$REPO/install"

  [ "$(cat "$HOME/.zshrc")" = 'source "$HOME/.dotfiles/devtools" # added by devtools' ]
  [ ! -e "$HOME/.bash_profile" ]
  [ ! -e "$HOME/.bashrc" ]
  has_line "install: $HOME/.zshrc now sources $HOME/.dotfiles/devtools"
}

@test "install adds the source line at the end of an existing ~/.zshrc, keeping what's there, and never adds it twice" {
  printf 'export EDITOR=vi' > "$HOME/.zshrc"

  SHELL=/bin/zsh "$REPO/install"
  SHELL=/bin/zsh run -0 "$REPO/install"

  [ "$(cat "$HOME/.zshrc")" = "$(printf '%s\n' 'export EDITOR=vi' 'source "$HOME/.dotfiles/devtools" # added by devtools')" ]
  [ "$output" = "" ]
}

@test "for bash, only ~/.bash_profile gets the source line when ~/.bashrc exists too" {
  echo '. ~/.bashrc' > "$HOME/.bash_profile"
  echo 'set -o vi' > "$HOME/.bashrc"

  SHELL=/bin/bash run -0 "$REPO/install"

  [ "$(cat "$HOME/.bash_profile")" = "$(printf '%s\n' '. ~/.bashrc' 'source "$HOME/.dotfiles/devtools" # added by devtools')" ]
  [ "$(cat "$HOME/.bashrc")" = 'set -o vi' ]
  [ ! -e "$HOME/.zshrc" ]
  has_line "install: $HOME/.bash_profile now sources $HOME/.dotfiles/devtools"
}

@test "for bash, ~/.bashrc gets the source line when it's the only bash startup file" {
  echo 'set -o vi' > "$HOME/.bashrc"

  SHELL=/bin/bash run -0 "$REPO/install"

  [ "$(cat "$HOME/.bashrc")" = "$(printf '%s\n' 'set -o vi' 'source "$HOME/.dotfiles/devtools" # added by devtools')" ]
  [ ! -e "$HOME/.bash_profile" ]
  has_line "install: $HOME/.bashrc now sources $HOME/.dotfiles/devtools"
}

@test "for bash with neither startup file, install creates ~/.bash_profile on macOS" {
  fake uname 'case $1 in -s|"") echo Darwin ;; esac'

  SHELL=/bin/bash run -0 "$REPO/install"

  [ "$(cat "$HOME/.bash_profile")" = 'source "$HOME/.dotfiles/devtools" # added by devtools' ]
  [ ! -e "$HOME/.bashrc" ]
}

@test "for bash with neither startup file, install creates ~/.bashrc on Linux, so bash still reads ~/.profile" {
  fake uname 'case $1 in -s|"") echo Linux ;; esac'

  SHELL=/bin/bash run -0 "$REPO/install"

  [ "$(cat "$HOME/.bashrc")" = 'source "$HOME/.dotfiles/devtools" # added by devtools' ]
  [ ! -e "$HOME/.bash_profile" ]
}

@test "for a login shell other than bash or zsh, install changes no startup file and says how to load ~/.dotfiles/devtools" {
  SHELL=/usr/bin/fish run -0 --separate-stderr "$REPO/install"

  [ -f "$HOME/.dotfiles/devtools" ]
  [ ! -e "$HOME/.zshrc" ]
  [ ! -e "$HOME/.bash_profile" ]
  [ ! -e "$HOME/.bashrc" ]
  [ "$stderr" = "install: warning: fish isn't bash or zsh, so no startup file was changed; load $HOME/.dotfiles/devtools from yours" ]
}

@test "install --uninstall removes ~/.dotfiles/devtools and only the marked source lines, leaving the rest of each startup file" {
  echo 'export EDITOR=vi' > "$HOME/.zshrc"
  SHELL=/bin/zsh "$REPO/install"
  echo 'alias ll="ls -l"' >> "$HOME/.zshrc"
  echo 'set -o vi' > "$HOME/.bash_profile"
  SHELL=/bin/bash "$REPO/install"
  # A source line the user wrote isn't marked, so it isn't devtools'.
  echo 'source "$HOME/.dotfiles/devtools"' > "$HOME/.bashrc"

  run -0 "$REPO/install" --uninstall

  [ ! -e "$HOME/.dotfiles/devtools" ]
  [ "$(cat "$HOME/.zshrc")" = "$(printf '%s\n' 'export EDITOR=vi' 'alias ll="ls -l"')" ]
  [ "$(cat "$HOME/.bash_profile")" = 'set -o vi' ]
  [ "$(cat "$HOME/.bashrc")" = 'source "$HOME/.dotfiles/devtools"' ]
  has_line "install: removed $HOME/.dotfiles/devtools"
  has_line "install: $HOME/.zshrc no longer sources $HOME/.dotfiles/devtools"
  has_line "install: $HOME/.bash_profile no longer sources $HOME/.dotfiles/devtools"
}

@test "install and uninstall never touch the other files in ~/.dotfiles" {
  mkdir -p "$HOME/.dotfiles/.dotfiles"
  echo 'export LANG=C' > "$HOME/.dotfiles/profile"
  echo 'alias ll="ls -l"' > "$HOME/.dotfiles/alias"
  echo 'mkcd() { mkdir -p "$1" && cd "$1"; }' > "$HOME/.dotfiles/function"
  echo 'inner' > "$HOME/.dotfiles/.dotfiles/profile"
  others() {
    (cd "$HOME/.dotfiles" && ls -l profile alias function .dotfiles && cksum profile alias function .dotfiles/profile)
  }
  before=$(others)

  "$REPO/install"
  [ "$(others)" = "$before" ]

  "$REPO/install" --uninstall
  [ "$(others)" = "$before" ]
}
