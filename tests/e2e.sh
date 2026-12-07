#!/usr/bin/env bash
# The path end to end in real sandboxes: a task, the unpushed-work check, a template, a task from the template.
# Needs the base template that build.sh in sbx-stack-base loads. SBX_E2E_TEMPLATE replaces the template tag that the
# preflight looks for; it exists only to test the preflight.
# The single-quoted scripts run in the VM: their $ must stay literal here.
# shellcheck disable=SC2016
set -euo pipefail

root=$(cd "$(dirname "$0")/.." && pwd)
sbx_task=$root/bin/sbx-task
tag=sbx-stack-check-hello:latest
# A temp folder outside the home folder has no marker file, and the sbx wrapper refuses there.
mkdir -p "$root/scratchpad"
tmp=$(mktemp -d "$root/scratchpad/e2e.XXXXXX")
export SBX_PROJECTS=$tmp/projects SBX_STACK_STATE=$tmp/state
ws=$SBX_PROJECTS/hello-workspace

# in_project <command>...: runs the command in the project folder, so sbx uses the instance that its .sbx-instance names.
in_project() {
  (cd "$SBX_PROJECTS/check-hello" && "$@")
}

cleanup() {
  "$sbx_task" rm --force --yes check-e2e-a >/dev/null 2>&1 || true
  "$sbx_task" rm --force --yes check-e2e-b >/dev/null 2>&1 || true
  "$sbx_task" rm --force --yes check-e2e-c >/dev/null 2>&1 || true
  "$sbx_task" rm --force --yes check-e2e-d >/dev/null 2>&1 || true
  in_project sbx template rm --force "$tag" >/dev/null 2>&1 || true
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

timed_new() {
  local t0=$SECONDS
  "$sbx_task" new --yes check-hello "$1" >"$tmp/$1.log" 2>&1 || {
    tail -20 "$tmp/$1.log"
    fail "sbx-task new check-hello $1"
  }
  echo $((SECONDS - t0))
}

# The image that sbx env create names for a task, from the output of timed_new.
image_of() {
  awk '$1 == "Image:" {print $2}' "$tmp/$1.log"
}

mkdir -p "$SBX_PROJECTS"
cp -R "$root/examples/hello" "$SBX_PROJECTS/check-hello"
printf 'check\n' >"$SBX_PROJECTS/check-hello/.sbx-instance"
base=${SBX_E2E_TEMPLATE:-$(yq -r '.sandboxOptions.template // ""' "$SBX_PROJECTS/check-hello/sbxenv.yaml")}
[ -n "$base" ] || fail "examples/hello/sbxenv.yaml names no template"
loaded=$(in_project sbx template ls | awk 'NR > 1 {print $1 ":" $2}') || fail "cannot list the templates (sbx template ls failed)"
if ! grep -qxF -e "$base" -e "docker.io/library/$base" <<<"$loaded"; then
  echo "run build.sh in sbx-stack-base first: $base is not loaded" >&2
  exit 1
fi
mkdir -p "$ws"
git_q init --bare "$ws/remote.git"
git_q clone "$ws/remote.git" "$ws/work"
git_q -C "$ws/work" remote set-url origin ../remote.git
git_q -C "$ws/work" commit --allow-empty -m init
git_q -C "$ws/work" push -u origin HEAD

time_a=$(timed_new check-e2e-a)
[ "$(image_of check-e2e-a)" = "$base" ] || fail "check-e2e-a starts from $base, not from '$(image_of check-e2e-a)'"
pass "sbx-task new check-hello check-e2e-a from $base (${time_a}s)"

in_project sbx exec check-e2e-a sh -c 'git -C work switch -q -c e2e && git -C work commit -q --allow-empty -m x' >/dev/null
rc=0
out=$("$sbx_task" rm --yes check-e2e-a 2>&1) || rc=$?
if [ "$rc" -ne 1 ] || ! grep -q '^work: ' <<<"$out"; then
  fail "rm refuses unpushed work (exit $rc: $out)"
fi
pass "rm refuses unpushed work: $out"

in_project sbx exec check-e2e-a git -C work push -q -u origin HEAD >/dev/null 2>&1 || fail "push from the VM"
"$sbx_task" rm --yes check-e2e-a >/dev/null || fail "rm after the push"
! grep -qx check-e2e-a <<<"$(in_project sbx ls | awk '{print $1}')" || fail "check-e2e-a is gone"
pass "rm after the push, check-e2e-a is gone"

t0=$SECONDS
"$sbx_task" template --yes check-hello >"$tmp/template.log" 2>&1 || {
  tail -20 "$tmp/template.log"
  fail "sbx-task template check-hello"
}
time_tpl=$((SECONDS - t0))
pass "sbx-task template check-hello (${time_tpl}s)"

record=$SBX_STACK_STATE/templates/check-hello.base
grep -qE "^$base sha256:[0-9a-f]{64}$" "$record" || fail "the template records $base and its image id in $record"
pass "the template records $base and its image id"

time_b=$(timed_new check-e2e-b)
[ "$(image_of check-e2e-b)" = "$tag" ] || fail "check-e2e-b starts from $tag, not from '$(image_of check-e2e-b)'"
! grep -q '^sbx-task: the base of project' "$tmp/check-e2e-b.log" || fail "check-e2e-b warns about an old base"
pass "sbx-task new check-hello check-e2e-b from $tag, with no old-base warning (${time_b}s)"

"$sbx_task" rm --force --yes check-e2e-b >/dev/null || fail "rm --force check-e2e-b"
pass "rm --force check-e2e-b"

# The isolated workspace: the VM clones the repo, and rm fetches the work to the Mac before it removes the sandbox.
clone_repo=$SBX_PROJECTS/clone-repo
cp -R "$root/examples/hello" "$SBX_PROJECTS/check-hello-clone"
printf 'check\n' >"$SBX_PROJECTS/check-hello-clone/.sbx-instance"
yq -i '.workspace = {"path": "../clone-repo", "clone": true}' "$SBX_PROJECTS/check-hello-clone/sbxenv.yaml"
git_q init "$clone_repo"
git_q -C "$clone_repo" commit --allow-empty -m init
clone_repo=$(cd "$clone_repo" && pwd -P)

"$sbx_task" new --yes check-hello-clone check-e2e-c >"$tmp/check-e2e-c.log" 2>&1 || {
  tail -20 "$tmp/check-e2e-c.log"
  fail "sbx-task new check-hello-clone check-e2e-c"
}
in_clone() {
  (cd "$SBX_PROJECTS/check-hello-clone" && "$@")
}
in_clone sbx exec check-e2e-c git commit -q --allow-empty -m vm-work >/dev/null || fail "commit in the VM of check-e2e-c"
vm_sha=$(in_clone sbx exec check-e2e-c git rev-parse HEAD) || fail "rev-parse in the VM of check-e2e-c"
vm_sha=$(tr -d '\r\n' <<<"$vm_sha")
grep -qx sandbox-check-e2e-c <<<"$(git -C "$clone_repo" remote)" || fail "sbx adds no remote sandbox-check-e2e-c to the repo"
pass "check-e2e-c: sbx added the remote sandbox-check-e2e-c to the repo on the Mac"
rc=0
out=$("$sbx_task" rm --yes check-e2e-c 2>&1) || rc=$?
[ "$rc" -eq 0 ] || fail "rm in clone mode after a commit (exit $rc: $out)"
[ "$(git -C "$clone_repo" rev-parse refs/sandboxes/check-e2e-c/main 2>/dev/null)" = "$vm_sha" ] ||
  fail "refs/sandboxes/check-e2e-c/main is not the commit $vm_sha of the VM"
! grep -qx check-e2e-c <<<"$(in_clone sbx ls | awk '{print $1}')" || fail "check-e2e-c is gone"
pass "rm in clone mode saved the VM commit in refs/sandboxes/check-e2e-c/main, no --force"
if grep -q '^removed the remote sandbox-check-e2e-c' <<<"$out"; then
  echo "NOTE sbx env rm left the remote sandbox-check-e2e-c; sbx-task removed it"
else
  echo "NOTE sbx env rm removed the remote sandbox-check-e2e-c itself"
fi
! grep -qx sandbox-check-e2e-c <<<"$(git -C "$clone_repo" remote)" || fail "the remote sandbox-check-e2e-c is still in the repo"
pass "the remote sandbox-check-e2e-c is gone from the repo after rm"

"$sbx_task" new --yes check-hello-clone check-e2e-d >"$tmp/check-e2e-d.log" 2>&1 || {
  tail -20 "$tmp/check-e2e-d.log"
  fail "sbx-task new check-hello-clone check-e2e-d"
}
in_clone sbx exec check-e2e-d touch dirty-file >/dev/null || fail "touch in the VM of check-e2e-d"
rc=0
out=$("$sbx_task" rm --yes check-e2e-d 2>&1) || rc=$?
if [ "$rc" -ne 1 ] || ! grep -q 'dirty tree' <<<"$out"; then
  fail "rm in clone mode refuses a dirty tree (exit $rc: $out)"
fi
grep -qx sandbox-check-e2e-d <<<"$(git -C "$clone_repo" remote)" || fail "a refused rm removed the remote sandbox-check-e2e-d"
pass "rm in clone mode refuses a dirty tree: $out"
"$sbx_task" rm --force --yes check-e2e-d >/dev/null || fail "rm --force check-e2e-d"
pass "rm --force check-e2e-d"
echo "times: first task ${time_a}s, template ${time_tpl}s, task from the template ${time_b}s"
