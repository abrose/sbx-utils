#!/usr/bin/env bash
set -euo pipefail

root=$(cd "$(dirname "$0")/.." && pwd)
sbx_agent=$root/bin/sbx-agent
orig_path=$PATH
label=io.github.abrose.sbx-agent

fail() {
  printf '  %s\n' "$*" >&2
  return 1
}

assert_eq() {
  [ "$1" = "$2" ] || fail "expected [$1], got [$2]"
}

assert_out_has() {
  grep -qF -- "$1" "$tmp/out" || fail "output lacks [$1]; it has: $(cat "$tmp/out")"
}

assert_out_lacks() {
  ! grep -qF -- "$1" "$tmp/out" || fail "output has [$1]: $(cat "$tmp/out")"
}

assert_launchctl_has() {
  grep -qxF -- "$1" "$STUB_LAUNCHCTL_LOG" || fail "launchctl log lacks [$1]; it has: $(cat "$STUB_LAUNCHCTL_LOG")"
}

# run_agent <args>: runs sbx-agent; sets rc, keeps stdout and stderr in $tmp/out.
run_agent() {
  rc=0
  "$sbx_agent" "$@" >"$tmp/out" 2>&1 || rc=$?
}

# keys_of_agent: the fingerprints that the test agent holds, one per line (nothing when it holds no key).
keys_of_agent() {
  { SSH_AUTH_SOCK=$sock /usr/bin/ssh-add -l || true; } | awk '/^[0-9]/ {print $2}'
}

fingerprint() {
  /usr/bin/ssh-keygen -lf "$1.pub" | awk '{print $2}'
}

# wait_agent: waits up to 5 s until an agent answers at $sock.
wait_agent() {
  local rc
  for _ in $(seq 50); do
    rc=0
    SSH_AUTH_SOCK=$sock /usr/bin/ssh-add -l >/dev/null 2>&1 || rc=$?
    [ "$rc" -eq 2 ] || return 0
    sleep 0.1
  done
  fail "no agent answers at $sock"
}

# start_agent: a real ssh-agent at $sock, a child of the test; cleanup kills it.
start_agent() {
  mkdir -p "$SBX_STACK_STATE"
  /usr/bin/ssh-agent -D -a "$sock" >/dev/null 2>&1 &
  pids+=("$!")
  wait_agent
}

# program_args: the ProgramArguments of the plist, joined with "|".
program_args() {
  plutil -extract ProgramArguments json -o - "$plist" | jq -r 'join("|")'
}

cleanup() {
  for pid in ${pids[@]+"${pids[@]}"}; do
    kill "$pid" 2>/dev/null || true
  done
  rm -rf "$tmp"
}

# A temp HOME and state under /tmp (a socket path has a limit of 104 bytes), the stubs of sbx and launchctl, and two
# test keys: a (with an email address as its comment) and b.
setup() {
  tmp=$(mktemp -d /tmp/sbx-agent.XXXXXX)
  pids=()
  trap cleanup EXIT
  export HOME=$tmp/home SBX_STACK_STATE=$tmp/state STUB_LOG=$tmp/sbx.log STUB_LAUNCHCTL_LOG=$tmp/launchctl.log
  export STUB_SETTINGS=$tmp/settings PATH=$root/tests/stub:$orig_path
  # No agent answers here: a call of sbx-agent that forgets its own socket reaches neither the owner's agent nor the
  # test agent.
  export SSH_AUTH_SOCK=$tmp/no-agent.sock
  unset STUB_LAUNCHCTL_PRINT_RC
  mkdir -p "$HOME" "$tmp/keys"
  : >"$STUB_LOG"
  : >"$STUB_LAUNCHCTL_LOG"
  sock=$SBX_STACK_STATE/ssh-agent.sock
  record=$SBX_STACK_STATE/ssh-agent.key
  plist=$HOME/Library/LaunchAgents/$label.plist
  uid=$(id -u)
  printf 'ssh.agentForwardingEnabled true\nssh.agentSocketPath %s\n' "$sock" >"$STUB_SETTINGS"
  /usr/bin/ssh-keygen -q -t ed25519 -N "" -C owner-mail@example.com -f "$tmp/keys/a"
  /usr/bin/ssh-keygen -q -t ed25519 -N "" -C second-key -f "$tmp/keys/b"
}

test_install_writes_plist_and_bootstraps() {
  run_agent install
  assert_eq 0 "$rc"
  assert_eq "$label" "$(plutil -extract Label raw -o - "$plist")"
  assert_eq true "$(plutil -extract RunAtLoad raw -o - "$plist")"
  assert_eq true "$(plutil -extract KeepAlive raw -o - "$plist")"
  # The socket reaches sh as $1, after the script.
  # shellcheck disable=SC2016
  assert_eq '/bin/sh|-c|rm -f "$1" && exec /usr/bin/ssh-agent -D -a "$1" -t 8h|sbx-agent|'"$sock" "$(program_args)"
  assert_launchctl_has "bootstrap gui/$uid $plist"
  assert_out_has "sbx settings set ssh.agentForwardingEnabled true"
  assert_out_has "sbx settings set ssh.agentSocketPath $sock"
  assert_out_has "sbx daemon restart"
  ! grep -q "settings set" "$STUB_LOG" || fail "sbx-agent ran sbx settings set"
  ! grep -q "daemon" "$STUB_LOG" || fail "sbx-agent ran sbx daemon"
}

# A stale socket file (the agent died with kill -9, or the Mac crashed) does not stop the job's command.
test_plist_command_starts_over_stale_socket() {
  local args=() a rc=0
  run_agent install
  assert_eq 0 "$rc"
  start_agent
  kill -9 "${pids[0]}"
  wait "${pids[0]}" 2>/dev/null || true
  [ -S "$sock" ] || fail "kill -9 left no stale socket"
  while IFS= read -r a; do
    args+=("$a")
  done < <(plutil -extract ProgramArguments json -o - "$plist" | jq -r '.[]')
  "${args[@]}" >"$tmp/job.log" 2>&1 &
  pids+=("$!")
  wait_agent
  SSH_AUTH_SOCK=$sock /usr/bin/ssh-add -l >/dev/null 2>&1 || rc=$?
  assert_eq 1 "$rc"
}

test_install_twice_boots_out_first() {
  export STUB_LAUNCHCTL_PRINT_RC=113
  run_agent install
  assert_eq 0 "$rc"
  export STUB_LAUNCHCTL_PRINT_RC=0
  run_agent install
  assert_eq 0 "$rc"
  assert_eq "bootstrap gui/$uid $plist
bootout gui/$uid/$label
bootstrap gui/$uid $plist" "$(grep -E '^(bootout|bootstrap) ' "$STUB_LAUNCHCTL_LOG")"
}

test_install_refuses_long_socket_path() {
  local base=$tmp/s pad
  # The socket is the state folder and "/ssh-agent.sock" (15 bytes): 104 bytes here.
  pad=$(printf 'x%.0s' $(seq $((104 - 15 - ${#base}))))
  export SBX_STACK_STATE=$base$pad
  assert_eq 104 "$(printf %s "$SBX_STACK_STATE/ssh-agent.sock" | wc -c | tr -d ' ')"
  run_agent install
  assert_eq 1 "$rc"
  assert_out_has 104
  [ ! -e "$plist" ] || fail "install wrote the plist"
  ! grep -q bootstrap "$STUB_LAUNCHCTL_LOG" || fail "install ran launchctl bootstrap"
  export SBX_STACK_STATE=${SBX_STACK_STATE%x}
  run_agent install
  assert_eq 0 "$rc"
}

test_uninstall_removes_job() {
  run_agent install
  : >"$STUB_LAUNCHCTL_LOG"
  run_agent uninstall
  assert_eq 0 "$rc"
  assert_launchctl_has "bootout gui/$uid/$label"
  [ ! -e "$plist" ] || fail "the plist is still there"
}

test_load_without_key_record_needs_path() {
  start_agent
  run_agent load
  assert_eq 1 "$rc"
  assert_out_has "usage: sbx-agent load <key file>"
}

test_load_keeps_exactly_one_key() {
  start_agent
  SSH_AUTH_SOCK=$sock /usr/bin/ssh-add -q "$tmp/keys/b"
  rc=0
  (cd "$tmp" && "$sbx_agent" load keys/a) >"$tmp/out" 2>&1 || rc=$?
  assert_eq 0 "$rc"
  assert_eq "$(fingerprint "$tmp/keys/a")" "$(keys_of_agent)"
  assert_eq "$tmp/keys/a" "$(cat "$record")"
  assert_out_has "1 key (ED25519)"
  assert_out_lacks owner-mail
}

test_load_uses_record() {
  start_agent
  run_agent load "$tmp/keys/a"
  assert_eq 0 "$rc"
  SSH_AUTH_SOCK=$sock /usr/bin/ssh-add -D >/dev/null 2>&1
  run_agent load
  assert_eq 0 "$rc"
  assert_eq "$(fingerprint "$tmp/keys/a")" "$(keys_of_agent)"
}

test_status_hides_comment() {
  start_agent
  run_agent load "$tmp/keys/a"
  run_agent status
  assert_out_has "1 key (ED25519)"
  assert_out_lacks owner-mail
}

# ssh-add prints a comment as it is: a newline in it must neither split the key in two nor show a part of it.
test_comment_with_newline() {
  /usr/bin/ssh-keygen -q -t ed25519 -N "" -C $'owner-mail@example.com\nx (RSA)' -f "$tmp/keys/c"
  start_agent
  run_agent load "$tmp/keys/c"
  assert_eq 0 "$rc"
  assert_out_has "1 key (ED25519)"
  assert_out_lacks owner-mail
  run_agent status
  assert_eq 0 "$rc"
  assert_out_has "1 key (ED25519)"
  assert_out_lacks owner-mail
  assert_out_lacks RSA
}

# A comment line shaped like a key line of an unknown type is no key, and no part of it shows.
test_comment_with_key_shaped_line() {
  local c=$'owner-mail@example.com\nssh-owner@mail.com AAAAC3NzaC1lZDI1NTE5AAAAIx\nssh-owner@mail.com AAAAB3x\nz (RSA)'
  /usr/bin/ssh-keygen -q -t ed25519 -N "" -C "$c" -f "$tmp/keys/c"
  start_agent
  run_agent load "$tmp/keys/c"
  assert_eq 0 "$rc"
  assert_out_has "1 key (ED25519)"
  assert_out_lacks owner-mail
  assert_out_lacks ssh-owner
  run_agent status
  assert_eq 0 "$rc"
  assert_out_has "1 key (ED25519)"
  assert_out_lacks owner-mail
  assert_out_lacks ssh-owner
  assert_out_lacks RSA
}

test_status_names_socket_mismatch() {
  start_agent
  run_agent load "$tmp/keys/a"
  printf 'ssh.agentForwardingEnabled true\nssh.agentSocketPath /tmp/old-scratch/agent.sock\n' >"$STUB_SETTINGS"
  run_agent status
  assert_eq 1 "$rc"
  assert_out_has "sbx settings set ssh.agentSocketPath $sock"
  assert_out_has "sbx daemon restart"
  assert_out_lacks "sbx settings set ssh.agentForwardingEnabled"
}

test_status_names_forwarding_off() {
  start_agent
  run_agent load "$tmp/keys/a"
  printf 'ssh.agentForwardingEnabled false\nssh.agentSocketPath %s\n' "$sock" >"$STUB_SETTINGS"
  run_agent status
  assert_eq 1 "$rc"
  assert_out_has "sbx settings set ssh.agentForwardingEnabled true"
  assert_out_lacks "sbx settings set ssh.agentSocketPath"
}

test_status_settings_unreadable() {
  start_agent
  run_agent load "$tmp/keys/a"
  : >"$STUB_SETTINGS"
  run_agent status
  assert_eq 1 "$rc"
  assert_out_has "cannot read the sbx settings"
}

test_status_job_not_loaded() {
  start_agent
  run_agent load "$tmp/keys/a"
  export STUB_LAUNCHCTL_PRINT_RC=113
  run_agent status
  assert_eq 1 "$rc"
  assert_out_has "run sbx-agent install"
}

test_status_warns_two_keys() {
  /usr/bin/ssh-keygen -q -t ecdsa -N "" -C second-key -f "$tmp/keys/d"
  start_agent
  SSH_AUTH_SOCK=$sock /usr/bin/ssh-add -q "$tmp/keys/a" "$tmp/keys/d"
  run_agent status
  assert_eq 1 "$rc"
  assert_out_has "2 keys (ED25519, ECDSA)"
  assert_out_has "sbx-agent load"
  assert_out_lacks owner-mail
  assert_out_lacks second-key
}

test_status_no_key() {
  start_agent
  run_agent status
  assert_eq 1 "$rc"
  assert_out_has "run sbx-agent load"
}

test_status_ready() {
  start_agent
  run_agent load "$tmp/keys/a"
  export STUB_LAUNCHCTL_PRINT_RC=0
  run_agent status
  assert_eq 0 "$rc"
  assert_launchctl_has "print gui/$uid/$label"
  ! grep -q "settings set" "$STUB_LOG" || fail "status ran sbx settings set"
}

test_clear_removes_keys() {
  local rc_l=0
  start_agent
  run_agent load "$tmp/keys/a"
  run_agent clear
  assert_eq 0 "$rc"
  SSH_AUTH_SOCK=$sock /usr/bin/ssh-add -l >/dev/null 2>&1 || rc_l=$?
  assert_eq 1 "$rc_l"
}

test_agent_not_running() {
  local msg="the SSH agent for sbx is not running ($sock): run sbx-agent install" cmd
  for cmd in "load $tmp/keys/a" status clear; do
    # shellcheck disable=SC2086
    run_agent $cmd
    assert_eq 1 "$rc"
    assert_out_has "$msg"
  done
  [ ! -e "$record" ] || fail "load wrote the record without an agent"
}

test_usage() {
  run_agent
  assert_eq 2 "$rc"
  assert_out_has "usage: sbx-agent"
  run_agent bogus
  assert_eq 2 "$rc"
  run_agent load a b
  assert_eq 2 "$rc"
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
    echo "PASS $t"
  else
    echo "FAIL $t"
    sed 's/^/  /' "$out"
  fi
done
rm -f "$out"
echo "$passed/$total passed"
[ "$passed" -eq "$total" ]
