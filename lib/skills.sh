# shellcheck shell=bash
# The Skill store and Skill sources (see GLOSSARY.md and ADR-0001). Needs
# lib/messages.sh, lib/files.sh, and git to Link skills into a repo. Skills
# enter the store only through devtools-skill, which Evaluates them first
# (see lib/evaluation.sh and ADR-0002).

# The skills package, pinned so that its API, lock and folder layout can't
# change underneath devtools. lib/evaluation.sh installs it at this version.
# shellcheck disable=SC2034 # used by lib/evaluation.sh
SKILLS_CLI=skills@1.10.1

# The Skill store. Installing globally for codex alone writes here and
# nowhere else.
SKILL_STORE=$HOME/.agents/skills

# link_skills TARGET SOURCE...: Link into the Target repo TARGET each skill in
# the Skill store from one of the Skill sources SOURCE, as an absolute link
# TARGET/.claude/skills/NAME to the store's NAME. The links point into the
# user's home, so git ignores them through TARGET's own exclude file, never a
# .gitignore that the repo shares.
link_skills() {
  local target=$1 exclude name link rule
  shift
  # Ask git where the exclude file is: in a worktree, .git is a file. git
  # prints a path relative to TARGET, unless it's outside TARGET.
  exclude=$(git -C "$target" rev-parse --git-path info/exclude) ||
    die "couldn't find the git exclude file of $target"
  case $exclude in
    /*) ;;
    *) exclude=$target/$exclude ;;
  esac
  mkdir -p "$target/.claude/skills" "${exclude%/*}" ||
    die "couldn't Link skills into $target"
  # Skill names have no spaces or wildcards (see skills_in_store).
  for name in $(skills_in_store "$@"); do
    link=$target/.claude/skills/$name
    if [ ! -e "$link" ] && [ ! -L "$link" ]; then
      ln -s "$SKILL_STORE/$name" "$link" || die "couldn't Link $name into $target"
    elif ! is_store_link "$link" "$name"; then
      warn "$link isn't a link into the Skill store, so it's left alone and $name isn't Linked"
      continue
    fi
    # Anchored at the repo's top, and with no trailing slash, which would
    # match only folders: git sees a link as a file.
    rule=/.claude/skills/$name
    has_line "$exclude" "$rule" || append_line "$exclude" "$rule"
  done
}

# remove_gone_links TARGET: remove each link in the Target repo TARGET's
# .claude/skills that points into the Skill store, however it's written, at a
# skill no longer there, and report it: the skill was removed from the store,
# so the link leads nowhere. Leaves everything else there alone: the repo's
# own skills, links elsewhere, even ones that lead nowhere, and links to
# skills still in the store. A removed link's line in the exclude file stays:
# it's harmless, and Linking uses it again if the skill comes back.
remove_gone_links() {
  local link to name
  for link in "$1/.claude/skills"/*; do
    [ -L "$link" ] || continue
    # Where the link points, from the link's own folder when it's relative,
    # and without the trailing slashes a link to a folder may have.
    to=$(readlink "$link")
    case $to in
      /*) ;;
      *) to=${link%/*}/$to ;;
    esac
    while [ "${to%/}" != "$to" ]; do to=${to%/}; done
    name=${to##*/}
    # The skill is gone, so only the folder it was in can be compared with
    # the Skill store, by the filesystem, however that folder is spelled.
    if [ "${to%/*}" -ef "$SKILL_STORE" ] && [ ! -e "$SKILL_STORE/$name" ]; then
      rm "$link" || die "couldn't remove the link $link"
      info "removed the link $link, as $name is no longer in the Skill store"
    fi
  done
}

# remove_global_links TARGET SOURCE...: remove each link in Claude Code's
# global skills folder, ~/.claude/skills, to a skill in the Skill store from
# one of the Skill sources SOURCE that the Target repo TARGET Links, and
# report it: Claude Code would show that skill twice there. Leaves anything
# else there alone, such as the link to a skill whose name TARGET has taken
# for something else.
remove_global_links() {
  local target=$1 linked="" entry name
  shift
  for name in $(skills_in_store "$@"); do
    if is_store_link "$target/.claude/skills/$name" "$name"; then
      linked="$linked $name"
    fi
  done
  for entry in "$HOME/.claude/skills"/*; do
    for name in $linked; do
      if is_store_link "$entry" "$name"; then
        rm "$entry" || die "couldn't remove the global link $entry"
        info "removed the global link $entry, so that Claude Code doesn't show $name twice"
        break
      fi
    done
  done
}

# is_store_link PATH NAME: succeed when PATH is a link, however written, to
# the skill NAME in the Skill store.
is_store_link() {
  [ -L "$1" ] && [ "$1" -ef "$SKILL_STORE/$2" ]
}

# skills_in_store SOURCE...: print, one per line, each skill in the Skill
# store that the skills CLI's global lock records as Installed from one of the
# Skill sources SOURCE.
#
# The CLI writes its lock with JSON.stringify(lock, null, 2), so each skill's
# entry is a line of its own at a fixed indent, with its fields one per line
# beneath it:
#
#   {
#     "skills": {
#       "tdd": {
#         "source": "mattpocock/skills",
skills_in_store() {
  local lock line name="" in_skills=""
  local skills_start='^  "skills": \{$' entry='^    "([a-z0-9._-]+)": \{$'
  local source_field='^      "source": "([^"]*)",?$'
  # Where the CLI keeps its global lock.
  if [ -n "${XDG_STATE_HOME:-}" ]; then
    lock=$XDG_STATE_HOME/skills/.skill-lock.json
  else
    lock=$HOME/.agents/.skill-lock.json
  fi
  [ -f "$lock" ] || return 0
  while IFS= read -r line; do
    if [ -z "$in_skills" ]; then
      [[ $line =~ $skills_start ]] && in_skills=1
      continue
    fi
    case $line in "  }"*) break ;; esac
    if [[ $line =~ $entry ]]; then
      name=${BASH_REMATCH[1]}
    elif [[ $line =~ $source_field ]] &&[ -n "$name" ] && [ -d "$SKILL_STORE/$name" ] &&
      is_one_of "${BASH_REMATCH[1]}" "$@"; then
      printf '%s\n' "$name"
    fi
  done <"$lock"
}

# stored_skills: print, one per line, each skill in the Skill store that the
# skills CLI's global lock records with a source, as NAME SOURCE COMMIT,
# separated by tabs: the Skill source it was Installed from, as the lock
# spells it, and the commit it was Installed at, or - when the lock has none.
# Reads the lock as skills_in_store does, but takes an entry's fields in any
# order.
stored_skills() {
  local lock line name="" source="" commit="" in_skills=""
  local skills_start='^  "skills": \{$' entry='^    "([a-z0-9._-]+)": \{$' entry_end='^    \},?$'
  local field='^      "(source|commit)": "([^"]*)",?$'
  if [ -n "${XDG_STATE_HOME:-}" ]; then
    lock=$XDG_STATE_HOME/skills/.skill-lock.json
  else
    lock=$HOME/.agents/.skill-lock.json
  fi
  [ -f "$lock" ] || return 0
  while IFS= read -r line; do
    if [ -z "$in_skills" ]; then
      [[ $line =~ $skills_start ]] && in_skills=1
      continue
    fi
    case $line in "  }"*) break ;; esac
    if [[ $line =~ $entry ]]; then
      name=${BASH_REMATCH[1]} source="" commit=""
    elif [[ $line =~ $field ]]; then
      case ${BASH_REMATCH[1]} in
        source) source=${BASH_REMATCH[2]} ;;
        commit) commit=${BASH_REMATCH[2]} ;;
      esac
    elif [[ $line =~ $entry_end ]] && [ -n "$name" ]; then
      if [ -n "$source" ] && [ -d "$SKILL_STORE/$name" ]; then
        printf '%s\t%s\t%s\n' "$name" "$source" "${commit:--}"
      fi
      name=""
    fi
  done <"$lock"
}

# is_one_of WORD CHOICE...: succeed when WORD is one of CHOICE.
is_one_of() {
  local word=$1 choice
  shift
  for choice in "$@"; do
    [ "$choice" = "$word" ] && return 0
  done
  return 1
}

# is_line_of LINE TEXT: succeed when LINE is one of TEXT's lines.
is_line_of() {
  case $'\n'$2$'\n' in
    *$'\n'"$1"$'\n'*) return 0 ;;
  esac
  return 1
}
