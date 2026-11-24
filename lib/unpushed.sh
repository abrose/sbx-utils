# shellcheck shell=sh
# Prints one "<repo>: <reason>" line per piece of unpushed work in the git repos at depth 0-2 below the current
# folder, and exits 1 if there is any. POSIX sh: sbx-task runs it in the sandbox with sbx exec.
# With the argument "clone" (an isolated workspace), the repo at the workspace root is checked for what a git fetch on
# the Mac cannot save: a dirty tree, a stash, a detached HEAD that no local branch contains. Branches that are ahead of
# their upstream, or have none, are fine there: sbx-task fetched them. Repos below the root keep the full checks.
set -u
mode=${1:-}

check_repo() {
  dir=$1
  name=$2
  fetched=0
  [ "$mode" != clone ] || [ "$dir" != . ] || fetched=1
  if ! status=$(git -C "$dir" status --porcelain 2>&1); then
    echo "$name: git status failed"
    return
  fi
  [ -z "$status" ] || echo "$name: dirty tree"
  [ -z "$(git -C "$dir" stash list 2>/dev/null)" ] || echo "$name: stash"
  if [ "$fetched" -eq 1 ]; then
    if ! git -C "$dir" symbolic-ref -q HEAD >/dev/null && [ -z "$(git -C "$dir" for-each-ref --contains HEAD refs/heads 2>/dev/null)" ]; then
      echo "$name: detached HEAD not on a branch"
    fi
    return
  fi
  if ! git -C "$dir" symbolic-ref -q HEAD >/dev/null && [ -z "$(git -C "$dir" branch -r --contains HEAD 2>/dev/null)" ]; then
    echo "$name: detached HEAD not on a remote branch"
  fi
  git -C "$dir" for-each-ref --format='%(refname:short) %(upstream:short) %(upstream:track)' refs/heads |
    while read -r branch upstream track; do
      if [ -z "$upstream" ]; then
        echo "$name: branch $branch has no upstream"
        continue
      fi
      case $track in
        *gone*) echo "$name: branch $branch has a gone upstream $upstream" ;;
        *ahead*) echo "$name: branch $branch is ahead of $upstream" ;;
      esac
    done
}

found=$(
  find . -maxdepth 3 -name .git -prune 2>/dev/null | sort | while IFS= read -r git_path; do
    dir=${git_path%/.git}
    if [ "$dir" = . ]; then
      name=$(basename "$PWD")
    else
      name=${dir#./}
    fi
    check_repo "$dir" "$name"
  done
)

[ -z "$found" ] && exit 0
printf '%s\n' "$found"
exit 1
