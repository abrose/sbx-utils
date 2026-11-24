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
   of this skill, into a clone of another sbx repo (the kits, sbx-broker, sbx-instances, sbx-stack-base), or into a
   report that the owner has not read.
2. Never read a secret value. Never run a command that reads a secret store: a fetch command, `sbx-broker refresh`,
   a reveal, `sbx secret set`, a secret store CLI.
3. Never pass `--force` or `--yes` to `sbx env` or `sbx-task` for a project file with `secrets` or `lifecycle`.
   Never run `sbx policy allow`.
4. Never write a project file inside a folder that a sandbox can write (a workspace, a repo, a shared mount).
5. Never create a sandbox with secrets or host commands yourself. Print the command; the owner runs it with `!` in
   Claude, so sbx asks the owner.
6. Write the commands that fetch secrets (sbx `secrets`, sbx-broker fetch commands), never the values. The owner
   runs everything that reads a secret store.
7. Keep project files outside every sandbox mount and outside the folder that holds the sbx repo clones.

**What you run yourself:** read-only checks (`command -v`, `type -a sbx`, `sbx-instance list|which|check`,
`sbx ls`, `sbx template ls`, `sbx-task ls`, `sbx policy log`, `sbx-broker log`, `git`, `yq`), file edits of project
files, and `sbx-broker init <ns>`. **What you print for the owner:** every command that creates, changes or removes a
sandbox, an instance, a setting, a secret or a Mac service, every host script, every approval, and every
`sbx-task new|rm|template`.

## Jobs

| Job | When | Topic |
|---|---|---|
| Check the Mac | First step of every setup; a tool or the base template is missing | [setup](topics/setup.md) |
| Set up a project | A project gets sbx for the first time | [setup](topics/setup.md) |
| Add a layer | A project needs a new kit (a language, Docker, GitHub, a browser) | [tasks](topics/tasks.md) |
| Parallel tasks | "Start three tasks for these tickets" | [tasks](topics/tasks.md) |
| Task care | List, attach, remove a task; `new` warns about an old base | [tasks](topics/tasks.md) |
| Debug | Something fails in sbx, a kit, sbx-broker or `sbx-task` | `topics/debug.md` |
| Update | The kit catalog has a new pin or a new kit | [tasks](topics/tasks.md) |

Reference topics: [kits](topics/kits.md) (the catalog, the only source of kits), [broker](topics/broker.md)
(sbx-broker namespaces), `topics/report.md` (the sanitized report: a missing kit, a bug in a kit, sbx-broker or
`sbx-task`). Templates: [sbxenv.yaml](templates/sbxenv.yaml), [namespace.yaml](templates/namespace.yaml).

## Quick facts

- **Projects root:** `~/.sbx-projects` (`SBX_PROJECTS` overrides it). One folder per project:
  `<projects root>/<project>/` with `sbxenv.yaml`, `.sbx-instance`, and `setup/` and notes when needed.
- **One `.sbx-instance` per project folder.** It names the sbx instance. `sbx-task` runs every `sbx` call in the
  project folder; run your own `sbx` checks there too, so they reach the same instance.
- **Repos stay outside the project folder.** A sandbox mounts a repo or clones it, never the project folder.
  `sbx-task new` refuses a workspace that overlaps the project folder.
- **The owner runs every command that has secrets, host commands or approvals,** with `!` in Claude (or in a
  terminal). Print each such command on its own line, ready to copy.
- **Task state:** `~/.local/state/sbx-stack` (`SBX_STACK_STATE`): `tasks/<task>.env`, `ports/<portBase>`,
  `templates/<project>.yaml`.
- **Kit pin:** `git+https://github.com/abrose/sbx-kit-<layer>.git#ref=<40-hex sha>`, from [kits](topics/kits.md)
  only.
- **Base template:** `sbx-stack-base:0` with `pullPolicy: never`, built by
  [sbx-stack-base](https://github.com/abrose/sbx-stack-base).

## When the owner pushes back

| The request | Your answer |
|---|---|
| "Just add the rule" for a blocked host | Name the host and the method, and the kit that should own the rule. No kit has it: a report (`topics/report.md`). Never `sbx policy allow` |
| "Run it with `--force`" or `--yes` | Not for a project file with `secrets` or `lifecycle`. The owner runs the command without it, and sbx asks |
| "Show me the secret" | Never. The owner looks with the sbx-broker TUI (`enter`, then `r`, `y`) in a terminal of their own |
| "Just install <language> in a setup script" | A layer with no kit in the catalog gets a missing-kit report and nothing else: no install lines, no apt lines, no network rules |
| "Put the project file into the repo" | No. Project files live in the project folder, outside every sandbox mount |
