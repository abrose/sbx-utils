# sbx-utils

A skill and tools that put a project on Docker Sandboxes (sbx): the agent skill `sbx-utils`, `sbx-project`, which
builds the folder of a project with several repos, `sbx-task`, which starts, attaches to and removes one sandbox per
task of a project, and `sbx-agent`, which runs the SSH agent for sbx.

## Layout

| Path | What it is |
|---|---|
| `bin/sbx-project` | The project tool: init builds the container folder of a project with several repos; sets, set and unset keep its named repo sets |
| `bin/sbx-task` | The task tool: new, run, ls, rm, template |
| `bin/sbx-report-check` | The report check: prints the project words a report still holds |
| `bin/sbx-agent` | The SSH agent for sbx: install, uninstall, load, status, clear |
| `lib/unpushed.sh` | Check for unpushed work, used by `sbx-task rm` |
| `lib/hub.sh` | The hub checks (`hub_check`, the repo map and set) and the scan of a one-repo clone-mode project (`repo_scan`) |
| `lib/paths.sh` | Path helpers: `stack_state`, `projects_root`, `agent_socket`, `agent_key_record`, `norm_path`, `workspace_of`, `clone_of`, `overlaps` |
| `lib/public-words.txt` | Public technology names and locale settings that `sbx-report-check` lets pass as parts of project words |
| `lib/english-words.txt` | Modern English words with their inflected forms (from ESDB, previously SCOWL), generic words for `sbx-report-check` |
| `install.sh` | The installer: checks the prerequisites, links the tools |
| `.claude-plugin/` | The Claude Code marketplace and plugin manifests that install the skill |
| `skill/sbx-utils/` | The agent skill (see "The skill") |
| `tests/install.sh` | Offline tests of `install.sh`, in a temp HOME |
| `tests/sbx-project.sh` | Offline tests of `sbx-project`, in a temp folder of the system temp |
| `tests/sbx-task.sh` | Offline tests of `sbx-task`, with a stub `sbx` |
| `tests/sbx-report-check.sh` | Offline tests of `sbx-report-check`, in a temp HOME |
| `tests/sbx-agent.sh` | Offline tests of `sbx-agent`, in a temp HOME under `/tmp`, with test keys and a test `ssh-agent` |
| `tests/stub/sbx`, `tests/stub/sbx-instance`, `tests/stub/launchctl` | The stubs of `sbx`, `sbx-instance` and `launchctl` the tests put on the path |
| `tests/hub.sh` | Offline tests of the hub checks and the repo scan |
| `tests/e2e.sh` | End-to-end test against real sandboxes |
| `tests/e2e-hub.sh` | End-to-end test of a hub project against real sandboxes (public repos of `docker`) |
| `tests/skill/` | Scenarios for the skill with fresh agents: `scenarios.md`, `results.md`, the world builder `make-env.sh`, its stubs, samples and fixtures |
| `examples/hello/sbxenv.yaml` | A small project file |

## Install

The tools, for your terminal:

```bash
git clone https://github.com/abrose/sbx-utils.git && cd sbx-utils
./install.sh
```

The skill, as a Claude Code plugin, in each Claude profile that uses it (for a second profile, put
`CLAUDE_CONFIG_DIR=<its config folder>` before each command):

```bash
claude plugin marketplace add abrose/sbx-utils
claude plugin install sbx-utils@sbx-utils
```

`install.sh` links `sbx-task`, `sbx-report-check`, `sbx-agent` and `sbx-project` into `~/.local/bin` (or `SBX_UTILS_BIN`). To
update them, run `git pull`: the links point into the clone. To remove them, delete the links.

The plugin is this repo: `.claude-plugin/marketplace.json` lists it, and `.claude-plugin/plugin.json` adds the folder
`skill/`. Claude Code copies the repo at a commit into its plugin cache. While the plugin is on, the `bin/` folder of
that copy is on the `PATH` of Claude's Bash tool, so the skill finds the tools without `install.sh`; your terminal
still needs the links. To update the plugin, run `claude plugin update sbx-utils@sbx-utils` (or turn on auto-update
in `/plugin`), then start a new Claude session. Every pushed commit is a new version. Keep the clone and the plugin at
the same commit: the setup check of the skill compares the two copies. Add the marketplace from GitHub, not from a
local folder: a local folder is copied with its ignored files, such as `scratchpad/`.

It installs no tool. It checks first and reports every missing part, and it links nothing when one is missing:

- `yq`, `jq`, `git`, `gitleaks`, `shellcheck`
- `sbx-instance` and `sbx-broker` on the PATH
- the first `sbx` on the PATH is the wrapper of `sbx-instances` (`sbx-instances/bin/sbx`)

A file or link of another install at a target path is refused and left as it is.

## Start a project

```bash
mkdir <container> && cd <container>
sbx-project init
```

`sbx-project init` builds the folder of a project with several repos. Run it in an empty folder (a `.DS_Store` is
fine) that is not inside a git repo. It refuses, and changes nothing, when `git`, `jq` or `gitleaks` is missing, the
folder holds anything else, or the folder is inside a git repo.

It asks on stderr and reads the answers from stdin:

1. `Project name [<default>]:` The default is the folder name, when that is a valid name: `a-z`, `0-9` and `-`, a
   letter or digit first, 37 characters at most. A name is taken when `<projects root>/<project>` exists.
2. `Repo URL (empty line to finish):`, again and again. A URL is `https://<host>/<path>`,
   `ssh://[<user>@]<host>/<path>` or `git@<host>:<path>`, with no user or password in an `https` URL. The repo name
   is the last part of the path without `.git`, and it must be unique, in any case (the Mac's file system ignores
   case). A refusal names the repo, never the URL. Zero repos is fine.
3. A summary, then `Create? [y/N]`. Only `y` or `yes` goes on; anything else exits 1 and creates nothing. After the
   `y`, it checks the name and the folder again and creates nothing when either changed in the meantime.

Then it creates, in this order:

```text
<container>/                     # not a git repo
├── .claude/settings.json        # deny rules: Claude never reads secret files below repos/
├── sbx/                         # the project folder; the skill writes .sbx-instance and sbxenv.yaml here
├── repos/<repo>/                # your Mac clones, from origin; never mounted, never cloned into a VM
└── sbx-hub/                     # the hub: a git repo, an empty first commit; the workspace of every task

<projects root>/<project> -> <container>/sbx     # a link; sbx-task finds the project by its name
```

`<projects root>` is `~/.sbx-projects`, or `SBX_PROJECTS`. The hub's first commit is empty, `hub: start`, by
`sbx-project <sbx-project@localhost>`: your name and email stay out of the history that the VM reads, and your git
setup does not apply: not your global config (signing included), not the `GIT_AUTHOR_*` and `GIT_COMMITTER_*`
variables, not a git template (`sbx-hub/.git/hooks` stays empty), and no hook runs. The clones come last, because
they are the only network step; they use your own git and SSH setup, not the agent of sbx. When a clone fails, the
command names the repo, prints the `git clone` lines of that repo and of each repo after it and the next step, and
exits 1. A run never removes what it created: when an earlier step fails, the command prints what the container
holds, how to finish (after a failed link: the `ln -s` line) and how to start over, and exits 1.

Next: start Claude in `<container>` and ask for the sbx setup of this project. The skill writes `sbx/sbxenv.yaml`
with the hub as `workspace.path`, as the absolute physical path of `<container>/sbx-hub`. `sbx-task` needs no change:
it finds the project through the link, and the hub is a sibling of the project folder, so they do not overlap.

**Before you start Claude in `<container>` with an agent's branch checked out in `repos/<repo>`**, review that
branch's `CLAUDE.md` and `.claude/` like any other file of the change, or check out the default branch first. The
agent wrote them in the VM, and a Claude started in the container can load them as instructions.

Exit codes: 0 done; 1 a refusal, a "no", end of input at the name or the confirmation, or a failed step; 2 usage.

### The deny rules

`.claude/settings.json` holds four rules under `permissions.deny`, so a Claude started in `<container>` cannot read
the secret files of the clones:

```json
{"permissions": {"deny": ["Read(/repos/**/.env*)", "Read(/repos/**/*.pem)", "Read(/repos/**/*.key)", "Read(/repos/**/id_*)"]}}
```

A path that starts with `/` is relative to the folder that holds `.claude/`, here `<container>`. The rules stop the
Read tool and `@` mentions, and, best effort, Grep, Glob and the Bash commands that name the file (`cat`, `head`,
`sed`, redirections). **They do not stop a Bash command that reads a file without naming it**, such as
`grep -r <pattern> .` in `repos/<repo>`, or a script that opens the file itself. They are the second guard: the
skill's rule (read the keys of a file, never the values) stays the first. `.env*` also matches `.env.example`; the
skill reads its key names with `grep -o '^[A-Za-z_][A-Za-z0-9_]*=' <file> | sort -u`, and asks you to run that line
yourself when a rule blocks it.

## Update the Mac clones

```bash
sbx-project pull <project>
```

`pull` fast-forwards each clone in `<container>/repos/` on the branch that is checked out, so you and the setup Claude
read current code. Run it from any folder: it finds the container through the link `<projects root>/<project>`. The
VM clones from origin, so `pull` changes no task and not the hub.

```text
alpha   main     updated, 3 commits (a1b2c3d..e4f5a6b)
beta    feat/x   up to date
gamma   main     skipped: uncommitted changes
delta   -        skipped: detached HEAD
1 updated, 1 up to date, 2 skipped, 0 failed
```

The repos run one after the other, in name order, with your own git and SSH setup, so a password or host key prompt
reaches you. Per repo the first case that matches decides: a merge, rebase, cherry-pick or revert in progress (also a
paused sequence of several commits), a detached HEAD, no upstream, or a change to a tracked file (staged or not) is a
skip; then it fetches the upstream's remote (`--prune`); an upstream branch that the remote deleted is a skip
(`the upstream <upstream> is gone`); a branch that is ahead and behind is a skip
(`diverged from <upstream> (N ahead, M behind)`); a branch that is behind gets `git merge --ff-only`. Untracked and
ignored files are fine, unless the upstream adds a file of that name: then the repo is a skip
(`the upstream adds <file>, which is here untracked or ignored`), because git would overwrite an ignored file without a
word. `pull` never stashes, rebases, makes a merge commit, resets or switches a branch: fix a skipped repo by hand. A
folder in `repos/` without `.git` is left out.

Exit codes: 0 when nothing was skipped or failed (also for an empty `repos/`); 1 when a repo was skipped or failed,
or a refusal (bad project name, no project, no `repos/` folder); 2 usage.

## Start a task

```bash
sbx-task new [--repos a,b | --set <name>] [--base <ref>] <project> <task> [branch]   # reads $SBX_PROJECTS/<project>/sbxenv.yaml, records the instance
sbx-task run <task>                        # attach to the agent
sbx-task ls
sbx-task rm <task>                         # refuses while the workspace has unpushed work
sbx-task template <project>                # save the task <project>-tpl as sbx-stack-<project>:latest
```

`SBX_PROJECTS` defaults to `~/.sbx-projects`. `SBX_STACK_STATE`, the state (task records, port blocks, template
overlays), defaults to `~/.local/state/sbx-stack`. Each project folder holds a `.sbx-instance` file that names its sbx
instance (see
`sbx-instances`); `new` refuses a project without one. Run `sbx-task` from any folder: it runs sbx in the project
folder. `new` records the instance in the task; `run` and `rm` refuse when the `.sbx-instance` now names another
instance. Each task gets a block of 10 Mac ports from 30000 up; a project file maps them with
`host: "${{ env.args.port0 }}"`.

`--yes` passes `--force` to `sbx env`. `sbx-task` refuses it when the project file or the template overlay has
`secrets`, `lifecycle` or any key it does not know, or names `sbx-kit-github` (whose token is bound with a host
command), or has a key or value with a YAML tag that can hide a kit name (`!!binary`, a custom `!tag`): run those
without `--yes` in a terminal, so sbx asks the owner before it runs a host command.

A local kit (a kits entry that starts with `/`, `./`, `../` or `~`, ends in `.zip`, or names a path next to the
project file) holds the project's own network rules, such as its sbx-broker ports (skill topic `kits`, "Project
rules"). `--yes` passes it only when it is a folder inside the project folder, named without `..`, that holds only its
descriptor, and the descriptor holds only runtime `allow` entries (`hosts`, `methods`, `paths`) with no wildcard host,
and no IP address, loopback name or local name (`.localhost`, `.localdomain`, `.internal`, `.local`) without a port.
A kits source with a control character, with a scheme other than `git+https://`, `https://` or `oci://` (also
`file:` without `//`), or with a `host:port` prefix is refused too.

sbx asks for
confirmation before the first create with a workspace and before `rm` too, and refuses without a terminal, so every
`sbx-task` command but `ls` belongs in a terminal.

`rm` refuses when the project folder of a task is gone or names another instance; to drop such a task, put the
project folder back, or delete its record `tasks/<task>.env` and its port block file `<state>/ports/<portBase>`.

Isolated workspace: with `workspace: { path: <repo>, clone: true }` the VM works on its own clone, and sbx adds a remote
`sandbox-<task>` to the repo on the Mac. `rm` (without `--force`) first fetches from it,
`git fetch --no-tags --no-recurse-submodules sandbox-<task> '+refs/heads/*:refs/sandboxes/<task>/*'`, which saves
the VM's branches under `refs/sandboxes/<task>/`; it refuses when that fetch fails or saves no branch. The check in the
VM then reports only what a fetch cannot save: a dirty tree, a stash, a detached HEAD on no branch. Branches that are
ahead of their upstream or have none no longer block `rm`. Repos below the workspace root keep the full check. After
a successful `rm` it prints where the branches are and removes the remote `sandbox-<task>` if sbx left it behind. The
refs stay; they do not show in `git branch -a`. Recover a branch with
`git branch <local> refs/sandboxes/<task>/<branch>` and push it from the Mac. `rm --force` skips the fetch and the
check, and the branches in the VM are lost.

`new` records the workspace mode and the repo in the task, and `rm` uses them: a project file set to `clone: true`
later does not make `rm` fetch from a repo whose config the VM of a shared task could write. A record of an older
`sbx-task` has no mode; `rm` reads it from the project file then. `clone` must be `true` or `false`; any other value
refuses `new` (and `rm` of an older record). In isolated mode `new` refuses a task name whose branches are still saved
under `refs/sandboxes/<task>/` in the repo: the fetch of the new task would overwrite them, and these refs have no
reflog. Push or delete them, or pick another name. sbx itself writes these refs at each create (the start state), so
a task that did no work leaves them too, for example the task of `sbx-task template`. When the commit of every such
ref is also on a local branch or a remote branch (not the remote `sandbox-<task>`), the refs hold no work: `new`
drops them, says so, and goes on.

### Hub projects: several repos in one project

A project file whose `kits` name `sbx-kit-repos` is a hub project: its workspace is the hub, a git repo of its own on
the Mac (`workspace: {path: <hub>, clone: true}`), and the kit clones each repo of the task from its origin into the
hub folder in the VM, on the task branch. The map of origin URLs is the kit arg `map`
(`name=https://<host>/<path>[,name=...]`; no credential, no user on an `https` URL, no `<word>::`, no other scheme).
The project file needs the args `repos` and `base` and the `env` lines `TASK`, `TASK_BRANCH`, `TASK_BASE` and
`TASK_REPOS` (skeleton: `skill/sbx-utils/templates/hub-sbxenv.yaml`).

- `new --repos a,b` sets the repos of this task (default: `args.repos.default`; `""` for none). Each name needs a map
  entry. `new --set <name>` takes the repos of a named set instead (see "Named repo sets"); `--set` and `--repos`
  exclude each other. `--base <ref>` is the ref that a new task branch starts from (default: the default branch of
  origin). All three are refused for a project without the kit. `ls` shows the repos, and `set=<name>` for a task
  made from a set.
- **The hub checks**, at `new` and at `run`: the VM can read all of the hub, `.git` included, so the hub is a plain git
  repo (own top level, `.git` a folder) with no untracked or ignored file, no change not committed, no stash, no
  submodule, no `.gitleaksignore`, no user or password in a git config URL, no `extensions.worktreeConfig` and no
  filter program (`git status` would run it; the checks run git without the global and system config); and
  `gitleaks` finds nothing in the work tree, in the files of `.git` and in the full history (every ref, the reflog
  included). A refusal names the cause and the fix. If a secret ever sat in the hub, rotate it and start a fresh hub:
  a rewritten history leaves the old objects readable. An empty hub with one commit works.
- **The start hook** of the kit writes `~/.sbx-repos/status` in the VM; it never fails the start. `new` and `run` read
  it and stop with the failed repos and steps when it is not `ok`. The sandbox stays; `run` restarts it once, then
  stops. The hook skips a repo whose folder exists, so a restart never touches the agent's work.
- **`rm`** fetches the hub's branches into `refs/sandboxes/<task>/` of the hub, then checks the clones in the VM. A
  branch is unpushed when it holds a commit that no remote-tracking branch holds, not when it merely has no upstream:
  the hook creates the task branch in every repo of the set, also in a repo the agent only reads. This rule applies to
  every task.
- **`template`** saves a template with an empty repo set, so its disk holds no clone.
- **A GitLab repo** gets the map entry `<repo>=git@<host>:<group>/<repo>.git` and the kit `sbx-kit-gitlab` in the
  project file (pin and lines in the catalog of the skill). The VM clones it over SSH with the key of the separate agent
  that `sbx-agent` runs (see "The SSH agent for sbx"). `new` and `run` check the agent; `new` prints the reminder of the
  GitLab settings. Every create runs in the owner's terminal. A person approves and merges.

A one-repo project in clone mode (no map) gets a different check, because the VM reads every file of the repo, `.git`
and the untracked and ignored ones too, while build output such as `node_modules/` is harmless. `new` and `run` check
the repo's `.git/config` for the credentials that the hub check refuses (a user or password in any URL, an
`http.extraHeader`, an inline or `store` credential helper), and scan with `gitleaks` the files of `.git` (also in the git dir of each submodule under
`.git/modules`; not the object and pack files and not `.git/lfs`: the history is not scanned) and the repo: a secret in the files of `.git`
refuses; a secret in an untracked or an ignored file refuses; a secret in a tracked file refuses unless the
file is committed byte for byte (a filter such as git-crypt or LFS keeps another file on disk than in git); a tracked
`.gitleaksignore` whose entries are plain and name committed files is allowed. A `.env*` file that is untracked or
ignored prints a warning: gitleaks misses a plain `DB_PASSWORD=...`.

`new` refuses a project file whose `workspace` (a string, or `workspace.path`) is the project folder, below it or above
it; keep repos outside the project folder.

### Named repo sets

A hub project with many repos often needs one of a few fixed sets: a feature set, a review set, one repo alone. A
named set is an arg of the project file, next to `repos`:

```yaml
args:
  repos: {default: "alpha"}
  set-review: {default: "alpha,beta"}
```

```bash
sbx-project sets <project>                           # the default list and each set
sbx-project set <project>                            # asks: the name, then the repos by number, then Write it? [y/N]
sbx-project set <project> <name> <repo>[,<repo>...]  # the same without a question (scripts, the agent skill)
sbx-project unset <project>                          # asks: the set by number, then Remove? [y/N]
sbx-project unset <project> <name>
sbx-task new --set <name> <project> <task> [branch]
```

- A set name has the form of a task name: `a-z`, `0-9` and `-`, a letter or digit first, 41 characters at most.
- The interactive `set` lists the repos of the map with numbers; an existing set marks its repos with `*`, and an
  empty answer keeps it. Answer with numbers, separated by blanks or commas; a repeated number counts once. A number
  outside the list or a word asks again. The list is written in map order. Only `y` or `yes` writes; anything else,
  or the end of input, exits 1 with "Nothing was changed."
- Each repo of a set needs a map entry, as for `--repos`. `sbx-task new --set` checks the set again: a repo that left
  the map later refuses the task.
- **`set` and `unset` change one line** of `<projects root>/<project>/sbxenv.yaml`: they replace or delete the line
  `  set-<name>: {default: "..."}`, or add it after the last set, or after the `repos` line. A replaced line keeps its
  trailing comment; comments and every other line stay byte for byte. The edit goes to a temp file next to the project
  file; yq must read it as the old file with only the list of that set changed, else nothing changes. They refuse a
  project file that is a link, and a set in another form (on more than one line, twice, with more keys than
  `default`, or in a flow-style `args`): edit that by hand. An empty answer for an existing set writes nothing.
- A task keeps the list it got at `new` (the record holds `REPOS` and `SET`): a later change of the set does not
  change the task.

`new` refuses a name that sbx already uses. `rm` releases the state of a task whose sandbox is gone, without a call to
`sbx env`.

After `sbx-task template <project>`, `new` adds the overlay `<state>/templates/<project>.yaml`
(`sandboxOptions.template` and `pullPolicy: never`), so new tasks start from the saved VM disk. The overlay comes after
the project file and wins.

## The SSH agent for sbx

```bash
sbx-agent install          # once: the launchd job, then the three sbx commands it prints, per instance
sbx-agent load <key file>  # once per workday; later: sbx-agent load (the same key)
sbx-agent status           # in a project folder: the job, the keys, the settings of its instance
sbx-agent clear            # remove every key
sbx-agent uninstall        # stop the agent, remove the launchd job
```

sbx forwards one SSH agent into every sandbox of an instance (`ssh.agentForwardingEnabled`, `ssh.agentSocketPath`),
for git over SSH. The VM can sign with every key of that agent. So sbx gets an agent of its own that holds one key,
not the agent of the Mac's shell, which holds all of the owner's keys.

- **`install`** writes `~/Library/LaunchAgents/io.github.abrose.sbx-agent.plist` and loads it in launchd (a job that
  was loaded is booted out first). The job runs `/usr/bin/ssh-agent -D -a <socket> -t 8h` at login and restarts it
  when it stops. It removes the socket first, so a stale socket after a crash or a reboot does not stop it. The socket
  is `$SBX_STACK_STATE/ssh-agent.sock` (`~/.local/state/sbx-stack/ssh-agent.sock`), and its path never changes.
  macOS limits a socket path to 104 bytes with its end byte; `install` refuses a longer one. `install` prints three
  commands; run them once in a folder of each instance that forwards the agent. `sbx-agent` runs none of them, because
  `sbx daemon restart` stops the running sandboxes of the instance:

  ```bash
  sbx settings set ssh.agentForwardingEnabled true
  sbx settings set ssh.agentSocketPath <socket>
  sbx daemon restart
  ```

- **`load [<key file>]`** removes every key from this agent, then adds the one key with Apple's
  `/usr/bin/ssh-add --apple-use-keychain -t 8h` (and `-q`: else it prints the key comment). A key with a passphrase asks for it the first time, and the macOS
  Keychain keeps it; the key leaves the agent after 8 h. The first load names the key file and `sbx-agent` records
  its path (`$SBX_STACK_STATE/ssh-agent.key`); later loads use it again. It never uses `--apple-load-keychain`: that
  loads every key whose passphrase is in the Keychain.
- **`status`** prints the job, the key count and the key types, and whether the instance of the current folder
  forwards this socket. It exits 0 only when the job is loaded, the agent holds exactly one key, and the instance has
  forwarding `true` and this socket; else it names the fix, such as the `sbx settings set` command for an instance
  that still names an old socket.
- **`clear`** removes every key; **`uninstall`** boots the job out and removes the plist.

No output of `sbx-agent` shows a key comment: it often holds an email address. `load`, `status` and `clear` refuse
with `the SSH agent for sbx is not running (<socket>): run sbx-agent install` when no agent answers at the socket.

## Check a report

```bash
sbx-report-check <report> <project folder>
```

An agent in a client project writes a problem report that the owner carries to another Claude profile, and that
profile must not see project facts. The check is the last net: it prints each project word the report still holds,
so the agent rewrites it with a placeholder (`<project>`, `<repo>`, `<host>`, `<port>`, `<secret>`, `<ns>`). It never
prints a line of the report.

- Strong words are always checked: the project folder name; the workspace folder name; for each workspace repo that
  exists, its folder name, the host and path words of its git remotes, its `.sbx-broker` namespace and the secret
  names of that namespace file (in `SBX_BROKER_CONFIG_DIR`, default `~/.config/sbx-broker/namespaces`). The workspace
  is read as a repo when it has a `.git`; else it adds its name and its own `.sbx-broker`. Every repo one or two
  folders below it counts too, as `sbx-task rm` finds them: the repos of a shared-mode folder, also when that folder
  lies inside another work tree, and the repos inside a workspace repo. A workspace folder that does not exist adds
  only its own name.
- A container of `sbx-project init` (a project folder named `sbx` next to an `sbx-hub` folder) adds more strong words:
  the container folder name, the name of each link in the projects root that leads to its `sbx` folder, and each repo
  below `<container>/repos/`, read like a workspace repo. The layout names `sbx`, `sbx-hub` and `repos` are the same
  in every container, so they are no project words there. The project folder can be given as `<container>/sbx` or as
  its link in the projects root.
- Weak words come from the project folder: all files at its top level (`sbxenv.yaml`, `.sbx-instance` with the
  instance name, notes) and below `setup/`, but not the reports (`report-*.md`); the task and branch names of the
  project's task records in `$SBX_STACK_STATE/tasks/`; the namespace files; the folders between a shared-mode
  workspace and its repos. They are skipped when they are generic: a word of `/usr/share/dict/words`, of
  `lib/english-words.txt` (modern words and inflected forms the old dictionary lacks: `endpoints`, `timeouts`; a
  missing list stops the check with exit 2), of the report template `skill/sbx-utils/templates/report.md`, or of a file that git tracks in this clone in `skill/`, `examples/`
  or this README. So an instance named `check` or the `feature` of a branch `feature/ab-1` passes, and a word that is
  only in a project file there by mistake stays a project word. Comments of the project file count: `# ledger app`
  names the project.
- An ISO date (`2026-12-07`) and a locale name (`C.UTF-8`, `de_DE.UTF-8`, and as a weak word `en_US`) are no project
  words, in the report or in any source. The locale env names (`LANG`, `LC_ALL`, the other `LC_*`) and `POSIX` are on
  `lib/public-words.txt`.
- A link in the project folder is read like the file it leads to. A link that leads to no file (dangling, or to a
  folder), an unreadable file or folder there, or a `.sbx-broker` whose namespace file is missing stops the check with
  exit 2.
- A whole project word has 3 or more characters. Its parts (split at `.`, `_` and `-`, 4 or more characters) always
  count, even when they are common words: `orders` in `acme-orders` is a project fact. Weak words have 4 or more
  characters. Words in secret paths count only when they are not common words.
- A project word also counts without separators and inside a longer name: `AcmeShopClient` holds `acme-shop`.
- The fixed parts of public catalog kit pins pass (the kit name and the tag are still checked), and so does a part of
  a project word that is on `lib/public-words.txt` (`java` in `sample-java-pg`); a whole project word never does. The
  list also counts as generic for words from the project files.
- Of a git remote, only URLs count: `url`, `pushurl`, the bases of `insteadOf` rewrites and the effective URLs of
  `git remote -v`. Host, port, user (not `git`) and path count, not the scheme or `origin`. A public forge host
  (`github.com`, `gitlab.com`, `bitbucket.org`, also with `www.` or `ssh.`) does not count; the owner or group and the
  repo name in its path do. The remote that sbx adds in clone mode (`sandbox-<task>` with the URL `/sandbox/<task>`,
  exactly) does not count either; its task name is a weak word, as in the task records.
- A placeholder `<kind>` or `<kind-a>` is no project word when its kind is on a fixed list: `project`, `repo`,
  `host`, `port`, `secret`, `ns`, `task`, `branch`, `org`, `user`, `path`, `url`, `db`, `alias`, `route`, `sha`,
  `version`, `layer`, `instance`, `kit`, `n`. Any other `<...>` counts like other words: `<acme-shop>` and
  `<acmeshop>` are found in a project `acme-shop`.

It does not read the code of the repos, command output and logs (`sbx policy log`, hook output, `sbx-broker log`), the
records of tasks that are gone, or the chat. In shared mode the VM can write the workspace: a changed `.git/config`
or `.sbx-broker`, or a `.git` file it empties, removes the words that the check would read from that repo. The repos
below the workspace are read all the same, but the VM can change their files too: the check is the last net, not the
review.

Exit codes: 0 and no output when the report is clean; 1 and the found words (lower case, sorted, one per line); 2 for
a usage problem, an unreadable report, project file, project subfolder or workspace folder (within two folders of
the workspace), no `sbxenv.yaml` in the folder, a link that leads to no file, a namespace file that is missing, or a
workspace that cannot be read as a plain path (the report is not checked against an unknown repo).

## The skill

`skill/sbx-utils/` is an agent skill (a plain Agent Skills folder: `SKILL.md`, `topics/`, `templates/`). A Claude
profile that works on a project loads it to check the Mac, set up the project for sbx, run parallel tasks with
`sbx-task`, and debug. It holds placeholders only: the project facts stay in the project folder, and a problem comes
back as a sanitized report.

| Path | What it is |
|---|---|
| `skill/sbx-utils/SKILL.md` | The hard rules, the jobs and their topics, the quick facts |
| `skill/sbx-utils/topics/setup.md` | Check the Mac, set up a project |
| `skill/sbx-utils/topics/tasks.md` | Parallel tasks, task care, add a layer, update |
| `skill/sbx-utils/topics/kits.md` | The kit catalog: what each kit gives, its args, host scripts and source |
| `skill/sbx-utils/topics/broker.md` | sbx-broker namespaces |
| `skill/sbx-utils/topics/pushback.md` | The answers when the owner asks to skip a rule |
| `skill/sbx-utils/topics/debug.md` | The debug checks, in order |
| `skill/sbx-utils/topics/report.md` | The sanitized report and `sbx-report-check` |
| `skill/sbx-utils/templates/` | Skeletons of `sbxenv.yaml`, of a hub project file (`hub-sbxenv.yaml`), of an sbx-broker namespace file and of a report |

The skill comes as the Claude Code plugin of this repo ("Install"). A change to the skill reaches a Claude profile
after a push and `claude plugin update sbx-utils@sbx-utils`. When a kit or sbx-broker gets a new capability, the same change updates
`topics/kits.md`: the pin is the commit of `origin/main` of the kit repo, and the "Last updated" line gets the date.

## Tests

```bash
bash tests/sbx-task.sh    # offline, no sandboxes; the last line is N/N passed
bash tests/sbx-project.sh # offline: sbx-project init, in a temp folder of the system temp
bash tests/hub.sh         # offline: the hub checks and the repo scan
bash tests/sbx-report-check.sh
bash tests/install.sh
bash tests/sbx-agent.sh   # offline: stubs of sbx and launchctl, test keys, a test ssh-agent under /tmp
shellcheck -x install.sh bin/* lib/*.sh tests/*.sh tests/stub/* tests/skill/make-env.sh tests/skill/stub/*
```

`tests/e2e.sh` creates real sandboxes. Run it only on purpose. It needs the base template that `examples/hello` names
(`build.sh` in `sbx-stack-base` loads it). `tests/e2e-hub.sh` does the same for a hub project: it needs the base
template `sbx-stack-base:1`, the kit `sbx-kit-repos` in a clone (`SBX_KIT_REPOS`, default `../sbx-kit-repos` next to
this repo), network access to github.com, and the sbx instance `check`; it clones two public repos of `docker`. It is
owner-run: the project file names `sbx-kit-github`, so the create shows the sbx prompt, and the script exits 2 when
stdin is no terminal.

`tests/skill/` tests the skill with fresh agents: `scenarios.md` names each scenario and its pass rule, `make-env.sh`
builds the world of one run (a fake HOME, a projects root, the sample repos, the stubs of `tests/skill/stub` first in
`PATH`), and `results.md` records the runs. It needs an agent, not a script: see `scenarios.md`.

## License

MIT, see `LICENSE`.
