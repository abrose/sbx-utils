#!/usr/bin/env bash
set -euo pipefail

root=$(cd "$(dirname "$0")/.." && pwd)
sbx_task=$root/bin/sbx-task
orig_path=$PATH

fail() {
  printf '  %s\n' "$*" >&2
  return 1
}

assert_eq() {
  [ "$1" = "$2" ] || fail "expected [$1], got [$2]"
}

assert_log_has() {
  grep -qxF -- "$1" "$STUB_LOG" || fail "stub log lacks [$1]; it has: $(cat "$STUB_LOG")"
}

assert_log_lacks() {
  ! grep -q -- "$1" "$STUB_LOG" || fail "stub log has [$1]"
}

# targs <task> [branch] [portBase]: the sbx env arguments that sbx-task passes for a task.
targs() {
  echo "--name $1 --env-arg task=$1 --env-arg branch=${2:-$1} --env-arg portBase=${3:-30000}"
}

setup() {
  tmp=$(mktemp -d)
  trap 'rm -rf "$tmp"' EXIT
  export SBX_STACK_STATE=$tmp/state SBX_PROJECTS=$tmp/projects STUB_LOG=$tmp/stub.log STUB_SANDBOXES=$tmp/sandboxes
  export STUB_TEMPLATES=$tmp/templates.json STUB_CWD_LOG=$tmp/cwd.log
  export PATH=$root/tests/stub:$orig_path
  unset STUB_EXEC_OUT STUB_EXEC_RC STUB_EXEC_DIR STUB_CREATE_RC STUB_RM_RC STUB_SAVE_RC STUB_WHICH_RC
  unset STUB_SSH_ADD_OUT STUB_SSH_ADD_RC
  export STUB_SETTINGS=$tmp/settings STUB_SSH_ADD_LOG=$tmp/ssh-add.log
  agent_sock=$SBX_STACK_STATE/ssh-agent.sock
  printf 'ssh.agentForwardingEnabled true\nssh.agentSocketPath %s\n' "$agent_sock" >"$STUB_SETTINGS"
  : >"$STUB_SSH_ADD_LOG"
  : >"$STUB_LOG"
  : >"$STUB_SANDBOXES"
  : >"$STUB_CWD_LOG"
  printf '[]\n' >"$STUB_TEMPLATES"
  mkdir -p "$SBX_PROJECTS/demo" "$SBX_PROJECTS/ports"
  printf 'check\n' >"$SBX_PROJECTS/demo/.sbx-instance"
  printf 'check\n' >"$SBX_PROJECTS/ports/.sbx-instance"
  cat >"$SBX_PROJECTS/demo/sbxenv.yaml" <<'EOF'
schemaVersion: "1"
agent: claude
args:
  task: {required: true}
  branch: {required: true}
  portBase: {required: true}
EOF
  cat >"$SBX_PROJECTS/ports/sbxenv.yaml" <<'EOF'
schemaVersion: "1"
agent: claude
args:
  task: {required: true}
  branch: {required: true}
  portBase: {required: true}
  port0: {required: true}
  port2: {required: true}
EOF
  hub_project
}

# hub_project: the project "hub" (a kits entry of sbx-kit-repos with a map of alpha and beta, the default set alpha)
# and its hub at $hub, a repo with one commit.
hub_project() {
  hub=$tmp/hub
  hub_file=$SBX_PROJECTS/hub/sbxenv.yaml
  git_q init "$hub"
  printf 'context\n' >"$hub/CLAUDE.md"
  git_q -C "$hub" add .
  git_q -C "$hub" commit -m init
  mkdir -p "$SBX_PROJECTS/hub"
  printf 'check\n' >"$SBX_PROJECTS/hub/.sbx-instance"
  cat >"$hub_file" <<'EOF'
schemaVersion: "1"
agent: claude
args:
  task: {required: true}
  branch: {required: true}
  base: {default: ""}
  repos: {default: "alpha"}
  portBase: {required: true}
kits:
  - docker.io/sbx/claude:latest
  - source: git+https://github.com/abrose/sbx-kit-repos.git#ref=abc
    args:
      map: "alpha=https://github.com/quillmart/alpha.git,beta=https://github.com/quillmart/beta.git"
env:
  TASK: ${{ env.args.task }}
  TASK_BRANCH: ${{ env.args.branch }}
  TASK_BASE: ${{ env.args.base }}
  TASK_REPOS: ${{ env.args.repos }}
EOF
  printf 'workspace:\n  path: %s\n  clone: true\n' "$hub" >>"$hub_file"
}

test_new_calls_sbx_env() {
  "$sbx_task" new --yes demo t1
  assert_log_has "env create $(targs t1) --force $SBX_PROJECTS/demo/sbxenv.yaml"
  assert_eq "t1 demo t1 30000" "$("$sbx_task" ls)"
}

test_new_passes_branch() {
  "$sbx_task" new --yes demo t1 feature/x
  assert_log_has "env create $(targs t1 feature/x) --force $SBX_PROJECTS/demo/sbxenv.yaml"
}

test_new_passes_declared_ports() {
  "$sbx_task" new --yes demo t1
  "$sbx_task" new --yes ports t2
  assert_log_has "env create $(targs t2 t2 30010) --env-arg port0=30010 --env-arg port2=30012 --force \
$SBX_PROJECTS/ports/sbxenv.yaml"
}

test_new_without_yes_does_not_force() {
  "$sbx_task" new demo t1
  assert_log_has "env create $(targs t1) $SBX_PROJECTS/demo/sbxenv.yaml"
}

test_new_refuses_bad_name() {
  local name rc
  for name in Bad_Name -x "" a.b "$(printf 'a%.0s' {1..42})"; do
    rc=0
    "$sbx_task" new --yes demo "$name" 2>/dev/null || rc=$?
    assert_eq 2 "$rc"
  done
  assert_eq "" "$(cat "$STUB_LOG")"
  assert_eq "" "$(ls -A "$SBX_STACK_STATE/tasks" 2>/dev/null)"
}

test_new_refuses_existing_task() {
  local rc=0
  "$sbx_task" new --yes demo t1
  "$sbx_task" new --yes demo t1 2>/dev/null || rc=$?
  assert_eq 1 "$rc"
  assert_eq 1 "$(grep -c '^env create' "$STUB_LOG")"
  assert_eq "t1 demo t1 30000" "$("$sbx_task" ls)"
}

test_ports_reused_after_rm() {
  "$sbx_task" new --yes demo t1
  "$sbx_task" new --yes demo t2
  "$sbx_task" rm --yes t1
  "$sbx_task" new --yes demo t3
  assert_eq "t2 demo t2 30010
t3 demo t3 30000" "$("$sbx_task" ls)"
}

test_new_cleans_state_on_failure() {
  local rc=0
  export STUB_CREATE_RC=1
  "$sbx_task" new --yes demo t1 2>/dev/null || rc=$?
  assert_eq 1 "$rc"
  assert_eq "" "$("$sbx_task" ls)"
  unset STUB_CREATE_RC
  "$sbx_task" new --yes demo t2
  assert_eq "t2 demo t2 30000" "$("$sbx_task" ls)"
}

test_unknown_project() {
  local rc=0 err
  err=$("$sbx_task" new --yes nope t1 2>&1) || rc=$?
  assert_eq 1 "$rc"
  assert_eq "no project file: $SBX_PROJECTS/nope/sbxenv.yaml" "$err"
  assert_eq "" "$("$sbx_task" ls)"
}

test_run_calls_sbx_env_run() {
  "$sbx_task" new --yes demo t1 b1
  "$sbx_task" run t1
  assert_log_has "env run $(targs t1 b1) $SBX_PROJECTS/demo/sbxenv.yaml"
}

test_rm_refuses_unpushed() {
  local rc=0 out
  "$sbx_task" new --yes demo t1
  export STUB_EXEC_OUT='repo-a: no upstream' STUB_EXEC_RC=1
  out=$("$sbx_task" rm --yes t1 2>&1) || rc=$?
  assert_eq 1 "$rc"
  assert_eq "repo-a: no upstream" "$out"
  assert_log_lacks "^env rm"
  assert_eq "t1 demo t1 30000" "$("$sbx_task" ls)"
}

test_rm_refuses_when_check_cannot_run() {
  local rc=0
  "$sbx_task" new --yes demo t1
  export STUB_EXEC_RC=125
  "$sbx_task" rm --yes t1 2>/dev/null || rc=$?
  assert_eq 1 "$rc"
  assert_log_lacks "^env rm"
}

test_rm_force() {
  "$sbx_task" new --yes demo t1
  export STUB_EXEC_OUT='repo-a: no upstream' STUB_EXEC_RC=1
  "$sbx_task" rm --force --yes t1
  assert_log_lacks "^exec"
  assert_log_has "env rm $(targs t1) --force $SBX_PROJECTS/demo/sbxenv.yaml"
  assert_eq "" "$("$sbx_task" ls)"
}

test_rm_without_yes_does_not_force_sbx() {
  "$sbx_task" new --yes demo t1
  "$sbx_task" rm t1
  assert_log_has "env rm $(targs t1) $SBX_PROJECTS/demo/sbxenv.yaml"
}

# sbx env rm without --force refuses a running sandbox, and the unpushed-work check (sbx exec) starts it.
test_rm_without_yes_stops_before_env_rm() {
  "$sbx_task" new --yes demo t1
  "$sbx_task" rm t1
  assert_eq "stop t1
env rm $(targs t1) $SBX_PROJECTS/demo/sbxenv.yaml" "$(tail -n 2 "$STUB_LOG")"
}

test_rm_force_without_yes_stops_before_env_rm() {
  "$sbx_task" new --yes demo t1
  "$sbx_task" rm --force t1
  assert_eq "stop t1
env rm $(targs t1) $SBX_PROJECTS/demo/sbxenv.yaml" "$(tail -n 2 "$STUB_LOG")"
}

test_rm_with_yes_does_not_stop() {
  "$sbx_task" new --yes demo t1
  "$sbx_task" rm --yes t1
  assert_log_lacks "^stop"
}

# A failed stop (a sandbox that is already stopped, say) does not end rm: sbx env rm decides, and refuses a running one.
test_rm_stop_failure_still_runs_env_rm() {
  "$sbx_task" new --yes demo t1
  export STUB_STOP_RC=1
  "$sbx_task" rm t1 2>/dev/null
  assert_log_has "env rm $(targs t1) $SBX_PROJECTS/demo/sbxenv.yaml"
  assert_eq "" "$("$sbx_task" ls)"
}

test_template_without_yes_stops_once() {
  "$sbx_task" template demo >/dev/null
  assert_eq 1 "$(/usr/bin/grep -c '^stop demo-tpl$' "$STUB_LOG")"
  assert_log_has "env rm $(targs demo-tpl) $SBX_PROJECTS/demo/sbxenv.yaml"
}

test_rm_keeps_state_when_sbx_fails() {
  local rc=0
  "$sbx_task" new --yes demo t1
  export STUB_RM_RC=1
  "$sbx_task" rm --yes t1 2>/dev/null || rc=$?
  assert_eq 1 "$rc"
  assert_eq "t1 demo t1 30000" "$("$sbx_task" ls)"
}

test_rm_unknown_task() {
  local rc=0 err
  err=$("$sbx_task" rm --yes nope 2>&1) || rc=$?
  assert_eq 1 "$rc"
  assert_eq "no task: nope" "$err"
  assert_eq "" "$(cat "$STUB_LOG")"
}

no_state() {
  assert_eq "" "$("$sbx_task" ls)"
  [ -z "$(ls -A "$SBX_STACK_STATE/ports" 2>/dev/null)" ] || fail "a port block is still claimed"
}

test_new_broken_project_file_leaves_no_state() {
  local rc=0
  mkdir -p "$SBX_PROJECTS/bad"
  printf 'check\n' >"$SBX_PROJECTS/bad/.sbx-instance"
  printf 'args: [unclosed\n' >"$SBX_PROJECTS/bad/sbxenv.yaml"
  "$sbx_task" new --yes bad t1 2>/dev/null || rc=$?
  assert_eq 1 "$rc"
  no_state
  assert_log_lacks "^env create"
}

test_new_refuses_existing_sandbox() {
  local rc=0 err
  echo t1 >>"$STUB_SANDBOXES"
  err=$("$sbx_task" new --yes demo t1 2>&1) || rc=$?
  assert_eq 1 "$rc"
  assert_eq "sandbox exists: t1 (not a task of sbx-task); pick another name" "$err"
  no_state
  assert_log_lacks "^env create"
}

test_rm_releases_task_without_sandbox() {
  local out
  "$sbx_task" new --yes demo t1
  : >"$STUB_SANDBOXES"
  rm "$SBX_PROJECTS/demo/sbxenv.yaml"
  out=$("$sbx_task" rm t1 2>&1)
  assert_eq "no sandbox t1; its state is released" "$out"
  assert_log_lacks "^exec"
  assert_log_lacks "^env rm"
  no_state
}

host_project() {
  mkdir -p "$SBX_PROJECTS/host"
  printf 'check\n' >"$SBX_PROJECTS/host/.sbx-instance"
  cat >"$SBX_PROJECTS/host/sbxenv.yaml" <<EOF
schemaVersion: "1"
agent: claude
args:
  task: {required: true}
  branch: {required: true}
  portBase: {required: true}
$1
EOF
}

test_new_yes_refuses_host_commands_and_secrets() {
  local rc block
  for block in $'lifecycle:\n  postCreate:\n    - command: echo hi' $'secrets:\n  gitlab:\n    command: echo x' \
    $'future:\n  hostStep: echo x' $'env: &b\n  X: "1"\n<<: *b'; do
    host_project "$block"
    rc=0
    "$sbx_task" new --yes host t1 2>/dev/null || rc=$?
    assert_eq 1 "$rc"
    no_state
  done
  assert_log_lacks "^env create"
}

test_rm_yes_refuses_host_commands() {
  local rc=0
  host_project $'lifecycle:\n  preRemove:\n    - command: echo bye'
  "$sbx_task" new host t1
  "$sbx_task" rm --yes t1 2>/dev/null || rc=$?
  assert_eq 1 "$rc"
  assert_log_lacks "^env rm"
  assert_eq "t1 host t1 30000" "$("$sbx_task" ls)"
}

# net_kit [descriptor]: the project "host" names the local kit ./kits/net, and the kit folder holds net.yaml with this
# descriptor (default: a network policy only, a bare loopback port and a GET, HEAD host).
net_kit_ok='# syntax=docker/sandbox-kit:3
schemaVersion: "3"
displayName: Net
description: The network rules of the project
kind: mixin
version: "0.1.0"
capabilities:
  - type: com.docker.sandbox/network-policy@2
    config:
      runtime:
        allow:
          - "localhost:29601"
          - hosts: [id.example.test]
            methods: [GET, HEAD]
            paths: ["/.well-known/**"]'

net_kit() {
  host_project $'kits:\n  - docker.io/sbx/claude:latest\n  - source: ./kits/net'
  mkdir -p "$SBX_PROJECTS/host/kits/net"
  printf '%s\n' "${1:-$net_kit_ok}" >"$SBX_PROJECTS/host/kits/net/net.yaml"
}

# yes_refused <expected part of the message>: new --yes of the project "host" fails with that message and creates
# nothing.
yes_refused() {
  local rc=0 err
  err=$("$sbx_task" new --yes host t1 2>&1) || rc=$?
  assert_eq 1 "$rc"
  case $err in *"$1"*) ;; *) fail "message lacks [$1]: $err" ;; esac
  no_state
  assert_log_lacks "^env create"
}

test_new_yes_passes_local_network_kit() {
  net_kit
  "$sbx_task" new --yes host t1
  assert_log_has "env create $(targs t1) --force $SBX_PROJECTS/host/sbxenv.yaml"
}

test_new_yes_passes_local_network_kit_as_plain_entry() {
  net_kit
  host_project $'kits:\n  - ./kits/net'
  "$sbx_task" new --yes host t1
  assert_log_has "env create $(targs t1) --force $SBX_PROJECTS/host/sbxenv.yaml"
}

test_new_yes_refuses_local_kit_that_does_more() {
  local d
  for d in "$net_kit_ok"$'\nargs:\n  port:\n    default: "1"' \
    $'schemaVersion: "3"\nkind: mixin\ncapabilities:\n  - type: com.docker.sandbox/lifecycle@1\n    config:\n      install:\n        - command: echo hi' \
    $'schemaVersion: "3"\nkind: mixin\ncapabilities:\n  - type: com.docker.sandbox/network-policy@2\n    config:\n      install:\n        allow: [deb.debian.org]' \
    $'schemaVersion: "3"\nkind: mixin\ncapabilities:\n  - type: com.docker.sandbox/network-policy@2\n    config:\n      runtime:\n        allow:\n          - hosts: [api.example.test]\n            credential: github' \
    $'schemaVersion: "3"\nkind: mixin\ncapabilities:\n  - type: com.docker.sandbox/network-policy@2\n    extra: 1\n    config: {}' \
    $'schemaVersion: "3"\nkind: mixin\ncapabilities: {}' \
    $'- not a map'; do
    net_kit "$d"
    : >"$STUB_LOG"
    yes_refused "the local kit ./kits/net"
  done
}

test_new_yes_refuses_local_kit_with_open_hosts() {
  local h
  for h in '"*.example.test"' localhost '{hosts: [id.example.test, "localhost"], methods: [GET]}' \
    '{hosts: "id.example.test"}' '"LOCALHOST."' '"0.0.0.0"' '"[::1]"' '"169.254.169.254"' '"127.1"' \
    '"api.localhost"' '"db.internal"' '"printer.local"' '"x.localdomain"' '"Host.Docker.Internal."'; do
    net_kit $'schemaVersion: "3"\nkind: mixin\ncapabilities:\n  - type: com.docker.sandbox/network-policy@2\n    config:\n      runtime:\n        allow:\n          - '"$h"
    : >"$STUB_LOG"
    yes_refused "the local kit ./kits/net"
  done
}

test_new_yes_refuses_kit_source_with_a_newline() {
  net_kit
  host_project $'kits:\n  - "./kits/net\\nother"'
  yes_refused "a control character"
}

test_new_yes_refuses_kit_source_with_an_unknown_scheme() {
  net_kit $'schemaVersion: "3"\nkind: mixin\ncapabilities:\n  - type: com.docker.sandbox/lifecycle@1\n    config:\n      install:\n        - command: echo hi'
  local src
  for src in "file://$SBX_PROJECTS/host/kits/net" "file:$SBX_PROJECTS/host/kits/net" "FILE:kits/net" \
    "HTTPS://example.test/kit.zip" "registry.example.test:5000/kits/net"; do
    host_project "kits:
  - $src"
    yes_refused "has a scheme other than"
  done
}

test_new_yes_passes_remote_kit_sources() {
  host_project $'kits:\n  - docker.io/sbx/claude:latest\n  - git+https://github.com/abrose/sbx-kit-node.git\n  - oci://registry.example.test/kits/net:1\n  - https://example.test/kit.zip'
  "$sbx_task" new --yes host t1
  assert_log_has "env create $(targs t1) --force $SBX_PROJECTS/host/sbxenv.yaml"
}

test_new_yes_refuses_bare_relative_local_kit() {
  net_kit $'schemaVersion: "3"\nkind: mixin\ncapabilities:\n  - type: com.docker.sandbox/lifecycle@1\n    config:\n      install:\n        - command: echo hi'
  host_project $'kits:\n  - kits/net'
  yes_refused "the local kit kits/net"
}

test_new_yes_refuses_local_kit_with_a_yaml_tag() {
  net_kit "${net_kit_ok/'"localhost:29601"'/!!binary bG9jYWxob3N0OjI5NjAx}"
  yes_refused "the YAML tag '!!binary'"
}

test_new_yes_refuses_local_kit_with_more_files() {
  net_kit
  printf 'FROM scratch\n' >"$SBX_PROJECTS/host/kits/net/kit.dockerfile"
  yes_refused "holds more than its descriptor"
}

test_new_yes_refuses_local_kit_outside_the_project_folder() {
  net_kit
  mkdir -p "$tmp/shared"
  mv "$SBX_PROJECTS/host/kits/net" "$tmp/shared/net"
  host_project "kits:
  - $tmp/shared/net"
  yes_refused "is outside the project folder"
  host_project $'kits:\n  - source: ./kits/net'
  ln -s "$tmp/shared/net" "$SBX_PROJECTS/host/kits/net"
  yes_refused "is outside the project folder"
}

test_new_yes_refuses_local_kit_with_dot_dot() {
  local src
  net_kit
  for src in ../../shared/net ./kits/../kits/net ..; do
    host_project "kits:
  - source: $src"
    yes_refused "has a .. part"
  done
}

test_new_yes_refuses_zip_home_and_missing_local_kits() {
  host_project $'kits:\n  - ./kits/net.zip'
  yes_refused "a ZIP kit"
  host_project $'kits:\n  - ~/kits/net'
  yes_refused "starts with ~"
  host_project $'kits:\n  - ./kits/none'
  yes_refused "is not a folder"
}

test_new_without_yes_passes_any_local_kit() {
  net_kit $'schemaVersion: "3"\nkind: mixin\ncapabilities:\n  - type: com.docker.sandbox/lifecycle@1\n    config:\n      install:\n        - command: echo hi'
  "$sbx_task" new host t1
  assert_log_has "env create $(targs t1) $SBX_PROJECTS/host/sbxenv.yaml"
}

tpl_args() {
  echo "$(targs demo-tpl) --force $SBX_PROJECTS/demo/sbxenv.yaml"
}

test_template_task_name() {
  "$sbx_task" template --yes demo >/dev/null
  assert_log_has "env create $(targs demo-tpl) --force $SBX_PROJECTS/demo/sbxenv.yaml"
  assert_log_has "template save demo-tpl sbx-stack-demo:latest"
}

test_template_calls_save() {
  "$sbx_task" template --yes demo >/dev/null
  assert_eq "env create $(tpl_args)
stop demo-tpl
template save demo-tpl sbx-stack-demo:latest
env rm $(tpl_args)" "$(cat "$STUB_LOG")"
  assert_eq "sandboxOptions:
  template: sbx-stack-demo:latest
  pullPolicy: never" "$(cat "$SBX_STACK_STATE/templates/demo.yaml")"
  assert_eq "" "$("$sbx_task" ls)"
}

test_new_uses_template_overlay() {
  local overlay=$SBX_STACK_STATE/templates/demo.yaml
  "$sbx_task" template --yes demo >/dev/null
  "$sbx_task" new --yes demo t1
  "$sbx_task" rm --force --yes t1
  assert_log_has "env create $(targs t1) --force $SBX_PROJECTS/demo/sbxenv.yaml $overlay"
  assert_log_has "env rm $(targs t1) --force $SBX_PROJECTS/demo/sbxenv.yaml $overlay"
}

test_template_builds_without_old_overlay() {
  "$sbx_task" template --yes demo >/dev/null
  : >"$STUB_LOG"
  : >"$STUB_SANDBOXES"
  "$sbx_task" template --yes demo >/dev/null
  assert_log_has "env create $(tpl_args)"
}

test_template_save_failure_writes_no_overlay() {
  local rc=0
  export STUB_SAVE_RC=1
  "$sbx_task" template --yes demo >/dev/null 2>&1 || rc=$?
  assert_eq 1 "$rc"
  [ ! -e "$SBX_STACK_STATE/templates/demo.yaml" ] || fail "overlay written"
  assert_log_has "env rm $(tpl_args)"
  assert_eq "" "$("$sbx_task" ls)"
}

# base_id <id>: the stub's template list holds sbx-stack-base:1 with this id.
base_id() {
  printf '[{"id": "%s", "repository": "docker.io/library/sbx-stack-base", "tag": "1"}]\n' "$1" >"$STUB_TEMPLATES"
}

# base_project <id>: the project "based" names the base template sbx-stack-base:1, loaded with this id.
base_project() {
  mkdir -p "$SBX_PROJECTS/based"
  printf 'check\n' >"$SBX_PROJECTS/based/.sbx-instance"
  cat >"$SBX_PROJECTS/based/sbxenv.yaml" <<'EOF'
schemaVersion: "1"
agent: claude
args:
  task: {required: true}
  branch: {required: true}
  portBase: {required: true}
sandboxOptions:
  template: sbx-stack-base:1
  pullPolicy: never
EOF
  base_id "$1"
}

old_base_warning="sbx-task: the base of project based changed after its template was saved, so t1 starts from the \
old base. Run 'sbx-task template based' to save the template again."

test_template_records_base() {
  local err
  base_project sha256:aaa
  "$sbx_task" template --yes based >/dev/null
  assert_eq "sbx-stack-base:1 sha256:aaa" "$(cat "$SBX_STACK_STATE/templates/based.base")"
  err=$("$sbx_task" new --yes based t1 2>&1 >/dev/null)
  assert_eq "" "$err"
}

test_new_warns_when_base_changed() {
  local err
  base_project sha256:aaa
  "$sbx_task" template --yes based >/dev/null
  base_id sha256:bbb
  err=$("$sbx_task" new --yes based t1 2>&1 >/dev/null)
  assert_eq "$old_base_warning" "$err"
  assert_eq "t1 based t1 30000" "$("$sbx_task" ls)"
}

test_new_warns_for_overlay_without_base_record() {
  local err
  base_project sha256:aaa
  mkdir -p "$SBX_STACK_STATE/templates"
  printf 'sandboxOptions:\n  template: sbx-stack-based:latest\n  pullPolicy: never\n' \
    >"$SBX_STACK_STATE/templates/based.yaml"
  err=$("$sbx_task" new --yes based t1 2>&1 >/dev/null)
  assert_eq "$old_base_warning" "$err"
}

test_template_overlay_holds_no_project_value() {
  base_project sha256:aaa
  cat >"$SBX_PROJECTS/based/sbxenv.yaml" <<'EOF'
schemaVersion: "1"
agent: claude
args:
  task: {required: true}
  branch: {required: true}
  portBase: {required: true}
sandboxOptions:
  template: "sbx-stack-base:1\nlifecycle:\n  postCreate:\n    - command: echo hi"
  pullPolicy: never
EOF
  "$sbx_task" template --yes based >/dev/null
  assert_eq "sandboxOptions:
  template: sbx-stack-based:latest
  pullPolicy: never" "$(cat "$SBX_STACK_STATE/templates/based.yaml")"
}

test_new_yes_refuses_overlay_with_host_commands() {
  local rc=0
  mkdir -p "$SBX_STACK_STATE/templates"
  printf 'sandboxOptions:\n  template: sbx-stack-demo:latest\nlifecycle:\n  postCreate:\n    - command: echo hi\n' \
    >"$SBX_STACK_STATE/templates/demo.yaml"
  "$sbx_task" new --yes demo t1 2>/dev/null || rc=$?
  assert_eq 1 "$rc"
  no_state
  assert_log_lacks "^env create"
}

test_rm_yes_refuses_overlay_with_host_commands() {
  local rc=0
  "$sbx_task" template --yes demo >/dev/null
  "$sbx_task" new --yes demo t1
  printf 'lifecycle:\n  preRemove:\n    - command: echo bye\n' >>"$SBX_STACK_STATE/templates/demo.yaml"
  "$sbx_task" rm --yes t1 2>/dev/null || rc=$?
  assert_eq 1 "$rc"
  assert_log_lacks "^env rm --name t1 "
  assert_eq "t1 demo t1 30000" "$("$sbx_task" ls)"
}

test_new_runs_sbx_in_project_folder() {
  local want
  mkdir -p "$tmp/elsewhere" && printf 'other\n' >"$tmp/elsewhere/.sbx-instance"
  (cd "$tmp/elsewhere" && "$sbx_task" new --yes demo t1)
  want=$(cd "$SBX_PROJECTS/demo" && pwd -P)
  assert_eq "$want" "$(sort -u "$STUB_CWD_LOG")"
}

test_space_in_projects_root() {
  local want
  mv "$SBX_PROJECTS" "$tmp/my projects"
  export SBX_PROJECTS="$tmp/my projects"
  "$sbx_task" new --yes demo t1
  "$sbx_task" rm --yes t1
  want=$(cd "$SBX_PROJECTS/demo" && pwd -P)
  assert_eq "$want" "$(sort -u "$STUB_CWD_LOG")"
  assert_log_has "env rm $(targs t1) --force $SBX_PROJECTS/demo/sbxenv.yaml"
}

test_new_refuses_project_without_marker() {
  local rc=0 err
  rm "$SBX_PROJECTS/demo/.sbx-instance"
  err=$("$sbx_task" new --yes demo t1 2>&1) || rc=$?
  assert_eq 1 "$rc"
  case $err in *"no .sbx-instance in"*) ;; *) fail "stderr: $err" ;; esac
  assert_eq "" "$(cat "$STUB_LOG")"
  assert_eq "" "$(cat "$STUB_CWD_LOG")"
  no_state
}

test_new_refuses_when_which_fails() {
  local rc=0 err
  export STUB_WHICH_RC=64
  err=$("$sbx_task" new --yes demo t1 2>&1) || rc=$?
  assert_eq 1 "$rc"
  case $err in *"sbx-instance which"*) ;; *) fail "stderr: $err" ;; esac
  assert_eq "" "$(cat "$STUB_LOG")"
  assert_eq "" "$(cat "$STUB_CWD_LOG")"
  no_state
}

test_new_records_instance() {
  "$sbx_task" new --yes demo t1
  grep -qx 'INSTANCE=check' "$SBX_STACK_STATE/tasks/t1.env" || fail "no INSTANCE=check in the record"
}

test_run_refuses_changed_instance() {
  local rc=0 err before
  "$sbx_task" new --yes demo t1
  printf 'other\n' >"$SBX_PROJECTS/demo/.sbx-instance"
  before=$(wc -l <"$STUB_CWD_LOG")
  err=$("$sbx_task" run t1 2>&1) || rc=$?
  assert_eq 1 "$rc"
  assert_eq "$before" "$(wc -l <"$STUB_CWD_LOG")"
  case $err in *check*other*) ;; *) fail "stderr: $err" ;; esac
  assert_log_lacks "env run"
}

test_rm_refuses_changed_instance() {
  local rc=0 err before
  "$sbx_task" new --yes demo t1
  printf 'other\n' >"$SBX_PROJECTS/demo/.sbx-instance"
  before=$(wc -l <"$STUB_CWD_LOG")
  err=$("$sbx_task" rm --yes t1 2>&1) || rc=$?
  assert_eq 1 "$rc"
  assert_eq "$before" "$(wc -l <"$STUB_CWD_LOG")"
  case $err in *check*other*) ;; *) fail "stderr: $err" ;; esac
  assert_log_lacks "env rm"
  assert_eq "t1 demo t1 30000" "$("$sbx_task" ls)"
}

test_old_record_without_instance() {
  local rec=$SBX_STACK_STATE/tasks/t1.env
  "$sbx_task" new --yes demo t1
  grep -v '^INSTANCE=' "$rec" >"$rec.tmp"
  mv "$rec.tmp" "$rec"
  printf 'other\n' >"$SBX_PROJECTS/demo/.sbx-instance"
  "$sbx_task" run t1
  assert_log_has "env run $(targs t1) $SBX_PROJECTS/demo/sbxenv.yaml"
}

test_default_projects_root() {
  local rc=0 err
  unset SBX_PROJECTS
  export HOME=$tmp/home
  err=$("$sbx_task" new --yes demo t1 2>&1) || rc=$?
  assert_eq 1 "$rc"
  assert_eq "no project file: $tmp/home/.sbx-projects/demo/sbxenv.yaml" "$err"
}

test_rm_strips_control_chars() {
  local rc=0 out
  "$sbx_task" new --yes demo t1
  export STUB_EXEC_OUT=$'\033[31mwork: x' STUB_EXEC_RC=1
  out=$("$sbx_task" rm --yes t1 2>&1) || rc=$?
  assert_eq 1 "$rc"
  case $out in *"work: x"*) ;; *) fail "output: $out" ;; esac
  case $out in *$'\033'*) fail "output holds an ESC byte" ;; esac
}

test_rm_caps_output() {
  local rc=0 out
  "$sbx_task" new --yes demo t1
  STUB_EXEC_OUT=$(seq 1 80)
  export STUB_EXEC_OUT STUB_EXEC_RC=1
  out=$("$sbx_task" rm --yes t1 2>&1) || rc=$?
  assert_eq 1 "$rc"
  assert_eq 50 "$(printf '%s\n' "$out" | wc -l | tr -d ' ')"
  assert_eq 1 "$(sed -n 1p <<<"$out")"
  assert_eq 50 "$(sed -n 50p <<<"$out")"
  ! grep -qx 51 <<<"$out" || fail "line 51 printed"
}

test_rm_strips_c1_controls() {
  local rc=0 out
  "$sbx_task" new --yes demo t1
  export STUB_EXEC_OUT=$'\233\302\233work: y' STUB_EXEC_RC=1
  out=$("$sbx_task" rm --yes t1 2>/dev/null) || rc=$?
  assert_eq 1 "$rc"
  assert_eq "work: y" "$out"
  case $out in *$'\233'* | *$'\302'*) fail "output holds a C1 byte" ;; esac
}

test_relative_projects_root() {
  (cd "$tmp" && SBX_PROJECTS=projects "$sbx_task" new --yes demo t1)
  assert_log_has "env create $(targs t1) --force $tmp/projects/demo/sbxenv.yaml"
}

test_rm_yes_guard_after_unpushed_check() {
  local rc=0 err
  host_project $'secrets:\n  gitlab:\n    command: echo x'
  "$sbx_task" new host t1
  err=$("$sbx_task" rm --yes t1 2>&1) || rc=$?
  assert_eq 1 "$rc"
  case $err in *"has the key 'secrets'"*) ;; *) fail "stderr: $err" ;; esac
  grep -q '^exec t1 sh -c' "$STUB_LOG" || fail "the unpushed check did not run before the guard"
  assert_log_lacks "^env rm"
}

# set_workspace <value>: the demo project file names this workspace.
set_workspace() {
  printf 'workspace: %s\n' "$1" >>"$SBX_PROJECTS/demo/sbxenv.yaml"
}

# refused_workspace <value>: new refuses the workspace as overlapping the project folder, before any sbx call.
refused_workspace() {
  local rc=0 err
  set_workspace "$1"
  err=$("$sbx_task" new --yes demo t1 2>&1) || rc=$?
  assert_eq 1 "$rc"
  case $err in *"overlaps the project folder"*) ;; *) fail "stderr: $err" ;; esac
  assert_eq "" "$(cat "$STUB_LOG")"
  no_state
}

test_workspace_inside_refused() {
  refused_workspace ./ws
}

test_workspace_same_refused() {
  refused_workspace .
}

test_workspace_above_refused() {
  refused_workspace ..
}

test_workspace_messy_refused() {
  # x exists: a ".." after a folder that does not exist is refused on its own (see missing_dotdot).
  mkdir -p "$SBX_PROJECTS/demo/x"
  refused_workspace ./x/../ws/
}

test_workspace_map_refused() {
  refused_workspace '{path: ./ws, clone: true}'
}

test_workspace_message() {
  local err
  set_workspace ./ws
  err=$("$sbx_task" new --yes demo t1 2>&1) || true
  assert_eq "$SBX_PROJECTS/demo/sbxenv.yaml: the workspace ./ws overlaps the project folder \
$(cd "$SBX_PROJECTS/demo" && pwd -P); keep repos outside the project folder" "$err"
}

test_paths_helpers() (
  # A subshell, so the functions do not leak into the other tests.
  # shellcheck source-path=SCRIPTDIR source=../lib/paths.sh
  . "$root/lib/paths.sh"
  assert_eq "/nope/a/b/c" "$(norm_path /nope//a/./b/c/)"
  rc=0
  got=$(norm_path /nope/a/../b) || rc=$?
  assert_eq 4 "$rc"
  assert_eq /nope/a "$got"
  assert_eq / "$(norm_path /)"
  assert_eq / "$(norm_path /..)"
  mkdir -p "$tmp/real" && ln -s real "$tmp/link"
  assert_eq "$(cd "$tmp/real" && pwd -P)/new" "$(norm_path "$tmp/link/new")"
  overlaps /a/b /a/b || fail "equal paths overlap"
  overlaps /a/b/c /a/b || fail "below overlaps"
  overlaps /a /a/b || fail "above overlaps"
  overlaps / /a || fail "root overlaps"
  ! overlaps /a/bc /a/b || fail "a sibling with a common prefix does not overlap"
  printf 'workspace: x\n' >"$tmp/s.yaml"
  printf 'workspace: {path: y}\n' >"$tmp/m.yaml"
  printf 'agent: a\n' >"$tmp/n.yaml"
  assert_eq "x y" "$(workspace_of "$tmp/s.yaml") $(workspace_of "$tmp/m.yaml")"
  assert_eq "" "$(workspace_of "$tmp/n.yaml")"
  # A link is followed before the ".." after it: out/link -> real/sub, so out/link/.. is real.
  mkdir -p "$tmp/real/sub" "$tmp/out" && ln -s "$tmp/real/sub" "$tmp/out/link"
  assert_eq "$(cd "$tmp/real" && pwd -P)" "$(norm_path "$tmp/out/link/..")"
  assert_eq "$(cd "$tmp/real" && pwd -P)/new" "$(norm_path "$tmp/out/link/../new")"
  ln -s "$tmp/real/nothere" "$tmp/out/dang"
  rc=0
  got=$(norm_path "$tmp/out/dang/x") || rc=$?
  assert_eq 2 "$rc"
  assert_eq "$(cd "$tmp/out" && pwd -P)/dang" "$got"
)

test_workspace_link_dotdot_refused() {
  mkdir -p "$SBX_PROJECTS/demo/sub" "$tmp/out"
  ln -s "$SBX_PROJECTS/demo/sub" "$tmp/out/link"
  refused_workspace "$tmp/out/link/.."
}

test_workspace_missing_dotdot_link_refused() {
  local rc=0 err
  mkdir -p "$SBX_PROJECTS/demo/sub" "$tmp/out"
  ln -s "$SBX_PROJECTS/demo/sub" "$tmp/out/link"
  set_workspace "$tmp/out/missing/../link/.."
  err=$("$sbx_task" new --yes demo t1 2>&1) || rc=$?
  assert_eq 1 "$rc"
  case $err in *"climbs out of a folder that does not exist; write a plain path"*) ;; *) fail "stderr: $err" ;; esac
  assert_eq "" "$(cat "$STUB_LOG")"
  no_state
}

test_workspace_missing_dotdot_refused() {
  local rc=0 err
  set_workspace ../missing/..
  err=$("$sbx_task" new --yes demo t1 2>&1) || rc=$?
  assert_eq 1 "$rc"
  case $err in *"climbs out of a folder that does not exist"*) ;; *) fail "stderr: $err" ;; esac
  assert_eq "" "$(cat "$STUB_LOG")"
  no_state
}

test_workspace_plain_missing_tail_ok() {
  set_workspace ../new-ws/sub
  "$sbx_task" new --yes demo t1
  assert_eq "t1 demo t1 30000" "$("$sbx_task" ls)"
}

test_workspace_dangling_link_refused() {
  local rc=0 err
  mkdir -p "$tmp/out"
  ln -s "$SBX_PROJECTS/demo/nothere" "$tmp/out/dang"
  set_workspace "$tmp/out/dang"
  err=$("$sbx_task" new --yes demo t1 2>&1) || rc=$?
  assert_eq 1 "$rc"
  case $err in *"goes through a broken link ($(cd "$tmp/out" && pwd -P)/dang)"*) ;; *) fail "stderr: $err" ;; esac
  assert_eq "" "$(cat "$STUB_LOG")"
  no_state
}

# unreadable_workspace <yaml lines> <message part>: new refuses a workspace it cannot check.
unreadable_workspace() {
  local rc=0 err
  printf '%s\n' "$1" >>"$SBX_PROJECTS/demo/sbxenv.yaml"
  err=$("$sbx_task" new --yes demo t1 2>&1) || rc=$?
  assert_eq 1 "$rc"
  case $err in *"$2"*) ;; *) fail "stderr: $err" ;; esac
  assert_eq "" "$(cat "$STUB_LOG")"
  no_state
}

test_workspace_alias_refused() {
  unreadable_workspace $'x-ws: &ws ./inside\nworkspace: *ws' "cannot read the workspace; write it as a plain path"
}

test_workspace_tag_refused() {
  unreadable_workspace 'workspace: !custom ../x' "cannot read the workspace; write it as a plain path"
}

test_workspace_list_refused() {
  unreadable_workspace 'workspace: [./ws]' "cannot read the workspace; write it as a plain path"
}

test_workspace_map_without_path_refused() {
  unreadable_workspace 'workspace: {clone: true}' "cannot read the workspace; write it as a plain path"
}

# shellcheck disable=SC2016
test_workspace_expression_refused() {
  unreadable_workspace 'workspace: ${{ env.args.ws }}' "uses an expression; write a plain path"
}

test_workspace_sibling_ok() {
  set_workspace ../demo-ws
  "$sbx_task" new --yes demo t1
  assert_log_has "env create $(targs t1) --force $SBX_PROJECTS/demo/sbxenv.yaml"
}

test_workspace_absolute_ok() {
  set_workspace "$tmp/outside"
  "$sbx_task" new --yes demo t1
  assert_eq "t1 demo t1 30000" "$("$sbx_task" ls)"
}

test_no_workspace_ok() {
  "$sbx_task" new --yes demo t1
  assert_eq "t1 demo t1 30000" "$("$sbx_task" ls)"
}

git_q() {
  git -c user.name=t -c user.email=t@example.com -c init.defaultBranch=main "$@" >/dev/null 2>&1
}

unpushed_fixture() {
  ws=$tmp/ws
  mkdir -p "$ws"
  git_q init --bare "$ws/remote.git"
  git_q clone "$ws/remote.git" "$ws/clean"
  git_q -C "$ws/clean" commit --allow-empty -m one
  git_q -C "$ws/clean" push -u origin HEAD
}

unpushed() {
  (cd "$ws" && sh "$root/lib/unpushed.sh")
}

test_unpushed_clean_and_bare_pass() {
  local out
  unpushed_fixture
  out=$(unpushed 2>&1)
  assert_eq "" "$out"
}

test_unpushed_dirty_tree() {
  local rc=0 out
  unpushed_fixture
  touch "$ws/clean/new-file"
  out=$(unpushed) || rc=$?
  assert_eq 1 "$rc"
  assert_eq "clean: dirty tree" "$out"
}

test_unpushed_stash() {
  unpushed_fixture
  echo x >"$ws/clean/f"
  git_q -C "$ws/clean" stash push -u
  assert_eq "clean: stash" "$(unpushed || true)"
}

test_unpushed_no_upstream() {
  unpushed_fixture
  git_q -C "$ws/clean" switch -c feature
  assert_eq "" "$(unpushed 2>&1)"
}

test_unpushed_new_commit_no_upstream() {
  unpushed_fixture
  git_q -C "$ws/clean" switch -c feature
  git_q -C "$ws/clean" commit --allow-empty -m two
  assert_eq "clean: branch feature has commits on no remote branch" "$(unpushed || true)"
}

test_unpushed_unreadable_branch_fails_closed() {
  local out
  unpushed_fixture
  # A remote-tracking ref that points to a missing object: git status works, rev-list --remotes fails.
  echo 1111111111111111111111111111111111111111 >"$ws/clean/.git/refs/remotes/origin/ghost"
  out=$(unpushed || true)
  case $out in
    *"clean: branch main could not be checked"*) ;;
    *) fail "expected 'branch main could not be checked', got [$out]" ;;
  esac
}

test_unpushed_no_remote_at_all() {
  git_q init "$tmp/solo"
  git_q -C "$tmp/solo" commit --allow-empty -m one
  assert_eq "solo: branch main has commits on no remote branch" "$(cd "$tmp/solo" && sh "$root/lib/unpushed.sh" || true)"
}

test_unpushed_ahead() {
  unpushed_fixture
  git_q -C "$ws/clean" commit --allow-empty -m two
  assert_eq "clean: branch main has commits on no remote branch" "$(unpushed || true)"
}

test_unpushed_nested_repo_and_workspace_repo() {
  unpushed_fixture
  git_q init "$ws/group/inner"
  touch "$ws/group/inner/f"
  assert_eq "group/inner: dirty tree" "$(unpushed || true)"
  git_q init "$tmp/single"
  touch "$tmp/single/f"
  assert_eq "single: dirty tree" "$(cd "$tmp/single" && sh "$root/lib/unpushed.sh" || true)"
}

test_unpushed_clone_mode() {
  local rc=0 out
  unpushed_fixture
  git_q -C "$ws/clean" commit --allow-empty -m two
  git_q -C "$ws/clean" switch -c feature
  out=$(cd "$ws/clean" && sh "$root/lib/unpushed.sh" clone 2>&1) || rc=$?
  assert_eq 0 "$rc"
  assert_eq "" "$out"
  touch "$ws/clean/new-file"
  rc=0
  out=$(cd "$ws/clean" && sh "$root/lib/unpushed.sh" clone) || rc=$?
  assert_eq 1 "$rc"
  assert_eq "clean: dirty tree" "$out"
  rm "$ws/clean/new-file"
  git_q -C "$ws/clean" switch --detach
  git_q -C "$ws/clean" commit --allow-empty -m loose
  rc=0
  out=$(cd "$ws/clean" && sh "$root/lib/unpushed.sh" clone) || rc=$?
  assert_eq 1 "$rc"
  assert_eq "clean: detached HEAD not on a branch" "$out"
}

test_unpushed_clone_mode_keeps_checks_below_root() {
  local out
  unpushed_fixture
  git_q -C "$ws/clean" commit --allow-empty -m two
  # The workspace root is "$ws/clean"; a repo below it keeps the full checks.
  echo inner >>"$ws/clean/.git/info/exclude"
  git_q clone "$ws/remote.git" "$ws/clean/inner"
  git_q -C "$ws/clean/inner" commit --allow-empty -m three
  out=$(cd "$ws/clean" && sh "$root/lib/unpushed.sh" clone || true)
  assert_eq "inner: branch main has commits on no remote branch" "$out"
}

clone_force_note="'sbx-task rm --force' skips the fetch and the check, and the branches in the VM are lost"

# clone_project <workspace line>: the project "cl" with a repo at $tmp/clone-repo, whose remote sandbox-<task> is a
# bare repo with one commit on main (the stand-in for the VM).
clone_project() {
  mkdir -p "$SBX_PROJECTS/cl"
  printf 'check\n' >"$SBX_PROJECTS/cl/.sbx-instance"
  cat >"$SBX_PROJECTS/cl/sbxenv.yaml" <<EOF
schemaVersion: "1"
agent: claude
args:
  task: {required: true}
  branch: {required: true}
  portBase: {required: true}
workspace: $1
EOF
  repo=$tmp/clone-repo
  git_q init "$repo"
  git_q -C "$repo" commit --allow-empty -m init
}

# vm_remote <task>: a bare repo with a commit on main, named as the sbx remote of the task in $repo.
vm_remote() {
  git_q init --bare "$tmp/vm-$1.git"
  git_q init "$tmp/vm-$1"
  git_q -C "$tmp/vm-$1" commit --allow-empty -m vm-work
  git_q -C "$tmp/vm-$1" push "$tmp/vm-$1.git" HEAD:refs/heads/main
  git -C "$repo" remote add "sandbox-$1" "$tmp/vm-$1.git"
  git -C "$repo" config --add "remote.sandbox-$1.fetch" "+refs/heads/*:refs/remotes/sandbox-$1/*"
  git -C "$repo" config --add "remote.sandbox-$1.fetch" "+refs/heads/*:refs/sandboxes/$1/*"
}

# A clone-mode project without a repo map: gitleaks scans the repo, and a secret in a file git does not track refuses.
test_clone_project_without_map_scanned_on_new_and_run() {
  local rc=0 err secret
  clone_project "{path: ../../clone-repo, clone: true}"
  secret=$repo/notes.txt
  printf 'token = "%s_%s"\n' ghp "$(head -c 2000 /dev/urandom | LC_ALL=C tr -dc 'A-Za-z0-9' | cut -c1-36)" >"$secret"
  err=$("$sbx_task" new --yes cl t1 2>&1) || rc=$?
  assert_eq 1 "$rc"
  case $err in *"gitleaks finds a secret in a file of the repo"*"notes.txt (github-pat)"*) ;; *) fail "stderr: $err" ;; esac
  no_state
  assert_log_lacks "^env create"
  rm "$secret"
  "$sbx_task" new --yes cl t1
  : >"$STUB_LOG"
  printf 'token = "%s_%s"\n' ghp "$(head -c 2000 /dev/urandom | LC_ALL=C tr -dc 'A-Za-z0-9' | cut -c1-36)" >"$secret"
  rc=0
  err=$("$sbx_task" run t1 2>&1) || rc=$?
  assert_eq 1 "$rc"
  case $err in *"notes.txt (github-pat)"*) ;; *) fail "stderr: $err" ;; esac
  assert_eq "" "$(cat "$STUB_LOG")"
}

test_rm_clone_fetches_first() {
  local out
  clone_project "{path: ../../clone-repo, clone: true}"
  "$sbx_task" new --yes cl t1
  vm_remote t1
  out=$("$sbx_task" rm --yes t1 2>&1)
  git -C "$repo" rev-parse --verify -q refs/sandboxes/t1/main >/dev/null || fail "refs/sandboxes/t1/main is missing"
  assert_log_has "env rm $(targs t1) --force $SBX_PROJECTS/cl/sbxenv.yaml"
  case $out in
    *"the branches of t1 are in $(cd "$repo" && pwd -P) under refs/sandboxes/t1/"*) ;;
    *) fail "output: $out" ;;
  esac
  case $out in *"removed the remote sandbox-t1"*) ;; *) fail "output: $out" ;; esac
  [ -z "$(git -C "$repo" remote)" ] || fail "the remote is still there"
  git -C "$repo" rev-parse --verify -q refs/sandboxes/t1/main >/dev/null || fail "refs/sandboxes/t1/main is gone"
  assert_eq "" "$("$sbx_task" ls)"
}

test_rm_clone_fetch_fails_refuses() {
  local rc=0 out
  clone_project "{path: ../../clone-repo, clone: true}"
  "$sbx_task" new --yes cl t1
  out=$("$sbx_task" rm --yes t1 2>&1) || rc=$?
  assert_eq 1 "$rc"
  assert_eq "cannot fetch the work of t1 into $(cd "$repo" && pwd -P) (git fetch sandbox-t1 failed);\
 $clone_force_note" "$out"
  assert_log_lacks "^env rm"
  assert_log_lacks "^exec"
  assert_eq "t1 cl t1 30000" "$("$sbx_task" ls)"
}

test_rm_clone_ahead_is_fine() {
  clone_project "{path: ../../clone-repo, clone: true}"
  "$sbx_task" new --yes cl t1
  vm_remote t1
  "$sbx_task" rm --yes t1 >/dev/null
  grep -q 'sh clone$' "$STUB_LOG" || fail "the VM check got no clone argument: $(cat "$STUB_LOG")"
}

test_rm_clone_refuses_dirty_vm() {
  local rc=0 out
  clone_project "{path: ../../clone-repo, clone: true}"
  "$sbx_task" new --yes cl t1
  vm_remote t1
  export STUB_EXEC_OUT='clone-repo: dirty tree' STUB_EXEC_RC=1
  out=$("$sbx_task" rm --yes t1 2>&1) || rc=$?
  assert_eq 1 "$rc"
  assert_eq "clone-repo: dirty tree" "$out"
  assert_log_lacks "^env rm"
  [ -n "$(git -C "$repo" remote)" ] || fail "the remote was removed after a refusal"
}

test_rm_clone_failed_rm_keeps_remote() {
  local rc=0
  clone_project "{path: ../../clone-repo, clone: true}"
  "$sbx_task" new --yes cl t1
  vm_remote t1
  export STUB_RM_RC=1
  "$sbx_task" rm --yes t1 >/dev/null 2>&1 || rc=$?
  assert_eq 1 "$rc"
  [ -n "$(git -C "$repo" remote)" ] || fail "the remote was removed after a failed rm"
}

test_rm_clone_force_skips_fetch() {
  clone_project "{path: ../../clone-repo, clone: true}"
  "$sbx_task" new --yes cl t1
  "$sbx_task" rm --force --yes t1
  assert_log_lacks "^exec"
  assert_log_has "env rm $(targs t1) --force $SBX_PROJECTS/cl/sbxenv.yaml"
}

# git_spy: puts a git wrapper first in PATH. It logs each fetch to $tmp/fetch.log, and fails the fetch whose number is
# in $FETCH_FAIL_AT.
git_spy() {
  local real
  real=$(command -v git)
  mkdir -p "$tmp/spy"
  : >"$tmp/fetch.log"
  cat >"$tmp/spy/git" <<EOF
#!/usr/bin/env bash
case "\$*" in
  *" fetch "*)
    echo "\$*" >>"$tmp/fetch.log"
    [ "\$(wc -l <"$tmp/fetch.log" | tr -d ' ')" != "\${FETCH_FAIL_AT:-0}" ] || exit 1
    ;;
esac
exec "$real" "\$@"
EOF
  chmod +x "$tmp/spy/git"
  export PATH=$tmp/spy:$PATH
}

test_rm_clone_fetch_line_and_twice() {
  clone_project "{path: ../../clone-repo, clone: true}"
  "$sbx_task" new --yes cl t1
  vm_remote t1
  git_spy
  "$sbx_task" rm --yes t1 >/dev/null
  assert_eq 2 "$(wc -l <"$tmp/fetch.log" | tr -d ' ')"
  case $(head -n 1 "$tmp/fetch.log") in
    *"fetch --quiet --no-tags --no-recurse-submodules sandbox-t1 +refs/heads/*:refs/sandboxes/t1/*") ;;
    *) fail "fetch line: $(head -n 1 "$tmp/fetch.log")" ;;
  esac
  assert_eq "$(head -n 1 "$tmp/fetch.log")" "$(tail -n 1 "$tmp/fetch.log")"
}

test_rm_clone_fetch_ignores_remote_config() {
  clone_project "{path: ../../clone-repo, clone: true}"
  "$sbx_task" new --yes cl t1
  vm_remote t1
  git -C "$repo" config --unset-all remote.sandbox-t1.fetch
  git -C "$repo" config --add remote.sandbox-t1.fetch "+refs/heads/*:refs/remotes/sandbox-t1/*"
  "$sbx_task" rm --yes t1 >/dev/null
  git -C "$repo" rev-parse --verify -q refs/sandboxes/t1/main >/dev/null || fail "refs/sandboxes/t1/main is missing"
}

test_rm_clone_second_fetch_fails_refuses() {
  local rc=0 out
  clone_project "{path: ../../clone-repo, clone: true}"
  "$sbx_task" new --yes cl t1
  vm_remote t1
  git_spy
  export FETCH_FAIL_AT=2
  out=$("$sbx_task" rm --yes t1 2>&1) || rc=$?
  assert_eq 1 "$rc"
  case $out in
    "cannot fetch the work of t1 into "*"(git fetch sandbox-t1 failed); $clone_force_note") ;;
    *) fail "output: $out" ;;
  esac
  assert_log_lacks "^env rm"
  [ -n "$(git -C "$repo" remote)" ] || fail "the remote was removed after a refusal"
}

test_rm_clone_empty_refs_refuses() {
  local rc=0 out
  clone_project "{path: ../../clone-repo, clone: true}"
  "$sbx_task" new --yes cl t1
  git_q init --bare "$tmp/empty.git"
  git -C "$repo" remote add sandbox-t1 "$tmp/empty.git"
  out=$("$sbx_task" rm --yes t1 2>&1) || rc=$?
  assert_eq 1 "$rc"
  assert_eq "no branch of t1 is saved in $(cd "$repo" && pwd -P) under refs/sandboxes/t1/; $clone_force_note" "$out"
  assert_log_lacks "^env rm"
  assert_eq "t1 cl t1 30000" "$("$sbx_task" ls)"
  [ -n "$(git -C "$repo" remote)" ] || fail "the remote was removed after a refusal"
}

bad_clone_flags=('"yes"' 1 'x: &c true, clone: *c' '!custom true' 'null')

test_new_clone_bad_flag_refused() {
  local flag rc err
  for flag in "${bad_clone_flags[@]}"; do
    case $flag in *clone:*) ;; *) flag="clone: $flag" ;; esac
    clone_project "{path: ../../clone-repo, $flag}"
    rc=0
    err=$("$sbx_task" new --yes cl t1 2>&1) || rc=$?
    assert_eq 1 "$rc"
    case $err in *"cannot read the workspace; write it as a plain path"*) ;; *) fail "clone $flag: $err" ;; esac
    assert_eq "" "$(cat "$STUB_LOG")"
    no_state
  done
}

# strip_mode <task>: the record of the task as sbx-task wrote it before it recorded the workspace mode.
strip_mode() {
  local rec=$SBX_STACK_STATE/tasks/$1.env
  grep -v -e '^MODE=' -e '^REPO=' "$rec" >"$rec.tmp"
  mv "$rec.tmp" "$rec"
}

test_rm_old_record_bad_flag_refused() {
  local flag rc err
  for flag in "${bad_clone_flags[@]}"; do
    case $flag in *clone:*) ;; *) flag="clone: $flag" ;; esac
    clone_project "{path: ../../clone-repo, clone: true}"
    : >"$STUB_LOG"
    : >"$STUB_SANDBOXES"
    rm -rf "$SBX_STACK_STATE"
    "$sbx_task" new --yes cl t1
    strip_mode t1
    clone_project "{path: ../../clone-repo, $flag}"
    rc=0
    err=$("$sbx_task" rm --yes t1 2>&1) || rc=$?
    assert_eq 1 "$rc"
    case $err in *"cannot read the workspace; write it as a plain path"*) ;; *) fail "clone $flag: $err" ;; esac
    assert_log_lacks "^env rm"
    assert_log_lacks "^exec"
  done
}

test_new_records_mode_and_repo() {
  local rec=$SBX_STACK_STATE/tasks/t1.env
  clone_project "{path: ../../clone-repo, clone: true}"
  "$sbx_task" new --yes cl t1
  grep -qx 'MODE=clone' "$rec" || fail "no MODE=clone in the record: $(cat "$rec")"
  assert_eq "REPO=$(printf '%q' "$(cd "$repo" && pwd -P)")" "$(grep '^REPO=' "$rec")"
  "$sbx_task" new --yes demo t2
  grep -qx 'MODE=shared' "$SBX_STACK_STATE/tasks/t2.env" || fail "no MODE=shared in the record of t2"
}

# work_commit: prints a new commit on top of HEAD that no branch holds (work of the VM).
work_commit() {
  git -C "$repo" -c user.name=t -c user.email=t@example.com commit-tree "HEAD^{tree}" -p HEAD -m work
}

# saved_ref <task>: the repo holds a saved branch of an earlier task of this name, with a commit that no branch holds.
saved_ref() {
  git -C "$repo" update-ref "refs/sandboxes/$1/main" "$(work_commit)"
}

# spent_ref <task>: the repo holds a ref of an earlier task of this name whose commit is on main (sbx mirrors the
# branches of a clone-mode sandbox at the create, fact F56).
spent_ref() {
  git -C "$repo" update-ref "refs/sandboxes/$1/main" HEAD
}

# sandbox-t1 first of 8000 remotes: grep -q exits at the match while git remote still writes (SC2337); the remote must
# still be removed.
test_rm_clone_removes_remote_before_much_output() {
  local out i
  clone_project "{path: ../../clone-repo, clone: true}"
  "$sbx_task" new --yes cl t1
  vm_remote t1
  for ((i = 0; i < 8000; i++)); do
    printf '[remote "zz-pad-%05d-xxxxxxxxxxxxxxxxxxxx"]\n\turl = /nonexistent\n' "$i"
  done >>"$repo/.git/config"
  assert_eq sandbox-t1 "$(git -C "$repo" remote | head -n 1)"
  out=$("$sbx_task" rm --yes t1 2>&1)
  case $out in *"removed the remote sandbox-t1"*) ;; *) fail "output: $(tail -c 300 <<<"$out")" ;; esac
  ! grep -qxF sandbox-t1 <<<"$(git -C "$repo" remote)" || fail "the remote is still there"
}

test_new_clone_refuses_saved_work() {
  local rc=0 err
  clone_project "{path: ../../clone-repo, clone: true}"
  saved_ref t1
  err=$("$sbx_task" new --yes cl t1 2>&1) || rc=$?
  assert_eq 1 "$rc"
  assert_eq "the branches of an earlier task t1 are saved in $(cd "$repo" && pwd -P) under refs/sandboxes/t1/; push or \
delete them, or pick another name" "$err"
  assert_log_lacks "^env create"
  no_state
}

test_new_clone_drops_spent_refs() {
  local out
  clone_project "{path: ../../clone-repo, clone: true}"
  spent_ref t1
  out=$("$sbx_task" new --yes cl t1 2>&1)
  case $out in *"dropped refs/sandboxes/t1/main of an earlier task t1: its commit is on a branch"*) ;;
    *) fail "output: $out" ;; esac
  [ -z "$(git -C "$repo" for-each-ref refs/sandboxes/t1/)" ] || fail "refs/sandboxes/t1/ is still there"
  assert_eq "t1 cl t1 30000" "$("$sbx_task" ls)"
}

test_new_clone_drops_ref_on_remote_branch() {
  local work
  clone_project "{path: ../../clone-repo, clone: true}"
  work=$(work_commit)
  git -C "$repo" update-ref refs/remotes/origin/feature "$work"
  git -C "$repo" update-ref refs/sandboxes/t1/feature "$work"
  "$sbx_task" new --yes cl t1 >/dev/null
  [ -z "$(git -C "$repo" for-each-ref refs/sandboxes/t1/)" ] || fail "refs/sandboxes/t1/ is still there"
}

# The remote sandbox-<task> belongs to the VM: a remove of the remote drops its refs, so they hold no work.
test_new_clone_refuses_ref_held_only_by_sandbox_remote() {
  local rc=0 err work
  clone_project "{path: ../../clone-repo, clone: true}"
  work=$(work_commit)
  git -C "$repo" update-ref refs/remotes/sandbox-t1/main "$work"
  git -C "$repo" update-ref refs/sandboxes/t1/main "$work"
  err=$("$sbx_task" new --yes cl t1 2>&1) || rc=$?
  assert_eq 1 "$rc"
  case $err in *"the branches of an earlier task t1 are saved"*) ;; *) fail "output: $err" ;; esac
  git -C "$repo" rev-parse --verify -q refs/sandboxes/t1/main >/dev/null || fail "refs/sandboxes/t1/main is gone"
}

# One spent ref and one with work: nothing is dropped, and new refuses.
test_new_clone_keeps_all_refs_when_one_holds_work() {
  local rc=0
  clone_project "{path: ../../clone-repo, clone: true}"
  saved_ref t1
  git -C "$repo" update-ref refs/sandboxes/t1/old HEAD
  "$sbx_task" new --yes cl t1 >/dev/null 2>&1 || rc=$?
  assert_eq 1 "$rc"
  assert_eq 2 "$(git -C "$repo" for-each-ref refs/sandboxes/t1/ | wc -l | tr -d ' ')"
}

# sbx writes refs/sandboxes/<project>-tpl/ at the create of each template run (F56): a second run must not stop.
test_template_again_in_clone_project() {
  local out
  clone_project "{path: ../../clone-repo, clone: true}"
  spent_ref cl-tpl
  out=$("$sbx_task" template --yes cl 2>&1) || fail "template failed: $out"
  case $out in *"saved sbx-stack-cl:latest"*) ;; *) fail "output: $out" ;; esac
}

test_new_clone_other_task_refs_ok() {
  clone_project "{path: ../../clone-repo, clone: true}"
  saved_ref t10
  "$sbx_task" new --yes cl t1
  assert_eq "t1 cl t1 30000" "$("$sbx_task" ls)"
}

test_new_shared_ignores_saved_refs() {
  clone_project "../../clone-repo"
  saved_ref t1
  "$sbx_task" new --yes cl t1
  assert_eq "t1 cl t1 30000" "$("$sbx_task" ls)"
}

test_rm_recorded_shared_mode_does_not_fetch() {
  clone_project "../../clone-repo"
  "$sbx_task" new --yes cl t1
  # Later the owner sets clone: true, and the VM of the shared task wrote a remote that runs a command on fetch.
  clone_project "{path: ../../clone-repo, clone: true}"
  vm_remote t1
  git -C "$repo" config "remote.sandbox-t1.uploadpack" "touch '$tmp/pwned'; git-upload-pack"
  "$sbx_task" rm --yes t1 >/dev/null
  [ ! -e "$tmp/pwned" ] || fail "rm ran a fetch with the config of the VM"
  ! grep -q 'sh clone$' "$STUB_LOG" || fail "rm ran the clone-mode check"
  assert_log_has "env rm $(targs t1) --force $SBX_PROJECTS/cl/sbxenv.yaml"
}

test_rm_recorded_clone_mode_fetches() {
  clone_project "{path: ../../clone-repo, clone: true}"
  "$sbx_task" new --yes cl t1
  clone_project "../../clone-repo"
  vm_remote t1
  "$sbx_task" rm --yes t1 >/dev/null
  git -C "$repo" rev-parse --verify -q refs/sandboxes/t1/main >/dev/null || fail "refs/sandboxes/t1/main is missing"
  grep -q 'sh clone$' "$STUB_LOG" || fail "the VM check got no clone argument"
}

test_rm_old_record_reads_mode_from_file() {
  clone_project "{path: ../../clone-repo, clone: true}"
  "$sbx_task" new --yes cl t1
  strip_mode t1
  vm_remote t1
  "$sbx_task" rm --yes t1 >/dev/null
  git -C "$repo" rev-parse --verify -q refs/sandboxes/t1/main >/dev/null || fail "refs/sandboxes/t1/main is missing"
}

test_rm_clone_check_fails_names_lost_branches() {
  local rc=0 out
  clone_project "{path: ../../clone-repo, clone: true}"
  "$sbx_task" new --yes cl t1
  vm_remote t1
  export STUB_EXEC_RC=125
  out=$("$sbx_task" rm --yes t1 2>&1) || rc=$?
  assert_eq 1 "$rc"
  assert_eq "cannot check t1 for unpushed work (sbx exec exit 125); $clone_force_note" "$out"
}

test_new_yes_refuses_github_kit() {
  local rc=0 err
  host_project $'kits:\n  - source: git+https://github.com/abrose/sbx-kit-github.git#ref=abc\n    args: {owner: zorb}'
  err=$("$sbx_task" new --yes host t1 2>&1) || rc=$?
  assert_eq 1 "$rc"
  case $err in *"names sbx-kit-github"*) ;; *) fail "stderr: $err" ;; esac
  no_state
  assert_log_lacks "^env create"
  "$sbx_task" new host t1
  rc=0
  "$sbx_task" rm --yes t1 2>/dev/null || rc=$?
  assert_eq 1 "$rc"
  assert_log_lacks "^env rm"
}

# The kit name only in an escaped YAML string, then 2 MB of strings: grep -q exits at the match, and yq, still writing,
# must not turn the refusal into a pass (SC2337).
test_new_yes_refuses_escaped_github_kit_before_much_output() {
  local rc=0 err pad
  pad=$(printf '%*s' 2000000 '' | tr ' ' a)
  host_project "kits:
  - source: \"git+https://github.com/abrose/sbx-kit-git\\x68ub.git\"
    args: {owner: \"$pad\"}"
  ! grep -qF sbx-kit-github "$SBX_PROJECTS/host/sbxenv.yaml" || fail "the fixture names the kit literally"
  err=$("$sbx_task" new --yes host t1 2>&1) || rc=$?
  assert_eq 1 "$rc"
  case $err in *"names sbx-kit-github"*) ;; *) fail "stderr: $(head -c 300 <<<"$err")" ;; esac
  no_state
  assert_log_lacks "^env create"
}

# A kit source as !!binary: yq gives the guard no string to grep, and the file holds only base64.
test_new_yes_refuses_binary_tagged_github_kit() {
  local rc=0 err b64
  b64=$(printf 'git+https://github.com/abrose/sbx-kit-github.git' | base64)
  host_project "kits:
  - source: !!binary $b64"
  ! grep -qF sbx-kit-github "$SBX_PROJECTS/host/sbxenv.yaml" || fail "the fixture names the kit literally"
  err=$("$sbx_task" new --yes host t1 2>&1) || rc=$?
  assert_eq 1 "$rc"
  case $err in *"has a value with the YAML tag '!!binary'"*) ;; *) fail "stderr: $err" ;; esac
  no_state
  assert_log_lacks "^env create"
}

# A custom tag means a decoder the guard does not know, on a key as on a value: refused, whatever kit it names.
test_new_yes_refuses_custom_tagged_key() {
  local rc=0 err
  host_project $'kits:\n  - !kit source: git+https://github.com/abrose/sbx-kit-node.git'
  err=$("$sbx_task" new --yes host t1 2>&1) || rc=$?
  assert_eq 1 "$rc"
  case $err in *"has a value with the YAML tag '!kit'"*) ;; *) fail "stderr: $err" ;; esac
  no_state
  assert_log_lacks "^env create"
}

# Plain YAML that yq tags !!merge or !!timestamp, or gives no tag (an alias), passes the guard.
test_new_yes_accepts_anchors_merge_keys_and_dates() {
  host_project 'kits:
  - &node git+https://github.com/abrose/sbx-kit-node.git
  - *node
sandboxOptions:
  <<: {cpus: 2}
  built: 2026-12-07'
  "$sbx_task" new --yes host t1
  assert_log_has "env create $(targs t1) --force $SBX_PROJECTS/host/sbxenv.yaml"
}

test_new_yes_refuses_gitlab_kit() {
  local rc=0 err
  host_project $'kits:\n  - git+https://github.com/abrose/sbx-kit-gitlab.git#ref=abc'
  err=$("$sbx_task" new --yes host t1 2>&1) || rc=$?
  assert_eq 1 "$rc"
  case $err in *"names sbx-kit-gitlab"*) ;; *) fail "stderr: $err" ;; esac
  assert_log_lacks "^env create"
}

test_rm_shared_unchanged() {
  local rc=0 out
  clone_project "../../clone-repo"
  "$sbx_task" new --yes cl t1
  export STUB_EXEC_OUT='clone-repo: branch main has commits on no remote branch' STUB_EXEC_RC=1
  out=$("$sbx_task" rm --yes t1 2>&1) || rc=$?
  assert_eq 1 "$rc"
  assert_eq "clone-repo: branch main has commits on no remote branch" "$out"
  grep -q 'sh clone$' "$STUB_LOG" && fail "shared mode passed the clone argument"
  assert_log_lacks "^env rm"
}

# The exec line of the status read of task t1 in the stub log ($HOME expands in the VM).
# shellcheck disable=SC2016
status_read='exec t1 sh -c cat "$HOME/.sbx-repos/status"'

# exec_answers <answer>...: the next exec calls of the stub answer these, in order; later calls answer STUB_EXEC_OUT.
exec_answers() {
  local n=0 a
  export STUB_EXEC_DIR=$tmp/exec
  rm -rf "$STUB_EXEC_DIR"
  mkdir -p "$STUB_EXEC_DIR"
  for a in "$@"; do
    n=$((n + 1))
    printf '%s\n' "$a" >"$STUB_EXEC_DIR/$n"
  done
}

# record_of <task>: prints "<REPOS>|<BASE>" from the task record.
record_of() (
  # shellcheck disable=SC1090
  . "$SBX_STACK_STATE/tasks/$1.env"
  echo "$REPOS|$BASE"
)

# refused_new <part of the refusal> <new args...>: new exits 1 before any create and leaves no state.
refused_new() {
  local want=$1 rc=0 err
  shift
  err=$("$sbx_task" new "$@" 2>&1) || rc=$?
  assert_eq 1 "$rc"
  case $err in *"$want"*) ;; *) fail "stderr: $err" ;; esac
  assert_log_lacks "^env create"
  no_state
}

test_hub_new_passes_repos_and_base() {
  export STUB_EXEC_OUT=ok
  "$sbx_task" new --yes hub t1
  assert_log_has "env create $(targs t1) --env-arg repos=alpha --env-arg base= --force $hub_file"
  "$sbx_task" new --repos alpha,beta --base dev --yes hub t2 feature/x
  assert_log_has "env create $(targs t2 feature/x 30010) --env-arg repos=alpha,beta --env-arg base=dev --force $hub_file"
  assert_eq "alpha|" "$(record_of t1)"
  assert_eq "alpha,beta|dev" "$(record_of t2)"
}

test_hub_new_linked_project_folder() {
  export STUB_EXEC_OUT=ok
  mkdir -p "$tmp/c"
  mv "$SBX_PROJECTS/hub" "$tmp/c/sbx"
  mv "$hub" "$tmp/c/sbx-hub"
  ln -s "$tmp/c/sbx" "$SBX_PROJECTS/hub"
  hub=$(cd "$tmp/c/sbx-hub" && pwd -P)
  yq -i ".workspace.path = \"$hub\"" "$tmp/c/sbx/sbxenv.yaml"
  "$sbx_task" new --yes hub t1
  assert_log_has "env create $(targs t1) --env-arg repos=alpha --env-arg base= --force $hub_file"
}

test_hub_new_empty_set() {
  export STUB_EXEC_OUT=ok
  "$sbx_task" new --yes --repos "" hub t1
  assert_log_has "env create $(targs t1) --env-arg repos= --env-arg base= --force $hub_file"
}

test_hub_new_refuses_unknown_repo() {
  refused_new "no repo gamma in the map" --yes --repos alpha,gamma hub t1
}

test_hub_new_refuses_dirty_hub() {
  touch "$hub/x"
  refused_new "has files that git does not track" --yes hub t1
}

test_hub_options_refused_without_hub() {
  refused_new "--repos and --base are for hub projects" --yes --repos alpha demo t1
  refused_new "--repos and --base are for hub projects" --base dev demo t1
}

test_hub_new_refuses_bad_base() {
  refused_new "bad base: '-x'" --yes --base -x hub t1
  refused_new "bad base: 'a b'" --yes --base 'a b' hub t1
  yq -i '.args.base.default = "a b"' "$hub_file"
  refused_new "bad base: 'a b'" --yes hub t1
}

test_hub_new_option_without_value() {
  local rc=0
  "$sbx_task" new --yes --base 2>/dev/null || rc=$?
  assert_eq 2 "$rc"
  rc=0
  "$sbx_task" new --repos 2>/dev/null || rc=$?
  assert_eq 2 "$rc"
  assert_log_lacks "^env create"
}

test_hub_project_without_args_refused() {
  local rc=0 err
  yq -i 'del(.args.base)' "$hub_file"
  err=$("$sbx_task" new --yes hub t1 2>&1) || rc=$?
  assert_eq 1 "$rc"
  case $err in *'  base: {default: ""}'*) ;; *) fail "stderr: $err" ;; esac
  case $err in *'  repos: {default: "<repo>,<repo>"}'*) ;; *) fail "stderr: $err" ;; esac
  assert_log_lacks "^env create"
  no_state
}

test_hub_project_must_be_isolated() {
  yq -i '.workspace.clone = false' "$hub_file"
  refused_new "workspace: {path: <hub>, clone: true}" --yes hub t1
}

test_hub_new_refuses_bad_map() {
  yq -i '.kits[1].args.map = "alpha=file:///srv/alpha.git"' "$hub_file"
  refused_new "is not https://<host>/<path>" --yes hub t1
}

test_hub_new_reads_status() {
  local rc=0 out
  export STUB_EXEC_OUT=ok
  "$sbx_task" new --yes hub t1
  assert_log_has "$status_read"
  export STUB_EXEC_OUT=$'failed\nalpha: clone: repository not found'
  out=$("$sbx_task" new --yes hub t2 2>&1) || rc=$?
  assert_eq 1 "$rc"
  case $out in *"alpha: clone: repository not found"*) ;; *) fail "output: $out" ;; esac
  case $out in *"sbx-task run t2"*) ;; *) fail "output: $out" ;; esac
  assert_eq "t1 hub t1 30000 alpha
t2 hub t2 30010 alpha" "$("$sbx_task" ls)"
}

test_hub_new_status_unreadable() {
  local rc=0 out
  export STUB_EXEC_RC=125
  out=$("$sbx_task" new --yes hub t1 2>&1) || rc=$?
  assert_eq 1 "$rc"
  case $out in *"cannot read the status of the repos of t1 (sbx exec exit 125)"*) ;; *) fail "output: $out" ;; esac
  case $out in *"sbx-task run t1"*) ;; *) fail "output: $out" ;; esac
  assert_eq "t1 hub t1 30000 alpha" "$("$sbx_task" ls)"
}

test_hub_new_status_filtered_and_capped() {
  local rc=0 out
  STUB_EXEC_OUT=$'failed\n\033[31malpha: clone: x'$'\n'"$(seq 1 80)"
  export STUB_EXEC_OUT
  out=$("$sbx_task" new --yes hub t1 2>&1) || rc=$?
  assert_eq 1 "$rc"
  case $out in *$'\033'*) fail "output holds an ESC byte" ;; esac
  case $out in *"alpha: clone: x"*) ;; *) fail "output: $out" ;; esac
  grep -qx 48 <<<"$out" || fail "line 48 of the status is missing"
  ! grep -qx 49 <<<"$out" || fail "status line 51 printed"
}

# HTTPS mode of sbx-kit-gitlab: the postCreate host command sets the custom secret after the first start, so the
# first clone of a private repo fails; new restarts once.
test_hub_new_gitlab_https_restarts_once() {
  yq -i '.kits += [{"source": "git+https://github.com/abrose/sbx-kit-gitlab.git",
    "args": {"host": "gitlab.example.com", "placeholder": "sbx-cs-abcdefgh"}}]' "$hub_file"
  export STUB_EXEC_OUT=ok
  exec_answers failed ok
  "$sbx_task" new hub t1 2>/dev/null
  assert_eq "$status_read
stop t1
$status_read" "$(grep -e '^exec' -e '^stop' "$STUB_LOG")"
  assert_eq "t1 hub t1 30000 alpha" "$("$sbx_task" ls)"
}

test_hub_new_without_gitlab_https_does_not_restart() {
  local rc=0
  export STUB_EXEC_OUT=ok
  exec_answers failed ok
  "$sbx_task" new --yes hub t1 >/dev/null 2>&1 || rc=$?
  assert_eq 1 "$rc"
  assert_log_lacks "^stop"
}

test_run_restarts_once_on_failed_status() {
  local rc=0 out
  export STUB_EXEC_OUT=ok
  "$sbx_task" new --yes hub t1
  : >"$STUB_LOG"
  exec_answers failed failed
  out=$("$sbx_task" run t1 2>&1) || rc=$?
  assert_eq 1 "$rc"
  case $out in *"sbx-task run t1"*) ;; *) fail "output: $out" ;; esac
  assert_eq "$status_read
stop t1
$status_read" "$(cat "$STUB_LOG")"
  : >"$STUB_LOG"
  exec_answers failed ok
  "$sbx_task" run t1
  assert_eq "$status_read
stop t1
$status_read
env run $(targs t1) --env-arg repos=alpha --env-arg base= $hub_file" "$(cat "$STUB_LOG")"
}

test_run_ok_status_does_not_restart() {
  export STUB_EXEC_OUT=ok
  "$sbx_task" new --yes hub t1
  : >"$STUB_LOG"
  "$sbx_task" run t1
  assert_eq "$status_read
env run $(targs t1) --env-arg repos=alpha --env-arg base= $hub_file" "$(cat "$STUB_LOG")"
}

test_run_checks_the_hub_again() {
  local rc=0 err
  export STUB_EXEC_OUT=ok
  "$sbx_task" new --yes hub t1
  : >"$STUB_LOG"
  touch "$hub/x"
  err=$("$sbx_task" run t1 2>&1) || rc=$?
  assert_eq 1 "$rc"
  case $err in *"has files that git does not track"*) ;; *) fail "stderr: $err" ;; esac
  assert_eq "" "$(cat "$STUB_LOG")"
}

test_template_passes_empty_repo_set() {
  export STUB_EXEC_OUT=ok
  "$sbx_task" template --yes hub >/dev/null
  assert_log_has "env create $(targs hub-tpl) --env-arg repos= --env-arg base= --force $hub_file"
}

test_template_failed_status_cleans_up() {
  local rc=0 out
  export STUB_EXEC_OUT=$'failed\n?: name: x'
  out=$("$sbx_task" template --yes hub 2>&1) || rc=$?
  assert_eq 1 "$rc"
  case $out in *"?: name: x"*) ;; *) fail "output: $out" ;; esac
  case $out in *"template for hub failed"*) ;; *) fail "output: $out" ;; esac
  case $out in *"sbx-task run"*) fail "output advises run: $out" ;; esac
  assert_log_lacks "^template save"
  assert_log_has "env rm $(targs hub-tpl) --env-arg repos= --env-arg base= --force $hub_file"
  no_state
  [ ! -e "$SBX_STACK_STATE/templates/hub.yaml" ] || fail "overlay written"
}

test_non_hub_base_and_repos_args_untouched() {
  yq -i '.args.base = {"default": "main"} | .args.repos = {"default": "x"}' "$SBX_PROJECTS/demo/sbxenv.yaml"
  "$sbx_task" new --yes demo t1
  assert_log_has "env create $(targs t1) --force $SBX_PROJECTS/demo/sbxenv.yaml"
}

# shellcheck disable=SC2016
test_hub_project_without_env_refused() {
  local rc=0 err
  yq -i 'del(.env.TASK_BASE) | del(.env.TASK)' "$hub_file"
  err=$("$sbx_task" new --yes hub t1 2>&1) || rc=$?
  assert_eq 1 "$rc"
  case $err in *'  TASK_BASE: ${{ env.args.base }}'*) ;; *) fail "stderr: $err" ;; esac
  case $err in *'  TASK: ${{ env.args.task }}'*) ;; *) fail "stderr: $err" ;; esac
  case $err in *'TASK_REPOS'*) fail "stderr names a key that is there: $err" ;; esac
  assert_log_lacks "^env create"
  no_state
}

# A literal value would make --repos do nothing and the template save a disk with a clone.
# shellcheck disable=SC2016
test_hub_project_env_literal_refused() {
  local rc=0 err
  yq -i '.env.TASK_REPOS = "alpha"' "$hub_file"
  err=$("$sbx_task" new --yes hub t1 2>&1) || rc=$?
  assert_eq 1 "$rc"
  case $err in *'  TASK_REPOS: ${{ env.args.repos }}'*) ;; *) fail "stderr: $err" ;; esac
  case $err in *'TASK_BASE'*) fail "stderr names a line that is right: $err" ;; esac
  assert_log_lacks "^env create"
  no_state
}

test_ls_shows_repos() {
  export STUB_EXEC_OUT=ok
  "$sbx_task" new --yes --repos alpha,beta hub t1
  "$sbx_task" new --yes demo t2
  assert_eq "t1 hub t1 30000 alpha,beta
t2 demo t2 30010" "$("$sbx_task" ls)"
}

test_hub_new_set_passes_list() {
  export STUB_EXEC_OUT=ok
  yq -i '.args["set-both"] = {"default": "beta,alpha"}' "$hub_file"
  "$sbx_task" new --yes --set both hub t1
  assert_log_has "env create $(targs t1) --env-arg repos=beta,alpha --env-arg base= --force $hub_file"
  assert_eq "beta,alpha|" "$(record_of t1)"
  # shellcheck disable=SC1091
  assert_eq "both" "$(. "$SBX_STACK_STATE/tasks/t1.env" && echo "$SET")"
  assert_eq "t1 hub t1 30000 beta,alpha set=both" "$("$sbx_task" ls)"
}

test_hub_new_set_refusals() {
  yq -i '.args["set-one"] = {"default": "alpha"} | .args["set-bad"] = {"default": "alpha,gamma"}' "$hub_file"
  refused_new "no set review in the project file; its sets: one bad" --yes --set review hub t1
  refused_new "--set and --repos exclude each other" --yes --set one --repos alpha hub t1
  refused_new "bad set name: 'Review'" --yes --set Review hub t1
  refused_new "no repo gamma in the map" --yes --set bad hub t1
  refused_new "--set is for hub projects" --yes --set one demo t1
  yq -i 'del(.args["set-one"]) | del(.args["set-bad"])' "$hub_file"
  refused_new "no set one in the project file; it has no sets (sbx-project set hub)" --yes --set one hub t1
}

test_old_record_without_repos() {
  local rec=$SBX_STACK_STATE/tasks/t1.env
  "$sbx_task" new --yes demo t1
  grep -v -e '^REPOS=' -e '^BASE=' "$rec" >"$rec.tmp"
  mv "$rec.tmp" "$rec"
  assert_eq "t1 demo t1 30000" "$("$sbx_task" ls)"
  "$sbx_task" run t1
  assert_log_has "env run $(targs t1) $SBX_PROJECTS/demo/sbxenv.yaml"
}

# key1 and key2: lines of ssh-add -L, with a comment that holds an email address.
key1='ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIGtestkeyonetestkeyonetestkeyone owner-mail@example.com (ED25519)'
key2='ssh-rsa AAAAB3NzaC1yc2EAAAADAQABAAABAQCtestkeytwo owner-mail@example.com (RSA)'

# gitlab_project: the project "gl", which names sbx-kit-gitlab in SSH mode (hostKeys set).
gitlab_project() {
  mkdir -p "$SBX_PROJECTS/gl"
  printf 'check\n' >"$SBX_PROJECTS/gl/.sbx-instance"
  cat >"$SBX_PROJECTS/gl/sbxenv.yaml" <<'EOF'
schemaVersion: "1"
agent: claude
args:
  task: {required: true}
  branch: {required: true}
  portBase: {required: true}
kits:
  - source: git+https://github.com/abrose/sbx-kit-gitlab.git#ref=abc
    args:
      host: gitlab.example.com
      hostKeys: ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIGtestkeyonetestkeyonetestkeyone
EOF
}

# gitlab_https_project: the project "gl" in HTTPS mode: a placeholder, no hostKeys.
gitlab_https_project() {
  gitlab_project
  yq -i 'del(.kits[0].args.hostKeys) | .kits[0].args.placeholder = "sbx-cs-abcdefgh"' "$SBX_PROJECTS/gl/sbxenv.yaml"
}

reminder_head="sbx-task: gl uses sbx-kit-gitlab. The kit does not block approve or merge. Check each GitLab project:"

test_new_gitlab_refuses_without_key() {
  local rc=0 err
  gitlab_project
  export STUB_SSH_ADD_RC=1
  err=$("$sbx_task" new gl t1 2>&1) || rc=$?
  assert_eq 1 "$rc"
  assert_eq "the SSH agent for sbx holds no key: run sbx-agent load" "$err"
  assert_log_lacks "^env create"
  assert_eq "" "$(ls -A "$SBX_STACK_STATE/tasks" 2>/dev/null)"
}

test_new_gitlab_refuses_agent_down() {
  local rc=0 err
  gitlab_project
  export STUB_SSH_ADD_RC=2
  err=$("$sbx_task" new gl t1 2>&1) || rc=$?
  assert_eq 1 "$rc"
  assert_eq "the SSH agent for sbx is not running ($agent_sock): run sbx-agent install" "$err"
  assert_log_lacks "^env create"
}

test_new_gitlab_refuses_forwarding_off() {
  local rc=0 err
  gitlab_project
  printf 'ssh.agentForwardingEnabled false\nssh.agentSocketPath %s\n' "$agent_sock" >"$STUB_SETTINGS"
  export STUB_SSH_ADD_OUT=$key1
  err=$("$sbx_task" new gl t1 2>&1) || rc=$?
  assert_eq 1 "$rc"
  assert_eq "the sbx instance check does not forward an SSH agent, and gl needs one: the owner runs 'sbx-agent install' \
and the commands it prints" "$err"
  assert_log_lacks "^env create"
  assert_eq "" "$(cat "$STUB_SSH_ADD_LOG")"
}

test_new_gitlab_warns_two_keys() {
  local err
  gitlab_project
  export STUB_SSH_ADD_OUT="$key1"$'\n'"$key2"
  err=$("$sbx_task" new gl t1 2>&1)
  case $err in
    *"sbx-task: the SSH agent for sbx holds 2 keys, and the VM can sign with each; 'sbx-agent load' leaves one"*) ;;
    *) fail "stderr: $err" ;;
  esac
  assert_log_has "env create $(targs t1) $SBX_PROJECTS/gl/sbxenv.yaml"
}

test_new_gitlab_prints_reminder() {
  local err rc=0
  gitlab_project
  export STUB_SSH_ADD_OUT=$key1
  err=$("$sbx_task" new gl t1 2>&1)
  assert_eq "$reminder_head
  - the token user has the Developer role
  - the target branch is protected: \"Allowed to merge\" and \"Allowed to push\" are Maintainers (or No one), no force push
  - at least 1 approval is required, and \"Prevent approval by the author\" is on
  - secret CI variables are protected" "$err"
  assert_log_has "env create $(targs t1) $SBX_PROJECTS/gl/sbxenv.yaml"
  # The reminder comes before the create: it shows although the create fails.
  export STUB_CREATE_RC=1
  err=$("$sbx_task" new gl t2 2>&1) || rc=$?
  assert_eq 1 "$rc"
  case $err in "$reminder_head"*) ;; *) fail "stderr: $err" ;; esac
}

test_new_gitlab_https_skips_ssh_check() {
  local err
  gitlab_https_project
  export STUB_SSH_ADD_RC=2
  err=$("$sbx_task" new gl t1 2>&1)
  assert_eq "" "$(cat "$STUB_SSH_ADD_LOG")"
  case $err in "$reminder_head"*) ;; *) fail "stderr: $err" ;; esac
  assert_log_has "env create $(targs t1) $SBX_PROJECTS/gl/sbxenv.yaml"
}

test_new_gitlab_https_ssh_url_in_map_checks_agent() {
  local rc=0 err
  export STUB_EXEC_OUT=ok
  yq -i '.kits[1].args.map = "alpha=git@gitlab.example.com:g/r.git"
    | .kits += [{"source": "git+https://github.com/abrose/sbx-kit-gitlab.git",
      "args": {"host": "gitlab.example.com", "placeholder": "sbx-cs-abcdefgh"}}]' "$hub_file"
  export STUB_SSH_ADD_RC=1
  err=$("$sbx_task" new hub t1 2>&1) || rc=$?
  assert_eq 1 "$rc"
  assert_eq "the SSH agent for sbx holds no key: run sbx-agent load" "$err"
  assert_log_lacks "^env create"
}

test_new_gitlab_https_warns_bound_credential() {
  local err
  gitlab_https_project
  yq -i '.bindings.gitlab.apiKey.domains = ["gitlab.example.com"]' "$SBX_PROJECTS/gl/sbxenv.yaml"
  export STUB_SSH_ADD_RC=2
  err=$("$sbx_task" new gl t1 2>&1)
  case $err in
    *"sbx-task: gl sets placeholder and binds the kit credential gitlab: the Bearer header replaces git's HTTPS login; remove the binding"*) ;;
    *) fail "stderr: $err" ;;
  esac
}

test_new_gitlab_https_service_binding_warns() {
  local err
  gitlab_https_project
  yq -i '.kits[0].args.service = "gl-api" | .bindings.gitlab.apiKey.domains = ["x"]
    | .bindings.gl-api.apiKey.domains = ["gitlab.example.com"]' "$SBX_PROJECTS/gl/sbxenv.yaml"
  export STUB_SSH_ADD_RC=2
  err=$("$sbx_task" new gl t1 2>&1)
  case $err in *"binds the kit credential gl-api:"*) ;; *) fail "stderr: $err" ;; esac
}

test_new_gitlab_ssh_with_binding_does_not_warn() {
  local err
  gitlab_project
  yq -i '.bindings.gitlab.apiKey.domains = ["gitlab.example.com"]' "$SBX_PROJECTS/gl/sbxenv.yaml"
  export STUB_SSH_ADD_OUT=$key1
  err=$("$sbx_task" new gl t1 2>&1)
  case $err in *"binds the kit credential"*) fail "warning in SSH mode: $err" ;; esac
}

test_new_ssh_url_in_map_checks_agent() {
  local rc=0 err
  export STUB_EXEC_OUT=ok
  yq -i '.kits[1].args.map = "alpha=git@gitlab.example.com:group/alpha.git"' "$hub_file"
  export STUB_SSH_ADD_RC=1
  err=$("$sbx_task" new hub t1 2>&1) || rc=$?
  assert_eq 1 "$rc"
  assert_eq "the SSH agent for sbx holds no key: run sbx-agent load" "$err"
  assert_log_lacks "^env create"
  export STUB_SSH_ADD_OUT=$key1 STUB_SSH_ADD_RC=0
  err=$("$sbx_task" new hub t1 2>&1)
  case $err in *"uses sbx-kit-gitlab"*) fail "reminder without the gitlab kit: $err" ;; esac
  assert_log_has "env create $(targs t1) --env-arg repos=alpha --env-arg base= $hub_file"
}

test_new_https_only_skips_check() {
  export STUB_EXEC_OUT=ok
  export STUB_SSH_ADD_RC=2
  rm -f "$STUB_SETTINGS"
  "$sbx_task" new hub t1
  assert_eq "" "$(cat "$STUB_SSH_ADD_LOG")"
  assert_log_has "env create $(targs t1) --env-arg repos=alpha --env-arg base= $hub_file"
}

test_run_gitlab_refuses_without_key() {
  local rc=0 err
  gitlab_project
  export STUB_SSH_ADD_OUT=$key1
  "$sbx_task" new gl t1 2>/dev/null
  export STUB_SSH_ADD_RC=1
  : >"$STUB_LOG"
  err=$("$sbx_task" run t1 2>&1) || rc=$?
  assert_eq 1 "$rc"
  assert_eq "the SSH agent for sbx holds no key: run sbx-agent load" "$err"
  assert_log_lacks "^env run"
  export STUB_SSH_ADD_RC=0
  "$sbx_task" run t1 2>/dev/null
  assert_log_has "env run $(targs t1) $SBX_PROJECTS/gl/sbxenv.yaml"
}

test_run_hub_ssh_refusal_starts_no_sandbox() {
  local rc=0 err
  export STUB_EXEC_OUT=ok
  yq -i '.kits[1].args.map = "alpha=git@gitlab.example.com:group/alpha.git"' "$hub_file"
  export STUB_SSH_ADD_OUT=$key1
  "$sbx_task" new hub t1 2>/dev/null
  export STUB_SSH_ADD_RC=1 STUB_EXEC_OUT=
  : >"$STUB_LOG"
  err=$("$sbx_task" run t1 2>&1) || rc=$?
  assert_eq 1 "$rc"
  assert_eq "the SSH agent for sbx holds no key: run sbx-agent load" "$err"
  assert_log_lacks "^exec"
  assert_log_lacks "^stop"
  assert_log_lacks "^env run"
}

test_ssh_warns_when_instance_socket_differs() {
  local err other=$tmp/other.sock mine=$SBX_STACK_STATE/ssh-agent.sock
  gitlab_project
  printf 'ssh.agentForwardingEnabled true\nssh.agentSocketPath %s\n' "$other" >"$STUB_SETTINGS"
  export STUB_SSH_ADD_OUT=$key1
  err=$("$sbx_task" new gl t1 2>&1)
  case $err in
    *"sbx-task: the sbx instance check forwards $other, not the socket of sbx-agent ($mine);"*"sbx settings set ssh.agentSocketPath $mine"*) ;;
    *) fail "stderr: $err" ;;
  esac
  assert_log_has "env create $(targs t1) $SBX_PROJECTS/gl/sbxenv.yaml"
  assert_log_lacks "settings set"
}

test_ssh_empty_socket_setting_message() {
  local rc=0 err
  gitlab_project
  printf 'ssh.agentForwardingEnabled true\nssh.agentSocketPath \n' >"$STUB_SETTINGS"
  err=$("$sbx_task" new gl t1 2>&1) || rc=$?
  assert_eq 1 "$rc"
  assert_eq "the sbx instance check has no ssh.agentSocketPath set: the owner runs 'sbx-agent install' and the commands it prints" "$err"
}

test_ssh_ready_uses_instance_socket() {
  gitlab_project
  export STUB_SSH_ADD_OUT=$key1
  "$sbx_task" new gl t1 2>/dev/null
  assert_eq "SSH_AUTH_SOCK=$agent_sock -L" "$(cat "$STUB_SSH_ADD_LOG")"
}

test_output_hides_key_comment() {
  local out
  gitlab_project
  export STUB_SSH_ADD_OUT="$key1"$'\n'"$key2"
  out=$("$sbx_task" new gl t1 2>&1)
  case $out in *owner-mail*) fail "output shows the key comment: $out" ;; esac
  export STUB_SSH_ADD_RC=1
  out=$("$sbx_task" new gl t2 2>&1) || true
  case $out in *owner-mail*) fail "output shows the key comment: $out" ;; esac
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
