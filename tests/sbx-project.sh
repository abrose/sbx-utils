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
  printf '[url "file://%s/origin/"]\n\tinsteadOf = https://example.test/\n' "$tmp" >"$GIT_CONFIG_GLOBAL"
  make_origin alpha
  make_origin beta
}

# make_origin <name>: a bare repo $tmp/origin/<name>.git with one commit, cloned offline through the insteadOf redirect.
make_origin() {
  mkdir -p "$tmp/origin" "$tmp/seed/$1"
  git -c init.defaultBranch=main init -q "$tmp/seed/$1"
  git -C "$tmp/seed/$1" -c user.name=seed -c user.email=seed@localhost -c commit.gpgsign=false \
    commit -q --allow-empty -m seed
  git clone -q --bare "$tmp/seed/$1" "$tmp/origin/$1.git"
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

test_ds_store_allowed() {
  touch "$container/.DS_Store"
  run_init $'demo\n\ny\n'
  assert_eq 0 "$rc"
  [ -d "$container/sbx-hub/.git" ] || fail "not created"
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

test_url_duplicate_name_case() {
  run_init $'demo\nhttps://example.test/a/alpha.git\nhttps://example.test/b/Alpha.git\n\nn'
  assert_err_has "Alpha is already in the list as alpha"
  assert_eq 0 "$(count_err "  Alpha")"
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
  container=$tmp/c2
  mkdir "$container"
  run_init $'demo2\n\ny\n'
  assert_eq 0 "$rc"
}

test_full_run() {
  local c
  run_init $'demo\nhttps://example.test/alpha.git\nhttps://example.test/beta.git\n\ny\n'
  assert_eq 0 "$rc"
  c=$(cd "$container" && pwd -P)
  assert_eq "$c/sbx" "$(readlink "$SBX_PROJECTS/demo")"
  [ -d "$c/sbx" ] && [ -z "$(ls -A "$c/sbx")" ] || fail "sbx/ not empty"
  assert_eq "https://example.test/alpha.git" "$(git -C "$c/repos/alpha" config remote.origin.url)"
  assert_eq 1 "$(git -C "$c/sbx-hub" rev-list --count HEAD)"
  assert_eq "sbx-project <sbx-project@localhost>|hub: start" "$(git -C "$c/sbx-hub" log -1 --format='%an <%ae>|%s')"
  assert_eq "" "$(git -C "$c/sbx-hub" ls-files)"
  jq -e '.permissions.deny == ["Read(/repos/**/.env*)","Read(/repos/**/*.pem)","Read(/repos/**/*.key)","Read(/repos/**/id_*)"]' \
    "$c/.claude/settings.json" >/dev/null || fail "deny rules"
  grep -qF "Next: start Claude in $c" "$tmp/out" || fail "next line"
}

test_zero_repos() {
  run_init $'demo\n\ny\n'
  assert_eq 0 "$rc"
  [ -d "$container/repos" ] && [ -z "$(ls -A "$container/repos")" ] || fail "repos/"
}

test_hub_passes_check() {
  run_init $'demo\n\ny\n'
  (
    . "$root/lib/hub.sh"
    hub_check "$container/sbx-hub"
  ) || fail "hub_check refused"
}

test_space_in_path() {
  container="$tmp/client app"
  mkdir "$container"
  run_init $'demo\nhttps://example.test/alpha.git\n\ny\n'
  assert_eq 0 "$rc"
  [ -d "$container/repos/alpha/.git" ] || fail "clone"
}

test_clone_fails() {
  run_init $'demo\nhttps://example.test/alpha.git\nhttps://example.test/missing.git\nhttps://example.test/beta.git\n\ny\n'
  assert_eq 1 "$rc"
  assert_err_has "missing"
  assert_err_has "git clone https://example.test/missing.git repos/missing"
  assert_err_has "git clone https://example.test/beta.git repos/beta"
  assert_err_lacks "repos/alpha"
  assert_err_has "Cloning alpha..."
  assert_err_has "Then start Claude in"
  ! grep -qF "Next:" "$tmp/out" || fail "Next line printed"
  [ -L "$SBX_PROJECTS/demo" ] && [ -d "$container/sbx-hub/.git" ] && [ -d "$container/repos/alpha" ] || fail "layout not kept"
}

# wait_err <fixed text>: waits up to 10 s until stderr holds the text.
wait_err() {
  local _
  for _ in $(seq 100); do
    grep -qF -- "$1" "$tmp/err" 2>/dev/null && return 0
    sleep 0.1
  done
  fail "stderr never showed [$1]"
}

# run_init_change <command>: answers demo and no repos, runs the command once the confirmation is asked, then answers y.
run_init_change() {
  rc=0
  (cd "$container" && {
    printf 'demo\n\n'
    wait_err "Create? [y/N]"
    eval "$1"
    printf 'y\n'
  } | "$bash_bin" "$cmd" init >"$tmp/out" 2>"$tmp/err") || rc=$?
}

test_name_taken_before_go_ahead() {
  mkdir -p "$SBX_PROJECTS"
  run_init_change "ln -s '$tmp/missing' '$SBX_PROJECTS/demo'"
  assert_eq 1 "$rc"
  assert_err_has "taken now"
  assert_err_has "Nothing was created."
  assert_empty_container
  assert_eq "$tmp/missing" "$(readlink "$SBX_PROJECTS/demo")"
}

test_folder_filled_before_go_ahead() {
  run_init_change "mkdir '$container/.claude'"
  assert_eq 1 "$rc"
  assert_err_has "not empty any more"
  assert_eq ".claude" "$(ls -A "$container")"
  [ ! -e "$SBX_PROJECTS/demo" ] || fail "linked"
}

test_link_fails_hint() {
  : >"$tmp/projects-file"
  export SBX_PROJECTS=$tmp/projects-file
  run_init $'demo\nhttps://example.test/alpha.git\n\ny\n'
  assert_eq 1 "$rc"
  assert_err_has "making the link failed"
  assert_err_has "ln -s $(cd "$container" && pwd -P)/sbx $SBX_PROJECTS/demo"
  assert_err_has "git clone https://example.test/alpha.git repos/alpha"
  assert_err_has "To start over"
  ! grep -qF "Next:" "$tmp/out" || fail "Next line printed"
  [ -d "$container/sbx-hub/.git" ] && [ ! -e "$container/repos/alpha" ] || fail "layout"
}

test_hub_fails_hint() {
  mkdir "$tmp/bin"
  printf '#!/bin/sh\ncase " $* " in *" commit "*) exit 1 ;; esac\nexec %s "$@"\n' "$(command -v git)" >"$tmp/bin/git"
  chmod +x "$tmp/bin/git"
  rc=0
  (cd "$container" && printf 'demo\n\ny\n' | PATH=$tmp/bin:$PATH "$bash_bin" "$cmd" init >"$tmp/out" 2>"$tmp/err") ||
    rc=$?
  assert_eq 1 "$rc"
  assert_err_has "making the hub failed"
  assert_err_has "To start over"
  assert_err_lacks "ln -s"
  [ ! -e "$SBX_PROJECTS/demo" ] || fail "linked"
}

test_owner_git_identity_unused() {
  mkdir "$tmp/hooks"
  # shellcheck disable=SC2016
  printf '#!/bin/sh\nprintf "\\nSigned-off-by: owner <owner@example.test>\\n" >>"$1"\n' >"$tmp/hooks/commit-msg"
  chmod +x "$tmp/hooks/commit-msg"
  git config --file "$GIT_CONFIG_GLOBAL" user.email owner@example.test
  git config --file "$GIT_CONFIG_GLOBAL" core.hooksPath "$tmp/hooks"
  run_init $'demo\nhttps://example.test/alpha.git\n\ny\n'
  assert_eq 0 "$rc"
  assert_eq "sbx-project@localhost" "$(git -C "$container/sbx-hub" log -1 --format=%ae)"
  assert_eq "hub: start" "$(git -C "$container/sbx-hub" log -1 --format=%B)"
  [ -d "$container/repos/alpha/.git" ] || fail "clone"
}

test_owner_git_env_identity_unused() {
  export GIT_AUTHOR_NAME=owner GIT_AUTHOR_EMAIL=owner@example.test GIT_COMMITTER_NAME=owner \
    GIT_COMMITTER_EMAIL=owner@example.test
  run_init $'demo\n\ny\n'
  assert_eq 0 "$rc"
  assert_eq "sbx-project <sbx-project@localhost>|sbx-project <sbx-project@localhost>" \
    "$(git -C "$container/sbx-hub" log -1 --format='%an <%ae>|%cn <%ce>')"
}

test_owner_template_hook_unused() {
  mkdir -p "$tmp/tpl/hooks"
  # shellcheck disable=SC2016
  printf '#!/bin/sh\nprintf "\\nSigned-off-by: owner <owner@example.test>\\n" >>"$1"\n' >"$tmp/tpl/hooks/commit-msg"
  chmod +x "$tmp/tpl/hooks/commit-msg"
  export GIT_TEMPLATE_DIR=$tmp/tpl
  run_init $'demo\n\ny\n'
  assert_eq 0 "$rc"
  assert_eq "hub: start" "$(git -C "$container/sbx-hub" log -1 --format=%B)"
  [ ! -e "$container/sbx-hub/.git/hooks/commit-msg" ] || fail "template hook in the hub"
}

test_missing_tool_refused() {
  local tool bin=$tmp/bin
  mkdir "$bin"
  for tool in dirname readlink find git jq basename; do
    ln -s "$(command -v "$tool")" "$bin/$tool"
  done
  rc=0
  (cd "$container" && printf 'demo\n\ny\n' | PATH=$bin "$bash_bin" "$cmd" init >"$tmp/out" 2>"$tmp/err") || rc=$?
  assert_eq 1 "$rc"
  assert_err_has "gitleaks is not installed"
  assert_err_lacks "Project name"
  assert_empty_container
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
