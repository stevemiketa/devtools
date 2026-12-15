# shellcheck shell=bash
# Evaluation (see GLOSSARY.md): the security check, with SkillSpector, of a
# skill at the exact version about to enter the Skill store, and the one
# pinned fetch it's both Evaluated and Installed from (ADR-0002). Needs
# lib/messages.sh, and git, Node, npm and SkillSpector on PATH.
#
# A Tool works on one source at a time, through one open fetch, with these
# functions:
#
#   open_fetch SOURCE [COMMIT]    pin the GitHub owner/repo SOURCE to COMMIT,
#                                 by default its default branch's commit, and
#                                 fetch it once
#   fetch_skill_names             print the name of each skill it publishes
#   fetch_publishes NAME          succeed when it publishes the skill NAME
#   evaluate_and_install NAME...  Evaluate each skill NAME in the fetch, then
#                                 Install those that pass from that same
#                                 fetch. Sets refused_skills, the Refused ones.
#   accept_findings NAME REASON   or else Accept the findings in the skill
#                                 NAME, which Evaluation then doesn't count
#   close_fetch                   delete the fetch
#
# and default_branch_commit SOURCE, which prints the commit that open_fetch
# pins to by default, for a caller to compare with before fetching. The
# other functions here are internal to this module.
#
# Every function stops the Tool, through die, on anything that isn't a
# verdict: a fetch, scan or Install that failed, or a report it can't read.
# Then nothing more from that source is Installed.
#
# open_fetch sets the Tool's EXIT, HUP, INT and TERM traps, to delete the
# fetch however the Tool ends: success, Refusal, failure or interruption.
#
# Why the fetch is a running process: the skills package Installs only from
# a fetch made in the same Node process (see lib/evaluation.mjs). So
# open_fetch starts lib/evaluation.mjs, which fetches, lists the skills and
# then waits, while bash runs SkillSpector on their folders, for the names to
# Install. The two talk through two named pipes in a temporary folder that
# this module owns, along with the fetch and SkillSpector's reports.

# The skills package: the folder npm installs it into, and the npm package
# spec that pins it, so that its API, lock and folder layout can't change
# underneath devtools.
SKILLS_PACKAGE=$HOME/.local/share/devtools
SKILLS_PACKAGE_SPEC=skills@1.10.1

# The Node helper, next to this file.
EVALUATION_HELPER=${BASH_SOURCE[0]%/*}/evaluation.mjs

# Where the Accepted findings are, committed to devtools: one SkillSpector
# baseline per skill, at OWNER/REPO/NAME.yaml (see baseline_file). Per skill,
# because a baseline's entries don't record which skill they're from, so a
# shared one couldn't Accept one skill's findings again or drop them.
SKILLSPECTOR_BASELINES=$(cd "${BASH_SOURCE[0]%/*}/.." && pwd -P)/config/skillspector-baselines

# How many of a Refused skill's findings are printed, most severe first.
TOP_FINDINGS=5

# The open fetch: its source, as given, the commit it's pinned to, the
# folder it's in, and the name and folder (relative to fetch_root) of each
# skill it publishes, in two arrays of the same length (bash 3.2 has no
# associative arrays). Then the temporary folder holding it all, and the
# helper's process.
fetch_source="" fetch_commit="" fetch_root="" fetch_names=() fetch_relative_folders=()
fetch_work="" fetch_pid="" fetch_scans=0
# The results: the last skill's verdict, and the skills that
# evaluate_and_install Refused.
verdict="" refused_skills=()

# open_fetch SOURCE [COMMIT]: fetch the GitHub owner/repo SOURCE once, at the
# full commit SHA COMMIT, or else at its default branch's commit, closing any
# fetch open already. Installs the skills package first, if it isn't yet.
open_fetch() {
  local kind name path listed=""
  close_fetch
  trap close_fetch EXIT
  trap 'exit 129' HUP
  trap 'exit 130' INT
  trap 'exit 143' TERM

  fetch_source=$1
  if [ -n "${2:-}" ]; then
    fetch_commit=$2
  else
    fetch_commit=$(default_branch_commit "$1") || exit
  fi
  ensure_skills_package
  fetch_work=$(mktemp -d "${TMPDIR:-/tmp}/devtools-skill.XXXXXX") ||
    die "couldn't make a temporary folder for the fetch of $1"
  # SkillSpector refuses to scan or report through a folder that's a link,
  # unless the system owns it, so this path has none.
  fetch_work=$(cd "$fetch_work" && pwd -P) || die "couldn't open the temporary folder $fetch_work"
  mkdir "$fetch_work/fetch" "$fetch_work/reports" || die "couldn't fill the temporary folder $fetch_work"
  mkfifo "$fetch_work/requests" "$fetch_work/replies" || die "couldn't make pipes in $fetch_work"

  # The fetch lands in the helper's TMPDIR, inside fetch_work.
  TMPDIR=$fetch_work/fetch node "$EVALUATION_HELPER" fetch "$SKILLS_PACKAGE" "$1" "$fetch_commit" \
    <"$fetch_work/requests" >"$fetch_work/replies" &
  fetch_pid=$!
  # In the order the helper opens them, or both would wait forever.
  exec 7>"$fetch_work/requests" 8<"$fetch_work/replies"

  fetch_root="" fetch_names=() fetch_relative_folders=()
  while IFS=$'\t' read -r kind name path; do
    case $kind in
      root) fetch_root=$name ;;
      skill) fetch_names+=("$name") && fetch_relative_folders+=("$path") ;;
      listed) listed=1 && break ;;
    esac
  done <&8
  [ -n "$listed" ] || die "couldn't fetch $1 at $fetch_commit"
}

# default_branch_commit SOURCE: print the full SHA of the commit at the tip
# of the GitHub owner/repo SOURCE's default branch. git mustn't ask for a
# username when SOURCE doesn't exist.
default_branch_commit() {
  local output commit
  output=$(GIT_TERMINAL_PROMPT=0 git ls-remote "https://github.com/$1.git" HEAD) ||
    die "couldn't find $1's default branch on GitHub"
  commit=${output%%$'\t'*}
  [[ $commit =~ ^[0-9a-f]{40}$ ]] || die "couldn't read the commit of $1's default branch from git ls-remote"
  printf '%s\n' "$commit"
}

# ensure_skills_package: install the skills package with npm into
# SKILLS_PACKAGE, at the version that SKILLS_PACKAGE_SPEC pins, unless that
# version is there already.
ensure_skills_package() {
  local manifest=$SKILLS_PACKAGE/node_modules/skills/package.json line
  local version_line='^  "version": "([^"]*)"'
  if [ -f "$manifest" ]; then
    while IFS= read -r line; do
      [[ $line =~ $version_line ]] || continue
      [ "${BASH_REMATCH[1]}" != "${SKILLS_PACKAGE_SPEC#*@}" ] || return 0
      break
    done <"$manifest"
  fi
  info "installing $SKILLS_PACKAGE_SPEC into $SKILLS_PACKAGE with npm"
  # --save-exact, or npm records a range, ^1.10.1, in SKILLS_PACKAGE. The
  # rest keep npm to the install: no scripts, and no notices.
  npm install --prefix "$SKILLS_PACKAGE" --save-exact --ignore-scripts --no-audit --no-fund \
    --no-update-notifier "$SKILLS_PACKAGE_SPEC" || die "couldn't install $SKILLS_PACKAGE_SPEC into $SKILLS_PACKAGE with npm"
}

# close_fetch: delete the open fetch, if any, with SkillSpector's reports,
# and stop the helper. Safe to run again.
close_fetch() {
  exec 7>&- 8<&-
  if [ -n "$fetch_pid" ]; then
    kill "$fetch_pid" 2>/dev/null || true
    wait "$fetch_pid" 2>/dev/null || true
    fetch_pid=""
  fi
  if [ -n "$fetch_work" ]; then
    rm -rf "$fetch_work"
    fetch_work=""
  fi
}

# fetch_skill_names: print the name of each skill the open fetch publishes,
# one per line, in the order the skills package lists them.
fetch_skill_names() {
  [ ${#fetch_names[@]} -eq 0 ] || printf '%s\n' "${fetch_names[@]}"
}

# fetch_publishes NAME: succeed when the open fetch publishes a skill NAME.
fetch_publishes() {
  fetch_relative_folder "$1" >/dev/null
}

# fetch_relative_folder NAME: print the folder of the skill NAME in the open
# fetch, relative to the fetch's own folder, fetch_root; . for the fetch's
# own. Fails when the fetch has no such skill.
fetch_relative_folder() {
  local i=0
  while [ "$i" -lt ${#fetch_names[@]} ]; do
    if [ "${fetch_names[$i]}" = "$1" ]; then
      printf '%s\n' "${fetch_relative_folders[$i]}"
      return 0
    fi
    i=$((i + 1))
  done
  return 1
}

# fetch_absolute_folder NAME: print the absolute path of the folder of the
# skill NAME in the open fetch. Fails when the fetch has no such skill.
fetch_absolute_folder() {
  local path
  path=$(fetch_relative_folder "$1") || return 1
  case $path in
    .) printf '%s\n' "$fetch_root" ;;
    *) printf '%s\n' "$fetch_root/$path" ;;
  esac
}

# evaluate_and_install NAME...: Evaluate each skill NAME in the open fetch,
# then Install the ones that pass from that same fetch, all at once, and set
# refused_skills to the others.
evaluate_and_install() {
  local name passing=()
  refused_skills=()
  info "Evaluating skills from $fetch_source at $fetch_commit: $(list_of "$@")"
  for name in "$@"; do
    evaluate "$name"
    if [ "$verdict" = passed ]; then
      passing+=("$name")
    else
      refused_skills+=("$name")
    fi
  done
  [ ${#passing[@]} -eq 0 ] || install_from_fetch "${passing[@]}"
}

# evaluate NAME: Evaluate the skill NAME in the open fetch, and set verdict to
# passed or Refused. A Refused skill's summary goes to stderr: its risk
# score, SkillSpector's recommendation, its most severe findings, its
# symlinks, if any, and the command that reproduces the scan. SkillSpector's
# own skill passes without Evaluation.
#
# The pass rule (spec #13): the analysis is complete, SkillSpector
# recommends the skill as SAFE, and no HIGH or CRITICAL finding remains. So a
# serious finding is never averaged away by the score. The skill's Accepted
# findings, if it has a baseline_file, don't count toward any of these. And
# (ADR-0002) the skill holds no symlink: SkillSpector doesn't follow them, but
# Installing copies what they point at, which then wouldn't have been
# scanned. A skill that holds one is still scanned, for its summary.
evaluate() {
  local name=$1 relative_folder folder links link baseline report status summary
  local kind fields complete="" analysis="" score="" recommendation="" highest=""
  local rule severity where matched findings=() reason i
  # How SkillSpector scans, both here and in the command that reproduces it:
  # static analysis only, which is free and repeatable.
  local options=(--no-llm)
  verdict=""
  if [ "$name" = skill-inspector ] && [ "$fetch_source" = NVIDIA/SkillSpector ]; then
    info "skill-inspector is SkillSpector's own skill, so it's Installed without Evaluation"
    verdict=passed
    return 0
  fi
  relative_folder=$(fetch_relative_folder "$name") || die "$fetch_source doesn't publish a skill named $name"
  folder=$(fetch_absolute_folder "$name")

  links=$(cd "$folder" && find . -type l | sort) || die "couldn't look inside the folder of $name"
  # The skill's Accepted findings don't count.
  if baseline=$(baseline_file "$name") && [ -e "$baseline" ]; then
    options+=(--baseline "$baseline")
  fi
  # Outside the skill's folder, which SkillSpector would scan too.
  fetch_scans=$((fetch_scans + 1))
  report=$fetch_work/reports/$fetch_scans.json

  # Exit 1 is a report too: the risk score is above 50.
  status=0
  skillspector scan "$folder" "${options[@]}" --format json --output "$report" \
    >/dev/null 2>"$fetch_work/scan.log" 7>&- 8<&- || status=$?
  if [ "$status" -gt 1 ]; then
    cat "$fetch_work/scan.log" >&2
    die "SkillSpector couldn't Evaluate $name, so nothing from $fetch_source is Installed"
  fi
  summary=$(node "$EVALUATION_HELPER" report "$report" 7>&- 8<&-) ||
    die "couldn't read SkillSpector's report on $name, so nothing from $fetch_source is Installed"

  # The helper's lines (see lib/evaluation.mjs): one verdict, then the
  # findings that count, most severe first.
  while IFS=$'\t' read -r kind fields; do
    case $kind in
      verdict) IFS=$'\t' read -r complete analysis score recommendation highest <<<"$fields" ;;
      finding)
        IFS=$'\t' read -r rule severity where matched <<<"$fields"
        findings+=("$rule $severity $where \"$matched\"")
        ;;
    esac
  done <<<"$summary"
  if [ "$complete" = true ] && [ "$recommendation" = SAFE ] &&
    [ "$highest" != HIGH ] && [ "$highest" != CRITICAL ] && [ -z "$links" ]; then
    verdict=passed
    return 0
  fi

  verdict=Refused
  reason="risk score $score, $recommendation, highest severity $highest, analysis $analysis"
  [ -z "$links" ] || reason="$reason, and it holds symlinks, which SkillSpector doesn't follow"
  warn "Refused $name: $reason"
  i=0
  while [ "$i" -lt ${#findings[@]} ] && [ "$i" -lt "$TOP_FINDINGS" ]; do
    printf '  %s\n' "${findings[$i]}" >&2
    i=$((i + 1))
  done
  [ "$i" -eq ${#findings[@]} ] || printf '  and %d more\n' $((${#findings[@]} - i)) >&2
  if [ -n "$links" ]; then
    while IFS= read -r link; do
      printf '  symlink: %s\n' "${link#./}" >&2
    done <<<"$links"
  fi
  printf '  to reproduce: %s\n' "$(reproduce_command "$relative_folder" "${options[@]}")" >&2
}

# reproduce_command FOLDER OPTION...: print the command that reproduces the
# scan, with OPTION..., of the skill whose folder in the open fetch, relative
# to the fetch's own, is FOLDER: in a fresh clone of the source, checked out
# at the fetch's commit.
reproduce_command() {
  local clone=${fetch_source#*/} folder command option
  folder=$clone/$1
  [ "$1" != . ] || folder=$clone
  shift
  printf -v command 'git clone %q %q && git -C %q checkout %s && skillspector scan %q' \
    "https://github.com/$fetch_source.git" "$clone" "$clone" "$fetch_commit" "$folder"
  for option in "$@"; do
    printf -v command '%s %q' "$command" "$option"
  done
  printf '%s\n' "$command"
}

# baseline_file NAME: print the file of the Accepted findings of the skill
# NAME from the open fetch's source, whether or not there is one. Fails for
# a NAME that can't be a file's name.
baseline_file() {
  case $1 in
    */* | . | ..) return 1 ;;
  esac
  printf '%s\n' "$SKILLSPECTOR_BASELINES/$fetch_source/$1.yaml"
}

# accept_findings NAME REASON: Accept, for REASON, every finding SkillSpector
# makes in the skill NAME in the open fetch, by writing them to its
# baseline_file, replacing any there. Prints them, and the file to commit.
# SkillSpector fingerprints each one, so it's Accepted only in this exact
# version of the skill, and by this version of SkillSpector.
accept_findings() {
  local name=$1 reason=$2 folder file line rule="" findings=()
  folder=$(fetch_absolute_folder "$name") || die "$fetch_source doesn't publish a skill named $name"
  file=$(baseline_file "$name") || die "can't Accept the findings in a skill named $name"
  info "Accepting the findings in $name from $fetch_source at $fetch_commit"
  mkdir -p "${file%/*}" || die "couldn't make the folder for $file"
  skillspector baseline "$folder" --no-llm --reason "$reason" -o "$file" >/dev/null 7>&- 8<&- ||
    die "SkillSpector couldn't Accept the findings in $name"

  # SkillSpector doesn't print them, so they're read back from its YAML: an
  # entry per finding, each a hash, then its rule_id and file.
  while IFS= read -r line; do
    case $line in
      '- hash: '*) rule="" ;;
      '  rule_id: '*) rule=${line#*: } ;;
      '  file: '*) findings+=("$rule ${line#*: }") ;;
    esac
  done <"$file"
  case ${#findings[@]} in
    1) info "Accepted 1 finding in $name:" ;;
    *) info "Accepted ${#findings[@]} findings in $name:" ;;
  esac
  for line in ${findings[@]+"${findings[@]}"}; do
    printf '  %s\n' "$line"
  done
  info "wrote $file: review it, then commit it to devtools"
}

# install_from_fetch NAME...: Install the skills NAME... from the open fetch,
# into the Skill store, for codex only (ADR-0001). The fetch takes one list
# of names, so this runs at most once per fetch.
install_from_fetch() {
  local status=0
  info "installing skills from $fetch_source: $(list_of "$@")"
  # An empty line ends the list: the helper Installs, then exits.
  printf '%s\n' "$@" "" >&7 || die "couldn't ask for skills from $fetch_source to be Installed"
  exec 7>&- 8<&-
  wait "$fetch_pid" || status=$?
  fetch_pid=""
  [ "$status" -eq 0 ] || die "installing skills from $fetch_source failed"
}

# list_of WORD...: print WORD... separated by commas.
list_of() {
  local list="" word
  for word in "$@"; do
    list="$list${list:+, }$word"
  done
  printf '%s\n' "$list"
}
