#!/usr/bin/env bash
set -euo pipefail

root=$(cd "$(dirname "$0")/.." && pwd)
# shellcheck source-path=SCRIPTDIR source=../lib/hub.sh
. "$root/lib/hub.sh"

fail() {
  printf '  %s\n' "$*" >&2
  return 1
}

assert_eq() {
  [ "$1" = "$2" ] || fail "expected [$1], got [$2]"
}

# assert_has <text> <part>
assert_has() {
  case $1 in *"$2"*) ;; *) fail "expected [$2] in [$1]" ;; esac
}

git_q() {
  git -c user.name=t -c user.email=t@example.com -c init.defaultBranch=main "$@" >/dev/null 2>&1
}

# fake_token: a GitHub token shape with a random body, built at run time, so no file of the repo holds a secret.
fake_token() {
  local body
  body=$(head -c 2000 /dev/urandom | LC_ALL=C tr -dc 'A-Za-z0-9' | cut -c1-36)
  printf '%s_%s' ghp "$body"
}

setup() {
  tmp=$(mktemp -d)
  trap 'rm -rf "$tmp"' EXIT
}

# project <yaml>: writes the project file $tmp/p.yaml.
project() {
  printf '%s\n' "$1" >"$tmp/p.yaml"
}

# hub_repo: a hub at $tmp/hub with one commit.
hub_repo() {
  hub=$tmp/hub
  git_q init "$hub"
  printf 'context\n' >"$hub/CLAUDE.md"
  git_q -C "$hub" add .
  git_q -C "$hub" commit -m init
}

# refused <expected part> <command...>: the command returns 1 and its stderr holds the part.
refused() {
  local want=$1 rc=0 err
  shift
  err=$("$@" 2>&1) || rc=$?
  assert_eq 1 "$rc"
  assert_has "$err" "$want"
}

test_map_found_and_absent() {
  local rc
  project $'kits:\n  - docker.io/docker/sbx-kit-claude:latest
  - source: git+https://github.com/abrose/sbx-kit-repos.git#ref=abc\n    args:\n      map: "alpha=https://h/a.git"'
  assert_eq "alpha=https://h/a.git" "$(hub_map "$tmp/p.yaml")"
  project $'kits:\n  - ../sbx-kit-repos'
  assert_eq "" "$(hub_map "$tmp/p.yaml")"
  project $'kits:\n  - source: ../sbx-kit-repos'
  assert_eq "" "$(hub_map "$tmp/p.yaml")"
  for body in $'kits:\n  - docker.io/docker/sbx-kit-claude:latest' 'agent: sbx-kit-claude'; do
    project "$body"
    rc=0
    hub_map "$tmp/p.yaml" >/dev/null || rc=$?
    assert_eq 3 "$rc"
  done
  project $'kits:\n  - source: ../sbx-kit-repos\n    args: {map: 12}'
  refused "write the map as a plain string" hub_map "$tmp/p.yaml"
  project $'kits:\n  - ../sbx-kit-repos\n  - source: ../sbx-kit-repos'
  refused "2 kits entries name sbx-kit-repos" hub_map "$tmp/p.yaml"
  printf 'kits: [unclosed\n' >"$tmp/p.yaml"
  refused "cannot read project file" hub_map "$tmp/p.yaml"
}

test_map_urls() {
  local m entry want
  for m in "" \
    "sample-node=https://github.com/quillmart/sample-node.git" \
    "a=https://git.example.com:8443/group/sub/a.git" \
    "a=https://h/a,b=https://h/b" \
    "a.b_c-1=https://h/a" \
    "a=ssh://h/g/a.git" \
    "a=ssh://git@h:22/g/a.git" \
    "a=git@h:g/a.git"; do
    hub_check_map "$m" || fail "refused: [$m]"
  done
  # Each row: the map, then a part of the refusal.
  while IFS='|' read -r entry want; do
    refused "$want" hub_check_map "$entry"
  done <<'EOF'
a=https://user:pw@h/a.git|holds a user or password
a=https://user@h/a.git|holds a user or password
a=http://h/a.git|is not https://<host>/<path>
a=git://h/a.git|is not https://<host>/<path>
a=file:///srv/a.git|is not https://<host>/<path>
a=/srv/a.git|is not https://<host>/<path>
a=../a.git|is not https://<host>/<path>
a=ext::sh|uses a remote helper
a=git::https://h/a.git|uses a remote helper
a=https://h|is not https://<host>/<path>
a=https://-h/a|is not https://<host>/<path>
a=git@-oProxy:a|is not https://<host>/<path>
a=ssh://-oProxy/a|is not https://<host>/<path>
a=https://h/a b|is not https://<host>/<path>
a=|is not https://<host>/<path>
a|entry 1 of the map has no '='
a=https://h/a,b|entry 2 of the map has no '='
=https://h/a|entry 1 of the map has a bad repo name
-a=https://h/a|entry 1 of the map has a bad repo name
a=https://h/a,a.git=https://h/a|entry 2 of the map has a bad repo name
a=https://h/a,|the repo map has an empty entry
a=https://h/a,a=https://h/b|the repo a appears twice in the map
EOF
}

test_map_refusal_hides_the_url() {
  local err pw m
  pw=s3c$((RANDOM + 1000))r3t
  # A well-formed entry, a URL pasted without name=, and a URL with a query whose = makes a bad name.
  for m in "a=https://user:$pw@h/a.git" "https://user:$pw@github.com/quillmart/api.git" \
    "https://user:$pw@github.com/x?a=b"; do
    err=$(hub_check_map "$m" 2>&1) && fail "the map passes: entry with a password"
    case $err in *"$pw"*) fail "the refusal prints the URL: $err" ;; esac
  done
  refused "entry 1 of the map has no '='" hub_check_map "https://user:$pw@github.com/quillmart/api.git"
  refused "entry 1 of the map has a bad repo name" hub_check_map "https://user:$pw@github.com/x?a=b"
}

test_set_unknown_duplicate_bad_name() {
  local map="alpha=https://h/a,beta=https://h/b" entry want
  hub_check_set "$map" "" || fail "the empty set is refused"
  hub_check_set "$map" "alpha" || fail "alpha is refused"
  hub_check_set "$map" "beta,alpha" || fail "beta,alpha is refused"
  hub_check_set "" "" || fail "the empty set of an empty map is refused"
  while IFS='|' read -r entry want; do
    refused "$want" hub_check_set "$map" "$entry"
  done <<'EOF'
gamma|no repo gamma in the map
alpha,alpha|the repo alpha appears twice in the set
alpha,|the repo set has an empty entry
-a|bad repo name in the set: '-a'
alpha.git|bad repo name in the set: 'alpha.git'
al pha|bad repo name in the set: 'al pha'
EOF
  refused "no repo alpha in the map" hub_check_set "" "alpha"
}

test_hub_clean_untracked_ignored_stash() {
  hub_repo
  hub_check "$hub" || fail "a clean hub is refused"
  touch "$hub/new-file"
  refused "has files that git does not track" hub_check "$hub"
  rm "$hub/new-file"
  printf '*.log\n' >"$hub/.gitignore"
  git_q -C "$hub" add .gitignore
  git_q -C "$hub" commit -m ignore
  hub_check "$hub" || fail "a hub with a tracked .gitignore is refused"
  touch "$hub/build.log"
  refused "has files that git does not track" hub_check "$hub"
  rm "$hub/build.log"
  printf 'more\n' >>"$hub/CLAUDE.md"
  refused "has files that git does not track" hub_check "$hub"
  git_q -C "$hub" stash push
  refused "has a stash" hub_check "$hub"
}

test_hub_untracked_hidden_by_config() {
  hub_repo
  git -C "$hub" config status.showUntrackedFiles no
  git -C "$hub" config core.untrackedCache true
  touch "$hub/.env"
  refused "has files that git does not track" hub_check "$hub"
}

test_hub_index_bits_refused() {
  local err
  hub_repo
  git -C "$hub" update-index --assume-unchanged CLAUDE.md
  err=$(hub_check "$hub" 2>&1) && fail "a hub with an assume-unchanged file passes"
  assert_has "$err" "has files with the assume-unchanged or skip-worktree bit"
  assert_has "$err" "  CLAUDE.md"
  git -C "$hub" update-index --no-assume-unchanged CLAUDE.md
  git -C "$hub" update-index --skip-worktree CLAUDE.md
  printf 'more\n' >>"$hub/CLAUDE.md"
  refused "has files with the assume-unchanged or skip-worktree bit" hub_check "$hub"
}

test_hub_config_credentials() {
  local key val want
  hub_repo
  git -C "$hub" config credential.helper osxkeychain
  git -C "$hub" config credential.https://h.username bob
  git -C "$hub" config url.https://h/.insteadOf git@h:
  hub_check "$hub" || fail "a plain config is refused"
  # Each row: the key, its value, then a part of the refusal.
  while IFS='|' read -r key val want; do
    git -C "$hub" config "$key" "$val"
    refused "$want" hub_check "$hub"
    git -C "$hub" config --unset-all "$key"
  done <<'EOF'
http.extraHeader|Authorization: Bearer x|has an http extraHeader in .git/config (http.extraheader)
http.https://h/.extraHeader|Authorization: Bearer x|has an http extraHeader in .git/config (http.*.extraheader)
url.https://user:pw@h/.insteadOf|https://h/|has a URL rewrite with a user or password in .git/config (url.*.insteadof)
url.https://h2/.pushInsteadOf|https://user@h/|a URL rewrite with a user or password in .git/config (url.*.pushinsteadof)
credential.helper|store|has a store credential helper in .git/config (credential.helper)
credential.https://h.helper|store --file /srv/creds|has a store credential helper in .git/config (credential.*.helper)
credential.helper|!f() { echo password=x; }; f|has an inline credential helper in .git/config (credential.helper)
credential.https://u:p@h.helper|osxkeychain|credential URL with a user or password in .git/config (credential.*.helper)
include.path|/srv/other.gitconfig|has an include of another config file in .git/config (include.path)
includeIf.gitdir:/srv/.path|/srv/other.gitconfig|has an include of another config file in .git/config (includeif.*.path)
http.proxy|http://user:pw@proxy:8080|has a URL with a user or password in .git/config (http.proxy)
http.proxy|user:pw@proxy:8080|has a URL with a user or password in .git/config (http.proxy)
http.https://h/.proxy|http://user:pw@proxy:8080|has a URL with a user or password in .git/config (http.*.proxy)
remote.origin.proxy|http://user:pw@proxy:8080|has a remote URL with a user or password in .git/config (remote.*.proxy)
lfs.url|https://user:pw@h/lfs|has a URL with a user or password in .git/config (lfs.url)
lfs.https://user:pw@h/.access|basic|has a URL with a user or password in .git/config (lfs.*.access)
extensions.worktreeConfig|true|has per-worktree config (its config.worktree escapes the checks)
filter.lfs.clean|git-lfs clean -- %f|has a filter program, which git status would run in .git/config (filter.*.clean)
filter.lfs.smudge|git-lfs smudge -- %f|has a filter program, which git status would run in .git/config (filter.*.smudge)
filter.lfs.process|git-lfs filter-process|has a filter program, which git status would run in .git/config (filter.*.process)
EOF
  git -C "$hub" config credential.https://h.username "$(fake_token)"
  refused "gitleaks finds a secret in the .git folder of the hub" hub_check "$hub"
  refused "  .git/config (" hub_check "$hub"
}

test_hub_config_refusal_hides_userinfo() {
  local err
  hub_repo
  git -C "$hub" config url.https://user:s3cr3t@h/.insteadOf https://h/
  err=$(hub_check "$hub" 2>&1) || true
  case $err in *s3cr3t*) fail "the refusal prints the userinfo: $err" ;; esac
  git -C "$hub" config --unset-all url.https://user:s3cr3t@h/.insteadOf
  git -C "$hub" config 'http.https://h/x?private_token=s3cr3t.extraHeader' 'X-A: b'
  err=$(hub_check "$hub" 2>&1) || true
  assert_has "$err" "(http.*.extraheader)"
  case $err in *s3cr3t*) fail "the refusal prints the subsection: $err" ;; esac
}

test_hub_config_unreadable_refuses() {
  mkdir "$tmp/plain"
  refused "cannot read the .git/config of the hub $tmp/plain" hub_config_check hub "$tmp/plain"
}

test_hub_secret_hidden_by_attributes() {
  hub_repo
  printf 'token = "%s"\n' "$(fake_token)" >"$hub/conf.txt"
  printf '* -diff\n' >"$hub/.gitattributes"
  git_q -C "$hub" add .
  git_q -C "$hub" commit -m add
  refused "gitleaks finds a secret in the hub $hub" hub_check "$hub"
  git_q -C "$hub" rm .gitattributes
  git_q -C "$hub" commit -m attrs
  printf '* binary\n' >"$hub/.git/info/attributes"
  refused "gitleaks finds a secret in the hub $hub" hub_check "$hub"
  printf '* diff=hide\n' >"$hub/.git/info/attributes"
  git -C "$hub" config diff.hide.textconv true
  refused "gitleaks finds a secret in the hub $hub" hub_check "$hub"
}

test_hub_secret_only_in_reflog() {
  hub_repo
  printf 'token = "%s"\n' "$(fake_token)" >"$hub/conf.txt"
  git_q -C "$hub" add conf.txt
  git_q -C "$hub" commit -m add
  git_q -C "$hub" reset --hard HEAD~1
  refused "gitleaks finds a secret in the hub $hub" hub_check "$hub"
}

# secret_in_history: a hub whose history holds a fake token in conf.txt, deleted in a later commit.
secret_in_history() {
  hub_repo
  printf 'token = "%s"\n' "$(fake_token)" >"$hub/conf.txt"
  git_q -C "$hub" add conf.txt
  git_q -C "$hub" commit -m add
  git_q -C "$hub" rm conf.txt
  git_q -C "$hub" commit -m del
}

# gitleaks git reads a .gitleaksignore at the top of the repo it scans, so one in .git must not reach the history copy.
test_hub_secret_hidden_by_gitleaksignore_in_git_folder() {
  secret_in_history
  gitleaks git "$hub" --no-banner --redact --report-format json --report-path "$tmp/r.json" >/dev/null 2>&1 || :
  jq -r '.[].Fingerprint' "$tmp/r.json" >"$hub/.git/.gitleaksignore"
  [ -s "$hub/.git/.gitleaksignore" ] || fail "no fingerprint to ignore"
  refused "gitleaks finds a secret in the hub $hub" hub_check "$hub"
  # Also when the caller has dotglob on, so a glob of .git lists the dot files.
  shopt -s dotglob
  refused "gitleaks finds a secret in the hub $hub" hub_check "$hub"
}

test_hub_secret_hidden_by_color() {
  secret_in_history
  git -C "$hub" config color.ui always
  refused "gitleaks finds a secret in the hub $hub" hub_check "$hub"
  git -C "$hub" config --unset color.ui
  git -C "$hub" config color.diff always
  refused "gitleaks finds a secret in the hub $hub" hub_check "$hub"
  git -C "$hub" config --unset color.diff
  printf '[color]\n\tui = always\n\tdiff = always\n' >"$tmp/global"
  GIT_CONFIG_GLOBAL=$tmp/global refused "gitleaks finds a secret in the hub $hub" hub_check "$hub"
}

test_hub_submodule_refused() {
  local head
  hub_repo
  head=$(git -C "$hub" rev-parse HEAD)
  git -C "$hub" update-index --add --cacheinfo "160000,$head,sub"
  git_q -C "$hub" commit -m gitlink
  refused "has a submodule" hub_check "$hub"
  rm -rf "$hub"
  hub_repo
  printf '[submodule "sub"]\n\tpath = sub\n\turl = https://h/sub.git\n\tignore = all\n' >"$hub/.gitmodules"
  git_q -C "$hub" add .gitmodules
  git_q -C "$hub" commit -m modules
  refused "has a submodule" hub_check "$hub"
  rm -rf "$hub"
  hub_repo
  mkdir -p "$hub/.git/modules/sub"
  refused "has a submodule" hub_check "$hub"
}

test_hub_linked_worktree_refused() {
  hub_repo
  git_q -C "$hub" worktree add "$tmp/wt"
  refused "is not a plain folder" hub_check "$tmp/wt"
}

test_hub_secret_in_git_folder() {
  local err
  hub_repo
  printf 'token = "%s"\n' "$(fake_token)" >"$hub/.git/info/notes.txt"
  printf 'info/notes.txt:github-pat:1\n' >"$hub/.git/.gitleaksignore"
  err=$(hub_check "$hub" 2>&1) && fail "a hub with a secret in .git passes"
  assert_has "$err" "gitleaks finds a secret in the .git folder of the hub $hub"
  assert_has "$err" "  .git/info/notes.txt ("
  case $err in *dotgit*) fail "the refusal names the temp copy: $err" ;; esac
}

# secret_behind_filter: a clean hub whose secret.txt holds a fake token behind a clean filter, so git status would call
# the file clean.
secret_behind_filter() {
  hub_repo
  git -C "$hub" config filter.rev.clean rev
  git -C "$hub" config filter.rev.smudge rev
  printf 'secret.txt filter=rev\n' >"$hub/.gitattributes"
  printf 'token = "%s"\n' "$(fake_token)" >"$hub/secret.txt"
  git_q -C "$hub" add .gitattributes secret.txt
  git_q -C "$hub" commit -m filtered
}

test_hub_secret_behind_clean_filter() {
  secret_behind_filter
  refused "has a filter program, which git status would run in .git/config (filter.*.clean)" hub_check "$hub"
}

# No filter program of the hub's config or of the owner's global config runs during the check.
test_hub_filter_never_runs() {
  hub_repo
  printf 'f filter=x\n' >"$hub/.gitattributes"
  printf 'data\n' >"$hub/f"
  git_q -C "$hub" add .gitattributes f
  git_q -C "$hub" commit -m f
  git -C "$hub" config filter.x.clean "touch $tmp/local-ran; cat"
  touch -t 202001010000 "$hub/f"
  refused "has a filter program, which git status would run" hub_check "$hub"
  [ ! -e "$tmp/local-ran" ] || fail "the filter program of the hub ran"
  git -C "$hub" config --unset filter.x.clean
  printf '[filter "x"]\n\tclean = touch %s/global-ran; cat\n' "$tmp" >"$tmp/global"
  touch -t 202101010000 "$hub/f"
  GIT_CONFIG_GLOBAL=$tmp/global hub_check "$hub" || fail "a hub with a global filter is refused"
  [ ! -e "$tmp/global-ran" ] || fail "the global filter program ran"
}

# No hook of the hub runs during the check: git status writes the index when the stat data of a tracked file changed,
# and each index write runs the post-index-change hook, from .git/hooks or from a local core.hooksPath.
test_hub_hook_never_runs() {
  hub_repo
  printf '#!/bin/sh\ntouch %s/hooks-ran\n' "$tmp" >"$hub/.git/hooks/post-index-change"
  chmod +x "$hub/.git/hooks/post-index-change"
  touch -t 202001010000 "$hub/CLAUDE.md"
  hub_check "$hub" || fail "a hub with a hook in .git/hooks is refused"
  [ ! -e "$tmp/hooks-ran" ] || fail "the post-index-change hook in .git/hooks ran"
  rm "$hub/.git/hooks/post-index-change"
  mkdir "$tmp/hooks"
  printf '#!/bin/sh\ntouch %s/path-ran\n' "$tmp" >"$tmp/hooks/post-index-change"
  chmod +x "$tmp/hooks/post-index-change"
  git -C "$hub" config core.hooksPath "$tmp/hooks"
  touch -t 202101010000 "$hub/CLAUDE.md"
  hub_check "$hub" || fail "a hub with a local core.hooksPath is refused"
  [ ! -e "$tmp/path-ran" ] || fail "the post-index-change hook under core.hooksPath ran"
}

# secret_in_work_tree_only: a clean hub whose secret.txt holds a fake token while its commit holds the line reversed
# (a clean filter given to git add on its command line only). The file keeps the size and the old mtime that the index
# holds, so git status trusts its stat data and calls it clean, and only the work tree scan sees the token.
secret_in_work_tree_only() {
  hub_repo
  printf 'secret.txt filter=rev\n' >"$hub/.gitattributes"
  printf 'token = "%s"\n' "$(fake_token)" >"$hub/secret.txt"
  touch -t 202001010000 "$hub/secret.txt"
  git_q -C "$hub" -c filter.rev.clean=rev add .gitattributes secret.txt
  git_q -C "$hub" commit -m filtered
}

test_hub_secret_in_work_tree_only() {
  local err
  secret_in_work_tree_only
  err=$(hub_check "$hub" 2>&1) && fail "a secret in the work tree only passes"
  assert_has "$err" "gitleaks finds a secret in a file of the hub $hub"
  assert_has "$err" "  secret.txt ("
}

test_hub_trailing_slash_names_file_in_hub() {
  local err
  secret_in_work_tree_only
  err=$(hub_check "$hub/" 2>&1) && fail "a secret in the work tree only passes"
  assert_has "$err" "  secret.txt ("
  case $err in *"$hub/secret.txt"* | *"$hub//secret.txt"*) fail "the refusal prints the full path: $err" ;; esac
}

test_hub_secret_hidden_by_replace_ref() {
  secret_in_history
  git -C "$hub" replace "$(git -C "$hub" rev-parse HEAD~1)" "$(git -C "$hub" rev-parse HEAD~2)"
  refused "gitleaks finds a secret in the hub $hub" hub_check "$hub"
}

test_hub_secret_in_objects_folder() {
  local err
  hub_repo
  printf 'token = "%s"\n' "$(fake_token)" >"$hub/.git/objects/notes.txt"
  err=$(hub_check "$hub" 2>&1) && fail "a hub with a secret in .git/objects passes"
  assert_has "$err" "gitleaks finds a secret in the .git folder of the hub $hub"
  assert_has "$err" "  .git/objects/notes.txt ("
}

# outside_link <path in .git>: moves that path of the hub's .git to $tmp/outside and puts a link to it in its place.
outside_link() {
  local to=$tmp/outside/${1//\//_}
  mkdir -p "$tmp/outside"
  mv "$hub/.git/$1" "$to"
  ln -s "$to" "$hub/.git/$1"
}

# outside_files: each file under $tmp/outside with its checksum, so a test sees a file that a check deleted or changed.
outside_files() {
  find "$tmp/outside" -type f -exec cksum {} + | sort
}

# A folder of .git/objects can be a link to a folder outside the hub. git reads the objects through it and so does
# the history scan, so the hub passes. The check copies the link as a link and deletes nothing behind it.
test_hub_linked_object_folders_left_alone() {
  local blob before
  hub_repo
  git_q -C "$hub" gc
  printf 'more\n' >>"$hub/CLAUDE.md"
  git_q -C "$hub" commit -am more
  blob=$(git -C "$hub" rev-parse HEAD:CLAUDE.md)
  outside_link objects/pack
  outside_link "objects/${blob:0:2}"
  before=$(outside_files)
  assert_has "$before" "objects_pack/pack-"
  assert_has "$before" "objects_${blob:0:2}/${blob:2}"
  hub_check "$hub" || fail "a clean hub with linked object folders is refused"
  assert_eq "$before" "$(outside_files)"
}

# .git/info and .git/config can be links to a folder and a file outside the hub. The history copy leaves both out
# (it writes a config of its own), so it neither deletes info/attributes behind the link nor writes into the config.
test_hub_linked_info_and_config_left_alone() {
  local before
  hub_repo
  mkdir -p "$hub/.git/info"
  printf '*.bin binary\n' >"$hub/.git/info/attributes"
  outside_link info
  outside_link config
  before=$(outside_files)
  assert_has "$before" "info/attributes"
  hub_check "$hub" || fail "a clean hub with a linked info folder and config is refused"
  assert_eq "$before" "$(outside_files)"
}

test_hub_unreadable_object_refuses() {
  local blob
  hub_repo
  blob=$(git -C "$hub" rev-parse HEAD:CLAUDE.md)
  rm -f "$hub/.git/objects/${blob:0:2}/${blob:2}"
  refused "gitleaks could not scan the hub" hub_check "$hub"
}

test_hub_stash_advice_fresh_hub() {
  hub_repo
  printf 'more\n' >>"$hub/CLAUDE.md"
  git_q -C "$hub" stash push
  refused "start a fresh hub" hub_check "$hub"
}

test_hub_not_a_repo_or_inside_one() {
  mkdir "$tmp/plain"
  refused "is not a git repo" hub_check "$tmp/plain"
  refused "is not a git repo" hub_check "$tmp/missing"
  hub_repo
  mkdir "$hub/sub"
  touch "$hub/sub/f"
  git_q -C "$hub" add sub
  git_q -C "$hub" commit -m sub
  refused "is inside the git repo" hub_check "$hub/sub"
}

test_hub_userinfo_remote() {
  hub_repo
  git -C "$hub" remote add origin https://h/hub.git
  git -C "$hub" remote add mirror ssh://git@h/hub.git
  hub_check "$hub" || fail "plain remotes are refused"
  git -C "$hub" remote set-url origin https://user:pw@h/hub.git
  refused "has a remote URL with a user or password in .git/config (remote.*.url)" hub_check "$hub"
  git -C "$hub" remote set-url origin https://h/hub.git
  git -C "$hub" remote set-url --push origin https://user@h/hub.git
  refused "has a remote URL with a user or password in .git/config (remote.*.pushurl)" hub_check "$hub"
  git -C "$hub" config --unset remote.origin.pushurl
  git -C "$hub" remote set-url mirror ssh://git:pw@h/hub.git
  refused "has a remote URL with a user or password in .git/config (remote.*.url)" hub_check "$hub"
}

test_hub_secret_in_history() {
  local token err
  hub_repo
  token=$(fake_token)
  printf 'token = "%s"\n' "$token" >"$hub/conf.txt"
  git_q -C "$hub" add conf.txt
  git_q -C "$hub" commit -m add
  git_q -C "$hub" rm conf.txt
  git_q -C "$hub" commit -m del
  err=$(hub_check "$hub" 2>&1) && fail "a hub with a secret in its history passes"
  assert_has "$err" "gitleaks finds a secret in the hub $hub"
  assert_has "$err" "conf.txt"
  case $err in *"$token"*) fail "the refusal prints the secret" ;; esac
}

test_hub_gitleaksignore_refused() {
  hub_repo
  touch "$hub/.gitleaksignore"
  git_q -C "$hub" add .gitleaksignore
  git_q -C "$hub" commit -m ignore
  refused "has a .gitleaksignore" hub_check "$hub"
}

test_hub_secret_in_stash_ref() {
  local err
  hub_repo
  printf 'token = "%s"\n' "$(fake_token)" >"$hub/conf.txt"
  git_q -C "$hub" stash push -u
  err=$(hub_check "$hub" 2>&1) && fail "a hub with a stash passes"
  assert_has "$err" "has a stash"
  case $err in *gitleaks*) fail "the stash rule did not refuse first: $err" ;; esac
}

test_hub_empty_repo_ok() {
  git_q init "$tmp/empty"
  hub_check "$tmp/empty" || fail "an empty hub is refused"
}

test_hub_scan_failure_refuses() {
  hub_repo
  mkdir "$tmp/bin"
  printf '#!/bin/sh\nexit 2\n' >"$tmp/bin/gitleaks"
  chmod +x "$tmp/bin/gitleaks"
  PATH=$tmp/bin:$PATH refused "gitleaks could not scan the hub" hub_check "$hub"
}

# one_repo: a repo at $tmp/repo with one tracked file, and a .gitignore for .env and node_modules.
one_repo() {
  repo=$tmp/repo
  git_q init "$repo"
  printf '.env*\nnode_modules/\n' >"$repo/.gitignore"
  printf 'code\n' >"$repo/main.txt"
  git_q -C "$repo" add .
  git_q -C "$repo" commit -m init
}

test_scan_untracked_secret_refused() {
  local err token
  one_repo
  token=$(fake_token)
  mkdir "$repo/sub"
  printf 'token = "%s"\n' "$token" >"$repo/sub/notes.txt"
  err=$(repo_scan "$repo/" 2>&1) && fail "an untracked secret passes"
  assert_has "$err" "gitleaks finds a secret in a file of the repo $repo that git does not track"
  assert_has "$err" "  sub/notes.txt (github-pat)"
  case $err in *"$token"*) fail "the refusal prints the secret" ;; esac
}

test_scan_ignored_secret_refused() {
  local err token
  one_repo
  token=$(fake_token)
  printf 'TOKEN=%s\n' "$token" >"$repo/.env"
  err=$(repo_scan "$repo" 2>&1) && fail "an ignored secret passes"
  assert_has "$err" "  .env ("
  case $err in *"$token"*) fail "the refusal prints the secret" ;; esac
}

test_scan_gitleaksignore_refused() {
  one_repo
  printf 'token = "%s"\n' "$(fake_token)" >"$repo/notes.txt"
  # gitleaks would read the fingerprint of the finding (<path>:<rule>:<line>) from the top of the repo and hide it.
  printf '%s/notes.txt:github-pat:1\n' "$repo" >"$repo/.gitleaksignore"
  refused "has a .gitleaksignore" repo_scan "$repo"
}

# tracked_ignore <line>...: after one_repo: commits conf.txt (with a secret) and a .gitleaksignore of the lines.
tracked_ignore() {
  printf 'token = "%s"\n' "$(fake_token)" >"$repo/conf.txt"
  printf '%s\n' "$@" >"$repo/.gitleaksignore"
  git_q -C "$repo" add conf.txt .gitleaksignore
  git_q -C "$repo" commit -m ignore
}

test_scan_tracked_gitleaksignore_for_tracked_file_ok() {
  local out
  one_repo
  tracked_ignore '# the config of the test' '' "$repo/conf.txt:github-pat:1" "abc1234:$repo/conf.txt:github-pat:1" \
    "src/gone.txt:github-pat:3"
  out=$(repo_scan "$repo" 2>&1) || fail "a tracked .gitleaksignore for tracked files refuses: $out"
  assert_eq "" "$out"
}

test_scan_tracked_gitleaksignore_naming_untracked_file_refused() {
  local err token
  one_repo
  token=$(fake_token)
  printf 'token = "%s"\n' "$token" >"$repo/notes.txt"
  printf 'x = 1\n' >"$repo/other.txt"
  printf '%s\n' '# comment' "$repo/notes.txt:github-pat:1" "abc1234:$repo/other.txt:github-pat:1" \
    >"$repo/.gitleaksignore"
  git_q -C "$repo" add .gitleaksignore
  git_q -C "$repo" commit -m ignore
  err=$(repo_scan "$repo" 2>&1) && fail "a .gitleaksignore that names an untracked file passes"
  assert_has "$err" ".gitleaksignore line 2 names notes.txt"
  assert_has "$err" ".gitleaksignore line 3 names other.txt"
  case $err in *github-pat*) fail "the refusal prints the rest of the line: $err" ;; esac
}

test_scan_gitleaksignore_with_uncommitted_change_refused() {
  one_repo
  tracked_ignore "$repo/conf.txt:github-pat:1"
  printf '%s\n' "$repo/conf.txt:github-pat:2" >>"$repo/.gitleaksignore"
  refused "has a .gitleaksignore" repo_scan "$repo"
}

test_scan_gitleaksignore_entry_for_changed_file_refused() {
  local err
  one_repo
  tracked_ignore "$repo/conf.txt:github-pat:1" "$repo/main.txt:github-pat:1"
  printf 'changed\n' >>"$repo/main.txt"
  err=$(repo_scan "$repo" 2>&1) && fail "an entry for a file with an uncommitted change passes"
  assert_has "$err" ".gitleaksignore line 2 names main.txt"
  case $err in *"line 1 "*) fail "the entry of the unchanged file is refused: $err" ;; esac
}

test_scan_gitleaksignore_odd_forms_refused() {
  local err
  one_repo
  tracked_ignore "$repo/conf.txt:github-pat:1" "$repo\\conf.txt:github-pat:1" "$repo/sub/../conf.txt:github-pat:1" \
    "$repo/conf.txt:github-pat:1 " " $repo/conf.txt:github-pat:1" "$repo//conf.txt:github-pat:1" \
    "./conf.txt:github-pat:1" "$repo/./conf.txt:github-pat:1" "$repo/conf.txt:github-pat:1"$'\x01'
  err=$(repo_scan "$repo" 2>&1) && fail "an odd entry passes"
  for n in 2 3 4 5 6 7 8 9; do
    assert_has "$err" ".gitleaksignore line $n is not a plain entry"
  done
  # hub_list shows 10 lines at most, and line 1 is a plain entry.
  case $err in *"line 1 "*) fail "the plain entry is refused: $err" ;; esac
}

test_scan_tracked_gitleaksignore_link_refused() {
  one_repo
  printf 'x\n' >"$tmp/elsewhere"
  ln -s "$tmp/elsewhere" "$repo/.gitleaksignore"
  git_q -C "$repo" add .gitleaksignore
  git_q -C "$repo" commit -m link
  refused "has a .gitleaksignore" repo_scan "$repo"
}

test_scan_tracked_secret_ignored() {
  local out
  one_repo
  printf 'token = "%s"\n' "$(fake_token)" >"$repo/conf.txt"
  git_q -C "$repo" add conf.txt
  git_q -C "$repo" commit -m conf
  out=$(repo_scan "$repo" 2>&1) || fail "a tracked secret refuses: $out"
  assert_eq "" "$out"
}

test_scan_modified_tracked_secret_refused() {
  local err token
  one_repo
  token=$(fake_token)
  printf 'host = "h"\n' >"$repo/conf.txt"
  printf 'host = "h"\n' >"$repo/staged.txt"
  git_q -C "$repo" add conf.txt staged.txt
  git_q -C "$repo" commit -m conf
  printf 'host = "h"\ntoken = "%s"\n' "$token" >"$repo/conf.txt"
  printf 'host = "h"\ntoken = "%s"\n' "$token" >"$repo/staged.txt"
  git_q -C "$repo" add staged.txt
  err=$(repo_scan "$repo" 2>&1) && fail "a changed tracked file with a secret passes"
  assert_has "$err" "  conf.txt (github-pat)"
  assert_has "$err" "  staged.txt (github-pat)"
  assert_has "$err" "commit, stash or revert"
  case $err in *"$token"*) fail "the refusal prints the secret" ;; esac
  # The same change with the file back at HEAD passes.
  git_q -C "$repo" checkout HEAD -- conf.txt staged.txt
  repo_scan "$repo" || fail "an unchanged tracked file refuses"
}

test_scan_filtered_tracked_secret_refused() {
  local err token
  one_repo
  token=$(fake_token)
  printf 'host = "h"\n' >"$repo/conf.txt"
  printf 'conf.txt filter=mask\n' >"$repo/.gitattributes"
  git_q -C "$repo" add conf.txt .gitattributes
  git_q -C "$repo" commit -m conf
  # A clean filter that shows git the committed content, as git-crypt does for a decrypted file; it also leaves a marker
  # when it runs.
  git -C "$repo" config filter.mask.clean "touch $tmp/filter-ran; printf 'host = \"h\"\\n'"
  printf 'host = "h"\ntoken = "%s"\n' "$token" >"$repo/conf.txt"
  err=$(repo_scan "$repo" 2>&1) && fail "a filtered tracked file with a secret passes"
  assert_has "$err" "  conf.txt (github-pat)"
  assert_has "$err" "(a filter such as git-crypt or LFS can keep a different file on disk than in git)"
  case $err in *"$token"*) fail "the refusal prints the secret" ;; esac
  [ ! -e "$tmp/filter-ran" ] || fail "the filter program ran"
}

test_scan_env_warning_and_cap() {
  local out i
  one_repo
  for i in 01 02 03 04 05 06 07; do printf 'A=1\n' >"$repo/.env.$i"; done
  mkdir "$repo/app"
  for i in 08 09 10 11 12; do printf 'A=1\n' >"$repo/app/.env.$i"; done
  printf 'A=1\n' >"$repo/.environment-not-needed.txt"
  printf 'B=1\n' >"$repo/envfile"
  git_q -C "$repo" add -f .env.01
  out=$(repo_scan "$repo" 2>&1) || fail "env files without a secret refuse: $out"
  assert_has "$out" "warning: .env.02 is readable in the VM (clone mode mounts the whole repo)"
  assert_has "$out" "warning: app/.env.08 is readable in the VM (clone mode mounts the whole repo)"
  assert_has "$out" "warning: .environment-not-needed.txt is readable in the VM"
  case $out in *"warning: .env.01 "*) fail "a tracked file is warned about: $out" ;; esac
  case $out in *envfile*) fail "a name without the .env start is warned about: $out" ;; esac
  assert_eq 10 "$(grep -c '^warning: ' <<<"$out")"
  assert_has "$out" "and 2 more"
}

test_scan_node_modules_only_no_finding() {
  local out
  one_repo
  mkdir -p "$repo/node_modules/x"
  printf 'module.exports = 1\n' >"$repo/node_modules/x/index.js"
  out=$(repo_scan "$repo" 2>&1) || fail "node_modules refuses: $out"
  assert_eq "" "$out"
}

test_scan_config_credentials() {
  local err pw out
  one_repo
  git -C "$repo" config remote.origin.url https://github.com/quillmart/sample-node.git
  git -C "$repo" config include.path /dev/null
  git -C "$repo" config extensions.worktreeConfig true
  out=$(repo_scan "$repo" 2>&1) || fail "a clean repo with an include and worktree config refuses: $out"
  assert_eq "" "$out"
  pw=s3c$((RANDOM + 1000))r3t
  git -C "$repo" config remote.origin.url "https://user:$pw@github.com/quillmart/sample-node.git"
  err=$(repo_scan "$repo" 2>&1) && fail "a remote URL with a password passes"
  assert_has "$err" "the repo $repo has a remote URL with a user or password in .git/config (remote.*.url)"
  case $err in *"$pw"*) fail "the refusal prints the password: $err" ;; esac
  git -C "$repo" config remote.origin.url https://github.com/quillmart/sample-node.git
  git -C "$repo" config "url.https://user:$pw@h/.insteadOf" https://h/
  err=$(repo_scan "$repo" 2>&1) && fail "a URL rewrite with a password passes"
  assert_has "$err" "has a URL rewrite with a user or password in .git/config (url.*.insteadof)"
  case $err in *"$pw"*) fail "the refusal prints the subsection: $err" ;; esac
  git -C "$repo" config --remove-section "url.https://user:$pw@h/"
  git -C "$repo" config http.extraHeader 'Authorization: Bearer x'
  refused "has an http extraHeader in .git/config (http.extraheader)" repo_scan "$repo"
  git -C "$repo" config --unset http.extraHeader
  git -C "$repo" config credential.helper store
  refused "has a store credential helper in .git/config (credential.helper)" repo_scan "$repo"
}

test_scan_secret_in_git_folder() {
  local err out
  one_repo
  printf 'token = "%s"\n' "$(fake_token)" >"$repo/.git/info/notes.txt"
  err=$(repo_scan "$repo" 2>&1) && fail "a repo with a secret in .git passes"
  assert_has "$err" "gitleaks finds a secret in the .git folder of the repo $repo"
  assert_has "$err" "  .git/info/notes.txt ("
  case $err in *dotgit*) fail "the refusal names the temp copy: $err" ;; esac
  rm "$repo/.git/info/notes.txt"
  # LFS objects are the content of committed files, as the object files are: the scan leaves them out.
  mkdir -p "$repo/.git/lfs/objects/ab/cd"
  printf 'token = "%s"\n' "$(fake_token)" >"$repo/.git/lfs/objects/ab/cd/abcd"
  out=$(repo_scan "$repo" 2>&1) || fail "an LFS object with a secret refuses: $out"
}

# The git dir of a submodule (.git/modules/<name>, also a name with a slash and a nested one) is copied by the rules of
# the top .git: its LFS objects and its object and pack files are left out, its config and other files are scanned.
test_scan_submodule_objects_left_out() {
  local err out m pack=pack-0123456789abcdef0123456789abcdef01234567
  one_repo
  for m in sub sub/modules/inner a/b; do
    mkdir -p "$repo/.git/modules/$m/lfs/objects/ab/cd" "$repo/.git/modules/$m/objects/pack" \
      "$repo/.git/modules/$m/objects/ab"
    printf 'ref: refs/heads/main\n' >"$repo/.git/modules/$m/HEAD"
    printf 'token = "%s"\n' "$(fake_token)" >"$repo/.git/modules/$m/lfs/objects/ab/cd/abcd"
    printf 'token = "%s"\n' "$(fake_token)" >"$repo/.git/modules/$m/objects/pack/$pack.pack"
    printf 'token = "%s"\n' "$(fake_token)" >"$repo/.git/modules/$m/objects/ab/cdef0123456789abcdef0123456789abcdef01"
  done
  out=$(repo_scan "$repo" 2>&1) || fail "a submodule's LFS object or pack with a secret refuses: $out"
  assert_eq "" "$out"
  for m in sub sub/modules/inner; do
    printf '[remote "origin"]\n\ttoken = "%s"\n' "$(fake_token)" >"$repo/.git/modules/$m/config"
    err=$(repo_scan "$repo" 2>&1) && fail "a secret in the config of the submodule $m passes"
    assert_has "$err" "gitleaks finds a secret in the .git folder of the repo $repo"
    assert_has "$err" "  .git/modules/$m/config ("
    rm "$repo/.git/modules/$m/config"
  done
}

test_scan_failure_refuses() {
  one_repo
  mkdir "$tmp/bin"
  printf '#!/bin/sh\nexit 2\n' >"$tmp/bin/gitleaks"
  chmod +x "$tmp/bin/gitleaks"
  PATH=$tmp/bin:$PATH refused "gitleaks could not scan the repo" repo_scan "$repo"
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
