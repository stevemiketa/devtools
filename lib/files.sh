# shellcheck shell=bash
# Lines in the text files that Tools add to, such as a shell startup file or
# a git exclude file.

# has_line FILE LINE: FILE exists and has LINE as one of its whole lines.
has_line() {
  local line
  [ -f "$1" ] || return 1
  while IFS= read -r line || [ -n "$line" ]; do
    [ "$line" = "$2" ] && return 0
  done <"$1"
  return 1
}

# append_line FILE LINE: add LINE at the end of FILE, creating FILE if it's
# missing. A last line without a newline is ended first, so that LINE is a
# line of its own rather than added to it.
append_line() {
  if [ -s "$1" ] && [ -n "$(tail -c 1 "$1")" ]; then
    printf '\n' >>"$1"
  fi
  printf '%s\n' "$2" >>"$1"
}
