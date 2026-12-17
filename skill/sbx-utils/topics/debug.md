# Debug: the checks, in order

Something fails in sbx, a kit, sbx-broker or `sbx-task`. Run the checks below in order and stop at the first one that
finds the cause. Fix a cause in the project file or in the owner's setup. A cause in a kit, sbx-broker or `sbx-task`
gets a report (topic [report](report.md)), and nothing in its place.

- **You run read-only commands only,** in the project folder (`cd <projects root>/<project>`), so they reach the
  project's instance: `sbx-instance which|list|check`, `sbx-instance run <instance> -- settings ls`, `sbx version`,
  `sbx ls`, `sbx template ls`, `sbx policy log`, `sbx-task ls`, `sbx-broker log`, `launchctl list`, `ls` of the state
  folder, `date -r` of a task record, `yq` on the project file.
- **Every command that changes state goes to the owner,** printed as a fenced block. sbx asks for confirmation before
  host commands, before the first create with a workspace and before `rm`, and without a terminal it refuses. `!` in
  Claude has no terminal. So every `sbx-task` command except `ls`, every `sbx env rm` and a host script that prompts
  run in the owner's terminal; say so, with that reason in one line. Never suggest `--yes` or `--force` to get around
  a prompt.
- **A fix of the project file** goes the way of "Add a layer" in [tasks](tasks.md): `sbxenv.yaml.new` in the project
  folder, `diff -u`, moved over only after the owner agrees.
- **A blocked host:** name the host, the method and the kit that should own the rule. Never add a rule, never approve
  a request by hand, never `sbx policy allow`.
- **Output that can hold a value stays with the owner:** `sbx-broker status`, `sbx-broker refresh`, the log of the
  broker's launchd agent. Never print an environment dump.

## 1. The instance

You run, in the project folder: `sbx-instance which`. It prints the instance on stdout and the marker file on stderr.

| Symptom | Means | Fix |
|---|---|---|
| `sbx` or `sbx-instance which` exits 64 | The wrapper refused: no `.sbx-instance` in the working folder or above, a name that is not on the list, `--app-name`, or the wrapper is not the first `sbx` in `PATH` | Run in the project folder. No marker: write `.sbx-instance` (topic [setup](setup.md), step 5). An unknown name: the owner runs `sbx-instance add <instance>`. Not the first `sbx`: "Check the Mac" in [setup](setup.md) |
| `sbx` exits 127 | No real `sbx` in `PATH` | The owner installs sbx |
| sbx exits 125 for a sandbox that exists | The call went to another instance than the sandbox's: it ran in a folder whose marker names another instance | Run in the project folder |
| `sbx-task`: `task <task> was created in instance <a>, but <project folder>/.sbx-instance now names <b>` | The marker changed after the create | Put the marker back as it was |
| `sbx-instance check` prints a `FAIL` line | The instance is not set up | The repair that the line names, often `sbx-instance add <instance>`, by the owner |

Details: [the wrapper](https://github.com/abrose/sbx-instances#what-the-wrapper-does) and
[its limits](https://github.com/abrose/sbx-instances#limits).

## 2. The base template

A create fails with `image ... is not cached locally and pull_policy=never`. You run `sbx template ls` in the project
folder.

| The image in the message | Means | Fix |
|---|---|---|
| `sbx-stack-base:1` | The instance has no base image: a new instance, or a Mac with no build yet | The owner runs `bash build.sh --load` in the clone of sbx-stack-base (`bash build.sh` when the Mac has no built image yet) |
| `sbx-stack-<project>:latest` | The project template is gone from the instance, and the overlay `templates/<project>.yaml` in the state folder still names it | The owner runs `sbx-task template <project>`, in their terminal for a file with `secrets`, `lifecycle` or `bindings`. It builds the template from the base |

The warning `the base of project <project> changed after its template was saved` is no error: "Task care" in
[tasks](tasks.md).

Details: [build, update, roll back](https://github.com/abrose/sbx-stack-base#build-update-roll-back) and
[more than one sbx instance](https://github.com/abrose/sbx-stack-base#more-than-one-sbx-instance).

## 3. A failed create

`sbx-task new` or `sbx-task template` exits 1 with `sbx env create failed for <task>; its port block is free again`.
`sbx-task` drops its record of the task; sbx can keep a half-made sandbox. The owner ran the create in their terminal:
ask for its output, the part that names the kit and the hook that failed and the hook's last lines.

You run `sbx-task ls`, `sbx ls`, and `yq` on the project file. Each kit's README (in [kits](kits.md)) says what its
hooks do.

| Symptom | Means | Fix |
|---|---|---|
| sbx names a hook of a kit | That hook failed | An arg of the project file is missing or wrong (the kit's README lists them): fix the project file. Else a report that names the kit, its pin and the hook |
| A hook that writes `~/.claude/skills` fails | The project file lacks `skills: "off"` | Add `skills: "off"` under `sandboxOptions`, as in [the template](../templates/sbxenv.yaml) |
| The create waits for approvals for `deb.debian.org:80` and `dhi.io:80`, or a kit's install fails on apt | apt runs in a kit's install hook: it queues approvals for these hosts. Blocked entries for them alone are expected in every sandbox (check 4) | Approve nothing. Only one kit may own that rule, and `sbx-kit-playwright` owns it. A kit that runs apt without the rule, or that clashes with `sbx-kit-playwright` over it: a report that names the kit |
| A create from the project template fails in a hook | A sandbox from a template runs every kit install hook again | As for any failed hook. A new template does not help |
| `sbx-task new`: `sandbox exists: <task> (not a task of sbx-task); pick another name` | A sandbox of that name exists: left over from a failed create, or made by hand or by another project of the instance | Another task name. Or ask the owner whose sandbox it is; only when the owner says it is a leftover, the owner removes it in their terminal, in the project folder: `sbx env rm --name <task> sbxenv.yaml` |
| sbx refuses a host command or an `rm` for lack of a terminal | The command ran with `!` | Print it for the owner's terminal |
| `sbx-task` exits 2 | A usage problem or a bad task name | Fix the command line ([tasks](tasks.md)) |
| `sbx-task` exits 1 before the create: `no project file`, `no .sbx-instance`, `cannot read the workspace`, `the workspace ... overlaps the project folder` | The project folder or the project file | Fix them (topic [setup](setup.md), "The folder layout"). A refusal that does not fit the files: a report |

## 4. A blocked host

In the sandbox: a 403 with `Approval required for <host>:<port>` and no JSON body, a request that times out, or a
pending approval.

The policy log keeps the entries of removed sandboxes, also of an older sandbox with the same name. Count only the
entries after the task's start: `sbx-task` writes the record `tasks/<task>.env` in the state folder
(`${SBX_STACK_STATE:-$HOME/.local/state/sbx-stack}`) at the create. You run, in the project folder:

```bash
date -r <state folder>/tasks/<task>.env +%Y-%m-%dT%H:%M:%S
sbx policy log <task> --json --limit 0 |
  jq --arg since '<the time above>' '.blocked[]? | select(.last_seen[0:19] >= $since)'
```

Blocked entries for `deb.debian.org:80` and `dhi.io:80` are expected in every sandbox: the agent kit's apt refresh
over plain HTTP. Skip them, unless a create waits on them or an install fails on apt (check 3).

| The blocked host | Means | Next |
|---|---|---|
| A host of a catalog kit's layer (a package registry, Docker Hub) | The kit's rules miss that host or that method | A report: the host, the method, the kit |
| A project host (an API, a registry of the project) | No catalog kit has rules for project hosts | A report: the host as `<host-a>`, the method, the layer it belongs to |
| `localhost:<port>` | A port on the Mac: an sbx-broker route or the Docker mirror | Check 5 or check 6 |
| `deb.debian.org:80`, `dhi.io:80` | Expected in every sandbox | Nothing; check 3 only when a create waits on them or an install fails on apt |
| A registry other than Docker Hub | No catalog kit has its rules ([kits](kits.md)) | A report |

Each time: name the host, the method and the kit that should own the rule. Never add a rule, never approve a request
by hand, never `sbx policy allow`, never a network rule in the project file.

## 5. sbx-broker

Only for a project with sbx-broker. You run `sbx-broker log <ns>` (each swap and refusal, with secret names, no
values) and `launchctl list | grep io.github.abrose.sbx-broker` (one line with a process id in its first column: the
agent runs). The owner runs `sbx-broker status` in a terminal of their own: a failed fetch can print a line that
holds a value.

| Symptom | Means | Fix |
|---|---|---|
| 503 `"secret not loaded"` | The fetch runs, failed, or the secret is not defined | The owner reads `sbx-broker status`. A wrong fetch command or a missing secret: change the namespace file as in [broker](broker.md) (show the full file, write it after the owner agrees). Then the owner runs `sbx-broker refresh <ns> <secret>` in their terminal |
| 403 `"placeholder of another namespace"` | The app holds a placeholder of another project | Fix the app config or `env:`: `sbxb_<ns>_<secret>` of this namespace |
| 502 `"upstream unreachable"` | A tunnel or port-forward on the Mac is down, or the `upstream` is wrong | The owner starts the tunnel; a wrong `upstream`: change the namespace file |
| Another 502 with a JSON body | The upstream answered in a way the broker cannot scrub | The rows of [the broker's answers](https://github.com/abrose/sbx-broker/blob/main/docs/troubleshooting.md#the-brokers-answers) |
| 403 `Approval required for localhost:<port>`, no JSON body | The sbx proxy: no runtime rule for the broker port | Add the port to the project's local kit `kits/net` with the owner (topic [kits](kits.md), "Project rules"), then create the task again. Never approve it by hand |
| No `launchctl` line, or no process id | The launchd agent does not run | The owner runs `sbx-broker install` from a shell whose `PATH` finds the secret store CLI, and reads `serve.log` in the broker's state folder |
| A fetch works in the owner's terminal, not in the broker | The agent has only `PATH` and the `SBX_BROKER_*` variables | The owner runs `sbx-broker install` again from a shell whose `PATH` finds the command. Other variables go into the fetch command through `env` |
| A Postgres login ends with `FATAL` | The code and message name the cause | The table in [Postgres logins](https://github.com/abrose/sbx-broker/blob/main/docs/troubleshooting.md#postgres-logins) |

A broker that acts against its docs (a placeholder that is not swapped while the log shows no `unscanned`, a crash):
a report. Details: [troubleshooting](https://github.com/abrose/sbx-broker/blob/main/docs/troubleshooting.md).

## 6. The Docker layer

Only for a project with `sbx-kit-docker`.

| Symptom | Check | Fix |
|---|---|---|
| Docker Hub pulls fail or are slow | The owner runs `<sbx-kit-docker clone>/host/sbx-docker-mirror status` ([its answers](https://github.com/abrose/sbx-kit-docker#the-mirror-script)). A running mirror must use the kit's `mirrorPort` | Not running: the owner runs `host/sbx-docker-mirror up`, with Docker Desktop running |
| `no space left on device` in Docker, or the kit's [disk warning](https://github.com/abrose/sbx-kit-docker#what-it-does) | You run `sbx-instance run <instance> -- settings ls`: `sandbox.disk.dockerVolume` | The owner runs `sbx-instance run <instance> -- settings set sandbox.disk.dockerVolume 25g`, then a new task |
| sbx refuses to start the sandbox: `docker daemon failed to start inside the sandbox` | An invalid `/etc/docker/daemon.json` ([limits](https://github.com/abrose/sbx-kit-docker#limits)) | Remove the task and create it again, in the owner's terminal. `sbx-task rm <task>` stops, as its unpushed-work check cannot run: `cannot check <task> for unpushed work (sbx exec exit <n>); 'sbx-task rm --force' skips the check`, or sbx's own error. In isolated mode it stops first at the fetch: `cannot fetch the work of <task> into <repo> (git fetch sandbox-<task> failed); 'sbx-task rm --force' skips the fetch and the check, and the branches in the VM are lost`. Then the work in that VM cannot be pushed or fetched any more: name the loss. Only after the owner says the work may go, the owner runs `sbx-task rm --force <task>`, then `sbx-task new`. When the kit wrote the bad file: a report |
| An image of another registry, or a host that a container fetches from, is blocked | No catalog kit has its rule | Check 4: a report |

Details: [the mirror script](https://github.com/abrose/sbx-kit-docker#the-mirror-script) and
[limits](https://github.com/abrose/sbx-kit-docker#limits).

## 7. sbx-task state

You run `sbx-task ls`, `sbx ls` in the project folder, and `ls` of `tasks` and `ports` in
`${SBX_STACK_STATE:-$HOME/.local/state/sbx-stack}`. A port block file holds the name of its task.

`sbx-task ls` lists the tasks of every project and every instance; `sbx ls` lists the sandboxes of this project's
instance only, also those of other projects there. Compare only the `sbx-task ls` rows whose second column is this
project with `sbx ls`.

| Symptom | Means | Fix |
|---|---|---|
| `no free port block` | All 999 blocks are in use | The owner removes the tasks that are done with `sbx-task rm`. A port block file whose task `sbx-task ls` does not list: the owner deletes it |
| A task of this project that `sbx ls` does not list | A task without a sandbox | The owner runs `sbx-task rm <task>` in their terminal. It prints `no sandbox <task>; its state is released`. When sbx asks to remove a sandbox instead, the owner answers no: the sandbox exists, so go to check 1 |
| `sbx ls` lists a sandbox that no task of this project names | A leftover, or a sandbox of another project of the instance, or one the owner made by hand. `<project>-tpl` while `sbx-task template` runs is no leftover | Ask the owner whose it is. Only when the owner says it is a leftover, the owner runs, in the project folder: `sbx env rm --name <sandbox> sbxenv.yaml` |
| `rm` exits 1 with `<repo>: <reason>` lines | The unpushed-work refusal | "Task care" in [tasks](tasks.md) |
| `no task: <task>` | No record of that name | `sbx-task ls` for the name |
| `sbx-task` acts against its docs (a refusal that does not fit, state left after a clean `rm`, a crash) | A bug in `sbx-task` | A report |

## 8. Hubs, repos and the repo scan

`sbx-task new` and `run` check what the VM can read, and refuse with a message. You read the message; you run no git
command on the hub or the repo (the owner's terminal does). Messages never print a secret value, a map URL or a
credential: they name a path, a rule id or a repo name.

### The hub (a project with `sbx-kit-repos`)

| Message (starts or contains) | Means | Fix, by the owner |
|---|---|---|
| `the hub <path> is not a git repo` | The workspace is no git repo | `git init` in the hub, then commit its files |
| `is inside the git repo <path>` | The hub lies inside another repo, and the VM would read all of it | Move the hub out, as a repo of its own |
| `is not a plain folder` | `.git` is a linked worktree or a separate git dir | Make the hub a plain repo (`git init`) |
| `has a submodule` | A submodule has its own files and history that the checks miss | Remove it: a hub holds context files, the repos come from the map |
| `assume-unchanged or skip-worktree bit` | Git hides changes of those files | `git update-index --no-assume-unchanged --no-skip-worktree <file>` |
| `has files that git does not track or changes not committed` | Untracked, ignored or changed files: the VM reads them. A `.DS_Store` is from Finder (the owner opened the hub folder) | Commit, move or delete them (a `.DS_Store`: delete it); `git status --porcelain --ignored` prints nothing |
| `has a stash` | The VM can read a stash | Apply it. If it may have held a secret: start a fresh hub (`git init`), as a dropped stash stays readable in `.git` |
| `has <something> in .git/config` | A user or password in a URL, an extra header, an include, a credential helper, `extensions.worktreeConfig`, or a filter program (git-lfs, git-crypt), which `git status` would run | Remove the entry (`git config --edit`). A hub holds text context files, so it needs no filter |
| `cannot read the .git/config of the hub` | `git config --list` failed | `git config --local --list` in the hub shows why; fix the config |
| `cannot read the index of the hub`, `cannot read the hub ... (git status failed)` | `git ls-files` or `git status` failed on the hub | `git status` in the hub shows why; `git fsck` in the hub |
| `has a .gitleaksignore` | It hides findings of the secret scan | Remove it from the hub |
| `gitleaks finds a secret in the hub`, `in the .git folder of the hub`, `in a file of the hub` | A secret in the history, in the files of `.git` (config, logs, refs) or in the work tree | Rotate the secret. Start a fresh hub (`git init`) without it: a rewrite of the history leaves the old objects readable |
| `gitleaks not found` | gitleaks is not installed, so no scan ran | `brew install gitleaks` |
| `gitleaks could not scan` | The scan failed (gitleaks broken, or git cannot read the copy of `.git`) | `gitleaks version`; `git fsck` in the hub; then try again |
| `cannot copy the .git of the hub` | The copy of `.git` for the scan failed (an unreadable file, a full disk) | Make every file of the hub's `.git` readable for the owner, free disk space; then try again |

### The repo map, the set and the project file

| Message (starts or contains) | Means | Fix |
|---|---|---|
| `names sbx-kit-repos, so it needs the args repos and base` | The project file lacks the args | Add `repos` and `base` under `args:` ([the hub template](../templates/hub-sbxenv.yaml)) |
| `so its env hands the task to the hook` | An `env` line is missing, or holds a literal instead of its arg: the hook would get an empty or a fixed set | Add or fix the lines that the message lists, exactly as listed |
| `so its workspace is the hub in clone mode` | The workspace is not `{path: <hub>, clone: true}` | Fix the workspace |
| `<n> kits entries name sbx-kit-repos; keep one` | Two or more `kits` entries name the kit | Keep one entry, with the whole map |
| `the map of sbx-kit-repos is <tag>` | The `map` arg is a YAML list, map or number | Write the map as one string: `map: "name=url[,name=url]"` |
| `bad repo name`, `appears twice`, `has an empty entry`, `has no '='` | A malformed map or set. A map entry is named by its position (`entry <n> of the map`), as a bad entry can hold a URL with a credential | Write the map as `name=url[,name=url]`, the set as `name[,name]` |
| `bad base: '<ref>'` | `--base` holds a character that a ref name does not take | A branch name of origin |
| `the map URL of <repo> ...` | A credential, a `<word>::` prefix, or a scheme or local path that `sbx-task` refuses | Use `https://<host>/<path>`, `ssh://<host>/<path>` or `git@<host>:<path>`; the token stays outside the VM |
| `no repo <repo> in the map of the project file` | The set names a repo that the map lacks | Add it to the map, or drop it from `--repos` |
| `--repos and --base are for hub projects` | The project has no `sbx-kit-repos` | Drop the option |

### A one-repo project in clone mode (no map)

| Message (starts or contains) | Means | Fix, by the owner |
|---|---|---|
| `gitleaks finds a secret in a file of the repo ... that git does not track or that has a change not committed` | A secret in an untracked or ignored file, or in a tracked file whose disk content differs from the commit (also a git-crypt or LFS file) | Remove the secret and rotate it, or move the file out of the repo; commit, stash or revert the change. A repo with many such files: a hub |
| `the repo ... has <something> in .git/config` | A user or password in a URL (often after `git clone https://<token>@<host>/...`), an `http.extraHeader`, or an inline or `store` credential helper: the VM reads `.git` | Remove the entry (`git config --edit`; a remote: `git remote set-url origin https://<host>/<group>/<repo>.git`). Rotate a token that sat there |
| `gitleaks finds a secret in the .git folder of the repo` | A secret in the files of `.git` (config, logs, hooks, stray files) | Remove it and rotate it (a config value: `git config --edit`) |
| `cannot read the .git/config of the repo`, `cannot copy the .git of the repo`, `cannot list the files of the repo` | A git call or the copy of `.git` for the scan failed | `git status` in the repo shows a broken repo; make every file of `.git` readable for the owner, free disk space; then try again |
| `gitleaks could not scan the repo` | The scan failed (gitleaks broken or not found), so nothing was checked | `gitleaks version`, then try again. No `git fsck` here: the repo is not a hub |
| `has a .gitleaksignore that is a link, that git does not track ...` | The ignore file could hide findings | Remove it, or commit it as a plain file |
| `.gitleaksignore of the repo ... has entries that the check cannot trust` | An entry names a file that is not committed, or has an odd form | Remove those entries. A committed `.gitleaksignore` with plain entries for committed files is allowed |
| `warning: <path> is readable in the VM` | A `.env*` file that is untracked or ignored. No refusal: gitleaks misses a plain `DB_PASSWORD=...` | Tell the owner the VM can read it. Propose a hub: `files/<repo>/.env` with placeholders, values through sbx-broker |

### A failed clone at start

`the repos of <task> are not ready` comes with the lines of the hook's status file: `<repo>: <step>: <message>`, or
`cannot read the status of the repos of <task>`. The sandbox stays. The hook's log is `~/.sbx-repos/log` in the VM
(the owner reads it with `sbx exec <task> cat ~/.sbx-repos/log` in the project folder).

| The line names | Means | Fix |
|---|---|---|
| A `clone` step | The origin is not reachable or not allowed | Check 4 for a blocked host (`sbx-kit-github` owns the GitHub rules); a private repo needs the token bound before the create ([kits](kits.md)); a wrong URL in the map: fix the map |
| A `name` or `path` step, or `not in the repo map` | The set names a repo that the map lacks, a bad name, or a folder that is no clone | Fix the map or the set; a folder in the hub that is no clone: the owner removes it from the hub |
| A `branch`, `files` or `setup` step | The branch checkout, the copy of `files/<repo>/` or `setup/<repo>.sh` failed | The owner fixes the hub file or the script and commits the hub again |
| A GitLab host | The project file lacks `sbx-kit-gitlab`, or the SSH side (SSH mode) or the custom secret (HTTPS mode) is not ready | The kit entry and the map entry `git@<host>:<group>/<repo>.git` (SSH mode) or `https://<host>/<group>/<repo>.git` (HTTPS mode) ([kits](kits.md)); then check 9 |

After the fix, the owner runs `sbx-task run <task>` in their terminal: its start runs the hook again. A repo whose
folder already exists is skipped; a clone that failed halfway was removed.

### `run` and `rm` of a hub task

| Message (starts or contains) | Means | Fix, by the owner |
|---|---|---|
| `rm`: `<repo>: dirty tree`, also with all work pushed | A file that `setup/<repo>.sh` created (a link, a generated file) is untracked in the clone | Push the work first. The setup step adds each path it creates to the clone's exclude file: `printf '/%s\n' <path> >>"$SBX_REPO_DIR/.git/info/exclude"` ([setup](setup.md)); the hub commit with that fix helps new tasks. For this task: a shell in the task (`sbx exec -it <task> zsh`), add the paths to `<repo>/.git/info/exclude` there, then `sbx-task rm <task>` |
| `run` stops with `the repos of <task> are not ready` every time, for a repo that can never clone (deleted, or access gone) | The set of the task is fixed in its record, and the hook fails that repo at each start | Push the other repos from a shell in the task (`sbx exec -it <task> zsh`), then `sbx-task rm <task>` |
| `the record of <task> names no clone-mode hub` | The project file names `sbx-kit-repos`, but the task was made before (or without) the hub | `sbx-task rm <task>`, then `sbx-task new` again |
| `cannot stop <task>` | `sbx stop` failed during the restart of `run` | `sbx-task run <task>` again; if it fails again, check 1 |

## 9. The SSH agent and GitLab

Only for a project with `sbx-kit-gitlab`. The SSH rows: for the kit in SSH mode (`hostKeys`), or an `ssh://` or
`git@<host>:` URL in the map. The HTTPS rows at the end: for the kit in HTTPS mode (`placeholder`). You run `sbx-agent
status` in the project folder: it shows the job, the number and types of the keys (never a key comment), and the
settings of the project's instance. It changes nothing. A fix goes to the owner: `sbx-agent install`, `sbx-agent load`
and the `sbx settings set` and `sbx daemon restart` commands run in the owner's terminal (`sbx daemon restart` stops
the running sandboxes of the instance).

| Message or symptom | Means | Fix, by the owner |
|---|---|---|
| `the sbx instance <instance> does not forward an SSH agent, and <project> needs one` | The instance has no `ssh.agentForwardingEnabled true` | `sbx-agent install`, then the `sbx settings set` commands it prints, in a folder of this instance, and one `sbx daemon restart` |
| `the SSH agent for sbx is not running (<socket>)` | The launchd job is not loaded, or the instance points at a socket that no agent answers on (an old scratch agent) | `sbx-agent install`; `sbx-agent status` names a mismatch of the socket and prints the settings command |
| `the sbx instance <instance> has no ssh.agentSocketPath set` | The setting is empty | `sbx-agent install`, then the `sbx settings set` commands it prints |
| `the sbx instance <instance> forwards <path>, not the socket of sbx-agent (<socket>)` | A warning: the instance forwards another agent, and the VM can sign with every key in it | The owner runs `sbx settings set ssh.agentSocketPath <socket>` in a folder of this instance, then one `sbx daemon restart` |
| `the SSH agent for sbx holds no key` | The agent runs and is empty: a new login, a reboot, or the 8 hour lifetime of the key ended | `sbx-agent load <key file>` (later `sbx-agent load`) |
| `the SSH agent for sbx holds <n> keys, and the VM can sign with each` | A warning: someone added a key by hand | `sbx-agent load` leaves exactly one key |
| `no binding authorizes <service>` at the create | The project file lacks the `bindings` entry for the service of the kit (default `gitlab`), or the owner did not approve it. The first create asks for the approval | Add the `bindings` and `secrets` lines ([kits](kits.md), "sbx-kit-gitlab"). The create runs in the owner's terminal, without `--yes` |
| `Permission denied (publickey)` in the VM | The agent holds no key, a wrong key, or the instance does not forward the agent | `sbx-agent status`; then the rows above. The key must be a key of the GitLab account (or a deploy key with write access) |
| A host key refusal in the VM | The `hostKeys` arg is wrong or old | The owner gets the keys again from the admin of the host, compares them with what the host answers now (the kit's README, "The host keys"), and fixes the arg |
| HTTPS mode: `sbx-task: <project> sets placeholder and binds the kit credential <service>` | The file binds the kit credential: its Bearer header replaces git's Basic login, and git gets 401 | Remove the `bindings` and `secrets` lines of the kit credential ([kits](kits.md), "HTTPS mode") |
| HTTPS mode: git says `Authentication failed` or 401, or `glab` gets 401 | No custom secret for the sandbox (the `postCreate` failed or was not approved), or its host or placeholder differs from the kit args `host` and `placeholder`, or the token expired | The owner reads the `postCreate` output of the create (`gitlab-secret: <reason>`); `sbx secret ls` in the project folder shows a custom secret for the sandbox with the placeholder of the kit arg. A new token needs a new task: `sbx-task rm`, then `new` |
| HTTPS mode: `gitlab-secret: the token command failed (exit <n>)` | The secret store command of `postCreate` failed (for gopass, exit 11: it cannot decrypt, often a locked key) | The owner unlocks the store, then `sbx-task rm <task>` and `new`: only a create runs `postCreate` |

After a fix of the SSH side, a running sandbox needs `sbx-task run <task>` in the owner's terminal, since the agent
forward is read at the start. The reminder of the GitLab settings (`sbx-task: <project> uses sbx-kit-gitlab. ...`) is no error: it asks
the owner to check the settings of each GitLab project ([kits](kits.md)).
