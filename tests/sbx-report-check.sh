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
  mkdir -p "$HOME/.config/sbx-broker/namespaces" "$tmp/work/acme-shop" "$tmp/work/acme-repo"
  cat >"$tmp/work/acme-shop/sbxenv.yaml" <<'EOF'
schemaVersion: "1"
agent: sbx-kit-claude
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
  printf '%s\n' "$out" | grep -qxF acme-orders || fail "no acme-orders in [$out]"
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
  printf 'agent: sbx-kit-claude\nworkspace: ../shop\n' >"$tmp/work/acme-shop/sbxenv.yaml"
  rm -rf "$tmp/work/shop/.sbx-broker"
  git -C "$tmp/work/shop" remote remove origin
  run_check 'The shop-tool broke.'
  assert_eq 1 "$rc"
  assert_eq shop "$out"
}

test_generic_part_of_name_flagged() {
  mv "$tmp/work/acme-repo" "$tmp/work/acme-orders"
  printf 'agent: sbx-kit-claude\nworkspace: ../acme-orders\n' >"$tmp/work/acme-shop/sbxenv.yaml"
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
  printf 'agent: sbx-kit-claude\nworkspace: ../flux-api\n' >"$tmp/work/acme-shop/sbxenv.yaml"
  for url in git@github.com:zorbco/flux-api.git https://github.com/zorbco/flux-api.git \
    ssh://git@ssh.github.com:443/zorbco/flux-api.git https://www.github.com/zorbco/flux-api \
    git@gitlab.com:zorbco/flux-api.git git@bitbucket.org:zorbco/flux-api.git; do
    git -C "$tmp/work/flux-api" remote set-url origin "$url"
    run_check "$(cat "$root/skill/sbx-utils/templates/report.md")
The kit sbx-kit-github fails; pin git+https://github.com/abrose/sbx-kit-node.git#ref=2d29beff030819f54f9c7d144562e7d9873b186c.
Hosts: github.com, gitlab.com, bitbucket.org. The <task-a> of <project> on <branch-a> in <repo-a> fails on <host-a>:<port-a>."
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
  printf '%s\n' "$out" | grep -qxF flux-api || fail "no flux-api in [$out]"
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
  printf 'agent: sbx-kit-claude\n' >"$tmp/work/acme-shop/sbxenv.yaml"
  run_check 'The acme-shop build fails, acme-orders too.'
  assert_eq 1 "$rc"
  assert_eq acme-shop "$out"
}

test_unreadable_workspace() {
  printf 'agent: sbx-kit-claude\nws: &w ../acme-repo\nworkspace: *w\n' >"$tmp/work/acme-shop/sbxenv.yaml"
  run_check 'clean text'
  assert_eq 2 "$rc"
  assert_eq "" "$out"
  grep -qF 'cannot read the workspace of' "$tmp/err" || fail "stderr: $(cat "$tmp/err")"
}

test_broken_link_workspace() {
  ln -s "$tmp/nowhere" "$tmp/work/link"
  printf 'agent: sbx-kit-claude\nworkspace: ../link\n' >"$tmp/work/acme-shop/sbxenv.yaml"
  run_check 'clean text'
  assert_eq 2 "$rc"
}

test_dotdot_after_missing_folder() {
  printf 'agent: sbx-kit-claude\nworkspace: ../missing/../acme-repo\n' >"$tmp/work/acme-shop/sbxenv.yaml"
  run_check 'clean text'
  assert_eq 2 "$rc"
  grep -qF 'cannot read the workspace of' "$tmp/err" || fail "stderr: $(cat "$tmp/err")"
}

test_map_workspace_path() {
  printf 'agent: sbx-kit-claude\nworkspace:\n  path: ../acme-repo\n' >"$tmp/work/acme-shop/sbxenv.yaml"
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
  printf '%s\n' "$out" | grep -qxF sample-java-pg || fail "no sample-java-pg in [$out]"
}

test_org_still_flagged_with_tech_repo() {
  s7_remote
  run_check 'The org quillmart owns it.'
  assert_eq 1 "$rc"
  printf '%s\n' "$out" | grep -qxF quillmart || fail "no quillmart in [$out]"
}

test_other_part_still_flagged() {
  s7_remote git@github.com:quillmart/ledger-java.git
  run_check 'The ledger fails.'
  assert_eq 1 "$rc"
  printf '%s\n' "$out" | grep -qxF ledger || fail "no ledger in [$out]"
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
    printf '%s\n' "$out" | grep -qxF "$word" || fail "no $word in [$out] for $probe"
  done
}

test_public_pin_with_compound_kit_name_passes() {
  s7_remote git@github.com:quillmart/sample-node.git
  # the fixture namespace holds the secret ledger_token, so `token` is a strong part there (a true flag, not a pin bug)
  rm "$tmp/work/acme-repo/.sbx-broker"
  run_check 'git+https://github.com/abrose/sbx-kit-claude-token.git#ref=2d29beff030819f54f9c7d144562e7d9873b186c
docker.io/docker/sbx-kit-claude:latest'
  assert_eq "" "$out"
  assert_eq 0 "$rc"
}

test_public_word_passes_as_weak_word() {
  s7_remote
  printf '# No Java 21 / Maven kit in the catalog: see the missing-kit report in this folder.\nagent: sbx-kit-claude\nworkspace: ../acme-repo\n' >"$tmp/work/acme-shop/sbxenv.yaml"
  run_check 'Java 21 with Maven'
  assert_eq "" "$out"
  assert_eq 0 "$rc"
  printf '# ledger app\nagent: sbx-kit-claude\nworkspace: ../acme-repo\n' >"$tmp/work/acme-shop/sbxenv.yaml"
  run_check 'The ledger fails.'
  assert_eq 1 "$rc"
  printf '%s\n' "$out" | grep -qxF ledger || fail "no ledger in [$out]"
}

test_foreign_pin_flagged() {
  s7_remote git@github.com:quillmart/sample-node.git
  run_check 'git+https://github.com/quillmart/sbx-kit-node.git#ref=2d29beff030819f54f9c7d144562e7d9873b186c'
  assert_eq 1 "$rc"
  printf '%s\n' "$out" | grep -qxF quillmart || fail "no quillmart in [$out]"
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
