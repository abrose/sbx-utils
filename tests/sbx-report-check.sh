#!/usr/bin/env bash
set -euo pipefail

root=$(cd "$(dirname "$0")/.." && pwd)
check=$root/bin/sbx-report-check
orig_home=$HOME

fail() {
  printf '  %s\n' "$*" >&2
  return 1
}

assert_eq() {
  [ "$1" = "$2" ] || fail "expected [$1], got [$2]"
}

# run_check <report text>: writes the report, runs the check on the fixture; sets rc and out.
run_check() {
  printf '%s\n' "$1" >"$tmp/report.md"
  rc=0
  out=$("$check" "$tmp/report.md" "$tmp/work/acme-shop" 2>"$tmp/err") || rc=$?
}

setup() {
  tmp=$(mktemp -d)
  trap 'rm -rf "$tmp"' EXIT
  export HOME=$tmp/home
  unset SBX_STACK_STATE SBX_BROKER_CONFIG_DIR SBX_PROJECTS
  mkdir -p "$HOME/.config/sbx-broker/namespaces" "$tmp/work/acme-shop" "$tmp/work/acme-repo"
  cat >"$tmp/work/acme-shop/sbxenv.yaml" <<'EOF'
schemaVersion: "1"
agent: claude
workspace: ../acme-repo
environment: staging
args:
  zorbflux: {required: true}
EOF
  git -C "$tmp/work/acme-repo" init -q
  git -C "$tmp/work/acme-repo" remote add origin git@git.acme-corp.example:team-x/acme-orders.git
  printf 'acmens\n' >"$tmp/work/acme-repo/.sbx-broker"
  cat >"$HOME/.config/sbx-broker/namespaces/acmens.yaml" <<'EOF'
secrets:
  ledger_token:
    command: ["gopass", "show", "-o", "acme/ledger/token"]
EOF
}

test_clean_report() {
  run_check 'The <project> fails in <repo> with <secret> on <host>:<port>. See sbx-kit-node, postgres and sbx-broker.'
  assert_eq 0 "$rc"
  assert_eq "" "$out"
}

test_word_in_angle_brackets() {
  run_check 'The <acme-shop> build and <repo> fail.'
  assert_eq 1 "$rc"
  assert_eq acme-shop "$out"
}

test_project_name() {
  run_check 'The acme-shop build fails.'
  assert_eq 1 "$rc"
  assert_eq acme-shop "$out"
}

test_case_insensitive() {
  run_check 'The ACME-Shop build fails.'
  assert_eq 1 "$rc"
  assert_eq acme-shop "$out"
}

test_remote_parts() {
  run_check 'It clones acme-orders.'
  assert_eq 1 "$rc"
  grep -qxF acme-orders <<<"$out" || fail "no acme-orders in [$out]"
}

test_remote_host() {
  run_check 'It reaches git.acme-corp.example.'
  assert_eq 1 "$rc"
}

test_remote_path_part() {
  run_check 'The group team-x owns it.'
  assert_eq 1 "$rc"
}

test_namespace_name() {
  run_check 'The namespace acmens is set.'
  assert_eq 1 "$rc"
  assert_eq acmens "$out"
}

test_secret_name() {
  run_check 'The ledger_token is stale.'
  assert_eq 1 "$rc"
}

test_secret_name_hyphen_form() {
  run_check 'The ledger-token is stale.'
  assert_eq 1 "$rc"
}

test_short_project_name() {
  mv "$tmp/work/acme-shop" "$tmp/work/crm"
  printf '%s\n' 'The crm build fails.' >"$tmp/report.md"
  rc=0
  out=$("$check" "$tmp/report.md" "$tmp/work/crm" 2>&1) || rc=$?
  assert_eq 1 "$rc"
  assert_eq crm "$out"
}

test_short_name_with_separator() {
  mv "$tmp/work/acme-shop" "$tmp/work/crm"
  for text in 'CRM-tool broke' 'crm_build broke' 'see crm.log'; do
    printf '%s\n' "$text" >"$tmp/report.md"
    rc=0
    out=$("$check" "$tmp/report.md" "$tmp/work/crm" 2>&1) || rc=$?
    assert_eq 1 "$rc"
    assert_eq crm "$out"
  done
}

test_short_name_inside_longer_word_ok() {
  mv "$tmp/work/acme-shop" "$tmp/work/crm"
  printf '%s\n' 'The scrum board broke.' >"$tmp/report.md"
  rc=0
  out=$("$check" "$tmp/report.md" "$tmp/work/crm" 2>&1) || rc=$?
  assert_eq 0 "$rc"
  assert_eq "" "$out"
}

test_common_strong_word_with_separator() {
  mv "$tmp/work/acme-repo" "$tmp/work/shop"
  printf 'agent: claude\nworkspace: ../shop\n' >"$tmp/work/acme-shop/sbxenv.yaml"
  rm -rf "$tmp/work/shop/.sbx-broker"
  git -C "$tmp/work/shop" remote remove origin
  run_check 'The shop-tool broke.'
  assert_eq 1 "$rc"
  assert_eq shop "$out"
}

test_generic_part_of_name_flagged() {
  mv "$tmp/work/acme-repo" "$tmp/work/acme-orders"
  printf 'agent: claude\nworkspace: ../acme-orders\n' >"$tmp/work/acme-shop/sbxenv.yaml"
  git -C "$tmp/work/acme-orders" remote remove origin
  rm -f "$tmp/work/acme-orders/.sbx-broker"
  run_check 'the orders job'
  assert_eq 1 "$rc"
  assert_eq orders "$out"
}

test_remote_url_with_spaces() {
  git -C "$tmp/work/acme-repo" remote set-url origin 'file:///tmp/acme space/thing.git'
  run_check 'the space is full'
  assert_eq 1 "$rc"
  assert_eq space "$out"
  run_check 'the thing is full'
  assert_eq 1 "$rc"
  assert_eq thing "$out"
}

test_pushurl_flagged() {
  git -C "$tmp/work/acme-repo" config remote.origin.pushurl git@push.zorb-corp.example:grp/proj.git
  run_check 'pushing to push.zorb-corp.example fails'
  assert_eq 1 "$rc"
}

test_insteadof_base_flagged() {
  git -C "$tmp/work/acme-repo" config url.https://mirror.qux-corp.example/.insteadOf git.acme-corp.example:
  run_check 'cloning from mirror.qux-corp.example fails'
  assert_eq 1 "$rc"
}

test_remote_noise_not_flagged() {
  run_check 'origin fetch push https ssh url'
  assert_eq 0 "$rc"
  assert_eq "" "$out"
}

test_remote_with_user_and_port() {
  git -C "$tmp/work/acme-repo" remote set-url origin \
    ssh://deploy-acme@git.acme-corp.example:2222/team-x/acme-orders.git
  run_check 'The user deploy-acme cannot log in.'
  assert_eq 1 "$rc"
  assert_eq deploy-acme "$out"
}

test_glued_name() {
  run_check 'The AcmeShopClient class fails.'
  assert_eq 1 "$rc"
  assert_eq acme-shop "$out"
}

test_github_remote_public_names_pass() {
  local url
  # the repo folder has the repo's name: acme-repo would make the word "repo" of the template a project word
  mv "$tmp/work/acme-repo" "$tmp/work/flux-api"
  printf 'agent: claude\nworkspace: ../flux-api\n' >"$tmp/work/acme-shop/sbxenv.yaml"
  for url in git@github.com:zorbco/flux-api.git https://github.com/zorbco/flux-api.git \
    ssh://git@ssh.github.com:443/zorbco/flux-api.git https://www.github.com/zorbco/flux-api \
    git@gitlab.com:zorbco/flux-api.git git@bitbucket.org:zorbco/flux-api.git; do
    git -C "$tmp/work/flux-api" remote set-url origin "$url"
    run_check "$(cat "$root/skill/sbx-utils/templates/report.md")
The kit sbx-kit-github fails; pin $s4_pin.
Hosts: github.com, gitlab.com, bitbucket.org.
The <task-a> of <project> on <branch-a> in <repo-a> fails on <host-a>:<port-a>."
    assert_eq 0 "$rc" || return 1
    assert_eq "" "$out" || return 1
  done
}

test_github_remote_org_and_repo_flagged() {
  git -C "$tmp/work/acme-repo" remote set-url origin git@github.com:zorbco/flux-api.git
  run_check 'The org zorbco fails.'
  assert_eq 1 "$rc"
  assert_eq zorbco "$out"
  run_check 'It clones github.com/zorbco/flux-api.'
  assert_eq 1 "$rc"
  grep -qxF flux-api <<<"$out" || fail "no flux-api in [$out]"
}

test_lettered_placeholders_stripped() {
  mv "$tmp/work/acme-shop" "$tmp/work/task-app"
  printf '%s\n' 'The <task-a> and <task> of <project> on <branch-a> fail.' >"$tmp/report.md"
  rc=0
  out=$("$check" "$tmp/report.md" "$tmp/work/task-app" 2>&1) || rc=$?
  assert_eq 0 "$rc"
  assert_eq "" "$out"
}

test_unknown_placeholder_checked() {
  run_check 'The <acme-shop> build fails.'
  assert_eq 1 "$rc"
  assert_eq acme-shop "$out"
  run_check 'The <acmeshop> build fails.'
  assert_eq 1 "$rc"
  run_check 'The <acme> build and <shop-a> fail.'
  assert_eq 1 "$rc"
  assert_eq "acme
shop" "$out"
}

test_known_placeholders_stripped() {
  mv "$tmp/work/acme-shop" "$tmp/work/task-app"
  printf '%s\n' 'The <org-a> <task-b> <host-c> fail.' >"$tmp/report.md"
  rc=0
  out=$("$check" "$tmp/report.md" "$tmp/work/task-app" 2>&1) || rc=$?
  assert_eq 0 "$rc"
  assert_eq "" "$out"
}

test_namespace_without_secrets() {
  printf 'http:\n  - name: idp\n' >"$HOME/.config/sbx-broker/namespaces/acmens.yaml"
  run_check 'clean text'
  assert_eq 0 "$rc"
  printf 'secrets: null\n' >"$HOME/.config/sbx-broker/namespaces/acmens.yaml"
  run_check 'clean text'
  assert_eq 0 "$rc"
}

test_repo_folder_name() {
  run_check 'The repo acme-repo is dirty.'
  assert_eq 1 "$rc"
}

test_weak_word_found() {
  run_check 'The zorbflux arg is missing.'
  assert_eq 1 "$rc"
  assert_eq zorbflux "$out"
}

test_weak_generic_word_ok() {
  run_check 'The staging environment is down.'
  assert_eq 0 "$rc"
  assert_eq "" "$out"
}

test_generic_from_readme() {
  # a weak word that the README of the tools holds is generic: sbx-task is not a dictionary word
  printf 'agent: sbx-task\nworkspace: ../acme-repo\n' >"$tmp/work/acme-shop/sbxenv.yaml"
  run_check 'Run sbx-task again.'
  assert_eq 0 "$rc"
  assert_eq "" "$out"
}

test_dictionary_project_name() {
  mv "$tmp/work/acme-shop" "$tmp/work/orders"
  printf '%s\n' 'The orders table is empty.' >"$tmp/report.md"
  rc=0
  out=$("$check" "$tmp/report.md" "$tmp/work/orders" 2>&1) || rc=$?
  assert_eq 1 "$rc"
  assert_eq orders "$out"
}

test_output_has_no_report_line() {
  # "token" is a part of the secret name ledger_token, so it is a hit too; the line itself is never printed
  run_check 'the token for acme-shop failed'
  assert_eq 1 "$rc"
  assert_eq "$(printf 'acme-shop\ntoken')" "$out"
}

test_output_sorted() {
  run_check 'acme-shop then acmens then acme-orders'
  assert_eq 1 "$rc"
  assert_eq "$(printf '%s\n' "$out" | LC_ALL=C sort -u)" "$out"
}

test_missing_repo_adds_folder_name_only() {
  rm -rf "$tmp/work/acme-repo"
  run_check 'It clones team-x from acmens.'
  assert_eq 0 "$rc"
  run_check 'It clones acme-repo.'
  assert_eq 1 "$rc"
}

test_no_workspace() {
  printf 'agent: claude\n' >"$tmp/work/acme-shop/sbxenv.yaml"
  run_check 'The acme-shop build fails, acme-orders too.'
  assert_eq 1 "$rc"
  assert_eq acme-shop "$out"
}

test_unreadable_workspace() {
  printf 'agent: claude\nws: &w ../acme-repo\nworkspace: *w\n' >"$tmp/work/acme-shop/sbxenv.yaml"
  run_check 'clean text'
  assert_eq 2 "$rc"
  assert_eq "" "$out"
  grep -qF 'cannot read the workspace of' "$tmp/err" || fail "stderr: $(cat "$tmp/err")"
}

test_broken_link_workspace() {
  ln -s "$tmp/nowhere" "$tmp/work/link"
  printf 'agent: claude\nworkspace: ../link\n' >"$tmp/work/acme-shop/sbxenv.yaml"
  run_check 'clean text'
  assert_eq 2 "$rc"
}

test_dotdot_after_missing_folder() {
  printf 'agent: claude\nworkspace: ../missing/../acme-repo\n' >"$tmp/work/acme-shop/sbxenv.yaml"
  run_check 'clean text'
  assert_eq 2 "$rc"
  grep -qF 'cannot read the workspace of' "$tmp/err" || fail "stderr: $(cat "$tmp/err")"
}

test_map_workspace_path() {
  printf 'agent: claude\nworkspace:\n  path: ../acme-repo\n' >"$tmp/work/acme-shop/sbxenv.yaml"
  run_check 'It clones acme-orders.'
  assert_eq 1 "$rc"
}

test_usage() {
  rc=0
  "$check" >/dev/null 2>&1 || rc=$?
  assert_eq 2 "$rc"
  mkdir "$tmp/empty"
  printf 'x\n' >"$tmp/report.md"
  rc=0
  "$check" "$tmp/report.md" "$tmp/empty" >/dev/null 2>&1 || rc=$?
  assert_eq 2 "$rc"
}

test_missing_report() {
  rc=0
  "$check" "$tmp/nope.md" "$tmp/work/acme-shop" >/dev/null 2>&1 || rc=$?
  assert_eq 2 "$rc"
}

s7_remote() {
  git -C "$tmp/work/acme-repo" remote set-url origin "${1:-git@github.com:quillmart/sample-java-pg.git}"
}

s4_pin='git+https://github.com/abrose/sbx-kit-node.git#ref=2d29beff030819f54f9c7d144562e7d9873b186c'

test_tech_part_of_repo_name_passes() {
  s7_remote
  run_check 'Java (JDK) with Maven'
  assert_eq 0 "$rc"
  assert_eq "" "$out"
}

test_repo_name_with_tech_part_still_flagged() {
  s7_remote
  run_check 'The sample-java-pg build fails.'
  assert_eq 1 "$rc"
  grep -qxF sample-java-pg <<<"$out" || fail "no sample-java-pg in [$out]"
}

test_org_still_flagged_with_tech_repo() {
  s7_remote
  run_check 'The org quillmart owns it.'
  assert_eq 1 "$rc"
  grep -qxF quillmart <<<"$out" || fail "no quillmart in [$out]"
}

test_other_part_still_flagged() {
  s7_remote git@github.com:quillmart/ledger-java.git
  run_check 'The ledger fails.'
  assert_eq 1 "$rc"
  grep -qxF ledger <<<"$out" || fail "no ledger in [$out]"
}

test_public_pin_passes() {
  s7_remote git@github.com:quillmart/sample-node.git
  run_check "kits: $s4_pin and docker.io/docker/sbx-kit-node:1.2_rc-3"
  assert_eq 0 "$rc"
  assert_eq "" "$out"
}

test_pin_keeps_client_words_checked() {
  s7_remote git@github.com:quillmart/sample-node.git
  local hex=2d29beff030819f54f9c7d144562e7d9873b186c probe word
  for probe in "git+https://github.com/abrose/sbx-kit-quillmart.git#ref=$hex:quillmart" \
    "git+https://github.com/abrose/sbx-kit-sample-node.git#ref=$hex:sample-node" \
    "docker.io/docker/sbx-kit-quillmart:latest:quillmart" \
    "docker.io/docker/sbx-kit-node:1.0-quillmart:quillmart"; do
    word=${probe##*:}
    run_check "${probe%:*}"
    assert_eq 1 "$rc"
    grep -qxF "$word" <<<"$out" || fail "no $word in [$out] for $probe"
  done
}

test_public_kit_without_pin_passes() {
  s7_remote git@github.com:quillmart/sample-node.git
  run_check 'kits:
  - git+https://github.com/abrose/sbx-kit-node.git
  - source: git+https://github.com/abrose/sbx-kit-docker.git'
  assert_eq "" "$out"
  assert_eq 0 "$rc"
}

test_kit_without_pin_keeps_client_words_checked() {
  s7_remote git@github.com:quillmart/sample-node.git
  run_check 'git+https://github.com/abrose/sbx-kit-quillmart.git'
  assert_eq 1 "$rc"
  grep -qxF quillmart <<<"$out" || fail "no quillmart in [$out]"
  run_check 'git+https://github.com/quillmart/sbx-kit-node.git'
  assert_eq 1 "$rc"
  grep -qxF quillmart <<<"$out" || fail "no quillmart in [$out]"
}

test_public_pin_with_compound_kit_name_passes() {
  s7_remote git@github.com:quillmart/sample-node.git
  # the fixture namespace holds the secret ledger_token, so `token` is a strong part there (a true flag, not a pin bug)
  rm "$tmp/work/acme-repo/.sbx-broker"
  run_check 'git+https://github.com/abrose/sbx-kit-claude-token.git#ref=2d29beff030819f54f9c7d144562e7d9873b186c
docker.io/sbx/claude:latest'
  assert_eq "" "$out"
  assert_eq 0 "$rc"
}

test_public_sbx_source_passes() {
  # The org of the remote makes sbx a project word here: only the rule for docker.io/sbx/ lets the source pass.
  s7_remote git@github.com:sbx/sample-node.git
  run_check 'The org sbx owns it.'
  assert_eq 1 "$rc"
  grep -qxF sbx <<<"$out" || fail "no sbx in [$out]"
  run_check 'kits: docker.io/sbx/claude:latest'
  assert_eq "" "$out"
  assert_eq 0 "$rc"
}

test_sbx_source_keeps_client_words_checked() {
  s7_remote git@github.com:quillmart/sample-node.git
  run_check 'docker.io/sbx/quillmart:latest'
  assert_eq 1 "$rc"
  grep -qxF quillmart <<<"$out" || fail "no quillmart in [$out]"
}

test_public_word_passes_as_weak_word() {
  s7_remote
  printf '%s\n' '# No Java 21 / Maven kit in the catalog: see the missing-kit report in this folder.' \
    'agent: claude' 'workspace: ../acme-repo' >"$tmp/work/acme-shop/sbxenv.yaml"
  run_check 'Java 21 with Maven'
  assert_eq "" "$out"
  assert_eq 0 "$rc"
  printf '# ledger app\nagent: claude\nworkspace: ../acme-repo\n' >"$tmp/work/acme-shop/sbxenv.yaml"
  run_check 'The ledger fails.'
  assert_eq 1 "$rc"
  grep -qxF ledger <<<"$out" || fail "no ledger in [$out]"
}

# The GitLab kit names its product in the kit source and often in the host of the project: a report names the kit.
test_gitlab_kit_name_passes() {
  s7_remote git@gitlab.vorncorp.example:quillmart/sample-node.git
  cat >"$tmp/work/acme-shop/sbxenv.yaml" <<'EOF'
agent: claude
workspace: ../acme-repo
kits:
  - source: git+https://github.com/abrose/sbx-kit-gitlab.git
    args: {host: gitlab.vorncorp.example}
EOF
  run_check 'The kit sbx-kit-gitlab fails on the GitLab host.'
  assert_eq "" "$out"
  assert_eq 0 "$rc"
  run_check 'The kit fails on gitlab.vorncorp.example.'
  assert_eq 1 "$rc"
  grep -qF vorncorp <<<"$out" || fail "no vorncorp in [$out]"
}

test_foreign_pin_flagged() {
  s7_remote git@github.com:quillmart/sample-node.git
  run_check 'git+https://github.com/quillmart/sbx-kit-node.git#ref=2d29beff030819f54f9c7d144562e7d9873b186c'
  assert_eq 1 "$rc"
  grep -qxF quillmart <<<"$out" || fail "no quillmart in [$out]"
}

test_git_suffix_dropped() {
  s7_remote git@github.com:quillmart/sample-node.git
  run_check 'The sample-node build fails.'
  assert_eq 1 "$rc"
  assert_eq sample-node "$out"
}

test_list_comment_and_case() {
  mkdir -p "$tmp/copy/bin" "$tmp/copy/lib"
  cp "$root/bin/sbx-report-check" "$tmp/copy/bin/"
  cp "$root/lib/"* "$tmp/copy/lib/"
  printf '# ledger\n' >>"$tmp/copy/lib/public-words.txt"
  s7_remote git@github.com:quillmart/ledger-java.git
  check=$tmp/copy/bin/sbx-report-check
  run_check 'The ledger fails.'
  assert_eq 1 "$rc"
  run_check 'JAVA is on it.'
  assert_eq 0 "$rc"
}

# multi_repo: the workspace is the folder repos, which is no repo itself and holds the repos quill-billing (with a
# remote, a namespace and a secret) and quillportal, and group/deep-ledger two folders down.
multi_repo() {
  local r=$tmp/work/repos
  printf 'agent: claude\nworkspace: ../repos\n' >"$tmp/work/acme-shop/sbxenv.yaml"
  mkdir -p "$r"
  git -C "$r" init -q quill-billing
  git -C "$r" init -q quillportal
  git -C "$r" init -q group/deep-ledger
  git -C "$r/quill-billing" remote add origin git@git.vorncorp.example:grpx/quill-billing.git
  git -C "$r/group/deep-ledger" remote add origin https://code.blarvex.example/teamq/deep-ledger.git
  printf 'zns\n' >"$r/quill-billing/.sbx-broker"
  printf 'secrets:\n  ledgerzap:\n    command: ["gopass", "show", "-o", "x/y"]\n' \
    >"$HOME/.config/sbx-broker/namespaces/zns.yaml"
}

# flagged <word> <report>: the check flags the word in the report.
flagged() {
  run_check "$2"
  assert_eq 1 "$rc" || return 1
  grep -qxF "$1" <<<"$out" || fail "no $1 in [$out] for [$2]"
}

test_multi_repo_names_flagged() {
  multi_repo
  flagged quill-billing 'The quill-billing build fails.'
  flagged quillportal 'The quillportal build fails.'
  flagged repos 'It lives in repos.'
}

test_multi_repo_remote_flagged() {
  multi_repo
  flagged git.vorncorp.example 'It reaches git.vorncorp.example.'
  flagged vorncorp 'The vorncorp servers are down.'
  flagged grpx 'The group grpx owns it.'
}

test_multi_repo_namespace_and_secret_flagged() {
  multi_repo
  flagged zns 'The namespace zns is set.'
  flagged ledgerzap 'The ledgerzap secret is stale.'
}

test_multi_repo_depth_two() {
  multi_repo
  flagged deep-ledger 'The deep-ledger build fails.'
  flagged blarvex 'The blarvex servers are down.'
  flagged teamq 'The group teamq owns it.'
  # a folder between the workspace and a repo is a weak word: a generic name such as group passes
  run_check 'The group fails.'
  assert_eq 0 "$rc"
}

test_multi_repo_clean_report() {
  multi_repo
  run_check 'The <repo-a> build fails on <host-a>.'
  assert_eq 0 "$rc"
  assert_eq "" "$out"
}

# nested_repo <folder>: a repo svc-alpha in the folder, with a remote of host git.zorbcorp.example and org grpq.
nested_repo() {
  git -C "$1" init -q svc-alpha
  git -C "$1/svc-alpha" remote add origin git@git.zorbcorp.example:grpq/svc-alpha.git
}

# nested_flagged: the name, the remote host part and the org of the repo of nested_repo are each flagged.
nested_flagged() {
  flagged svc-alpha 'The svc-alpha build fails.' || return 1
  flagged zorbcorp 'The zorbcorp servers are down.' || return 1
  flagged grpq 'The group grpq owns it.'
}

test_parent_folder_inside_outer_work_tree() {
  unset GIT_CEILING_DIRECTORIES
  git init -q "$tmp/outer"
  mkdir -p "$tmp/outer/repos"
  nested_repo "$tmp/outer/repos"
  printf 'agent: claude\nworkspace: ../../outer/repos\n' >"$tmp/work/acme-shop/sbxenv.yaml"
  nested_flagged
}

test_repo_workspace_holds_a_repo() {
  unset GIT_CEILING_DIRECTORIES
  mkdir -p "$tmp/work/acme-repo/vendor"
  nested_repo "$tmp/work/acme-repo/vendor"
  nested_flagged
  # the workspace repo itself still counts
  flagged acme-orders 'It clones acme-orders.'
}

test_empty_git_file_does_not_hide_repos() {
  multi_repo
  : >"$tmp/work/repos/.git"
  flagged quill-billing 'The quill-billing build fails.'
  flagged ledgerzap 'The ledgerzap secret is stale.'
}

test_unreadable_setup_folder_exits_2() {
  mkdir -p "$tmp/work/acme-shop/setup/locked"
  printf 'psql -h db.quorvant.example\n' >"$tmp/work/acme-shop/setup/locked/db.sh"
  chmod 000 "$tmp/work/acme-shop/setup/locked"
  run_check 'clean text'
  chmod 755 "$tmp/work/acme-shop/setup/locked"
  assert_eq 2 "$rc"
  assert_eq "" "$out"
}

test_unreadable_workspace_folder_exits_2() {
  multi_repo
  mkdir -p "$tmp/work/repos/locked"
  nested_repo "$tmp/work/repos/locked"
  chmod 000 "$tmp/work/repos/locked"
  run_check 'clean text'
  chmod 755 "$tmp/work/repos/locked"
  assert_eq 2 "$rc"
  assert_eq "" "$out"
}

test_broker_config_dir() {
  mkdir -p "$tmp/nsdir"
  mv "$HOME/.config/sbx-broker/namespaces/acmens.yaml" "$tmp/nsdir/"
  export SBX_BROKER_CONFIG_DIR=$tmp/nsdir
  run_check 'The ledger_token is stale.'
  assert_eq 1 "$rc"
}

test_missing_namespace_file() {
  rm "$HOME/.config/sbx-broker/namespaces/acmens.yaml"
  run_check 'clean text'
  assert_eq 2 "$rc"
  assert_eq "" "$out"
  grep -qF 'acmens.yaml' "$tmp/err" || fail "stderr: $(cat "$tmp/err")"
}

test_instance_name_weak() {
  printf 'zorbinst\n' >"$tmp/work/acme-shop/.sbx-instance"
  flagged zorbinst 'The zorbinst instance is down.'
}

test_generic_instance_name_passes() {
  printf 'check\n' >"$tmp/work/acme-shop/.sbx-instance"
  run_check 'The check of the instance fails.'
  assert_eq 0 "$rc"
  assert_eq "" "$out"
}

# task_record <task> <project> <branch>: a task record as sbx-task writes it.
task_record() {
  mkdir -p "$SBX_STACK_STATE/tasks"
  printf 'PROJECT=%q\nBRANCH=%q\nPORT_BASE=30000\nOVERLAY=%q\nINSTANCE=check\n' "$2" "$3" "" \
    >"$SBX_STACK_STATE/tasks/$1.env"
}

test_task_and_branch_names_weak() {
  export SBX_STACK_STATE=$tmp/state
  task_record zorbtask-17 acme-shop feature/qx-417-blimpo
  flagged zorbtask-17 'The zorbtask-17 sandbox fails.'
  flagged blimpo 'On blimpo it fails.'
}

test_generic_branch_passes() {
  export SBX_STACK_STATE=$tmp/state
  task_record acme-shop-ab-1 acme-shop feature/ab-1
  run_check 'The feature branch fails.'
  assert_eq 0 "$rc"
  assert_eq "" "$out"
}

test_task_of_other_project_not_read() {
  export SBX_STACK_STATE=$tmp/state
  task_record zorbtask-17 other-proj blimpo
  run_check 'The zorbtask-17 sandbox on blimpo fails.'
  assert_eq 0 "$rc"
  assert_eq "" "$out"
}

test_default_state_folder() {
  unset SBX_STACK_STATE
  SBX_STACK_STATE=$HOME/.local/state/sbx-stack task_record zorbtask-17 acme-shop main
  flagged zorbtask-17 'The zorbtask-17 sandbox fails.'
}

test_setup_files_weak() {
  mkdir -p "$tmp/work/acme-shop/setup/db"
  printf 'psql -h db.zorbinternal.example\n' >"$tmp/work/acme-shop/setup/db/init.sh"
  flagged db.zorbinternal.example 'It reaches db.zorbinternal.example.'
}

test_top_level_notes_weak() {
  printf 'The owner calls it the glimmerquay app.\n' >"$tmp/work/acme-shop/notes.md"
  flagged glimmerquay 'The glimmerquay app fails.'
}

test_reports_not_read() {
  printf 'The blorptastic build fails.\n' >"$tmp/work/acme-shop/report-2026-11-24-build.md"
  run_check 'The blorptastic build fails.'
  assert_eq 0 "$rc"
  assert_eq "" "$out"
}

test_linked_project_file_read() {
  mkdir -p "$tmp/kept"
  mv "$tmp/work/acme-shop/sbxenv.yaml" "$tmp/kept/sbxenv.yaml"
  ln -s "$tmp/kept/sbxenv.yaml" "$tmp/work/acme-shop/sbxenv.yaml"
  flagged zorbflux 'The zorbflux arg is missing.'
}

test_linked_setup_file_read() {
  mkdir -p "$tmp/kept" "$tmp/work/acme-shop/setup"
  printf 'psql -h db.quorvant.example\n' >"$tmp/kept/db.sh"
  ln -s "$tmp/kept/db.sh" "$tmp/work/acme-shop/setup/db.sh"
  flagged db.quorvant.example 'It reaches db.quorvant.example.'
}

test_linked_setup_folder_read() {
  mkdir -p "$tmp/kept/setup"
  printf 'psql -h db.quorvant.example\n' >"$tmp/kept/setup/db.sh"
  ln -s "$tmp/kept/setup" "$tmp/work/acme-shop/setup"
  flagged db.quorvant.example 'It reaches db.quorvant.example.'
}

# unreadable_link <link path below the project folder> <target>: a link that leads to no file stops the check.
unreadable_link() {
  mkdir -p "$(dirname "$tmp/work/acme-shop/$1")"
  ln -s "$2" "$tmp/work/acme-shop/$1"
  run_check 'clean text'
  assert_eq 2 "$rc" || return 1
  assert_eq "" "$out"
  grep -qF "$1" "$tmp/err" || fail "stderr: $(cat "$tmp/err")"
}

test_dangling_note_link_exits_2() {
  unreadable_link notes.md "$tmp/nowhere.md"
}

test_dangling_setup_link_exits_2() {
  unreadable_link setup/db.sh "$tmp/nowhere.sh"
}

test_dangling_setup_folder_link_exits_2() {
  unreadable_link setup "$tmp/nowhere"
}

test_folder_link_exits_2() {
  mkdir -p "$tmp/kept/docs"
  unreadable_link docs "$tmp/kept/docs"
}

test_linked_report_left_out() {
  ln -s "$tmp/nowhere.md" "$tmp/work/acme-shop/report-2026-11-24-x.md"
  run_check 'clean text'
  assert_eq 0 "$rc"
}

test_generic_words_from_tracked_files_only() {
  mkdir -p "$tmp/copy"
  cp -R "$root/bin" "$root/lib" "$root/skill" "$root/examples" "$root/README.md" "$tmp/copy/"
  git -C "$tmp/copy" init -q
  git -C "$tmp/copy" add -A
  # a project file saved in the skill by mistake must not make its words generic
  printf 'args:\n  zorbflux: {}\n' >"$tmp/copy/skill/sbxenv.yaml.new"
  check=$tmp/copy/bin/sbx-report-check
  run_check 'The zorbflux arg is missing.'
  assert_eq 1 "$rc"
  assert_eq zorbflux "$out"
  # the tracked skill files still make a word of the project file generic: pullpolicy is no public or English word and
  # is not in the report template, so only the tracked files (SKILL.md, topics) let it pass
  printf 'agent: pullpolicy\nworkspace: ../acme-repo\n' >"$tmp/work/acme-shop/sbxenv.yaml"
  run_check 'The pullpolicy agent fails.'
  assert_eq "" "$out"
  assert_eq 0 "$rc"
}

# An ISO date is no project word: the Date field of every report, and a date in a comment of the project file.
test_iso_dates_pass() {
  printf '%s\n' '# in the sandbox, 2026-12-07' 'agent: claude' 'workspace: ../acme-repo' \
    >"$tmp/work/acme-shop/sbxenv.yaml"
  run_check '- **Date:** 2026-12-07, then 2026-12-08,2026-12-07.'
  assert_eq "" "$out"
  assert_eq 0 "$rc"
}

# A date next to a project word hides only the date: zorbflux stays a hit.
test_date_next_to_project_word_still_flagged() {
  run_check 'The zorbflux-2026-12-07 build fails.'
  assert_eq 1 "$rc"
  assert_eq zorbflux "$out"
}

# Locale settings are public: the env names LANG, LANGUAGE and LC_*, and the locale names C.UTF-8, POSIX and
# <ll>_<CC>.UTF-8.
test_locale_env_passes() {
  printf '%s\n' 'agent: claude' 'workspace: ../acme-repo' 'env:' '  LANG: C.UTF-8' '  LANGUAGE: en_US:en' \
    '  LC_ALL: POSIX' '  LC_CTYPE: de_DE.UTF-8' >"$tmp/work/acme-shop/sbxenv.yaml"
  run_check 'LANG=C.UTF-8, LANGUAGE, LC_ALL=POSIX, LC_CTYPE=de_DE.UTF-8, C.UTF8, en_US.utf8'
  assert_eq "" "$out"
  assert_eq 0 "$rc"
}

# The report template is fixed text that every report copies: its words pass also from a copy of sbx-utils without
# .git, where no tracked file gives generic words. No workspace: the strong parts of the fixture repo (repo, example)
# are in the template text and would be true hits.
test_report_template_words_pass_without_git() {
  local tpl=$root/skill/sbx-utils/templates/report.md
  mkdir -p "$tmp/copy"
  cp -R "$root/bin" "$root/lib" "$root/skill" "$tmp/copy/"
  check=$tmp/copy/bin/sbx-report-check
  {
    sed 's/^/# /' "$tpl"
    printf '%s\n' 'agent: claude'
  } >"$tmp/work/acme-shop/sbxenv.yaml"
  run_check "$(cat "$tpl")"
  assert_eq "" "$out"
  assert_eq 0 "$rc"
}

# In clone mode sbx adds the remote sandbox-<task> with the URL /sandbox/<task> to the workspace repo. Its words are
# the fixed sbx word sandbox and the task name: sandbox passes, and the task name is a weak word.
test_clone_remote_of_sbx_passes() {
  git -C "$tmp/work/acme-repo" remote add sandbox-lantern /sandbox/lantern
  git -C "$tmp/work/acme-repo" remote add sandbox-Beacon /sandbox/Beacon
  run_check 'The sandbox of the lantern task and the beacon task fail.'
  assert_eq "" "$out"
  assert_eq 0 "$rc"
}

test_clone_remote_task_name_still_flagged() {
  git -C "$tmp/work/acme-repo" remote add sandbox-zorbtask-17 /sandbox/zorbtask-17
  flagged zorbtask-17 'The sandbox of zorbtask-17 fails.'
}

# Only that exact URL form is dropped: a remote named like the clone remote with any other URL stays strong.
test_other_sandbox_remote_still_flagged() {
  git -C "$tmp/work/acme-repo" remote add sandbox-lantern git@git.blarnhost.example:qx/lantern.git
  flagged blarnhost 'It reaches blarnhost.'
  git -C "$tmp/work/acme-repo" remote add sandbox-pylon /sandbox/other
  flagged other 'The other sandbox fails.'
}

# Modern English words and their inflected forms are generic (lib/english-words.txt), also when the old dictionary
# lacks them: the comments of the setup scripts that the skill writes use them.
test_modern_english_words_pass() {
  mkdir -p "$tmp/work/acme-shop/setup"
  printf '# Retry the endpoints with longer timeouts, then the decryption of the strings.\n' \
    >"$tmp/work/acme-shop/setup/run.sh"
  run_check 'The endpoints answer after long timeouts. The decryption of the strings fails.'
  assert_eq "" "$out"
  assert_eq 0 "$rc"
}

# The word list makes weak words generic only: a project name that is an English word still flags.
test_english_project_name_still_flagged() {
  mkdir -p "$tmp/work/timeouts"
  cp "$tmp/work/acme-shop/sbxenv.yaml" "$tmp/work/timeouts/"
  printf 'The timeouts build fails.\n' >"$tmp/report.md"
  rc=0
  out=$("$check" "$tmp/report.md" "$tmp/work/timeouts" 2>"$tmp/err") || rc=$?
  assert_eq 1 "$rc"
  assert_eq timeouts "$out"
}

# Without the word list the check would flag common words in every report: it stops instead.
test_missing_english_words_exits_2() {
  mkdir -p "$tmp/copy"
  cp -R "$root/bin" "$root/lib" "$root/skill" "$tmp/copy/"
  rm "$tmp/copy/lib/english-words.txt"
  check=$tmp/copy/bin/sbx-report-check
  run_check 'clean text'
  assert_eq 2 "$rc"
  assert_eq "" "$out"
  grep -qF english-words.txt "$tmp/err" || fail "stderr: $(cat "$tmp/err")"
}

# Tool names that the setup scripts of the skill use are public: the BSD lock command of macOS and the gpg agent.
test_setup_tool_names_pass() {
  mkdir -p "$tmp/work/acme-shop/setup"
  printf '# Run the store under lockf, so gpg-agent gets one request at a time.\n' >"$tmp/work/acme-shop/setup/fetch.sh"
  run_check 'The fetch runs under lockf, and gpg-agent fails.'
  assert_eq "" "$out"
  assert_eq 0 "$rc"
}

# make_container: the layout of sbx-project init: <container>/sbx (the project folder, linked in the projects root as
# crm-proj), <container>/sbx-hub (the workspace) and <container>/repos/billing-api (a Mac clone with a remote).
make_container() {
  c=$tmp/clients/acme-crm
  mkdir -p "$c/sbx" "$c/repos/billing-api" "$HOME/.sbx-projects"
  git init -q "$c/sbx-hub"
  git -C "$c/repos/billing-api" init -q
  git -C "$c/repos/billing-api" remote add origin git@git.acme-corp.example:team-y/billing-api.git
  printf 'schemaVersion: "1"\nworkspace:\n  path: %s\n  clone: true\n' "$c/sbx-hub" >"$c/sbx/sbxenv.yaml"
  ln -s "$c/sbx" "$HOME/.sbx-projects/crm-proj"
}

# run_check_at <project folder> <report text>: run_check with another project folder.
run_check_at() {
  printf '%s\n' "$2" >"$tmp/report.md"
  rc=0
  out=$("$check" "$tmp/report.md" "$1" 2>"$tmp/err") || rc=$?
}

test_container_layout_names_pass() {
  make_container
  run_check_at "$c/sbx" 'Run sbx-task new. The sbx folder, sbx-hub and repos are fine.'
  assert_eq 0 "$rc"
  assert_eq "" "$out"
  run_check_at "$HOME/.sbx-projects/crm-proj" 'Run sbx-task new. The sbx folder, sbx-hub and repos are fine.'
  assert_eq 0 "$rc"
  assert_eq "" "$out"
}

test_container_name_flagged() {
  make_container
  run_check_at "$c/sbx" 'The acme-crm build fails.'
  assert_eq 1 "$rc"
  assert_eq acme-crm "$out"
}

test_container_repo_name_flagged() {
  make_container
  run_check_at "$c/sbx" 'The billing-api tests fail.'
  assert_eq 1 "$rc"
  assert_eq billing-api "$out"
}

test_container_repo_remote_flagged() {
  make_container
  run_check_at "$c/sbx" 'The group team-y is private.'
  assert_eq 1 "$rc"
  assert_eq team-y "$out"
}

test_container_link_name_flagged_from_physical_path() {
  make_container
  run_check_at "$c/sbx" 'The crm-proj task fails.'
  assert_eq 1 "$rc"
  assert_eq crm-proj "$out"
}

test_container_link_name_flagged_from_link() {
  make_container
  run_check_at "$HOME/.sbx-projects/crm-proj" 'The crm-proj task fails.'
  assert_eq 1 "$rc"
  assert_eq crm-proj "$out"
}

test_container_task_names_flagged_from_physical_path() {
  make_container
  mkdir -p "$HOME/.local/state/sbx-stack/tasks"
  printf 'PROJECT=crm-proj\nBRANCH=zorbquux-fix\n' >"$HOME/.local/state/sbx-stack/tasks/zorbquux.env"
  run_check_at "$c/sbx" 'The zorbquux-fix branch fails.'
  assert_eq 1 "$rc"
  assert_eq zorbquux-fix "$out"
}

test_sbx_folder_without_hub_is_no_container() {
  make_container
  rm -rf "$c/sbx-hub"
  printf 'schemaVersion: "1"\n' >"$c/sbx/sbxenv.yaml"
  run_check_at "$c/sbx" 'Run sbx-task new.'
  assert_eq 1 "$rc"
  assert_eq sbx "$out"
}

out_file=$(mktemp)
passed=0
total=0
for t in $(declare -F | awk '{print $3}' | grep '^test_'); do
  total=$((total + 1))
  set +e
  (
    set -e
    setup
    "$t"
  ) >"$out_file" 2>&1
  rc=$?
  set -e
  if [ "$rc" -eq 0 ]; then
    passed=$((passed + 1))
  else
    echo "FAIL $t"
    sed 's/^/  /' "$out_file"
  fi
done
rm -f "$out_file"
export HOME=$orig_home
echo "$passed/$total passed"
[ "$passed" -eq "$total" ]
