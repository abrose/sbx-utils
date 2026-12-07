#!/usr/bin/env bash
# A hub project end to end in real sandboxes of the instance "check": the VM clones two public repos of the owner
# docker into the hub, a commit in each clone keeps rm from removing the task, a push to a bare repo in the VM lets it
# pass, and the hub's branches are saved on the Mac under refs/sandboxes/<task>/.
# The project sits in the layout of sbx-project (<container>/sbx linked from the projects root, the hub at
# <container>/sbx-hub), so it also proves the linked project folder of sbx-project in real sandboxes.
# Owner-run: the create shows the sbx prompt for the GitHub kit; answer it in your terminal.
# Needs: the base template sbx-stack-base:0 (build.sh in sbx-stack-base loads it), a clone of sbx-kit-repos (SBX_KIT_REPOS,
# default ../sbx-kit-repos next to this repo; the kit is used from that path), and network access to github.com
# through the rules of sbx-kit-github (its pinned git source). No --yes: sbx-task refuses it for that kit.
# The single-quoted scripts run in the VM: their $ must stay literal here.
# shellcheck disable=SC2016
set -euo pipefail

if [ ! -t 0 ]; then
  echo "Owner-run: the create shows the sbx prompt for the GitHub kit; answer it in your terminal." >&2
  exit 2
fi
root=$(cd "$(dirname "$0")/.." && pwd)
sbx_task=$root/bin/sbx-task
kit_repos=$(cd "${SBX_KIT_REPOS:-$root/../sbx-kit-repos}" && pwd -P) || {
  echo "no clone of sbx-kit-repos: set SBX_KIT_REPOS" >&2
  exit 1
}
# A fixed commit of sbx-kit-github, so the e2e run is repeatable. The catalog (skill/sbx-utils/topics/kits.md) names
# the kit without a pin; move this sha forward by hand after a change of the kit.
github_pin=ccd65013401fa13a1a8d2a6d605e7157831a00d6
a=sbx-kits-contrib # the two public repos of the owner docker
b=code-of-conduct
project=check-hub
task_a=check-hub-a
task_b=check-hub-b

# A temp folder outside the home folder has no marker file, and the sbx wrapper refuses there.
mkdir -p "$root/scratchpad"
tmp=$(mktemp -d "$root/scratchpad/e2e-hub.XXXXXX")
export SBX_PROJECTS=$tmp/projects SBX_STACK_STATE=$tmp/state
container=$tmp/container
hub=$container/sbx-hub

# in_project <command>...: runs the command in the project folder, so sbx uses the instance that its .sbx-instance names.
in_project() {
  (cd "$SBX_PROJECTS/$project" && "$@")
}

cleanup() {
  local left name
  # No --yes: sbx-task refuses it for this project file, so sbx may ask here. No redirect: the owner sees every prompt.
  "$sbx_task" rm --force "$task_a" || true
  "$sbx_task" rm --force "$task_b" || true
  # A failed rm leaves its sandbox, and the temp folder below holds its task record: name each leftover first.
  if [ -d "$SBX_PROJECTS/$project" ] && left=$(in_project sbx ls 2>/dev/null); then
    while read -r name _; do
      [[ $name == check-hub-* ]] || continue
      echo "leftover sandbox $name: remove it by hand" >&2
    done <<<"$left"
  fi
  rm -rf "$tmp"
}
trap cleanup EXIT

pass() {
  echo "PASS $*"
}

fail() {
  echo "FAIL $*"
  exit 1
}

git_q() {
  git -c user.name=e2e -c user.email=e2e@example.com -c init.defaultBranch=main "$@" >/dev/null 2>&1
}

# vm <task> <script>: the script runs in the VM, in the workspace (the hub).
vm() {
  in_project sbx exec "$1" sh -c "$2"
}

# new_task <task> [sbx-task new options]: creates the task; the log is $tmp/<task>.log.
new_task() {
  local t=$1
  shift
  # The output stays on the terminal: sbx asks the owner there.
  "$sbx_task" new "$@" "$project" "$t" || fail "sbx-task new $* $project $t"
}

# refuses <task> <repo>...: rm exits 1 and names each repo with commits on no remote branch.
refuses() {
  local t=$1 rc=0 out r
  shift
  out=$("$sbx_task" rm "$t" 2>&1) || rc=$?
  [ "$rc" -eq 1 ] || fail "rm $t refuses unpushed commits (exit $rc: $out)"
  for r in "$@"; do
    grep -q "^$r: branch $t has commits on no remote branch\$" <<<"$out" ||
      fail "rm $t names $r as having commits on no remote branch ($out)"
  done
  pass "rm $t refuses: $(tr '\n' ' ' <<<"$out")"
}

# removed <task>: rm passes, the sandbox is gone, and the hub holds the saved branches.
removed() {
  local t=$1 ls_out
  # No capture: this rm reaches the sbx prompt, and the owner must see it. (A refusal exits before any sbx prompt:
  # in cmd_rm of bin/sbx-task the unpushed-work check runs before 'sbx env rm', so refuses() may capture.)
  "$sbx_task" rm "$t" || fail "rm $t after the push"
  ls_out=$(in_project sbx ls) || fail "cannot list the sandboxes (sbx ls failed)"
  ! grep -qx "$t" <<<"$(awk '{print $1}' <<<"$ls_out")" || fail "$t is gone"
  [ -n "$(git -C "$hub" for-each-ref "refs/sandboxes/$t/")" ] || fail "the hub has no refs/sandboxes/$t/"
  pass "rm $t after the push, $t is gone, the hub holds refs/sandboxes/$t/"
}

for tool in yq git; do
  command -v "$tool" >/dev/null 2>&1 || fail "$tool is not installed"
done
# The container layout of sbx-project: the project folder is <container>/sbx, linked from the projects root.
mkdir -p "$container/sbx" "$SBX_PROJECTS"
ln -s "$container/sbx" "$SBX_PROJECTS/$project"
printf 'check\n' >"$SBX_PROJECTS/$project/.sbx-instance"
loaded=$(in_project sbx template ls | awk 'NR > 1 {print $1 ":" $2}') || fail "cannot list the templates (sbx template ls failed)"
if ! grep -qxF -e sbx-stack-base:0 -e docker.io/library/sbx-stack-base:0 <<<"$loaded"; then
  echo "run build.sh in sbx-stack-base first: sbx-stack-base:0 is not loaded" >&2
  exit 1
fi

mkdir -p "$hub"
git_q init "$hub"
printf '# hub of the check\n' >"$hub/CLAUDE.md"
git_q -C "$hub" add -A
git_q -C "$hub" commit -m "hub: context file"
hub=$(cd "$hub" && pwd -P) # the workspace path is the physical path, no link in it
[ -z "$(git -C "$hub" status --porcelain --ignored)" ] || fail "the hub is not clean"

cat >"$SBX_PROJECTS/$project/sbxenv.yaml" <<EOF
schemaVersion: "1"
agent: sbx-kit-claude
args:
  task: {required: true}
  branch: {required: true}
  base: {default: ""}
  repos: {default: "$a"}
  portBase: {required: true}
kits:
  - docker.io/docker/sbx-kit-claude:latest
  - source: git+https://github.com/abrose/sbx-kit-github.git#ref=$github_pin
    args:
      owner: docker
  - source: $kit_repos
    args:
      map: "$a=https://github.com/docker/$a.git,$b=https://github.com/docker/$b.git"
workspace:
  path: $hub
  clone: true
env:
  TASK: \${{ env.args.task }}
  TASK_BRANCH: \${{ env.args.branch }}
  TASK_BASE: \${{ env.args.base }}
  TASK_REPOS: \${{ env.args.repos }}
sandboxOptions:
  template: sbx-stack-base:0
  pullPolicy: never
  skills: "off"
EOF

# The set of check-hub-a is the default (the first repo), the set of check-hub-b names both.
t0=$SECONDS
new_task "$task_a"
pass "sbx-task new $task_a: the set is the default, $a ($((SECONDS - t0))s)"
vm "$task_a" "test -d $a/.git && test ! -e $b" >/dev/null || fail "$task_a holds $a and no $b"
pass "$task_a holds a clone of $a and none of $b"

t0=$SECONDS
new_task "$task_b" --repos "$a,$b"
pass "sbx-task new --repos $a,$b $task_b ($((SECONDS - t0))s)"
vm "$task_b" "test -d $a/.git && test -d $b/.git" >/dev/null || fail "$task_b holds a clone of $a and of $b"
pass "$task_b holds a clone of $a and of $b"
grep -q "^$task_b $project $task_b [0-9]* $a,$b\$" <<<"$("$sbx_task" ls)" || fail "ls shows the set of $task_b"
pass "ls shows the set of $task_b"

# A commit on the task branch of a clone: that branch has a commit that no remote branch holds.
vm "$task_a" "git -C $a -c user.name=e2e -c user.email=e2e@example.com commit -q --allow-empty -m x" >/dev/null ||
  fail "commit in $a of $task_a"
vm "$task_b" "git -C $a -c user.name=e2e -c user.email=e2e@example.com commit -q --allow-empty -m x" >/dev/null ||
  fail "commit in $a of $task_b"
vm "$task_b" "git -C $b -c user.name=e2e -c user.email=e2e@example.com commit -q --allow-empty -m x" >/dev/null ||
  fail "commit in $b of $task_b"
pass "a commit in a clone of each task"
refuses "$task_a" "$a"
refuses "$task_b" "$a" "$b"

# The remote scratch is a bare repo in the VM: a push there makes the commit "held by a remote branch".
vm "$task_a" "git init -q --bare /tmp/scratch.git && git -C $a remote add scratch /tmp/scratch.git && git -C $a push -q scratch HEAD" \
  >/dev/null 2>&1 || fail "push to /tmp/scratch.git from the VM of $task_a"
removed "$task_a"
vm "$task_b" "for r in $a $b; do git init -q --bare /tmp/scratch-\$r.git && git -C \$r remote add scratch /tmp/scratch-\$r.git &&
  git -C \$r push -q scratch HEAD || exit 1; done" >/dev/null 2>&1 || fail "push to a bare repo from the VM of $task_b"
removed "$task_b"
