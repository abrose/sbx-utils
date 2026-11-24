# shellcheck shell=bash
# Path helpers, sourced by bin/sbx-task. They read no global and set none.

# norm_path <absolute path>: prints the path with ".", "..", double and trailing slashes resolved lexically.
# The part that exists is then resolved with pwd -P, so a path below a symlink compares equal to its target.
norm_path() {
  local rest=${1#/} seg stack="" existing tail="" phys
  while [ -n "$rest" ]; do
    seg=${rest%%/*}
    if [ "$rest" = "$seg" ]; then
      rest=""
    else
      rest=${rest#*/}
    fi
    case $seg in
      "" | .) ;;
      ..) stack=${stack%/*} ;;
      *) stack=$stack/$seg ;;
    esac
  done
  existing=${stack:-/}
  while [ ! -d "$existing" ] && [ "$existing" != / ]; do
    tail=/${existing##*/}$tail
    existing=${existing%/*}
    [ -n "$existing" ] || existing=/
  done
  phys=$(cd "$existing" && pwd -P) || return 1
  phys=${phys%/}$tail
  echo "${phys:-/}"
}

# workspace_of <project file>: prints the workspace as written: .workspace when it is a string, else .workspace.path,
# else nothing.
workspace_of() {
  yq -r '.workspace | (select(tag == "!!str") // .path) // ""' "$1"
}

# overlaps <a> <b>: status 0 when the two normalized absolute paths are equal or one is below the other.
overlaps() {
  local a=${1%/} b=${2%/}
  case $a/ in "$b"/*) return 0 ;; esac
  case $b/ in "$a"/*) return 0 ;; esac
  return 1
}
