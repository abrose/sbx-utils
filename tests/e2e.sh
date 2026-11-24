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
! in_project sbx ls | awk '{print $1}' | grep -qx check-e2e-a || fail "check-e2e-a is gone"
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
echo "times: first task ${time_a}s, template ${time_tpl}s, task from the template ${time_b}s"
