# shellcheck shell=bash
# Path helpers, sourced by bin/sbx-task, bin/sbx-agent, bin/sbx-report-check and bin/sbx-project. They set no global;
# stack_state and projects_root read the environment.

# stack_state: prints the state folder of sbx-task (task records, port blocks, template overlays) and sbx-agent.
stack_state() {
  echo "${SBX_STACK_STATE:-$HOME/.local/state/sbx-stack}"
}

# projects_root: prints the absolute projects root, ${SBX_PROJECTS:-$HOME/.sbx-projects}. sbx runs in the project folder,
# so a relative value is made absolute against $PWD: the paths of the project files must not depend on the working folder.
projects_root() {
  local root=${SBX_PROJECTS:-$HOME/.sbx-projects}
  case $root in
    /*) ;;
    *)
      if [ -d "$root" ]; then
        root=$(cd "$root" && pwd)
      else
        root=$PWD/$root
      fi
      ;;
  esac
  echo "$root"
}

# agent_socket: prints the socket of the SSH agent for sbx, which launchd runs (sbx-agent install).
agent_socket() {
  echo "$(stack_state)/ssh-agent.sock"
}

# agent_key_record: prints the file that holds the path of the one key that sbx-agent load adds.
agent_key_record() {
  echo "$(stack_state)/ssh-agent.key"
}

# norm_path <absolute path>: prints the physical path (pwd -P) of the part that exists, component by component, so a
# link is followed before the ".." after it. The rest, which does not exist, is appended as written (no "." and
# double or trailing slashes). Returns 2 and prints the link when a component is a link that points nowhere; returns 4
# and prints the path so far when a ".." follows a component that does not exist.
norm_path() {
  local rest=${1#/} seg cur="" lexical=0 next
  while [ -n "$rest" ]; do
    seg=${rest%%/*}
    if [ "$rest" = "$seg" ]; then
      rest=""
    else
      rest=${rest#*/}
    fi
    case $seg in "" | .) continue ;; esac
    if [ "$lexical" -eq 0 ]; then
      # While the path exists, the kernel's rules apply: a link is followed before the ".." after it.
      if next=$(cd -P "$cur/$seg" 2>/dev/null && pwd -P); then
        cur=${next%/}
        continue
      fi
      if [ -L "$cur/$seg" ] && [ ! -e "$cur/$seg" ]; then
        echo "$cur/$seg"
        return 2
      fi
      lexical=1
    fi
    # No later component can exist after a missing one, unless a ".." climbs back: refuse that "..".
    case $seg in
      ..)
        echo "${cur:-/}"
        return 4
        ;;
      *) cur=$cur/$seg ;;
    esac
  done
  echo "${cur:-/}"
}

# workspace_of <project file>: prints the workspace as written: .workspace when it is a plain string, else
# .workspace.path when that is a plain string; prints nothing and returns 0 when there is no workspace.
# Returns 3 for any other shape (alias, custom tag, list, map without a plain path, empty string): the caller refuses.
workspace_of() {
  local kind ptag value
  kind=$(yq -r '.workspace | tag' "$1") || return 3
  case $kind in
    '!!null') return 0 ;;
    '!!str') value=$(yq -r '.workspace' "$1") || return 3 ;;
    '!!map')
      ptag=$(yq -r '.workspace.path | tag' "$1") || return 3
      [ "$ptag" = '!!str' ] || return 3
      value=$(yq -r '.workspace.path' "$1") || return 3
      ;;
    *) return 3 ;;
  esac
  [ -n "$value" ] || return 3
  echo "$value"
}

# clone_of <project file>: prints true or false for .workspace.clone; an absent key is false. Returns 3 when the key
# holds anything but a plain boolean (string, number, null, alias, custom tag): the caller refuses.
clone_of() {
  local kind has tag
  kind=$(yq -r '.workspace | tag' "$1") || return 3
  [ "$kind" = '!!map' ] || {
    echo false
    return 0
  }
  has=$(yq -r '.workspace | has("clone")' "$1") || return 3
  [ "$has" = true ] || {
    echo false
    return 0
  }
  tag=$(yq -r '.workspace.clone | tag' "$1") || return 3
  [ "$tag" = '!!bool' ] || return 3
  yq -r '.workspace.clone' "$1" || return 3
}

# overlaps <a> <b>: status 0 when the two normalized absolute paths are equal or one is below the other.
overlaps() {
  local a=${1%/} b=${2%/}
  case $a/ in "$b"/*) return 0 ;; esac
  case $b/ in "$a"/*) return 0 ;; esac
  return 1
}
