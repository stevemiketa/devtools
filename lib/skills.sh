# shellcheck shell=bash
# The Skill store and Skill sources (see GLOSSARY.md and ADR-0001). Needs
# lib/messages.sh, Node's npx on PATH, and git to Link skills into a repo.

# The skills CLI, pinned so that its flags and folder layout can't change
# underneath devtools. It always runs as `npx --yes "$SKILLS_CLI" ...`:
# without --yes, npx itself asks before fetching a package it hasn't cached.
SKILLS_CLI=skills@1.10.1

# The Skill store. `skills add -g -a codex` Installs here and nowhere else.
SKILL_STORE=$HOME/.agents/skills

# install_skills SOURCE...: Install into the Skill store each skill that a
# Skill source publishes and the store doesn't hold yet. Never changes a skill
# already in the store: one the skills CLI didn't Install from that source is
# left alone, with a warning.
install_skills() {
  local source listing line name found held missing list
  # A skill's line in the CLI's listing: its name, in the CLI's own alphabet
  # for skill names. NO_COLOR keeps colour codes out of it, which the CLI
  # otherwise adds when CI is set, even with its output captured.
  local name_line='^│    ([a-z0-9._-]+)$'
  for source in "$@"; do
    found="" missing=() list=""
    # The CLI prints its errors on stdout, along with the listing.
    if ! listing=$(NO_COLOR=1 npx --yes "$SKILLS_CLI" add "$source" --list); then
      printf '%s\n' "$listing" >&2
      die "couldn't list the skills in $source"
    fi
    held=$(skills_in_store "$source")
    while IFS= read -r line; do
      [[ $line =~ $name_line ]] || continue
      name=${BASH_REMATCH[1]} found=1
      if is_line_of "$name" "$held"; then
        continue
      elif [ -e "$SKILL_STORE/$name" ]; then
        warn "$SKILL_STORE/$name wasn't installed from $source, so it's left alone"
        continue
      fi
      missing+=("$name")
      list="$list${list:+, }$name"
    done <<<"$listing"
    # The CLI fails when a source has no skills, so a listing without any
    # names is one printed in a way this can't read, such as with FORCE_COLOR.
    if [ -z "$found" ]; then
      printf '%s\n' "$listing" >&2
      die "found no skill names in the skills CLI's listing of $source"
    fi
    [ ${#missing[@]} -gt 0 ] || continue

    info "installing skills from $source: $list"
    npx --yes "$SKILLS_CLI" add "$source" -g -a codex --skill "${missing[@]}" -y ||
      die "installing skills from $source failed"
  done
}

# link_skills TARGET SOURCE...: Link into the Target repo TARGET each skill in
# the Skill store from one of the Skill sources SOURCE, as an absolute link
# TARGET/.claude/skills/NAME to the store's NAME. The links point into the
# user's home, so git ignores them through TARGET's own exclude file, never a
# .gitignore that the repo shares.
link_skills() {
  local target=$1 exclude name link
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
    add_line "/.claude/skills/$name" "$exclude"
  done
}

# remove_global_links SOURCE...: remove each link in Claude Code's global
# skills folder, ~/.claude/skills, to a skill in the Skill store from one of
# the Skill sources SOURCE, and report it: each Target repo Links those, so
# Claude Code would show them twice. Leaves anything else there alone.
remove_global_links() {
  local linked entry name
  linked=$(skills_in_store "$@")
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

# add_line LINE FILE: add LINE to the end of FILE, unless FILE has it already.
add_line() {
  if [ -f "$2" ] && is_line_of "$1" "$(<"$2")"; then
    return
  fi
  # End a last line that has no newline, rather than add to it.
  if [ -s "$2" ] && [ -n "$(tail -c 1 "$2")" ]; then
    echo >>"$2"
  fi
  printf '%s\n' "$1" >>"$2"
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
  local from='^      "source": "([^"]*)",?$'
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
    elif [[ $line =~ $from ]] && [ -n "$name" ] && [ -d "$SKILL_STORE/$name" ] &&
      is_one_of "${BASH_REMATCH[1]}" "$@"; then
      printf '%s\n' "$name"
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
