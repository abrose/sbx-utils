# shellcheck shell=bash
# shellcheck disable=SC2154 # instance, psbx and die come from bin/sbx-task
# SSH helpers, sourced by bin/sbx-agent and bin/sbx-task. Never print a key comment (it often holds an email address)
# or a line of ssh-add as is: only the key count and the fixed names of the key types.

# key_summary: reads the lines of ssh-add -L and prints the key count, then the key types ("ED25519, RSA"). The
# comment ends a line as it is, newlines included, so only a line that starts with a known key type and a key blob
# counts, and only the fixed name of its type is printed: never a field of the line. A key of a type outside the list
# does not count.
key_summary() {
  awk '
    BEGIN {
      split("ssh-ed25519 ED25519 ssh-rsa RSA ssh-dss DSA ecdsa-sha2-nistp256 ECDSA ecdsa-sha2-nistp384 ECDSA " \
        "ecdsa-sha2-nistp521 ECDSA sk-ssh-ed25519@openssh.com ED25519-SK " \
        "sk-ecdsa-sha2-nistp256@openssh.com ECDSA-SK", a, " ")
      for (i = 1; i in a; i += 2) {
        name[a[i]] = a[i + 1]
        t = a[i]
        sub(/@openssh\.com$/, "", t)
        name[t "-cert-v01@openssh.com"] = a[i + 1] "-CERT"
      }
    }
    ($1 in name) && $2 ~ /^AAAA[A-Za-z0-9+\/=]+$/ {
      n++
      s = s (n > 1 ? ", " : "") name[$1]
    }
    END {print n + 0; print s}
  '
}

# names_gitlab <project file>: status 0 when the file names sbx-kit-gitlab (as guard_yes tests for sbx-kit-github).
names_gitlab() {
  grep -qF sbx-kit-gitlab "$1" || yq -r '.. | select(tag == "!!str")' "$1" | grep -qF sbx-kit-gitlab
}

# gitlab_arg_set <project file> <arg>: status 0 when an entry of .kits names sbx-kit-gitlab and sets args.<arg>.
gitlab_arg_set() {
  ARG=$2 yq -e '[.kits[] | select(tag == "!!map" and ((.source // "") | contains("sbx-kit-gitlab"))
    and (.args[strenv(ARG)] // "") != "")] | length > 0' "$1" >/dev/null 2>&1
}

# gitlab_ssh <project file>: status 0 for sbx-kit-gitlab in SSH mode (args.hostKeys set).
gitlab_ssh() { gitlab_arg_set "$1" hostKeys; }

# gitlab_https <project file>: status 0 for sbx-kit-gitlab in HTTPS mode (args.placeholder set).
gitlab_https() { gitlab_arg_set "$1" placeholder; }

# gitlab_https_bound <project file>: prints the service of each entry of sbx-kit-gitlab that sets args.placeholder
# (HTTPS mode) while the file binds its kit credential (args.service, default gitlab). Status 0 when there is one.
gitlab_https_bound() {
  yq -e '(.bindings // {}) as $b | [.kits[] | select(tag == "!!map" and ((.source // "") | contains("sbx-kit-gitlab"))
    and (.args.placeholder // "") != "") | .args.service // "gitlab" | select(. as $s | $b | has($s))]
    | select(length > 0) | .[]' "$1" 2>/dev/null
}

# needs_ssh <project file> <map>: status 0 when the project needs SSH: sbx-kit-gitlab in SSH mode, or an entry of the
# repo map (name=url[,name=url...]) has an ssh:// URL or a <user>@<host>: URL.
needs_ssh() {
  gitlab_ssh "$1" || grep -Eq '(^|,)[^=,]*=(ssh://|[^/:@,=]+@[^/:@,=]+:)' <<<"$2"
}

# ssh_ready <project>: the project needs SSH. Reads the settings of the instance (the instance name is in $instance, from instance_here),
# then asks the agent at its socket. Dies with the fix when the instance does not forward an agent, when no agent
# answers, or when it holds no key; warns when it holds more than one.
ssh_ready() {
  local fwd sock out rc=0 n
  fwd=$(psbx "$1" settings get ssh.agentForwardingEnabled 2>/dev/null) || fwd=
  sock=$(psbx "$1" settings get ssh.agentSocketPath 2>/dev/null) || sock=
  [ "$fwd" = true ] ||
    die "the sbx instance $instance does not forward an SSH agent, and $1 needs one: the owner runs" \
      "'sbx-agent install' and the commands it prints"
  [ -n "$sock" ] ||
    die "the sbx instance $instance has no ssh.agentSocketPath set: the owner runs 'sbx-agent install'" \
      "and the commands it prints"
  out=$(SSH_AUTH_SOCK=$sock ssh-add -L 2>/dev/null) || rc=$?
  [ "$rc" -le 1 ] || die "the SSH agent for sbx is not running ($sock): run sbx-agent install"
  [ "$rc" -eq 0 ] && { read -r n && read -r _; } < <(key_summary <<<"$out") && [ "$n" -gt 0 ] ||
    die "the SSH agent for sbx holds no key: run sbx-agent load"
  [ "$sock" = "$(agent_socket)" ] ||
    echo "sbx-task: the sbx instance $instance forwards $sock, not the socket of sbx-agent ($(agent_socket)); the VM can" \
      "sign with every key in that agent: the owner runs 'sbx settings set ssh.agentSocketPath $(agent_socket)'" >&2
  [ "$n" -le 1 ] ||
    echo "sbx-task: the SSH agent for sbx holds $n keys, and the VM can sign with each; 'sbx-agent load' leaves one" >&2
}

# gitlab_reminder <project file>: prints the checklist of the GitLab settings when the file names sbx-kit-gitlab. The
# project is $PROJECT.
gitlab_reminder() {
  names_gitlab "$1" || return 0
  cat >&2 <<EOF
sbx-task: $PROJECT uses sbx-kit-gitlab. The kit does not block approve or merge. Check each GitLab project:
  - the token user has the Developer role
  - the target branch is protected: "Allowed to merge" and "Allowed to push" are Maintainers (or No one), no force push
  - at least 1 approval is required, and "Prevent approval by the author" is on
  - secret CI variables are protected
EOF
}
