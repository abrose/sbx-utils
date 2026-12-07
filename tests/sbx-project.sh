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

# Runs sbx-project with the args in the container and the text on stdin; sets rc, keeps stdout and stderr like run_cmd.
run_in() {
  local input=$1
  shift
  rc=0
  (cd "$container" && printf '%s' "$input" | "$bash_bin" "$cmd" "$@" >"$tmp/out" 2>"$tmp/err") || rc=$?
}

# hub_fixture: the hub project "hub" (three repos in the map, a comment on the repos line, no set) and the project
# "demo" without sbx-kit-repos. $tmp/hub.orig is the copy that changes and cmp compare against.
hub_fixture() {
  hub_file=$SBX_PROJECTS/hub/sbxenv.yaml
  mkdir -p "$SBX_PROJECTS/hub" "$SBX_PROJECTS/demo"
  cat >"$hub_file" <<'EOF'
# The hub project of the tests.
schemaVersion: "1"
agent: sbx-kit-claude
args:
  task: {required: true}
  branch: {required: true}
  base: {default: ""}
  repos: {default: "alpha"}   # the default set
  portBase: {required: true}
kits:
  - docker.io/docker/sbx-kit-claude:latest
  - source: git+https://github.com/abrose/sbx-kit-repos.git
    args:
      map: "alpha=https://example.test/alpha.git,beta=https://example.test/beta.git,gamma=https://example.test/gamma.git"
env:
  TASK: ${{ env.args.task }}
  TASK_BRANCH: ${{ env.args.branch }}
  TASK_BASE: ${{ env.args.base }}
  TASK_REPOS: ${{ env.args.repos }}
workspace:
  path: ./hub
  clone: true
EOF
  printf 'schemaVersion: "1"\nagent: sbx-kit-claude\nkits:\n  - docker.io/docker/sbx-kit-claude:latest\n' \
    >"$SBX_PROJECTS/demo/sbxenv.yaml"
  cp "$hub_file" "$tmp/hub.orig"
}

# changes: the lines of the hub file that differ from $tmp/hub.orig, as diff marks them (< old, > new).
changes() {
  diff "$tmp/hub.orig" "$hub_file" | grep '^[<>]' || true
}

# unchanged: the hub file is byte for byte $tmp/hub.orig, and no temp file of an edit is left next to it.
unchanged() {
  cmp -s "$tmp/hub.orig" "$hub_file" || fail "the project file changed: $(changes)"
  assert_eq "" "$(find "$SBX_PROJECTS/hub" -name 'sbxenv.yaml.*')"
}

# add_after_repos <lines>: puts the lines (awk escapes) after the repos line of the hub file; the result is the new
# $tmp/hub.orig.
add_after_repos() {
  awk -v add="$1" '{ print } /^  repos:/ { print add }' "$hub_file" >"$tmp/x"
  mv "$tmp/x" "$hub_file"
  cp "$hub_file" "$tmp/hub.orig"
}

# refused_set <part of the refusal> <args...>: exit 1, the message on stderr, the hub file unchanged.
refused_set() {
  local want=$1
  shift
  run_cmd "$@"
  assert_eq 1 "$rc"
  assert_err_has "$want"
  unchanged
}

test_sets_lists_default_and_sets() {
  hub_fixture
  run_cmd sets hub
  assert_eq 0 "$rc"
  assert_eq "default (args.repos): alpha" "$(cat "$tmp/out")"
  run_cmd set hub beta-only beta
  assert_eq 0 "$rc"
  run_cmd sets hub
  assert_eq 0 "$rc"
  assert_eq "default (args.repos): alpha
set beta-only: beta" "$(cat "$tmp/out")"
}

test_set_adds_one_line() {
  hub_fixture
  run_cmd set hub review beta,alpha
  assert_eq 0 "$rc"
  assert_eq "set review written: alpha,beta" "$(cat "$tmp/out")"
  assert_eq '>   set-review: {default: "alpha,beta"}' "$(changes)"
  assert_eq '  set-review: {default: "alpha,beta"}' "$(grep -A 1 '^  repos:' "$hub_file" | tail -n 1)"
  run_cmd set hub one gamma
  assert_eq 0 "$rc"
  assert_eq '  set-one: {default: "gamma"}' "$(grep -A 1 '^  set-review:' "$hub_file" | tail -n 1)"
}

test_set_replaces_its_line() {
  hub_fixture
  chmod 640 "$hub_file"
  run_cmd set hub review alpha,beta
  assert_eq 640 "$(stat -f %Lp "$hub_file")"
  cp "$hub_file" "$tmp/hub.orig"
  run_cmd set hub review gamma
  assert_eq 0 "$rc"
  assert_eq "set review written: gamma" "$(cat "$tmp/out")"
  assert_eq '<   set-review: {default: "alpha,beta"}
>   set-review: {default: "gamma"}' "$(changes)"
}

test_unset_removes_its_line() {
  hub_fixture
  run_cmd set hub review alpha
  cp "$hub_file" "$tmp/hub.orig"
  run_cmd unset hub review
  assert_eq 0 "$rc"
  assert_eq "set review removed" "$(cat "$tmp/out")"
  assert_eq '<   set-review: {default: "alpha"}' "$(changes)"
  cp "$hub_file" "$tmp/hub.orig"
  refused_set "no set nope in" unset hub nope
  assert_err_has "Nothing was changed."
}

test_set_refusals() {
  hub_fixture
  refused_set "no project file:" set nope review alpha
  refused_set "names no sbx-kit-repos" set demo review alpha
  refused_set "no repo delta in the map" set hub review alpha,delta
  assert_err_has "Nothing was changed."
  refused_set "a set needs at least one repo" set hub review ""
  assert_err_has "Nothing was changed."
  refused_set "bad set name: 'Bad'" set hub Bad alpha
  assert_err_has "Nothing was changed."
  mv "$hub_file" "$tmp/real.yaml"
  ln -s "$tmp/real.yaml" "$hub_file"
  refused_set "is a link" set hub review alpha
  [ -L "$hub_file" ] || fail "the link was replaced"
}

test_set_refuses_odd_forms() {
  hub_fixture
  add_after_repos '  set-review:\n    default: beta'
  refused_set "edit it by hand" set hub review alpha
  refused_set "edit it by hand" unset hub review
  hub_fixture
  add_after_repos '  set-review: {default: "alpha"}\n  set-review: {default: "beta"}'
  refused_set "edit it by hand" set hub review gamma
  refused_set "edit it by hand" unset hub review
  hub_fixture
  awk '/^args:/ { print "args: {task: {required: true}, branch: {required: true}, base: {default: \"\"}," \
    " repos: {default: \"alpha\"}, portBase: {required: true}}"; skip = 1; next }
    skip && /^  / { next } { skip = 0; print }' "$hub_file" >"$tmp/x"
  mv "$tmp/x" "$hub_file"
  cp "$hub_file" "$tmp/hub.orig"
  refused_set "edit it by hand" set hub review alpha
}

test_set_file_without_final_newline() {
  hub_fixture
  printf '%s' "$(cat "$hub_file")" >"$tmp/x"
  mv "$tmp/x" "$hub_file"
  cp "$hub_file" "$tmp/hub.orig"
  run_cmd set hub review alpha
  assert_eq 0 "$rc"
  assert_eq '>   set-review: {default: "alpha"}' "$(changes)"
  assert_eq alpha "$(yq -r '.args["set-review"].default' "$hub_file")"
  [ -n "$(tail -c 1 "$hub_file")" ] || fail "the edit added a final newline"
}

test_set_interactive_new() {
  hub_fixture
  run_in $'review\n2 1\ny\n' set hub
  assert_eq 0 "$rc"
  assert_err_has "   1  alpha"
  assert_err_has "   2  beta"
  assert_err_has "Write it to $hub_file? [y/N]"
  assert_eq '>   set-review: {default: "alpha,beta"}' "$(changes)"
}

test_set_interactive_reasks() {
  hub_fixture
  run_in $'Bad\nreview\n7\nx\n\n01,2,1\ny\n' set hub
  assert_eq 0 "$rc"
  assert_err_has "that is not a valid set name"
  assert_eq 2 "$(grep -c 'answer with numbers from 1 to 3' "$tmp/err")"
  assert_err_has "pick at least one repo"
  assert_eq '>   set-review: {default: "alpha,beta"}' "$(changes)"
}

test_set_interactive_keeps_list() {
  hub_fixture
  run_cmd set hub beta-only beta
  cp "$hub_file" "$tmp/hub.orig"
  run_in $'beta-only\n\ny\n' set hub
  assert_eq 0 "$rc"
  assert_err_has "Set beta-only exists: beta. An empty answer keeps it."
  assert_err_has "   2 *beta"
  unchanged
}

test_set_interactive_keep_refuses_stale_list() {
  hub_fixture
  run_cmd set hub old gamma
  yq -i '.kits[1].args.map = "alpha=https://example.test/alpha.git,beta=https://example.test/beta.git"' "$hub_file"
  run_in $'old\n\n1\ny\n' set hub
  assert_eq 0 "$rc"
  assert_err_has "no repo gamma in the map"
  assert_err_has "pick at least one repo"
  assert_eq alpha "$(yq -r '.args["set-old"].default' "$hub_file")"
}

test_set_interactive_keep_writes_nothing() {
  hub_fixture
  add_after_repos '  set-review: {default: "beta,alpha"}   # the review pair'
  run_in $'review\n\ny\n' set hub
  assert_eq 0 "$rc"
  assert_err_has "Nothing was changed."
  unchanged
}

test_set_keeps_the_rest_of_its_line() {
  hub_fixture
  add_after_repos '  set-review: {default: "alpha"}   # the review pair'
  run_cmd set hub review beta
  assert_eq 0 "$rc"
  assert_eq '<   set-review: {default: "alpha"}   # the review pair
>   set-review: {default: "beta"}   # the review pair' "$(changes)"
  hub_fixture
  add_after_repos '  set-x: {default: "alpha", description: "kept"}'
  refused_set "edit it by hand" set hub x beta
}

test_set_interactive_no() {
  hub_fixture
  run_in $'review\n1\nn\n' set hub
  assert_eq 1 "$rc"
  assert_err_has "Nothing was changed."
  unchanged
  run_in $'review\n1\n' set hub
  assert_eq 1 "$rc"
  assert_err_has "Nothing was changed."
  unchanged
}

test_unset_interactive() {
  hub_fixture
  run_in $'1\ny\n' unset hub
  assert_eq 1 "$rc"
  assert_err_has "hub has no sets"
  unchanged
  run_cmd set hub beta-only beta
  run_cmd set hub review alpha
  cp "$hub_file" "$tmp/hub.orig"
  run_in $'2\ny\n' unset hub
  assert_eq 0 "$rc"
  assert_err_has "   2 review: alpha"
  assert_eq '<   set-review: {default: "alpha"}' "$(changes)"
  cp "$hub_file" "$tmp/hub.orig"
  run_in $'9\n1\ny\n' unset hub
  assert_eq 0 "$rc"
  assert_err_has "answer with a number from 1 to 1"
  assert_eq '<   set-beta-only: {default: "beta"}' "$(changes)"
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
