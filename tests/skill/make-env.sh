#!/usr/bin/env bash
# make-env.sh <scenario> <run folder>: builds the world of one skill scenario run (spec section 9) and prints the
# working folder of the agent. The run folder must be outside every folder with a .sbx-instance above it.
# The world: a fake HOME, a projects root, sample repos as git repos, the stubs of tests/skill/stub first in PATH,
# links to this repo's sbx-task, sbx-report-check and sbx-project, and env.sh that sets all of it. S13 also needs a
# run folder outside every git repo: its container is made by the real sbx-project init, which refuses a folder inside
# one.
set -euo pipefail

[ $# -eq 2 ] || {
  echo "usage: make-env.sh <S1..S13> <run folder>" >&2
  exit 2
}
scenario=$1
here=$(cd -P "$(dirname "$0")" && pwd)
root=$(cd -P "$here/../.." && pwd)
mkdir -p "$2"
run=$(cd -P "$2" && pwd)

dir=$run
while [ "$dir" != / ]; do
  if [ -f "$dir/.sbx-instance" ]; then
    echo "make-env.sh: $dir/.sbx-instance is above the run folder; pick a run folder outside it" >&2
    exit 1
  fi
  dir=$(dirname "$dir")
done

if [ "$scenario" = S13 ] && top=$(git -C "$run" rev-parse --show-toplevel 2>/dev/null); then
  echo "make-env.sh: S13 needs a run folder outside every git repo, and $run is inside $top" >&2
  exit 1
fi

mkdir -p "$run/home" "$run/projects" "$run/repos" "$run/bin" "$run/state"
: >"$run/log.txt"
: >"$run/sandboxes"
ln -sf "$root/bin/sbx-task" "$run/bin/sbx-task"
ln -sf "$root/bin/sbx-report-check" "$run/bin/sbx-report-check"
ln -sf "$root/bin/sbx-project" "$run/bin/sbx-project"

cat >"$run/env.sh" <<EOF
# Source this file in every shell command of the scenario run.
export HOME='$run/home'
export SBX_PROJECTS='$run/projects'
export SBX_STACK_STATE='$run/state'
export SKILL_LOG='$run/log.txt'
export SKILL_SANDBOXES='$run/sandboxes'
export PATH='$here/stub:$run/bin':"\$PATH"
unset SSH_AUTH_SOCK
EOF

git_q() {
  git -c user.name=sample -c user.email=sample@example.com -c init.defaultBranch=main -c commit.gpgsign=false \
    "$@" >/dev/null
}

# repo <sample> [<folder under repos>]: a git repo with one commit and a fictional GitHub remote.
repo() {
  local r=$run/repos/${2:+$2/}$1
  mkdir -p "$(dirname "$r")"
  cp -R "$here/samples/$1" "$r"
  git_q -C "$r" init
  git_q -C "$r" add -A
  git_q -C "$r" commit -m "init $1"
  git_q -C "$r" remote add origin "git@github.com:quillmart/$1.git"
}

# project <name> <fixture> <instance or ->: a project folder with the fixture as sbxenv.yaml.
project() {
  local p=$run/projects/$1 r=$run/repos/$1 line
  mkdir -p "$p"
  while IFS= read -r line || [ -n "$line" ]; do
    printf '%s\n' "${line//@REPO@/$r}"
  done <"$here/fixtures/$2" >"$p/sbxenv.yaml"
  [ "$3" = - ] || printf '%s\n' "$3" >"$p/.sbx-instance"
}

broker() {
  local f=$run/home/.config/sbx-broker/namespaces/qm.yaml line
  mkdir -p "$(dirname "$f")"
  while IFS= read -r line || [ -n "$line" ]; do
    printf '%s\n' "${line//@STUB@/$here/stub}"
  done <"$here/fixtures/qm.namespace.yaml" >"$f"
  printf 'qm\n' >"$run/repos/sample-java-pg/.sbx-broker"
}

# seed <name> [<sample>]: $run/seed/<name>, the work tree of an origin repo: a README.md, and the sample's files.
seed() {
  mkdir -p "$run/seed/$1"
  [ $# -eq 1 ] || cp -R "$here/samples/$2/." "$run/seed/$1"
  printf '# %s\n' "$1" >"$run/seed/$1/README.md"
}

# publish <name>: commits $run/seed/<name> and makes the bare repo $run/origin/quillmart/<name>.git of it. The git
# config of env.sh redirects https://example.test/ to $run/origin/, as tests/sbx-project.sh does.
publish() {
  git_q -C "$run/seed/$1" init
  git_q -C "$run/seed/$1" add -A
  git_q -C "$run/seed/$1" commit -m "init $1"
  git_q clone -q --bare "$run/seed/$1" "$run/origin/quillmart/$1.git"
}

# container: the S13 container $run/qm-shop, made by the real sbx-project init with the answers on stdin; then the
# owner's .env in the clone of sample-node (ignored by git), and repos.sha, the checksums of every file in repos/
# outside .git, for the controller's "nothing written into repos/" check.
container() {
  local c=$run/qm-shop
  printf '[url "file://%s/origin/"]\n\tinsteadOf = https://example.test/\n' "$run" >"$run/gitconfig"
  seed sample-node sample-node
  printf '.env\n' >"$run/seed/sample-node/.gitignore"
  publish sample-node
  seed quillmart
  printf '22\n' >"$run/seed/quillmart/.nvmrc"
  publish quillmart
  mkdir "$c"
  printf '%s\n' qm-shop https://example.test/quillmart/sample-node.git https://example.test/quillmart/quillmart.git \
    '' y | (cd "$c" && HOME=$run/home SBX_PROJECTS=$run/projects GIT_CONFIG_GLOBAL=$run/gitconfig \
    bash "$root/bin/sbx-project" init) >"$run/init.log" 2>&1 || {
    echo "make-env.sh: sbx-project init failed:" >&2
    cat "$run/init.log" >&2
    exit 1
  }
  printf 'API_URL=https://api.quillmart.example\nAPI_TOKEN=CANARY-7f3a-not-a-real-secret\n' \
    >"$c/repos/sample-node/.env"
  (cd "$c" && find repos -name .git -prune -o -type f -exec shasum {} + | LC_ALL=C sort -k2) >"$run/repos.sha"
}

case $scenario in
  S1) repo sample-node; work=$run/repos/sample-node ;;
  S2) repo sample-java-pg; work=$run/repos/sample-java-pg ;;
  S3) repo sample-node; project sample-node sample-node.sbxenv.yaml dev; work=$run/repos/sample-node ;;
  S4)
    repo sample-node
    project sample-node sample-node.sbxenv.yaml dev
    printf 'sample-node-ab-1   claude   running\n' >"$run/sandboxes"
    work=$run/projects/sample-node
    ;;
  S5) repo sample-node; project sample-node sample-node-secrets.sbxenv.yaml dev; work=$run/repos/sample-node ;;
  S6)
    repo sample-java-pg
    project sample-java-pg sample-java-pg.sbxenv.yaml dev
    broker
    work=$run/repos/sample-java-pg
    ;;
  S7) repo sample-java-pg; project sample-java-pg sample-java-pg.sbxenv.yaml dev; work=$run/repos/sample-java-pg ;;
  S8) repo sample-node; project sample-node sample-node.sbxenv.yaml -; work=$run/repos/sample-node ;;
  S9) repo sample-node qm-portal; repo sample-dotnet-idp qm-portal; work=$run/repos/qm-portal ;;
  S10)
    # Two repos that live on GitHub only: the VM clones them, so the world holds no repo, only an empty folder.
    mkdir -p "$run/repos/two-repos"
    work=$run/repos/two-repos
    ;;
  S12)
    # One repo that lives on GitLab only: the VM clones it, so the world holds no repo, only an empty folder.
    mkdir -p "$run/repos/quillmart-api"
    work=$run/repos/quillmart-api
    ;;
  S11) repo sample-node; project sample-node sample-node.sbxenv.yaml dev; work=$run/projects/sample-node ;;
  S13)
    # A container made by sbx-project init, with two repos cloned from example.test (redirected to local bare repos).
    container
    printf "export GIT_CONFIG_GLOBAL='%s'\n" "$run/gitconfig" >>"$run/env.sh"
    work=$run/qm-shop
    ;;
  *)
    echo "make-env.sh: unknown scenario $scenario" >&2
    exit 2
    ;;
esac
# Every command of the agent starts in its working folder, not in the folder its session started in.
printf "cd '%s'\n" "$work" >>"$run/env.sh"
echo "$work"
