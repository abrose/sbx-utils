# shellcheck shell=bash
# Hub project helpers, sourced by bin/sbx-task and bin/sbx-project (the URL and name checks, hub_git_env and hub_check
# for the new hub of a container). A hub project names the kit sbx-kit-repos, whose arg map holds the
# origin URL of each repo; the workspace is the hub, a git repo that the VM reads in full (F23). Each check prints its
# refusal to stderr and returns 1.

hub_name_re='^[A-Za-z0-9][A-Za-z0-9._-]*$'
hub_kit_sel='[(.kits // [])[] | select((tag == "!!str" and contains("sbx-kit-repos")) or
  (tag == "!!map" and (.source | tag == "!!str") and (.source | contains("sbx-kit-repos"))))]'

# hub_map <project file>: prints .args.map of the kits entry that names sbx-kit-repos (nothing for an entry without
# it). Returns 3 when no entry names the kit (not a hub project).
hub_map() {
  local n tag
  n=$(yq -r "$hub_kit_sel | length" "$1" 2>/dev/null) || {
    echo "cannot read project file: $1" >&2
    return 1
  }
  [ "$n" -gt 0 ] || return 3
  [ "$n" -eq 1 ] || {
    echo "$1: $n kits entries name sbx-kit-repos; keep one" >&2
    return 1
  }
  tag=$(yq -r "$hub_kit_sel | .[0] | (select(tag == \"!!map\") | .args.map | tag) // \"!!null\"" "$1") || return 1
  case $tag in
    '!!null') return 0 ;;
    '!!str') yq -r "$hub_kit_sel | .[0].args.map" "$1" ;;
    *)
      echo "$1: the map of sbx-kit-repos is $tag; write the map as a plain string (name=url[,name=url...])" >&2
      return 1
      ;;
  esac
}

# hub_name_ok <name>: a repo name of the map or the set.
hub_name_ok() {
  [[ $1 =~ $hub_name_re ]] && [[ $1 != *.git ]]
}

# hub_url_ok <name> <url>: an origin URL that holds no credential and that git reads as a plain remote:
# https://<host>/<path>, ssh://[<user>@]<host>/<path> or git@<host>:<path>. The refusal names the repo, never the URL.
hub_url_ok() {
  local host='[A-Za-z0-9][A-Za-z0-9.-]*' port='(:[0-9]+)?' path='[A-Za-z0-9/._~%+-]+'
  if [[ $2 =~ ^[A-Za-z][A-Za-z0-9+.-]*:: ]]; then
    echo "the map URL of $1 uses a remote helper (<word>::); write https://<host>/<path>" >&2
    return 1
  fi
  if [[ $2 =~ ^https?://[^/]*@ ]]; then
    echo "the map URL of $1 holds a user or password; write https://<host>/<path>: the token stays outside the VM" >&2
    return 1
  fi
  [[ $2 =~ ^https://$host$port/$path$ ]] && return 0
  [[ $2 =~ ^ssh://([A-Za-z0-9_][A-Za-z0-9._-]*@)?$host$port/$path$ ]] && return 0
  [[ $2 =~ ^git@$host:$path$ ]] && return 0
  echo "the map URL of $1 is not https://<host>/<path>, ssh://[<user>@]<host>/<path> or git@<host>:<path>" \
    "(no other scheme, no local path)" >&2
  return 1
}

# hub_each <comma list> <function> <args...>: calls the function with the args and each entry of the list, in order;
# stops at the first failure. An empty list has no entry; an empty entry in a list is passed as is.
hub_each() {
  local rest=$1 fn=$2 entry
  shift 2
  [ -n "$rest" ] || return 0
  while :; do
    entry=${rest%%,*}
    "$fn" "$@" "$entry" || return 1
    [ "$rest" != "$entry" ] || return 0
    rest=${rest#*,}
  done
}

# hub_map_entry <seen file> <entry>: one name=url entry of the map. A bad entry can be a URL with a credential, so its
# refusal names the entry by its position only; a name is printed only once it passes hub_name_ok. The seen file holds
# the names of the entries before this one (hub_each stops at the first bad entry), so this is entry <lines + 1>.
hub_map_entry() {
  local name url pos
  pos=$(($(wc -l <"$1") + 1))
  [ -n "$2" ] || {
    echo "the repo map has an empty entry; write it as name=url[,name=url...]" >&2
    return 1
  }
  [[ $2 == *=* ]] || {
    echo "entry $pos of the map has no '='; write it as name=url[,name=url...]" >&2
    return 1
  }
  name=${2%%=*}
  url=${2#*=}
  hub_name_ok "$name" || {
    echo "entry $pos of the map has a bad repo name (letters, digits, '.', '_' and '-', starting with a letter or" \
      "digit, not ending in .git)" >&2
    return 1
  }
  ! grep -qxF -- "$name" "$1" || {
    echo "the repo $name appears twice in the map; keep one entry" >&2
    return 1
  }
  echo "$name" >>"$1"
  hub_url_ok "$name" "$url"
}

# hub_check_map <map>: each entry is name=url with a valid name and URL, and no name comes twice. An empty map is fine.
hub_check_map() {
  local seen rc=0
  seen=$(mktemp)
  hub_each "$1" hub_map_entry "$seen" || rc=1
  rm -f "$seen"
  return "$rc"
}

# hub_set_entry <names of the map> <seen file> <entry>: one name of the set.
hub_set_entry() {
  [ -n "$3" ] || {
    echo "the repo set has an empty entry; write it as name[,name...]" >&2
    return 1
  }
  hub_name_ok "$3" || {
    echo "bad repo name in the set: '$3' (letters, digits, '.', '_' and '-', starting with a letter or digit," \
      "not ending in .git)" >&2
    return 1
  }
  grep -qxF -- "$3" <<<"$1" || {
    echo "no repo $3 in the map of the project file; add it to the map, or leave it out of the set" >&2
    return 1
  }
  ! grep -qxF -- "$3" "$2" || {
    echo "the repo $3 appears twice in the set; name it once" >&2
    return 1
  }
  echo "$3" >>"$2"
}

# hub_check_set <map> <comma list>: each name of the set is valid, is in the map and comes once. An empty set is fine.
hub_check_set() {
  local names="" seen rc=0 entry rest
  rest=$1
  while [ -n "$rest" ]; do
    entry=${rest%%,*}
    names+=${entry%%=*}$'\n'
    [ "$rest" != "$entry" ] || break
    rest=${rest#*,}
  done
  seen=$(mktemp)
  hub_each "$2" hub_set_entry "$names" "$seen" || rc=1
  rm -f "$seen"
  return "$rc"
}

# hub_set_name_ok <name>: the name of a named repo set (the task-name form), so that set-<name> is a valid arg (F54).
hub_set_name_ok() {
  [[ $1 =~ ^[a-z0-9][a-z0-9-]{0,40}$ ]]
}

# hub_sets <project file>: one line "<name> <list>" per arg set-<name> whose default is a string, in file order.
# An arg whose name is not a set name, or whose default is not a string, is left out.
hub_sets() {
  local out name list
  out=$(yq -r '.args // {} | to_entries | .[] | select(.key | test("^set-")) | select(.value | tag == "!!map") |
    select(.value.default | tag == "!!str") | (.key | sub("^set-"; "")) + " " + .value.default' "$1") || {
    echo "cannot read project file: $1" >&2
    return 1
  }
  while IFS= read -r name; do
    [ -n "$name" ] || continue
    list=${name#* }
    name=${name%% *}
    ! hub_set_name_ok "$name" || printf '%s %s\n' "$name" "$list"
  done <<<"$out"
}

# hub_set_list <project file> <name>: prints the list of the set <name>. Returns 3 when the project file has no arg
# set-<name>, 1 when that arg is not {default: "<list>"}.
hub_set_list() {
  local state
  state=$(K="set-$2" yq -r '.args // {} | (has(strenv(K)) | not) as $m | .[strenv(K)] as $s |
    if $m then "missing" elif ($s | tag) == "!!map" and ($s.default | tag) == "!!str" then "ok" else "bad" end' \
    "$1") || {
    echo "cannot read project file: $1" >&2
    return 1
  }
  case $state in
    missing) return 3 ;;
    ok) K="set-$2" yq -r '.args[strenv(K)].default' "$1" ;;
    *)
      echo "the set $2 of $1 is not a plain string; write set-$2: {default: \"<repo>,<repo>\"}" >&2
      return 1
      ;;
  esac
}

# hub_list <text>: prints the lines of the text indented, at most 10, then how many more there are.
hub_list() {
  head -n 10 <<<"$1" | sed 's/^/  /' >&2
  [ "$(wc -l <<<"$1")" -le 10 ] || echo "  and $(($(wc -l <<<"$1") - 10)) more" >&2
}

# hub_userinfo <url>: status 0 when the URL holds a password, or a user on any scheme but ssh. Without a scheme
# (git and curl take a proxy as [user[:password]@]host[:port]), a user:password@ before the first / counts too; the
# scp form user@host:path does not, because its : comes after the @.
hub_userinfo() {
  local rest auth
  if [[ $1 != *://* ]]; then
    auth=${1%%/*}
    [[ $auth == *@* && ${auth%%@*} == *:* ]]
    return
  fi
  rest=${1#*://}
  auth=${rest%%/*}
  [[ $auth == *@* ]] || return 1
  [[ $1 == ssh://* ]] && [[ ${auth%@*} != *:* ]] && return 1
  return 0
}

# hub_config_bad <key> <value> [repo]: prints what an entry of the hub's .git/config would hand the VM (a credential, a
# config file outside the hub, or a config file the checks do not read) or run during the check (a filter program), or
# nothing for a fine entry. Every value and every subsection (section.<subsection>.name) is checked for a URL with
# userinfo. git prints the section and the name in lower case. With repo, the rules for the repo of a one-repo project:
# only the credentials, as its check runs no git status and reads no other config file.
hub_config_bad() {
  local key=$1 val=$2 sub=""
  if [[ $key == *.*.* ]]; then
    sub=${key#*.}
    sub=${sub%.*}
  fi
  case $key in
    http.extraheader | http.*.extraheader)
      echo "an http extraHeader"
      return
      ;;
  esac
  if [ "${3:-}" != repo ]; then
    case $key in
      include.path | includeif.*.path)
        echo "an include of another config file"
        return
        ;;
      extensions.worktreeconfig)
        echo "per-worktree config (its config.worktree escapes the checks)"
        return
        ;;
      filter.*.clean | filter.*.smudge | filter.*.process)
        echo "a filter program, which git status would run"
        return
        ;;
    esac
  fi
  case $key in
    credential.*helper)
      case $val in
        '!'*)
          echo "an inline credential helper"
          return
          ;;
        store | 'store '* | *--file*)
          echo "a store credential helper"
          return
          ;;
      esac
      ;;
  esac
  hub_userinfo "$sub" || hub_userinfo "$val" || return 0
  case $key in
    remote.*) echo "a remote URL with a user or password" ;;
    url.*) echo "a URL rewrite with a user or password" ;;
    credential.*) echo "a credential URL with a user or password" ;;
    *) echo "a URL with a user or password" ;;
  esac
}

# hub_config_check <hub|repo> <path>: refuses the first entry of the local .git/config of the hub (or of the repo of a
# one-repo project: hub_config_bad with repo) that hub_config_bad names, and a config that git cannot list. A
# subsection can hold a URL with a credential, so the refusal shows a key with one as section.*.name.
hub_config_check() {
  local kind=$1 path=$2 list entry key val what="" shown rule=""
  [ "$kind" = hub ] || rule=repo
  list=$(mktemp) || return 1
  if ! git -C "$path" config --local --null --list >"$list" 2>/dev/null; then
    rm -f "$list"
    echo "cannot read the .git/config of the $kind $path (git config failed)" >&2
    return 1
  fi
  while IFS= read -r -d '' entry; do
    key=${entry%%$'\n'*}
    val=""
    [[ $entry != *$'\n'* ]] || val=${entry#*$'\n'}
    what=$(hub_config_bad "$key" "$val" "$rule")
    [ -z "$what" ] || break
  done <"$list"
  rm -f "$list"
  [ -n "$what" ] || return 0
  shown=$key
  [[ $key != *.*.* ]] || shown="${key%%.*}.*.${key##*.}"
  echo "the $kind $path has $what in .git/config ($shown), and the VM can read it; remove it (git -C $path config" \
    "--edit)" >&2
  return 1
}

# hub_check <hub path>: the VM reads the whole hub, .git included (F23), so it must be a plain repo without a submodule,
# and hold nothing that git does not track, no stash, no credential in .git/config, and no secret in its files, in .git
# or in any commit of any ref or reflog. The checks pin their own git options: no setting or index bit of the hub can
# hide a file. A .gitleaksignore at its top would hide findings of the scan (gitleaks reads it there), so it is refused.
# git runs with its global and system config off (hub_git_env), and the config of the hub is checked before git status
# runs, so no filter program runs; git status writes no index and runs no hook.
hub_check() (
  local hub=$1 top out
  hub_git_env
  top=$(git -C "$hub" rev-parse --show-toplevel 2>/dev/null) || {
    echo "the hub $hub is not a git repo; make it one (git init) and commit its files" >&2
    return 1
  }
  [ "$(cd "$top" && pwd -P)" = "$(cd "$hub" && pwd -P)" ] || {
    echo "the hub $hub is inside the git repo $top, and the VM would read all of it; make the hub a repo of its own" >&2
    return 1
  }
  [ -d "$hub/.git" ] && [ ! -L "$hub/.git" ] || {
    echo "the .git of the hub $hub is not a plain folder (a linked worktree or a separate git dir), so the checks" \
      "cannot see what the VM reads; make the hub a plain repo (git init)" >&2
    return 1
  }
  hub_config_check hub "$hub" || return 1
  # A submodule has a work tree and a history of its own that git status settings can hide and the scan does not read.
  out=$(git -C "$hub" ls-files -s 2>&1) || {
    echo "cannot read the index of the hub $hub (git ls-files failed)" >&2
    return 1
  }
  if grep -q '^160000 ' <<<"$out" || [ -e "$hub/.gitmodules" ] || [ -L "$hub/.gitmodules" ] ||
    [ -e "$hub/.git/modules" ]; then
    echo "the hub $hub has a submodule (a gitlink, .gitmodules or .git/modules), whose files and history escape the" \
      "checks; remove it: a hub holds the context files of the task, the repos come from the map" >&2
    return 1
  fi
  out=$(git -C "$hub" ls-files -v 2>&1) || {
    echo "cannot read the index of the hub $hub (git ls-files failed)" >&2
    return 1
  }
  out=$(grep -E '^([a-z]|S) ' <<<"$out" | cut -c3-) || out=""
  [ -z "$out" ] || {
    echo "the hub $hub has files with the assume-unchanged or skip-worktree bit, so git status hides their changes;" \
      "clear the bits (git -C $hub update-index --no-assume-unchanged --no-skip-worktree <file>):" >&2
    hub_list "$out"
    return 1
  }
  # git status refreshes the index and writes it when the stat data changed, and each index write runs the
  # post-index-change hook (.git/hooks or a local core.hooksPath): --no-optional-locks writes no index, and the hooks
  # path is pinned to /dev/null, so no hook runs.
  out=$(git --no-optional-locks -C "$hub" -c core.fsmonitor=false -c core.untrackedCache=false \
    -c core.hooksPath=/dev/null status --porcelain --ignored --untracked-files=all 2>&1) || {
    echo "cannot read the hub $hub (git status failed)" >&2
    return 1
  }
  [ -z "$out" ] || {
    echo "the hub $hub has files that git does not track or changes not committed, and the VM can read them;" \
      "commit, move or delete them:" >&2
    hub_list "$out"
    return 1
  }
  [ -z "$(git -C "$hub" stash list 2>&1)" ] || {
    echo "the hub $hub has a stash, and the VM can read it; apply it, or, if it may hold a secret, start a fresh hub" \
      "(git init): a dropped stash stays readable in .git" >&2
    return 1
  }
  if [ -e "$hub/.gitleaksignore" ] || [ -L "$hub/.gitleaksignore" ]; then
    echo "the hub $hub has a .gitleaksignore, which hides findings of the secret scan; remove it from the hub" >&2
    return 1
  fi
  hub_scan "$hub"
)

# The exit of a gitleaks run with findings; any other status but 0 is a failed scan.
hub_leaks_rc=3

# hub_gitleaks <tmpd> <gitleaks args...>: one pinned gitleaks run: the default rules (<tmpd>/gitleaks.toml), an empty
# ignore folder of its own, gitleaks:allow comments counted, the temp folder as cwd, GITLEAKS_CONFIG* unset, and the
# JSON report in <tmpd>/report.json. Status 0 when clean, hub_leaks_rc with findings, else a failed scan. gitleaks git
# exits 0 when git log fails and only logs the error, so an ERR line in its log is a failed scan too.
hub_gitleaks() {
  local tmpd=$1 rc=0
  shift
  rm -f "$tmpd/report.json"
  (
    cd "$tmpd" &&
      unset GITLEAKS_CONFIG GITLEAKS_CONFIG_TOML &&
      exec gitleaks "$@" --config "$tmpd/gitleaks.toml" --gitleaks-ignore-path "$tmpd/ignore" --ignore-gitleaks-allow \
        --redact --no-banner --exit-code "$hub_leaks_rc" --report-format json --report-path "$tmpd/report.json"
  ) >"$tmpd/log" 2>&1 </dev/null || rc=$?
  if [ "$rc" -eq 0 ] && grep -q 'ERR' "$tmpd/log"; then
    rc=2
  fi
  return "$rc"
}

# hub_found <tmpd> <status> <hub> <headline> <advice> <jq line> [repo]: after hub_gitleaks: status 0 when the run was
# clean. Else it prints the headline, each finding as the jq line (never the match) and the advice, or that the scan
# of the hub (or of the repo) failed, and returns 1. The jq line gets $hub (the path with a slash) and $dot (the folder
# of the .git copy with a slash).
hub_found() {
  local found=""
  [ "$2" -ne 0 ] || return 0
  if [ "$2" -eq "$hub_leaks_rc" ]; then
    found=$(jq -r --arg hub "${3%/}/" --arg dot "$1/scan/dotgit/" ".[] | $6" "$1/report.json" 2>/dev/null) || found=""
  fi
  [ -n "$found" ] || {
    echo "gitleaks could not scan the ${7:-hub} $3 (exit $2); check that 'gitleaks version' works, then try again" >&2
    return 1
  }
  echo "$4" >&2
  hub_list "$found"
  echo "$5" >&2
  return 1
}

# hub_history_copy <hub> <copy>: copies the hub's .git (objects and logs included, links kept as links) to <copy>, but
# not its config, config.worktree, info (attributes, grafts) or dot files (a .gitleaksignore). The copy gets a minimal
# config of its own: the format version, bare, the extensions (they define how refs and objects are stored), and no
# attributes file. The copy is built by leaving entries out, never by a delete or a write in a copied entry: a copied
# entry can be a link out of the hub. Then it checks that git reads every object of the copy and sees as many commits
# as in the hub; a copy that git cannot read would make gitleaks scan nothing and exit 0.
hub_history_copy() {
  local hub=$1 copy=$2 version key val n_hub n_copy e
  mkdir "$copy" || return 1
  for e in "$hub/.git"/*; do
    # Dot names are left out here too: a caller with dotglob on gets them from the glob.
    case ${e##*/} in config | config.worktree | info | .*) continue ;; esac
    cp -RP "$e" "$copy/" 2>/dev/null || return 1
  done
  version=$(git -C "$hub" config --local core.repositoryformatversion) || version=0
  printf '[core]\n\trepositoryformatversion = %s\n\tbare = true\n\tattributesFile = /dev/null\n' "$version" \
    >"$copy/config"
  while read -r key val; do
    [ -z "$key" ] || git config --file "$copy/config" "$key" "$val" || return 1
  done < <(git -C "$hub" config --local --get-regexp '^extensions\.' 2>/dev/null)
  git --git-dir="$copy" rev-list --all --reflog --objects >/dev/null 2>&1 || return 1
  n_hub=$(git -C "$hub" rev-list --all --reflog --count 2>/dev/null) || return 1
  n_copy=$(git --git-dir="$copy" rev-list --all --reflog --count 2>/dev/null) || return 1
  [ "$n_hub" = "$n_copy" ]
}

# hub_object_file <path in objects>: status 0 for a loose object file (<2 hex>/<38 or 62 hex>) or a pack file
# (pack/pack-<hash>.<pack|idx|rev|bitmap|keep|promisor|mtimes>). They are compressed, and the history scan reads them.
hub_object_file() {
  [[ $1 =~ ^[0-9a-f]{2}/([0-9a-f]{38}|[0-9a-f]{62})$ ]] ||
    [[ $1 =~ ^pack/pack-([0-9a-f]{40}|[0-9a-f]{64})\.(pack|idx|rev|bitmap|keep|promisor|mtimes)$ ]]
}

# hub_copy_objects <.git> <copy of .git> <list file>: copies <.git>/objects to <copy of .git>/objects without the
# object and pack files (hub_object_file); any other file stays for the .git dir scan. find -P never follows a link, so
# a linked folder is copied as a link and not walked, and nothing is deleted: the copy only leaves entries out.
hub_copy_objects() {
  local src=$1/objects dst=$2/objects path rel
  find -P "$src" -print0 >"$3" || return 1
  while IFS= read -r -d '' path; do
    rel=${path#"$src"}
    rel=${rel#/}
    if [ -d "$path" ] && [ ! -L "$path" ]; then
      mkdir -p "$dst${rel:+/$rel}" || return 1
    elif ! hub_object_file "$rel"; then
      cp -RP "$path" "$dst${rel:+/$rel}" || return 1
    fi
  done <"$3"
}

# hub_dotgit_copy <path> <tmpd> [entry...]: copies the files of <path>/.git into <tmpd>/scan/dotgit (which exists) for a
# dir scan (hub_gitdir_copy, the named entries left out). A neutral name, as gitleaks dir skips any path named .git.
hub_dotgit_copy() (
  local tmpd=$2
  shopt -s dotglob nullglob
  hub_gitdir_copy "$1/.git" "$tmpd/scan/dotgit" "$tmpd/objects.list" "${@:3}"
)

# hub_gitdir_copy <git dir> <copy> <list file> [entry...]: copies every entry of <git dir> into <copy> (which exists),
# dot names included (the caller sets dotglob), but the object and pack files (hub_copy_objects) and the named entries.
# A plain modules folder is walked (hub_modules_copy), so the git dir of each submodule is copied by the same rules.
# Links are copied as links.
hub_gitdir_copy() {
  local git=$1 dst=$2 list=$3 e skip
  shift 3
  for e in "$git"/*; do
    [ "$e" != "$git/objects" ] || continue
    for skip in "$@"; do
      [ "$e" != "$git/$skip" ] || continue 2
    done
    if [ "$e" = "$git/modules" ] && [ -d "$e" ] && [ ! -L "$e" ]; then
      mkdir "$dst/modules" || return 1
      hub_modules_copy "$e" "$dst/modules" "$list" "$@" || return 1
    else
      cp -RP "$e" "$dst/" || return 1
    fi
  done
  # A git dir of a submodule can lack objects (a broken one); there is nothing to leave out then.
  [ ! -e "$git/objects" ] && [ ! -L "$git/objects" ] || hub_copy_objects "$git" "$dst" "$list"
}

# hub_modules_copy <modules dir> <copy> <list file> [entry...]: copies <modules dir> into <copy> (which exists). The
# name of a submodule can hold a slash, so its git dir can sit deeper than modules/<name>: a plain folder with a HEAD is
# a git dir (hub_gitdir_copy), any other plain folder is walked the same way, and a file or a link is copied as it is.
hub_modules_copy() {
  local dir=$1 dst=$2 list=$3 e
  shift 3
  for e in "$dir"/*; do
    if [ ! -d "$e" ] || [ -L "$e" ]; then
      cp -RP "$e" "$dst/" || return 1
      continue
    fi
    mkdir "$dst/${e##*/}" || return 1
    if [ -e "$e/HEAD" ] || [ -L "$e/HEAD" ]; then
      hub_gitdir_copy "$e" "$dst/${e##*/}" "$list" "$@" || return 1
    else
      hub_modules_copy "$e" "$dst/${e##*/}" "$list" "$@" || return 1
    fi
  done
}

# hub_git_env: for the subshell of a scan: git's global and system config off, no replace refs, no git variable of the
# owner that points git elsewhere or runs a program.
hub_git_env() {
  export GIT_CONFIG_GLOBAL=/dev/null GIT_CONFIG_NOSYSTEM=1 GIT_NO_REPLACE_OBJECTS=1
  unset GIT_DIR GIT_WORK_TREE GIT_INDEX_FILE GIT_OBJECT_DIRECTORY GIT_ALTERNATE_OBJECT_DIRECTORIES GIT_CONFIG \
    GIT_CONFIG_PARAMETERS GIT_CONFIG_COUNT GIT_ATTR_SOURCE GIT_EXTERNAL_DIFF
}

# hub_scan <hub>: three pinned gitleaks runs, with git's global and system config off.
# 1. The history: every commit of every ref and reflog, on a copy of .git with a minimal config (hub_history_copy). No
#    setting of the hub or of the owner (color, attributes, diff drivers) reaches git log, and the log options read
#    each diff as plain text without color, textconv or an external diff. Replace refs and grafts are off, so git log
#    shows each commit as it is stored.
# 2. The files of .git but its object and pack files (config, hooks, info, logs, stray files, also under objects/), as
#    a copy under a neutral name: gitleaks dir skips any path named .git, also through a link.
# 3. The work tree: a clean filter can make git status call a file clean while the file holds what the commit lacks.
# The jq lines use the jq variables $hub and $dot (hub_found passes them with --arg).
# shellcheck disable=SC2016
hub_scan() (
  local hub=$1 tmpd rc=0 advice
  command -v gitleaks >/dev/null 2>&1 || {
    echo "gitleaks not found; the hub needs a secret scan: install gitleaks (brew install gitleaks)" >&2
    return 1
  }
  hub_git_env
  tmpd=$(mktemp -d)
  trap 'rm -rf "$tmpd"' EXIT
  printf '[extend]\nuseDefault = true\n' >"$tmpd/gitleaks.toml"
  # The .git copy sits one level down, so no .gitleaksignore of .git is at the top of the scanned folder.
  mkdir -p "$tmpd/ignore" "$tmpd/scan/dotgit"
  hub_history_copy "$hub" "$tmpd/repo.git" || {
    echo "gitleaks could not scan the hub $hub: git cannot read a copy of its .git; check it (git -C $hub fsck)" >&2
    return 1
  }
  hub_gitleaks "$tmpd" git "$tmpd/repo.git" \
    --log-opts="--all --reflog --text --no-textconv --no-ext-diff --no-color" || rc=$?
  advice="rotate the secret, and start a fresh hub (git init) without it: a rewrite of the history leaves the old"
  advice+=" objects readable in .git"
  hub_found "$tmpd" "$rc" "$hub" "gitleaks finds a secret in the hub $hub, and the VM can read all of its history:" \
    "$advice" '"  \(.Commit[0:12]) \(.File) (\(.RuleID))"' || return 1
  hub_dotgit_copy "$hub" "$tmpd" || {
    echo "cannot copy the .git of the hub $hub for the secret scan" >&2
    return 1
  }
  rc=0
  hub_gitleaks "$tmpd" dir "$tmpd/scan" || rc=$?
  advice="remove it and rotate it (a config value: git -C $hub config --edit); for one that git wrote (logs, refs),"
  advice+=" start a fresh hub (git init)"
  hub_found "$tmpd" "$rc" "$hub" "gitleaks finds a secret in the .git folder of the hub $hub, and the VM can read it:" \
    "$advice" '"  .git/\(.File | ltrimstr($dot)) (\(.RuleID))"' || return 1
  rc=0
  hub_gitleaks "$tmpd" dir "$hub" || rc=$?
  hub_found "$tmpd" "$rc" "$hub" "gitleaks finds a secret in a file of the hub $hub, and the VM can read it:" \
    "remove the secret and rotate it; if it was ever committed, start a fresh hub (git init)" \
    '"  \(.File | ltrimstr($hub)) (\(.RuleID))"'
)

# repo_git <repo> <git args...>: git on the repo with the pinned options (no fsmonitor, no untracked cache, literal
# pathspecs), so no setting of the repo runs a program or reads a path as a pattern.
repo_git() {
  local repo=$1
  shift
  git -C "$repo" -c core.fsmonitor=false -c core.untrackedCache=false --literal-pathspecs "$@"
}

# repo_committed <repo> <file>: status 0 only when the file is a regular file (not a link), git tracks it with no
# assume-unchanged or skip-worktree bit (which would hide a change), and the blob of its raw bytes on disk
# (hash-object --no-filters) equals the blob of HEAD and the blob of the index. Any error or doubt is status 1.
repo_committed() {
  local flag disk head_blob index mode blob stage
  [ -f "$1/$2" ] && [ ! -L "$1/$2" ] || return 1
  flag=$(repo_git "$1" ls-files -v -- "$2" 2>/dev/null | head -n 1 | cut -c1) || return 1
  [ "$flag" = H ] || return 1
  # No filter and no diff driver: git diff would run the clean filter of the repo (a program), and a filter such as
  # git-crypt shows git the committed content while the file on disk holds something else.
  disk=$(repo_git "$1" hash-object --no-filters -- "$2" 2>/dev/null) || return 1
  head_blob=$(repo_git "$1" rev-parse --verify -q "HEAD:$2" 2>/dev/null) || return 1
  index=$(repo_git "$1" ls-files -s -- "$2" 2>/dev/null) || return 1
  [ "$(wc -l <<<"$index")" -eq 1 ] || return 1
  read -r mode blob stage _ <<<"$index"
  case $mode in 100644 | 100755) ;; *) return 1 ;; esac
  [ "$stage" = 0 ] && [ -n "$disk" ] && [ "$disk" = "$head_blob" ] && [ "$disk" = "$blob" ]
}

# repo_ignore_check <repo>: gitleaks dir reads a .gitleaksignore at the top of the scanned folder (only there), whatever
# the ignore path is (probe on gitleaks 8.30.1). An entry hides a finding when it is <scanned path>/<file>:<rule>:<line>
# (a relative path does not match in a dir scan). So a .gitleaksignore that is not a plain file committed as it is
# (repo_committed) is refused, and a committed one is refused when an entry names a file that is not committed (a commit
# before the path is read too) or has an odd form. Entries with other paths, for files of the history, hide nothing
# here. It prints the line number and the path only.
repo_ignore_check() {
  local repo=$1 f=$1/.gitleaksignore line n=0 head cand rel bad=""
  [ -e "$f" ] || [ -L "$f" ] || return 0
  if [ -L "$f" ] || ! repo_committed "$repo" .gitleaksignore; then
    echo "the repo $repo has a .gitleaksignore that is a link, that git does not track or that has a change not" \
      "committed, and it hides findings of the secret scan; remove it, or commit it as a plain file" >&2
    return 1
  fi
  while IFS= read -r line || [ -n "$line" ]; do
    n=$((n + 1))
    # A blank line and a comment are skipped as they are. Any other line must be a plain entry: gitleaks trims and
    # normalizes entries in ways this check does not copy, so a line with a space or control character at its edge, a
    # control character, a backslash, or a path with //, /./, /../ or a leading ./ is refused (fail closed).
    [[ $line =~ ^[[:space:]]*$ ]] || [[ $line == '#'* ]] && continue
    if [[ $line =~ ^[[:space:]]|[[:space:]]$|[[:cntrl:]]|\\ ]] || [[ $line =~ ^\./|//|/\./|/\.\./|/\.\.?: ]]; then
      bad+="  .gitleaksignore line $n is not a plain entry"$'\n'
      continue
    fi
    [[ $line =~ ^(.*):[^:]*:[^:]*$ ]] || continue
    head=${BASH_REMATCH[1]}
    cand=$head
    [[ ! $head =~ ^[0-9A-Fa-f]{7,64}:(.*)$ ]] || cand+=$'\n'${BASH_REMATCH[1]}
    while IFS= read -r head; do
      [[ $head == "$repo"/* ]] || continue
      rel=${head#"$repo"/}
      repo_committed "$repo" "$rel" || bad+="  .gitleaksignore line $n names $rel"$'\n'
    done <<<"$cand"
  done <"$f"
  [ -z "$bad" ] || {
    echo "the .gitleaksignore of the repo $repo has entries that the check cannot trust (a file that git does not track" \
      "or that has a change not committed, or an odd form), and they could hide secrets from the scan; remove them:" >&2
    hub_list "${bad%$'\n'}"
    return 1
  }
}

# repo_scan <repo>: for a one-repo isolated project in clone mode: the VM reads the whole repo, .git, untracked and
# ignored files too (F23), and build output there is normal, so there is no clean check. First the credential rules of
# the hub over the repo's local .git/config (hub_config_check repo: a user or password in a URL, an extraHeader, an
# inline or store credential helper). Then a gitleaks dir run over the repo (pinned as in hub_scan): a finding in a
# file that git tracks and that is unchanged against HEAD is ignored (it is in the history the owner knows), a finding
# in any other file (untracked, ignored, or tracked with a change) refuses with its path and rule id. Then a gitleaks
# dir run over a copy of the files of .git as in hub_scan, without the object and pack files and without lfs (both
# hold the content of commits), also in the git dir of each submodule under .git/modules; any finding there refuses.
# A failed scan refuses. Then it warns about each untracked or ignored file whose name starts with .env, at most 10.
# Never follows a link, never writes outside its temp folder.
# shellcheck disable=SC2016
repo_scan() (
  local repo=${1%/} tmpd file rule total=0 found="" n=0 path rc=0
  command -v gitleaks >/dev/null 2>&1 || {
    echo "gitleaks not found; the repo needs a secret scan: install gitleaks (brew install gitleaks)" >&2
    return 1
  }
  hub_git_env
  hub_config_check repo "$repo" || return 1
  repo_ignore_check "$repo" || return 1
  tmpd=$(mktemp -d)
  trap 'rm -rf "$tmpd"' EXIT
  printf '[extend]\nuseDefault = true\n' >"$tmpd/gitleaks.toml"
  mkdir -p "$tmpd/ignore" "$tmpd/scan/dotgit"
  hub_gitleaks "$tmpd" dir "$repo" || rc=$?
  if [ "$rc" -eq "$hub_leaks_rc" ]; then
    # A NUL ends each value: a file name can hold any other byte.
    if jq --raw-output0 --arg repo "$repo/" '.[] | (.File | ltrimstr($repo)), .RuleID' "$tmpd/report.json" \
      >"$tmpd/findings" 2>/dev/null && [ -s "$tmpd/findings" ]; then
      while IFS= read -r -d '' file && IFS= read -r -d '' rule; do
        total=$((total + 1))
        repo_committed "$repo" "$file" || found+="  $file ($rule)"$'\n'
      done <"$tmpd/findings"
    fi
    [ "$total" -gt 0 ] || rc=2
  fi
  if [ "$rc" -ne 0 ] && [ "$rc" -ne "$hub_leaks_rc" ]; then
    echo "gitleaks could not scan the repo $repo (exit $rc); check that 'gitleaks version' works, then try again" >&2
    return 1
  fi
  if [ -n "$found" ]; then
    echo "gitleaks finds a secret in a file of the repo $repo that git does not track or that has a change not" \
      "committed, and the VM can read it:" >&2
    hub_list "${found%$'\n'}"
    echo "remove the secret and rotate it, or move the file out of the repo; for a tracked file with a change, commit," \
      "stash or revert the change (a filter such as git-crypt or LFS can keep a different file on disk than in git):" \
      "the VM reads every file of a clone-mode repo" >&2
    return 1
  fi
  # A .git that is a file or a link (a linked worktree, a separate git dir) points out of the repo, where the VM reads
  # nothing.
  if [ -d "$repo/.git" ] && [ ! -L "$repo/.git" ]; then
    hub_dotgit_copy "$repo" "$tmpd" lfs || {
      echo "cannot copy the .git of the repo $repo for the secret scan" >&2
      return 1
    }
    rc=0
    hub_gitleaks "$tmpd" dir "$tmpd/scan" || rc=$?
    hub_found "$tmpd" "$rc" "$repo" \
      "gitleaks finds a secret in the .git folder of the repo $repo, and the VM can read it:" \
      "remove it and rotate it (a config value: git -C $repo config --edit)" \
      '"  .git/\(.File | ltrimstr($dot)) (\(.RuleID))"' repo || return 1
  fi
  # --others without --exclude-standard lists the untracked and the ignored files.
  repo_git "$repo" ls-files -z --others >"$tmpd/others" 2>/dev/null || {
    echo "cannot list the files of the repo $repo (git ls-files failed)" >&2
    return 1
  }
  while IFS= read -r -d '' path; do
    [[ ${path##*/} == .env* ]] || continue
    n=$((n + 1))
    [ "$n" -gt 10 ] || echo "warning: $path is readable in the VM (clone mode mounts the whole repo)" >&2
  done <"$tmpd/others"
  [ "$n" -le 10 ] || echo "and $((n - 10)) more" >&2
  return 0
)
