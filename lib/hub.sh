# shellcheck shell=bash
# Hub project helpers, sourced by bin/sbx-task. A hub project names the kit sbx-kit-repos, whose arg map holds the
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

# hub_map_entry <seen file> <entry>: one name=url entry of the map.
hub_map_entry() {
  local name url
  [ -n "$2" ] || {
    echo "the repo map has an empty entry; write it as name=url[,name=url...]" >&2
    return 1
  }
  [[ $2 == *=* ]] || {
    echo "the repo map entry '$2' has no '='; write it as name=url[,name=url...]" >&2
    return 1
  }
  name=${2%%=*}
  url=${2#*=}
  hub_name_ok "$name" || {
    echo "bad repo name in the map: '$name' (letters, digits, '.', '_' and '-', starting with a letter or digit," \
      "not ending in .git)" >&2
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

# hub_check <hub path>: the VM reads the whole hub, .git included (F23), so it must hold nothing that git does not track,
# no stash, no credential in a remote URL, and no secret in any commit of any ref. A .gitleaksignore at its top would
# hide findings of the scan (gitleaks reads it there), so it is refused.
hub_check() {
  local hub=$1 top out key url rest auth
  top=$(git -C "$hub" rev-parse --show-toplevel 2>/dev/null) || {
    echo "the hub $hub is not a git repo; make it one (git init) and commit its files" >&2
    return 1
  }
  [ "$(cd "$top" && pwd -P)" = "$(cd "$hub" && pwd -P)" ] || {
    echo "the hub $hub is inside the git repo $top, and the VM would read all of it; make the hub a repo of its own" >&2
    return 1
  }
  out=$(git -C "$hub" status --porcelain --ignored 2>&1) || {
    echo "cannot read the hub $hub (git status failed)" >&2
    return 1
  }
  [ -z "$out" ] || {
    echo "the hub $hub has files that git does not track or changes not committed, and the VM can read them;" \
      "commit, move or delete them:" >&2
    head -n 10 <<<"$out" | sed 's/^/  /' >&2
    [ "$(wc -l <<<"$out")" -le 10 ] || echo "  and $(($(wc -l <<<"$out") - 10)) more" >&2
    return 1
  }
  [ -z "$(git -C "$hub" stash list 2>&1)" ] || {
    echo "the hub $hub has a stash, and the VM can read it; apply or drop it (git -C $hub stash list)" >&2
    return 1
  }
  out=$(git -C "$hub" config --get-regexp '^remote\..*\.(url|pushurl)$' 2>/dev/null) || out=""
  while read -r key url; do
    [[ $url == *://* ]] || continue
    rest=${url#*://}
    auth=${rest%%/*}
    [[ $auth == *@* ]] || continue
    [[ $url == ssh://* ]] && [[ ${auth%@*} != *:* ]] && continue
    echo "the hub $hub has a remote URL with a user or password ($key), and the VM can read .git/config;" \
      "remove the credential from the URL (git -C $hub remote set-url)" >&2
    return 1
  done <<<"$out"
  if [ -e "$hub/.gitleaksignore" ] || [ -L "$hub/.gitleaksignore" ]; then
    echo "the hub $hub has a .gitleaksignore, which hides findings of the secret scan; remove it from the hub" >&2
    return 1
  fi
  hub_scan "$hub"
}

# hub_scan <hub>: gitleaks over every commit of every ref of the hub, with a pinned config (the default rules), an
# empty ignore folder of its own, gitleaks:allow comments counted, and the temp folder as cwd. A finding or a scan that
# fails refuses; the refusal names the commit, file and rule, never the match.
hub_scan() (
  local hub=$1 tmpd rc=0 found
  command -v gitleaks >/dev/null 2>&1 || {
    echo "gitleaks not found; the hub needs a secret scan: install gitleaks (brew install gitleaks)" >&2
    return 1
  }
  tmpd=$(mktemp -d)
  trap 'rm -rf "$tmpd"' EXIT
  printf '[extend]\nuseDefault = true\n' >"$tmpd/gitleaks.toml"
  mkdir "$tmpd/ignore"
  (
    cd "$tmpd" &&
      unset GITLEAKS_CONFIG GITLEAKS_CONFIG_TOML &&
      exec gitleaks git "$hub" --log-opts=--all --config "$tmpd/gitleaks.toml" --gitleaks-ignore-path "$tmpd/ignore" \
        --ignore-gitleaks-allow --redact --no-banner --exit-code 1 --report-format json --report-path "$tmpd/report.json"
  ) >"$tmpd/log" 2>&1 </dev/null || rc=$?
  [ "$rc" -ne 0 ] || return 0
  found=$(jq -r '.[] | "  \(.Commit[0:12]) \(.File) (\(.RuleID))"' "$tmpd/report.json" 2>/dev/null) || found=""
  [ -n "$found" ] || {
    echo "gitleaks could not scan the hub $hub (exit $rc); run 'gitleaks git $hub' to see why" >&2
    return 1
  }
  echo "gitleaks finds a secret in the hub $hub, and the VM can read all of its history:" >&2
  head -n 10 <<<"$found" >&2
  [ "$(wc -l <<<"$found")" -le 10 ] || echo "  and $(($(wc -l <<<"$found") - 10)) more" >&2
  echo "rotate the secret, and start a fresh hub (git init) without it: a rewrite of the history leaves the old" \
    "objects readable in .git" >&2
  return 1
)
