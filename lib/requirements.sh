# shellcheck shell=bash
# Requirements: third-party software a Tool needs (see GLOSSARY.md). Needs
# lib/messages.sh and lib/platform.sh.
#
# A Tool declares the Requirements it needs, then ensures them in one call:
#
#   ensure_requirements --ask homebrew git 'node>=22.20' gh claude-code
#
# NAME>=VERSION accepts VERSION or later; a bare NAME accepts any version.
# Ensuring Requirements stops on a platform devtools doesn't support (see
# lib/platform.sh), whether or not anything is missing.

# Requirement definitions -----------------------------------------------------
#
# One function per Requirement, named requirement_NAME (with any - in NAME
# written as _). It sets:
#
#   req_label     how messages name the Requirement
#   req_commands  the commands that must all be found on PATH. The first is
#                 the one whose version is read.
#   req_version   a regex for the version in that command's `--version`
#                 output, tried on each line; its first group is the version
#   req_formula   the Homebrew formula that installs it, with `brew install`.
#                 It then needs Homebrew (see req_needs).
#   req_install   or instead, a function that installs it, and puts its
#                 commands on PATH
#   req_needs     optionally, the Requirement that req_install runs, such as
#                 uv. It is then ensured first, when this is missing, whether
#                 or not the Tool declares it.
#   req_installable  optionally, a function that stops the Tool, through
#                 die, when req_install can't work on this machine. It runs
#                 when the Requirement is missing, before asking to install
#                 anything.
#   req_upgrade   optionally, the one command that upgrades a too-old copy,
#                 whoever installed it, such as SkillSpector's, which must
#                 be an exact version. The Tool never runs it: it stops,
#                 naming it, and never runs `brew upgrade` for it either.
#
# Otherwise a too-old Requirement is upgraded the same way whatever it is:
# with `brew upgrade` when Homebrew installed the copy found, and otherwise
# not at all (see ensure_requirements).

requirement_homebrew() {
  req_label=Homebrew
  req_commands=brew
  req_version='^Homebrew ([0-9]+(\.[0-9]+)*)'
  req_install=install_homebrew
  req_installable=homebrew_installable
}

# homebrew_installable: stop unless install_homebrew can install Homebrew on
# this supported platform: anywhere but on an Intel Mac, since Homebrew's
# installer refuses those.
homebrew_installable() {
  [ "$(platform)" = macos ] && [ "$(uname -m)" != arm64 ] || return 0
  # Under Rosetta, Apple Silicon reports itself as Intel, and so would
  # Homebrew's installer.
  if [ "$(sysctl -n sysctl.proc_translated 2>/dev/null)" = 1 ]; then
    die "Homebrew is missing, and this shell runs under Rosetta, where Homebrew's installer takes this Mac for an Intel Mac and refuses it. Run ${0##*/} again from a native arm64 terminal."
  fi
  die "Homebrew is missing, and it can no longer be installed on Intel Macs: its installer supports only Apple Silicon."
}

# install_homebrew: install Homebrew with its official installer, then put
# brew on this run's PATH.
install_homebrew() {
  # Unattended, the installer only tries sudo without a password, and
  # without sudo it skips the Command Line Tools. So ask for it once, here.
  sudo -v || die "installing Homebrew needs sudo"
  install_homebrew_prerequisites
  run_installer Homebrew https://raw.githubusercontent.com/Homebrew/install/HEAD/install.sh NONINTERACTIVE=1
  put_homebrew_on_path
}

# install_homebrew_prerequisites: on Linux, install what Homebrew's installer
# needs with the distro's package manager. On macOS, the installer brings
# what it needs itself. Homebrew's docs leave git out of dnf's list, but its
# installer stops without it.
install_homebrew_prerequisites() {
  case $(platform) in
    apt-get)
      info "installing Homebrew's prerequisites with apt-get"
      sudo apt-get update || die "sudo apt-get update failed"
      sudo DEBIAN_FRONTEND=noninteractive apt-get install -y build-essential procps curl file git ||
        die "sudo apt-get install failed"
      ;;
    dnf)
      info "installing Homebrew's prerequisites with dnf"
      sudo dnf -y group install development-tools || die "sudo dnf group install failed"
      sudo dnf -y install procps-ng curl file git || die "sudo dnf install failed"
      ;;
  esac
}

# put_homebrew_on_path: load `brew shellenv` from where Homebrew's installer
# puts brew, which isn't on PATH yet: the first of its prefixes on Apple
# Silicon, Intel Macs and Linux that has it. config/devtools looks in the
# same places, in the same order.
#
# Test seam: DEVTOOLS_HOMEBREW_PREFIXES (colon-separated) replaces those
# prefixes, as it does in config/devtools. They're fixed folders that can't
# be faked through PATH, so the tests point it at a sandbox folder instead of
# the machine's own Homebrew. Nothing else sets it.
put_homebrew_on_path() {
  local rest=${DEVTOOLS_HOMEBREW_PREFIXES:-/opt/homebrew:/usr/local:/home/linuxbrew/.linuxbrew}: prefix
  while [ -n "$rest" ]; do
    prefix=${rest%%:*}
    rest=${rest#*:}
    if [ -n "$prefix" ] && [ -x "$prefix/bin/brew" ]; then
      eval "$("$prefix/bin/brew" shellenv bash)"
      return 0
    fi
  done
}

# run_installer LABEL URL [NAME=VALUE...]: download the installer script at
# URL, then run it with bash, with NAME=VALUE... in its environment.
# Downloading it whole first means a broken download never runs.
run_installer() {
  local label=$1 url=$2 script
  shift 2
  script=$(curl -fsSL "$url") || die "couldn't download $label's installer from $url"
  env "$@" /bin/bash -c "$script" || die "$label's installer failed"
}

requirement_git() {
  req_label=git
  req_commands=git
  req_version='^git version ([0-9]+(\.[0-9]+)*)'
  req_formula=git
}

# Node, with npm, which installs the skills package (see lib/evaluation.sh).
# A Node without npm, such as Debian's nodejs package, counts as missing.
requirement_node() {
  req_label=Node
  req_commands='node npm'
  req_version='^v([0-9]+(\.[0-9]+)*)'
  req_formula=node
}

requirement_gh() {
  req_label=gh
  req_commands=gh
  req_version='^gh version ([0-9]+(\.[0-9]+)*)'
  req_formula=gh
}

requirement_claude_code() {
  req_label='Claude Code'
  req_commands=claude
  req_version='^([0-9]+(\.[0-9]+)*) \(Claude Code\)'
  req_install=install_claude_code
}

# install_claude_code: install Claude Code with its official installer, the
# same on macOS and Linux, then put claude on this run's PATH. The installer
# refuses to run under sudo.
install_claude_code() {
  run_installer 'Claude Code' https://claude.ai/install.sh
  # It puts claude in ~/.local/bin, but leaves PATH alone.
  PATH=$HOME/.local/bin:$PATH
}

requirement_uv() {
  req_label=uv
  req_commands=uv
  req_version='^uv ([0-9]+(\.[0-9]+)*)'
  req_install=install_uv
}

# install_uv: install uv with its official installer, the same on macOS and
# Linux, into ~/.local/bin, then put uv on this run's PATH. UV_INSTALL_DIR
# keeps it there even when XDG_BIN_HOME or XDG_DATA_HOME is set, which the
# installer would otherwise prefer. UV_NO_MODIFY_PATH=1 stops the installer
# from editing shell startup files: config/devtools already puts ~/.local/bin
# on PATH.
install_uv() {
  run_installer uv https://astral.sh/uv/install.sh UV_INSTALL_DIR="$HOME/.local/bin" UV_NO_MODIFY_PATH=1
  PATH=$HOME/.local/bin:$PATH
}

# The one version of SkillSpector that devtools installs. Tools declare it as
# "skillspector>=$SKILLSPECTOR_VERSION".
SKILLSPECTOR_VERSION=2.13.8

# The command that installs it, at that version, as a uv tool with a
# prebuilt Python: what install_skillspector runs, and what the message that
# stops for a too-old one names.
SKILLSPECTOR_INSTALL=(uv tool install --python 3.13 "skillspector==$SKILLSPECTOR_VERSION")

# SkillSpector comes from uv, not Homebrew: Homebrew has no prebuilt
# skillspector for Intel Macs, where it compiles it from source for hours.
requirement_skillspector() {
  req_label=SkillSpector
  req_commands=skillspector
  req_version='^SkillSpector v([0-9]+(\.[0-9]+)*)'
  req_install=install_skillspector
  req_needs=uv
  req_upgrade="${SKILLSPECTOR_INSTALL[*]}"
}

# install_skillspector: install SkillSpector with SKILLSPECTOR_INSTALL, its
# command into ~/.local/bin, then put skillspector on this run's PATH.
# UV_TOOL_BIN_DIR keeps it there even when XDG_BIN_HOME or XDG_DATA_HOME is
# set, which uv would otherwise prefer.
install_skillspector() {
  UV_TOOL_BIN_DIR=$HOME/.local/bin "${SKILLSPECTOR_INSTALL[@]}" || die "${SKILLSPECTOR_INSTALL[*]} failed"
  PATH=$HOME/.local/bin:$PATH
}

requirement_shellcheck() {
  req_label=shellcheck
  req_commands=shellcheck
  req_version='^version: ([0-9]+(\.[0-9]+)*)'
  req_formula=shellcheck
}

requirement_bats_core() {
  req_label=bats-core
  req_commands=bats
  req_version='^Bats ([0-9]+(\.[0-9]+)*)'
  req_formula=bats-core
}

# Ensuring Requirements --------------------------------------------------------

# ensure_requirements --ask|--yes REQUIREMENT...
#
# Check every REQUIREMENT without changing anything, plus the Requirement that
# a missing one installs through, such as Homebrew (see req_needs). List the
# missing ones and the too-old ones that Homebrew installed, then ask once
# whether to continue (--ask) or don't ask (--yes). Then, in order, check each
# of them again and act on what's found by then: install it when it's
# missing, upgrade it with `brew upgrade` when it's too old, and skip it when
# it's present, because installing an earlier one brought it.
#
# Stops the Tool, through die, on an unsupported platform, when the user
# declines, when a missing Requirement can't be installed on this machine, or
# when a too-old Requirement wasn't installed by Homebrew or has its own
# req_upgrade.
ensure_requirements() {
  local confirm=$1 requirement planned missing="" too_old="" action formula
  local declared=" " needed="" brought_in brought_in_missing=""
  shift
  ensure_supported_platform
  planned=() brought_in=()
  for requirement in "$@"; do
    check_requirement "$requirement"
    declared="$declared$req_name "
    case $req_state in
      present) continue ;;
      missing)
        [ -z "$req_installable" ] || "$req_installable"
        needed="$needed $req_needs"
        missing="$missing${missing:+, }$(describe_requirement)"
        ;;
      too-old)
        stop_unless_brew_upgrades
        too_old="$too_old${too_old:+; }$(describe_too_old)"
        ;;
    esac
    planned+=("$requirement")
  done
  [ ${#planned[@]} -gt 0 ] || return 0
  # A Tool that doesn't declare the Requirement that a missing one installs
  # through gets it anyway, first, when it's missing too.
  for requirement in $needed; do
    case $declared in *" $requirement "*) continue ;; esac
    declared="$declared$requirement "
    check_requirement "$requirement"
    [ "$req_state" = missing ] || continue
    [ -z "$req_installable" ] || "$req_installable"
    brought_in+=("$requirement")
    brought_in_missing="$brought_in_missing$(describe_requirement), "
  done
  if [ ${#brought_in[@]} -gt 0 ]; then
    planned=("${brought_in[@]}" "${planned[@]}")
    missing=$brought_in_missing$missing
  fi

  [ -z "$missing" ] || info "missing Requirements to install: $missing"
  [ -z "$too_old" ] || info "too-old Requirements to upgrade with Homebrew: $too_old"
  if [ "$confirm" = --ask ] && ! ask "continue?"; then
    die "stopped without installing anything"
  fi

  for requirement in "${planned[@]}"; do
    # Installing an earlier Requirement can bring this one with it, such as
    # git with Homebrew's prerequisites on Linux, or with the Command Line
    # Tools that Homebrew's installer installs on macOS.
    check_requirement "$requirement"
    case $req_state in
      present)
        info "skipping $req_label: it's present now"
        continue
        ;;
      missing)
        action=installing
        info "$action $req_label"
        if [ -n "$req_install" ]; then
          "$req_install"
        else
          brew install "$req_formula" || die "brew install $req_formula failed"
        fi
        ;;
      too-old)
        stop_unless_brew_upgrades
        action=upgrading
        info "$action $req_label"
        formula=$(homebrew_formula "$req_path")
        brew upgrade "$formula" || die "brew upgrade $formula failed"
        ;;
    esac

    # Check it again, as a later step will use it.
    hash -r
    check_requirement "$requirement"
    case $req_state in
      missing) die "$req_label still isn't on PATH, even after $action it" ;;
      too-old) die "$(describe_too_old), even after $action it" ;;
    esac
  done
}

# stop_unless_brew_upgrades: stop the Tool, through die, unless `brew
# upgrade` upgrades the loaded too-old Requirement: Homebrew installed the
# copy found, and the definition has no req_upgrade of its own. A copy that
# isn't Homebrew's is left to the user's own version manager, and one with
# req_upgrade to that command, which the message names.
stop_unless_brew_upgrades() {
  [ -z "$req_upgrade" ] ||
    die "$(describe_too_old). Upgrade it yourself with \`$req_upgrade\`, then run ${0##*/} again."
  homebrew_formula "$req_path" >/dev/null ||
    die "$(describe_too_old). Homebrew didn't install it, so upgrade it yourself, then run ${0##*/} again."
}

# homebrew_formula PATH: print the Homebrew formula that the command at PATH
# belongs to. Fails when Homebrew didn't install it: there is no brew, or
# PATH doesn't resolve into Homebrew's Cellar. (Homebrew's prefix isn't
# enough: on Intel Macs it is /usr/local, which other installers share.)
homebrew_formula() {
  local cellar resolved
  command -v brew >/dev/null || return 1
  cellar=$(brew --cellar) || return 1
  cellar=$(cd -P "$cellar" 2>/dev/null && pwd) || return 1
  resolved=$(resolve_path "$1") || return 1
  case $resolved in
    "$cellar"/*/*) resolved=${resolved#"$cellar"/} ;;
    *) return 1 ;;
  esac
  printf '%s\n' "${resolved%%/*}"
}

# resolve_path PATH: print PATH with every symlink resolved, both PATH's own
# and its folders'. Pure bash and readlink, since `readlink -f` is missing
# from older macOS.
resolve_path() {
  local path=$1 link folder
  while [ -L "$path" ]; do
    link=$(readlink "$path")
    case $link in
      /*) path=$link ;;
      *) path=${path%/*}/$link ;;
    esac
  done
  folder=$(cd -P "${path%/*}" && pwd) || return 1
  printf '%s/%s\n' "$folder" "${path##*/}"
}

# check_requirement NAME[>=VERSION]: load NAME's definition into the req_*
# variables, and set req_state to present, missing or too-old. When found,
# req_path is where its first command was found and req_found its version.
check_requirement() {
  local command output line
  req_name=${1%%>=*}
  req_minimum=
  case $1 in *'>='*) req_minimum=${1#*>=} ;; esac
  req_formula="" req_install="" req_needs="" req_installable="" req_upgrade=""
  "requirement_${req_name//-/_}"
  [ -z "$req_formula" ] || req_needs=homebrew

  req_state=missing req_path="" req_found=""
  for command in $req_commands; do
    command -v "$command" >/dev/null || return 0
  done
  req_path=$(command -v "${req_commands%% *}")
  # A copy that can't report its version doesn't work, so it counts as
  # missing: for example macOS's git, before the developer tools are installed.
  output=$("$req_path" --version 2>/dev/null) || return 0
  while IFS= read -r line; do
    if [[ $line =~ $req_version ]]; then
      req_found=${BASH_REMATCH[1]}
      break
    fi
  done <<<"$output"

  if [ -z "$req_minimum" ] || version_at_least "$req_found" "$req_minimum"; then
    req_state=present
  else
    req_state=too-old
  fi
}

# version_at_least FOUND MINIMUM: succeed when the dotted version FOUND is
# MINIMUM or later. Only as many parts as MINIMUM has are compared, and
# missing parts count as 0.
version_at_least() {
  local found=$1 minimum=$2 f m
  while [ -n "$minimum" ]; do
    f=${found%%.*} m=${minimum%%.*}
    [ "${f:-0}" -gt "$m" ] && return 0
    [ "${f:-0}" -lt "$m" ] && return 1
    case $found in *.*) found=${found#*.} ;; *) found="" ;; esac
    case $minimum in *.*) minimum=${minimum#*.} ;; *) minimum="" ;; esac
  done
  return 0
}

# describe_requirement: the loaded Requirement's label, with its minimum version.
describe_requirement() {
  printf '%s%s\n' "$req_label" "${req_minimum:+ $req_minimum or later}"
}

# describe_too_old: what was found of the loaded Requirement, and what's required.
describe_too_old() {
  printf '%s at %s is version %s, but %s or later is required\n' \
    "${req_commands%% *}" "$req_path" "${req_found:-unknown}" "$req_minimum"
}
