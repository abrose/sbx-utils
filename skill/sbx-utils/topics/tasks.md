# Tasks: parallel tasks, task care, add a layer, update

`sbx-task` starts one sandbox per task of a project. It reads `<projects root>/<project>/sbxenv.yaml`, runs every
`sbx` call in the project folder, and gives each task a block of 10 Mac ports.

```text
sbx-task new [--yes] <project> <task> [branch]
sbx-task run <task>
sbx-task ls
sbx-task rm [--force] [--yes] <task>
sbx-task template [--yes] <project>
```

You run `sbx-task ls` only. You print `new`, `rm`, `template` and `run` for the owner.

sbx asks before host commands and before `rm`; without a terminal it refuses, so these run in the owner's terminal.
`!` in Claude has no terminal. So print as a fenced block for the owner's terminal: `new` and `template` for a project
file with `secrets`, `lifecycle` or `bindings` (or with `sbx-kit-github`, whose token lines go first), every `rm`,
and every `run`. `!` in Claude only for a command that never prompts. Never suggest `--yes` or `--force` to get
around a prompt.

## Parallel tasks

A request such as "three tasks for these tickets" becomes one task per item.

1. **Name each task** `<project>-<ticket>` (for ticket `ab-1` of project `<project>`: `<project>-ab-1`). All projects
   of an instance share one list of sandbox names, so a name without the project collides with the same ticket of
   another project. A task name has lower case letters, digits and `-`, starts with a letter or a digit, and has at
   most 41 characters (`sbx-task` exits 2 on a bad name); when the project name makes it too long, shorten the
   ticket part, not the project part. Never `<project>-tpl`: the template uses it.
2. **Pick the branch** from the request (the ticket's branch). With no branch, `sbx-task` uses the task name.
3. **Check, before you print:**
   - `sbx-task ls`: the name is not a task yet.
   - In the project folder, `sbx-instance which`: it names the project's instance. `sbx ls`: no sandbox has the name.
   - Free port blocks: each task holds one block of 10 ports from 30000 up (999 blocks). The files in
     `${SBX_STACK_STATE:-$HOME/.local/state/sbx-stack}/ports` are the blocks in use.
4. **Print one line per task** as a fenced block, ready to run, and run none of them. Say where it runs: the
   owner's terminal for a project file with `secrets`, `lifecycle` or `bindings`, or with `sbx-kit-github`; else `!`
   in Claude works too.

   ```bash
   sbx-task new <project> <task-1> <branch-1>
   sbx-task new <project> <task-2> <branch-2>
   sbx-task new <project> <task-3> <branch-3>
   ```

   With `sbx-kit-github`, the token line of each task goes before its `new` line in the same block:
   `sbx secret set github --sandbox <task-1> --command '<absolute path of a secret store command>'`.

   No `--yes` when the project file or the template overlay has `secrets`, `bindings` or `lifecycle`; `sbx-task`
   refuses it there anyway. sbx shows its plan and asks the owner.
5. **Ports:** `sbx-task ls` prints `<task> <project> <branch> <portBase>`. A project port `portN` is
   `portBase + N` on the Mac: `http://localhost:<portBase>` for `port0`.

## Task care

- **List:** `sbx-task ls`.
- **Attach** (the owner, in a terminal): `sbx-task run <task>` for the Claude session. A shell in the sandbox: in the
  project folder, `sbx exec -it <task> zsh`.
- **Remove** (the owner, in their terminal: sbx refuses `rm` without one): `sbx-task rm <task>`. It first runs the unpushed-work check in the sandbox. A refusal exits
  1 and prints one line per piece of work, `<repo>: <reason>`:
  - `dirty tree`, `stash`, `detached HEAD not on a remote branch`, `git status failed`
  - `branch <branch> has no upstream`, `branch <branch> is ahead of <upstream>`,
    `branch <branch> has a gone upstream <upstream>`

  In isolated mode (`clone: true`), `rm` first fetches the VM's branches into the repo on the Mac, under
  `refs/sandboxes/<task>/`, so a commit or an unpushed branch does not block it. Uncommitted work (`dirty tree`),
  stashes and a detached HEAD on no branch still do, as do all findings in repos below the workspace root. To get work
  back earlier, run `git fetch sandbox-<task>` in the repo on the Mac, then push from the Mac. If the fetch fails,
  `rm` refuses with `cannot fetch the work of <task> into <repo>`.

  Then the work gets pushed in that task's session, and the owner runs `rm` again. `sbx-task rm --force` skips the
  check and the work is lost: name it only after the owner says the work may go, and the owner runs it in their
  terminal. It is never a way around a prompt or a missing terminal.
- **Other refusals of `run` and `rm`:**
  - `task <task> was created in instance <a>, but <project folder>/.sbx-instance now names <b>`: put the marker back
    as it was.
  - `no sandbox <task>; its state is released`: the sandbox was gone; nothing more to do.
  - The project folder is gone: put it back, or the owner deletes the record `tasks/<task>.env` and the port block
    file `ports/<portBase>` in the state folder.
- **Template refresh.** `sbx-task new` warns:
  `sbx-task: the base of project <project> changed after its template was saved, so <task> starts from the old base. Run 'sbx-task template <project>' to save the template again.`
  The owner then runs `sbx-task template <project>`, in their terminal for a project file with `secrets`,
  `lifecycle` or `bindings` (with `sbx-kit-github`, after the token line for `<project>-tpl`). The template task `<project>-tpl` is created, saved as `sbx-stack-<project>:latest`, and removed;
  new tasks start from it.

## Add a layer

1. Find the layer in [kits](kits.md). Not there: write a missing-kit report ([report](report.md)) and stop for that
   layer. No install lines, no apt lines, no network rules in its place.
2. Write the proposed file as `sbxenv.yaml.new` in the project folder (never in a repo or another folder that a
   sandbox can write): the kit entry with its pin and args, and the project file lines of its row (`secrets`,
   `bindings`, `lifecycle`).
3. Show `diff -u sbxenv.yaml sbxenv.yaml.new` in the project folder. Only after the owner agrees, move
   `sbxenv.yaml.new` over `sbxenv.yaml`; when the owner says no, delete it.
4. Print the owner steps of the kit row (host script, setting, token).
5. Running tasks keep their kits; new tasks get the layer. Offer a new project template: `sbx-task template
   <project>`, which the owner runs (in their terminal when the file now has `secrets`, `bindings` or `lifecycle`).

## Update

The catalog in [kits](kits.md) changes with a `git pull` in the sbx-utils clone.

1. **A new pin of a kit:** find the projects that use it:
   `grep -l 'sbx-kit-<layer>.git#ref=' <projects root>/*/sbxenv.yaml`.
2. For each project with an older sha: show the diff from the old pin to the new one, and the change list of the
   kit (`https://github.com/abrose/sbx-kit-<layer>/compare/<old sha>...<new sha>`).
3. Show the diff the same way as in "Add a layer" (`sbxenv.yaml.new` in the project folder, `diff -u`). The owner
   approves each project. Then move the file over, and offer `sbx-task template <project>`.
4. **A new kit or capability:** name it to the owner and ask which projects need it. Each one goes through
   "Add a layer".
