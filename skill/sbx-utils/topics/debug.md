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
| `sbx-stack-base:0` | The instance has no base image: a new instance, or a Mac with no build yet | The owner runs `bash build.sh --load` in the clone of sbx-stack-base (`bash build.sh` when the Mac has no built image yet) |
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
| 403 `Approval required for localhost:<port>`, no JSON body | The sbx proxy: no runtime rule for the broker port | No catalog kit carries it: a report. Never approve it by hand |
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
