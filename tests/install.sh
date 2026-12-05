#!/usr/bin/env bash
set -euo pipefail

root=$(cd -P "$(dirname "$0")/.." && pwd)
install=$root/install.sh
bash_bin=$(command -v bash)
scratch=$root/scratchpad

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

# Runs install.sh with the temp PATH; sets rc, keeps stderr in $tmp/err.
run_install() {
  rc=0
  PATH=$tmp/stubs:$tmp/basics "$bash_bin" "$install" "$@" >"$tmp/out" 2>"$tmp/err" || rc=$?
}

stub() {
  : >"$tmp/stubs/$1"
  chmod +x "$tmp/stubs/$1"
}

setup() {
  mkdir -p "$scratch"
  tmp=$(mktemp -d "$scratch/install.XXXXXX")
  trap 'rm -rf "$tmp"' EXIT
  export HOME=$tmp/home
  export SBX_UTILS_BIN=$HOME/.local/bin
  mkdir -p "$HOME" "$tmp/stubs" "$tmp/basics" "$tmp/sbx-instances/bin"
  for cmd in dirname readlink mkdir ln rm; do
    ln -s "$(command -v "$cmd")" "$tmp/basics/$cmd"
  done
  for cmd in yq jq git sbx-instance sbx-broker gitleaks shellcheck; do
    stub "$cmd"
  done
  : >"$tmp/sbx-instances/bin/sbx"
  chmod +x "$tmp/sbx-instances/bin/sbx"
  ln -s "$tmp/sbx-instances/bin/sbx" "$tmp/stubs/sbx"
}

test_links_tools() {
  run_install
  assert_eq 0 "$rc"
  assert_eq "$root/bin/sbx-task" "$(readlink "$SBX_UTILS_BIN/sbx-task")"
  assert_eq "$root/bin/sbx-report-check" "$(readlink "$SBX_UTILS_BIN/sbx-report-check")"
  assert_eq "$root/bin/sbx-agent" "$(readlink "$SBX_UTILS_BIN/sbx-agent")"
  assert_eq "$root/bin/sbx-project" "$(readlink "$SBX_UTILS_BIN/sbx-project")"
}

test_again_is_fine() {
  run_install
  assert_eq 0 "$rc"
  run_install
  assert_eq 0 "$rc"
}

test_missing_tools() {
  rm "$tmp/stubs/yq" "$tmp/stubs/gitleaks"
  run_install
  assert_eq 1 "$rc"
  assert_err_has "missing: yq"
  assert_err_has "missing: gitleaks"
  [ ! -e "$SBX_UTILS_BIN/sbx-task" ] || fail "a link was created"
}

test_wrapper_not_first() {
  rm "$tmp/stubs/sbx"
  : >"$tmp/stubs/sbx"
  chmod +x "$tmp/stubs/sbx"
  run_install
  assert_eq 1 "$rc"
  assert_err_has "sbx-instances wrapper"
  [ ! -e "$SBX_UTILS_BIN/sbx-task" ] || fail "a link was created"
}

test_wrapper_link_elsewhere() {
  mkdir -p "$tmp/other/bin"
  : >"$tmp/other/bin/sbx"
  rm "$tmp/stubs/sbx"
  ln -s "$tmp/other/bin/sbx" "$tmp/stubs/sbx"
  run_install
  assert_eq 1 "$rc"
  assert_err_has "sbx-instances wrapper"
}

test_foreign_file_kept() {
  mkdir -p "$SBX_UTILS_BIN"
  printf 'mine\n' >"$SBX_UTILS_BIN/sbx-task"
  run_install
  assert_eq 1 "$rc"
  assert_eq mine "$(cat "$SBX_UTILS_BIN/sbx-task")"
  [ ! -e "$SBX_UTILS_BIN/sbx-report-check" ] || fail "a link was created"
}

test_skills_option_gone() {
  run_install --skills "$HOME/.claude-x"
  assert_eq 2 "$rc"
  assert_err_has "usage:"
  assert_err_has "claude plugin install sbx-utils@sbx-utils"
  [ ! -e "$HOME/.claude-x" ] || fail "the skills folder was created"
}

test_plugin_hint() {
  run_install
  assert_eq 0 "$rc"
  grep -qF "claude plugin marketplace add abrose/sbx-utils" "$tmp/out" || fail "stdout lacks the marketplace line"
  grep -qF "claude plugin install sbx-utils@sbx-utils" "$tmp/out" || fail "stdout lacks the install line"
}

test_stale_link_replaced() {
  mkdir -p "$SBX_UTILS_BIN"
  ln -s "$root/bin/old-name" "$SBX_UTILS_BIN/sbx-task"
  run_install
  assert_eq 0 "$rc"
  assert_eq "$root/bin/sbx-task" "$(readlink "$SBX_UTILS_BIN/sbx-task")"
}

test_other_clone_link_kept() {
  mkdir -p "$SBX_UTILS_BIN"
  ln -s /other-clone/bin/sbx-task "$SBX_UTILS_BIN/sbx-task"
  run_install
  assert_eq 1 "$rc"
  assert_eq /other-clone/bin/sbx-task "$(readlink "$SBX_UTILS_BIN/sbx-task")"
}

test_relative_wrapper_link() {
  rm "$tmp/stubs/sbx"
  ln -s ../sbx-instances/bin/sbx "$tmp/stubs/sbx"
  run_install
  assert_eq 0 "$rc"
}

test_usage() {
  run_install --bogus
  assert_eq 2 "$rc"
  assert_err_has "usage:"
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
