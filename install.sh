#!/usr/bin/env bash
# Checks the prerequisites, then links sbx-task, sbx-report-check, sbx-agent and sbx-project into a folder of PATH. The
# folder is ~/.local/bin, or SBX_UTILS_BIN. It installs no tool. To remove sbx-utils, delete the links. The skill comes as a
# Claude Code plugin from this repo (.claude-plugin), not from this script.
set -euo pipefail

plugin_lines="  claude plugin marketplace add abrose/sbx-utils
  claude plugin install sbx-utils@sbx-utils"
[ $# -eq 0 ] || {
  printf 'usage: install.sh\nThe skill is a Claude Code plugin now. Install it in each Claude profile with:\n%s\n' \
    "$plugin_lines" >&2
  exit 2
}

root=$(cd -P "$(dirname "${BASH_SOURCE[0]}")" && pwd)
bin=${SBX_UTILS_BIN:-$HOME/.local/bin}

# Follows the links of a path to the end, so the answer is where the file really is.
resolve() {
  local p=$1 target hops=0
  while [ -L "$p" ]; do
    hops=$((hops + 1))
    if [ "$hops" -gt 40 ]; then
      echo "install.sh: too many links to follow from $1" >&2
      return 1
    fi
    target=$(readlink "$p")
    case $target in
      /*) p=$target ;;
      *) p=$(dirname "$p")/$target ;;
    esac
  done
  printf '%s\n' "$p"
}

problems=0
resolved=
for cmd in yq jq git sbx-instance sbx-broker gitleaks shellcheck; do
  if ! command -v "$cmd" >/dev/null 2>&1; then
    echo "install.sh: missing: $cmd" >&2
    problems=1
  fi
done

sbx_path=$(command -v sbx 2>/dev/null || true)
if [ -z "$sbx_path" ]; then
  echo "install.sh: missing: sbx (the sbx-instances wrapper, bin/sbx of sbx-instances)" >&2
  problems=1
else
  resolved=$(resolve "$sbx_path") || resolved=
  case $resolved in
    */sbx-instances/bin/sbx) ;;
    *)
      echo "install.sh: the first sbx in PATH is $sbx_path, not the sbx-instances wrapper" \
        "(sbx-instances/bin/sbx). Install sbx-instances first, so its sbx comes first in PATH" >&2
      problems=1
      ;;
  esac
fi

# Pairs of link and target. A link of this install is replaced; anything else is refused.
links=("$bin/sbx-task" "$root/bin/sbx-task" "$bin/sbx-report-check" "$root/bin/sbx-report-check"
  "$bin/sbx-agent" "$root/bin/sbx-agent" "$bin/sbx-project" "$root/bin/sbx-project")

i=0
while [ "$i" -lt "${#links[@]}" ]; do
  link=${links[$i]}
  target=${links[$((i + 1))]}
  i=$((i + 2))
  if [ -L "$link" ]; then
    case $(readlink "$link") in
      "$root"/*) continue ;;
    esac
  fi
  if [ -e "$link" ] || [ -L "$link" ]; then
    echo "install.sh: $link exists and is not a link of this install. Nothing is changed." \
      "Remove it, or set SBX_UTILS_BIN to another folder of PATH" >&2
    problems=1
  fi
done

[ "$problems" -eq 0 ] || exit 1

i=0
while [ "$i" -lt "${#links[@]}" ]; do
  link=${links[$i]}
  target=${links[$((i + 1))]}
  i=$((i + 2))
  mkdir -p "$(dirname "$link")"
  if [ -L "$link" ]; then
    [ "$(readlink "$link")" = "$target" ] && continue
    rm "$link"
  fi
  ln -s "$target" "$link"
done

echo "The links are in $bin."
printf 'The skill is a Claude Code plugin. Install it in each Claude profile with:\n%s\n' "$plugin_lines"
