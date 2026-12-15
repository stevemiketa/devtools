#!/usr/bin/env bats
# devtools-skill: read the command and its SOURCE, then ensure the
# Requirements, uv and SkillSpector among them.

load helpers.bash

setup() {
  setup_sandbox
  # Every Requirement starts missing, even where the system has its own copy.
  # Installers and package managers are only what a test fakes, so nothing
  # ever runs against the real machine.
  hide brew git node npx curl sudo sysctl uv skillspector
  # The machine is an Apple Silicon Mac.
  fake uname 'case $1 in -s) echo Darwin ;; -m) echo arm64 ;; esac'
}

skill() {
  "$REPO/bin/devtools-skill" "$@"
}

# Each of devtools-skill's Requirements, present at a version it accepts. The
# fakes print each command's real `--version` output. has_git and has_node
# need fake_homebrew first.
has_git() { formula git 2.54.0 git 'echo "git version 2.54.0"'; }
has_node() {
  formula node 26.4.0 node 'echo v26.4.0'
  formula node 26.4.0 npx 'echo 11.6.2'
}
# has_uv: uv in ~/.local/bin, where its official installer puts it.
has_uv() {
  fake_in "$HOME/.local/bin" uv "$(uv_script)"
  PATH=$HOME/.local/bin:$PATH
}
# has_skillspector VERSION: SkillSpector at VERSION in ~/.local/bin, where
# `uv tool install` puts its command.
has_skillspector() {
  fake_in "$HOME/.local/bin" skillspector "$(skillspector_script "$1")"
  PATH=$HOME/.local/bin:$PATH
}

# requirements_present: all of devtools-skill's Requirements are present.
requirements_present() {
  fake_homebrew
  has_git
  has_node
  has_uv
  has_skillspector 2.13.8
}

# skillspector_script VERSION: the script for a fake skillspector (see
# `fake`) at VERSION. Its --version prints what the real one's does.
skillspector_script() {
  printf 'case $1 in --version) echo "SkillSpector v%s" ;; esac\n' "$1"
}

# uv_script: the script for a fake uv (see `fake`). Its --version prints what
# the real one's does. Like `uv tool install [--python VERSION] NAME==VERSION`,
# it installs the package NAME at VERSION from the fake PyPI (see
# skillspector_on_pypi), putting its commands in ~/.local/bin, and fails as
# uv does when PyPI has no such version.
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
    mkdir -p "$HOME/.local/bin"
    cp "$package"/* "$HOME/.local/bin"
    ;;
esac
EOF
}

# skillspector_on_pypi VERSION: PyPI publishes SkillSpector at VERSION, for
# the fake uv to install (see uv_script).
skillspector_on_pypi() {
  fake_in "$BATS_TEST_TMPDIR/pypi/skillspector/$1" skillspector "$(skillspector_script "$1")"
}

# uv_installer: serve uv's official installer for a fake curl (see `serve`).
# Run with bash, it installs uv (see uv_script) in ~/.local/bin but leaves
# PATH alone, like the real one. Unless UV_NO_MODIFY_PATH is set to something
# other than 0, it also edits the shell startup files to add ~/.local/bin to
# PATH, as the real one does. Each run is recorded as a call of uv-installer
# (see `calls`), with the UV_NO_MODIFY_PATH it ran with.
uv_installer() {
  local download=$BATS_TEST_TMPDIR/uv-download
  fake_in "$download" uv "$(uv_script)"
  serve https://astral.sh/uv/install.sh "
printf '%s\n' \"uv-installer UV_NO_MODIFY_PATH=\${UV_NO_MODIFY_PATH-}\" >> '$CALLS'
mkdir -p \"\$HOME/.local/bin\"
mv '$download/uv' \"\$HOME/.local/bin/uv\"
if [ \"\${UV_NO_MODIFY_PATH:-0}\" = 0 ]; then
  for file in .profile .zshrc; do
    printf '%s\n' '. \"\$HOME/.local/bin/env\"' >> \"\$HOME/\$file\"
  done
fi"
}

@test "./install Installs devtools-skill into ~/bin as a link into the clone, and ./install --uninstall removes it" {
  run -0 "$REPO/install"

  [ "$(readlink "$HOME/bin/devtools-skill")" = "$REPO/bin/devtools-skill" ]
  has_line "install: installed $HOME/bin/devtools-skill"

  run -0 "$REPO/install" --uninstall

  [ ! -L "$HOME/bin/devtools-skill" ]
  has_line "install: removed $HOME/bin/devtools-skill"
}

@test "devtools-skill run through its ~/bin link finds the shared modules in the clone" {
  "$REPO/install"

  run -1 "$HOME/bin/devtools-skill"

  [ "$output" = "devtools-skill: usage: devtools-skill install SOURCE [--skill NAME]... [--yes]" ]
}

@test "no command, an unknown command or option, a missing or second SOURCE, or --skill without NAME stops with the usage line, before checking any Requirement" {
  usage="devtools-skill: usage: devtools-skill install SOURCE [--skill NAME]... [--yes]"

  run -1 skill
  [ "$output" = "$usage" ]

  run -1 skill bogus mattpocock/skills
  [ "$output" = "$usage" ]

  run -1 skill --yes install mattpocock/skills
  [ "$output" = "$usage" ]

  run -1 skill install mattpocock/skills --bogus
  [ "$output" = "$usage" ]

  run -1 skill install
  [ "$output" = "$usage" ]

  run -1 skill install --skill tdd --yes
  [ "$output" = "$usage" ]

  run -1 skill install mattpocock/skills vercel-labs/skills
  [ "$output" = "$usage" ]

  run -1 skill install mattpocock/skills --skill
  [ "$output" = "$usage" ]

  run -1 skill install mattpocock/skills --skill --yes
  [ "$output" = "$usage" ]

  [ -z "$(calls)" ]
}

@test "with every Requirement present, install asks nothing and installs nothing, then stops, as Installing isn't built yet" {
  requirements_present

  run -1 skill install mattpocock/skills --skill tdd --skill grill-me </dev/null

  [ "$output" = "devtools-skill: install is not implemented yet" ]
  [ "$(brew_changes)" = "" ]
  [ "$(calls curl)" = "" ]
  [ "$(calls uv)" = "uv --version" ]
}

@test "a SOURCE that isn't a GitHub owner/repo, such as a local path, a URL or owner/repo@ref, stops with a clear message, before checking any Requirement" {
  requirements_present
  mkdir -p my/skills

  # shellcheck disable=SC2088 # a ~ that the user's shell didn't expand
  for source in my/skills/ ./my/skills /tmp/skills '~/skills' . \
    https://github.com/mattpocock/skills git@github.com:mattpocock/skills.git \
    mattpocock/skills@v1.0 mattpocock/skills/skills/tdd mattpocock mattpocock/..; do
    run -1 skill install "$source" --yes
    [ "$output" = "devtools-skill: $source isn't a GitHub owner/repo, such as mattpocock/skills: only those can be pinned to a commit, so local paths, URLs and @refs aren't supported" ]
  done

  [ -z "$(calls)" ]
}

@test "missing uv and SkillSpector are listed together and the user is asked once; declining installs nothing" {
  fake_homebrew
  has_git
  has_node
  uv_installer
  skillspector_on_pypi 2.13.8

  run -1 skill install mattpocock/skills <<<n

  [ "$output" = "$(printf '%s\n' \
    "devtools-skill: missing Requirements to install: uv, SkillSpector 2.13.8 or later" \
    "devtools-skill: continue? [y/N] n" \
    "devtools-skill: stopped without installing anything")" ]
  [ "$(calls curl uv-installer uv)" = "" ]
}

@test "--yes installs uv with its official installer, which leaves the shell startup files alone, then SkillSpector with that uv in the same run, without asking" {
  fake_homebrew
  has_git
  has_node
  uv_installer
  skillspector_on_pypi 2.13.8

  run -1 skill install mattpocock/skills --yes </dev/null

  [ "$output" = "$(printf '%s\n' \
    "devtools-skill: missing Requirements to install: uv, SkillSpector 2.13.8 or later" \
    "devtools-skill: installing uv" \
    "devtools-skill: installing SkillSpector" \
    "devtools-skill: install is not implemented yet")" ]
  [ "$(calls curl uv-installer uv)" = "$(printf '%s\n' \
    "curl -fsSL https://astral.sh/uv/install.sh" \
    "uv-installer UV_NO_MODIFY_PATH=1" \
    "uv --version" \
    "uv tool install --python 3.13 skillspector==2.13.8")" ]
  [ ! -e "$HOME/.profile" ]
  [ ! -e "$HOME/.zshrc" ]
  [ "$(brew_changes)" = "" ]
}

@test "with uv present, missing SkillSpector is installed with exactly uv tool install --python 3.13 skillspector==2.13.8, and found later in the same run" {
  fake_homebrew
  has_git
  has_node
  has_uv
  skillspector_on_pypi 2.13.8
  skillspector_on_pypi 2.14.0

  run -1 skill install mattpocock/skills --yes

  [ "$(calls uv skillspector)" = "$(printf '%s\n' \
    "uv --version" \
    "uv tool install --python 3.13 skillspector==2.13.8" \
    "skillspector --version")" ]
  [ "$("$HOME/.local/bin/skillspector" --version)" = "SkillSpector v2.13.8" ]
  [ "${lines[${#lines[@]}-1]}" = "devtools-skill: install is not implemented yet" ]
}

@test "a failed uv tool install stops the run with uv's error and a clear message" {
  fake_homebrew
  has_git
  has_node
  has_uv # but PyPI has no SkillSpector 2.13.8

  run -1 skill install mattpocock/skills --yes

  [ "$output" = "$(printf '%s\n' \
    "devtools-skill: missing Requirements to install: SkillSpector 2.13.8 or later" \
    "devtools-skill: installing SkillSpector" \
    "  × No solution found when resolving dependencies:" \
    "  ╰─▶ Because there is no version of skillspector==2.13.8 and you require skillspector==2.13.8, we can conclude that your requirements are unsatisfiable." \
    "devtools-skill: uv tool install --python 3.13 skillspector==2.13.8 failed")" ]
}

@test "a SkillSpector older than 2.13.8 stops the run before asking anything, naming the uv tool install command that upgrades it" {
  fake_homebrew
  has_git
  has_node
  has_uv
  has_skillspector 2.13.0
  skillspector_on_pypi 2.13.8

  run -1 skill install mattpocock/skills <<<y

  [ "$output" = "devtools-skill: skillspector at $HOME/.local/bin/skillspector is version 2.13.0, but 2.13.8 or later is required. Homebrew didn't install it, so upgrade it yourself with \`uv tool install --python 3.13 skillspector==2.13.8\`, then run devtools-skill again." ]
  [ "$(calls uv)" = "uv --version" ]
}
