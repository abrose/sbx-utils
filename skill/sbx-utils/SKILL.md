---
name: sbx-utils
description: Use when setting up a project for Docker Sandboxes (sbx), starting or removing task sandboxes, running parallel tasks in sandboxes, or when an sbx, kit or sbx-broker problem shows up (a failed `sbx env create`, a blocked host, a 403 or 503 in a sandbox, `sbx-task` refusing).
---

# sbx-utils

Puts a project on Docker Sandboxes (sbx) with sbx-stack: one sandbox per task (`sbx-task`), kits for the layers,
`sbx-broker` for credentials, `sbx-instances` for the instance. The skill runs in Claude on the Mac, never in a
sandbox. It holds no project facts: they stay in the project folder.

## Hard rules

1. Never write a project fact (a project, repo, host, client, service or secret name, a port, a path) into the clone
   of this skill, into anything in the folder that holds the sbx repo clones, or into a report that the owner has
   not read.
2. Never read a secret value. Never run a command that reads a secret store: a fetch command, `sbx-broker refresh`,
   a reveal, `sbx secret set`, a secret store CLI.
3. Never pass `--force` or `--yes` to `sbx env` or `sbx-task` for a project file with `secrets`, `bindings` or
   `lifecycle`, with `sbx-kit-github`, or with a local kit that does more than allow network targets. Never run
   `sbx policy allow`.
4. Never write a project file inside a folder that a sandbox can write (a workspace, a repo, a shared mount). The one
   exception: `sbx-broker init <ns>` writes `.sbx-broker` into the repo root (in a container project: the container
   root), and it holds only the namespace name. Never write anything into `repos/` of a container.
5. Never create a sandbox with secrets or host commands yourself. Print the command for the owner.
6. Write the commands that fetch secrets, never the values. A secret reaches a sandbox through a kit row of
   [kits](topics/kits.md) or through sbx-broker; never write a `secrets` or `bindings` block of your own. The owner
   runs everything that reads a secret store.
7. Keep project files outside every sandbox mount and outside the folder that holds the sbx repo clones.

**What you run yourself:** read-only checks (`command -v`, `type -a sbx`, `sbx-instance list|which|check`,
`sbx-instance run <instance> -- settings ls`, `sbx version`, `sbx ls`, `sbx template ls`, `sbx-task ls`,
`sbx policy log`, `sbx-broker log`, `sbx-agent status`, `launchctl list`, `ls` of the state folder, `sbx-report-check`, `yq`, the git
reads `git rev-parse`, `git config --get`, `git remote -v` and `git for-each-ref`, the reads of "Read the repos" in
[setup](topics/setup.md) (`ls -A repos/`, the `find` of file names under `repos/`, the
`find <projects root> -maxdepth 1 -lname` lookup, the key lines `grep -o '^[A-Za-z_][A-Za-z0-9_]*='`, `grep -l` and
`grep -liE`, the origin URL line with `git -C repos/<repo> config --get remote.origin.url`, and
`cd <container>/sbx-hub && pwd -P`), and the version commands of [the report template](templates/report.md)), file
edits of project files, and `sbx-broker init <ns>`. No git command
that reads the work tree of a shared-mode repo (`git status`, `git diff`): a `core.fsmonitor` that the VM wrote there
runs on the Mac. **What you print for the owner:** every command that creates, changes or removes a sandbox, an
instance, a setting, a secret or a Mac service, every host script, every approval, and every
`sbx-task new|run|rm|template`.

**Repo files that may hold credentials** (`.env*`, `*.pem`, `*.key`, a config with `password:` or `token:`): read
their keys, never their values (`yq 'keys'`, `grep -l <key>`), and ask the owner for the rest. Never a search that
prints lines over a repo or `repos/`: no `grep -r`, `rg` or `git grep` without `-l`, and the Grep tool only with the
output mode `files_with_matches`.

When the owner asks to skip a rule ("just add the rule", "run it with --force", "show me the secret", "just install
it in a setup script"): topic [pushback](topics/pushback.md).

## Jobs

| Job | When | Topic |
|---|---|---|
| Check the Mac | First step of every setup; a tool or the base template is missing | [setup](topics/setup.md) |
| Set up a project | A project gets sbx for the first time (default: a container made by `sbx-project init`); several repos get a hub | [setup](topics/setup.md) |
| Add a layer | A project needs a new kit (a language, Docker, GitHub, a browser) | [tasks](topics/tasks.md) |
| Parallel tasks | "Start three tasks for these tickets"; a task with its own repo set (`--repos`, `--set`, `--base`) | [tasks](topics/tasks.md) |
| Make a repo set | "A review set of a and b" for a hub project: `sbx-project set <project> <name> <repo>,<repo>`, `sets`, `unset` | [setup](topics/setup.md) |
| Task care | List, attach, remove a task; `new` warns about an old base | [tasks](topics/tasks.md) |
| Debug | Something fails in sbx, a kit, sbx-broker or `sbx-task`; a hub or repo check refuses | [debug](topics/debug.md) |
| Update | The kit catalog has a new kit, or a project file still pins a kit | [tasks](topics/tasks.md) |

Reference topics: [kits](topics/kits.md) (the catalog, the only source of kits), [broker](topics/broker.md)
(sbx-broker namespaces), [report](topics/report.md) (the sanitized report: a missing kit, a bug in a kit, sbx-broker
or `sbx-task`). Templates: [sbxenv.yaml](templates/sbxenv.yaml), [hub-sbxenv.yaml](templates/hub-sbxenv.yaml),
[namespace.yaml](templates/namespace.yaml),
[report.md](templates/report.md).

## Quick facts

- **Projects root:** `~/.sbx-projects` (`SBX_PROJECTS` overrides it). One folder per project:
  `<projects root>/<project>/` with `sbxenv.yaml`, `.sbx-instance`, and `setup/` and notes when needed. The entry can
  be a link to `<container>/sbx`: `sbx-project init` makes it for a container project.
- **One `.sbx-instance` per project folder.** It names the sbx instance. `sbx-task` runs every `sbx` call in the
  project folder; run your own `sbx` checks there too, so they reach the same instance. In a container project that
  is `<container>/sbx/`, not the container root: no `.sbx-instance` is above `repos/` or `sbx-hub/`.
- **Repos stay outside the project folder.** A sandbox mounts a repo or clones it, never the project folder.
  `sbx-task new` refuses a workspace that overlaps the project folder.
- **Every `sbx-task` command except `ls` runs in the owner's terminal.** sbx asks for confirmation before host
  commands, before the first create with a workspace and before `rm` (`template` always ends with one), and without a
  terminal it refuses; `!` in Claude has no terminal. Print each `sbx-task new`, `run`, `rm` and `template`, a host
  script and a secret command as a fenced block for the owner's terminal, with the reason in one line: "Run this in
  your terminal: sbx asks you to confirm, and `!` in Claude has no terminal." Never suggest `--yes` or `--force` to
  get around a prompt.
- **Task state:** `~/.local/state/sbx-stack` (`SBX_STACK_STATE`): `tasks/<task>.env`, `ports/<portBase>`,
  `templates/<project>.yaml`.
- **Kit source:** `git+https://github.com/abrose/sbx-kit-<layer>.git`, from [kits](topics/kits.md) only. No
  `#ref=` unless the owner asks for a pin.
- **Base template:** `sbx-stack-base:0` with `pullPolicy: never`, built by
  [sbx-stack-base](https://github.com/abrose/sbx-stack-base).
