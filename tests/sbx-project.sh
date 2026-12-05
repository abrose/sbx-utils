#!/usr/bin/env bash
set -euo pipefail

root=$(cd -P "$(dirname "$0")/.." && pwd)
cmd=$root/bin/sbx-project
bash_bin=$(command -v bash)

fail() {
  printf '  %s\n' "$*" >&2
  return 1
}

assert_eq() {
  [ "$1" = "$2" ] || fail "expected [$1], got [$2]"
}

assert_err_has() {
  grep -qF -- "$1" "$tmp/err" || fail "stderr lacks [$1]; it has: $(cat "$tmp/err")"
}

assert_err_lacks() {
  ! grep -qF -- "$1" "$tmp/err" || fail "stderr has [$1]: $(cat "$tmp/err")"
}

# Runs sbx-project with the args in the container and no stdin; sets rc, keeps stdout in $tmp/out, stderr in $tmp/err.
run_cmd() {
  rc=0
  (cd "$container" && "$bash_bin" "$cmd" "$@" </dev/null >"$tmp/out" 2>"$tmp/err") || rc=$?
}

# Runs sbx-project init in the container with the answers on stdin.
run_init() {
  rc=0
  (cd "$container" && printf '%s' "$1" | "$bash_bin" "$cmd" init >"$tmp/out" 2>"$tmp/err") || rc=$?
}

# The temp lives in the system temp, never under the repo: a container inside a git repo is refused (Ruling R1).
setup() {
  tmp=$(mktemp -d)
  trap 'rm -rf "$tmp"' EXIT
  export HOME=$tmp/home
  export SBX_PROJECTS=$tmp/projects
  export GIT_CONFIG_GLOBAL=$tmp/gitconfig
  container=$tmp/c
  mkdir -p "$HOME" "$container"
  : >"$GIT_CONFIG_GLOBAL"
}

test_usage() {
  run_cmd
  assert_eq 2 "$rc"
  run_cmd bogus
  assert_eq 2 "$rc"
  run_cmd init extra
  assert_eq 2 "$rc"
}

test_refuses_not_empty() {
  touch "$container/x"
  run_init $'demo\n\ny\n'
  assert_eq 1 "$rc"
  assert_err_has "not empty"
  [ ! -e "$container/sbx" ] || fail "created"
}

# needs Task 3
test_ds_store_allowed() {
  touch "$container/.DS_Store"
  run_init $'demo\n\ny\n'
  assert_eq 0 "$rc"
}

test_refuses_in_repo() {
  git init -q "$tmp/r"
  container=$tmp/r/c
  mkdir "$container"
  run_init $'demo\n\ny\n'
  assert_eq 1 "$rc"
  assert_err_has "inside the git repo"
}

test_projects_root_relative() {
  assert_eq "$(cd "$tmp" && pwd)/rel" "$(cd "$tmp" && SBX_PROJECTS=rel bash -c ". '$root/lib/paths.sh'; projects_root")"
}

out=$(mktemp)
passed=0
total=0
for t in $(declare -F | awk '{print $3}' | grep '^test_'); do
  total=$((total + 1))
  set +e
  (
    set -e
    setup
    "$t"
  ) >"$out" 2>&1
  rc=$?
  set -e
  if [ "$rc" -eq 0 ]; then
    passed=$((passed + 1))
  else
    echo "FAIL $t"
    sed 's/^/  /' "$out"
  fi
done
rm -f "$out"
echo "$passed/$total passed"
[ "$passed" -eq "$total" ]
