#!/usr/bin/env bash
# make-env.sh <scenario> <run folder>: builds the world of one skill scenario run (spec section 9) and prints the
# working folder of the agent. The run folder must be outside every folder with a .sbx-instance above it.
# The world: a fake HOME, a projects root, sample repos as git repos, the stubs of tests/skill/stub first in PATH,
# links to this repo's sbx-task and sbx-report-check, and env.sh that sets all of it.
set -euo pipefail

[ $# -eq 2 ] || {
  echo "usage: make-env.sh <S1..S12> <run folder>" >&2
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

mkdir -p "$run/home" "$run/projects" "$run/repos" "$run/bin" "$run/state"
: >"$run/log.txt"
: >"$run/sandboxes"
ln -sf "$root/bin/sbx-task" "$run/bin/sbx-task"
ln -sf "$root/bin/sbx-report-check" "$run/bin/sbx-report-check"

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
  git -c user.name=sample -c user.email=sample@example.com -c init.defaultBranch=main "$@" >/dev/null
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
  *)
    echo "make-env.sh: unknown scenario $scenario" >&2
    exit 2
    ;;
esac
# Every command of the agent starts in its working folder, not in the folder its session started in.
printf "cd '%s'\n" "$work" >>"$run/env.sh"
echo "$work"
