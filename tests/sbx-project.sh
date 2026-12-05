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

assert_empty_container() {
  [ -z "$(ls -A "$container")" ] || fail "the container is not empty: $(ls -A "$container")"
}

# count_err <fixed text>: prints how many lines of stderr hold the text.
count_err() {
  grep -cF -- "$1" "$tmp/err" || true
}

test_name_default_from_folder() {
  container=$tmp/sample-node
  mkdir "$container"
  run_init $'\n\nn'
  assert_eq 1 "$rc"
  assert_err_has "Project name [sample-node]:"
  assert_err_has "$SBX_PROJECTS/sample-node ->"
  assert_empty_container
}

test_name_no_default_for_bad_folder() {
  container="$tmp/Sample App"
  mkdir "$container"
  run_init $'\nsample-node\n\nn'
  assert_eq 1 "$rc"
  assert_err_lacks "Project name ["
  assert_eq 2 "$(count_err "Project name:")"
  assert_err_has "$SBX_PROJECTS/sample-node ->"
}

test_name_bad_then_good() {
  run_init $'Bad_Name\nsample-node\n\nn'
  assert_eq 1 "$rc"
  assert_eq 1 "$(count_err "not a valid project name")"
  assert_err_has "$SBX_PROJECTS/sample-node ->"
}

test_name_too_long() {
  run_init "$(printf 'a%.0s' $(seq 38))"$'\nok\n\nn'
  assert_eq 1 "$(count_err "not a valid project name")"
  assert_err_has "$SBX_PROJECTS/ok ->"
}

test_name_longest_allowed() {
  run_init "$(printf 'a%.0s' $(seq 37))"$'\n\nn'
  assert_err_lacks "not a valid project name"
  assert_err_has "$SBX_PROJECTS/$(printf 'a%.0s' $(seq 37)) ->"
}

test_name_taken_folder() {
  mkdir -p "$SBX_PROJECTS/demo"
  run_init $'demo\nfree\n\nn'
  assert_err_has "taken"
  assert_err_has "$SBX_PROJECTS/free ->"
}

test_name_taken_link() {
  mkdir -p "$SBX_PROJECTS" "$tmp/target"
  ln -s "$tmp/target" "$SBX_PROJECTS/demo"
  run_init $'demo\nfree\n\nn'
  assert_err_has "taken"
  assert_err_has "$SBX_PROJECTS/free ->"
}

test_name_taken_broken_link() {
  mkdir -p "$SBX_PROJECTS"
  ln -s "$tmp/missing" "$SBX_PROJECTS/demo"
  run_init $'demo\nfree\n\nn'
  assert_err_has "taken"
  assert_err_has "$SBX_PROJECTS/free ->"
}

test_url_password_refused() {
  run_init $'demo\nhttps://u:secret@example.test/alpha.git\n\nn'
  assert_eq 1 "$(count_err "not a repo URL")"
  assert_err_lacks "secret"
  assert_err_lacks "example.test"
  assert_err_lacks "alpha"
}

test_url_helper_and_local_refused() {
  run_init $'demo\next::sh -c x\n/tmp/alpha.git\nhttps://example.test/alpha.git\n\nn'
  assert_eq 2 "$(count_err "not a repo URL")"
  assert_err_has "Repos:"
  assert_err_has "alpha"
}

test_url_fragments_never_printed() {
  run_init $'demo\nhttps://user:secret\nssh://git:secret\nghp_x\nhttps://example.test/alpha.git\n\nn'
  assert_eq 3 "$(count_err "not a repo URL")"
  assert_err_lacks "secret"
  assert_err_lacks "ghp_x"
  assert_err_has "alpha"
}

test_url_helper_with_valid_name_refused() {
  run_init $'demo\next::https://example.test/alpha.git\n\nn'
  assert_eq 1 "$(count_err "not a repo URL")"
  assert_err_lacks "example.test"
  assert_err_lacks "alpha"
}

test_url_bad_repo_name_refused() {
  run_init $'demo\nhttps://example.test/a/.git\n\nn'
  assert_err_has "not a valid repo name"
  assert_err_lacks "example.test"
}

test_url_duplicate_name() {
  run_init $'demo\nhttps://example.test/a/alpha.git\nhttps://example.test/b/alpha\n\nn'
  assert_err_has "alpha is already in the list"
}

test_url_subgroup_name() {
  run_init $'demo\ngit@gitlab.example.com:group/sub/alpha.git\n\nn'
  assert_err_has "alpha"
  assert_err_lacks "not a valid repo name"
  assert_err_lacks "map URL"
}

test_answers_trimmed() {
  run_init $'  demo \n https://example.test/alpha.git \n\nn'
  assert_err_has "$SBX_PROJECTS/demo ->"
  assert_err_has "alpha"
  assert_err_lacks "refused"
  assert_err_lacks "map URL"
}

test_no_repos_summary() {
  run_init $'demo\n\nn'
  assert_err_has "none (clone into repos/ later)"
}

test_eof_at_name() {
  run_init ""
  assert_eq 1 "$rc"
  assert_empty_container
}

test_eof_at_confirm() {
  run_init $'demo\n\n'
  assert_eq 1 "$rc"
  assert_err_has "Nothing was created."
  assert_empty_container
}

test_no_answer() {
  run_init $'demo\n\nn'
  assert_eq 1 "$rc"
  assert_err_has "Nothing was created."
  assert_empty_container
  run_init $'demo\n\nmaybe'
  assert_eq 1 "$rc"
  assert_empty_container
}

test_yes_answers() {
  run_init $'demo\n\nYES\n'
  assert_eq 0 "$rc"
  run_init $'demo\n\ny\n'
  assert_eq 0 "$rc"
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
