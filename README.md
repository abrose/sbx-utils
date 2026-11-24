# sbx-utils

A skill and tools that put a project on Docker Sandboxes (sbx). Today it holds `sbx-task`, which starts, attaches to
and removes one sandbox per task of a project.

## Layout

| Path | What it is |
|---|---|
| `bin/sbx-task` | The task tool: new, run, ls, rm, template |
| `lib/unpushed.sh` | Check for unpushed work, used by `sbx-task rm` |
| `lib/paths.sh` | Path helpers: `norm_path`, `workspace_of`, `overlaps` |
| `tests/sbx-task.sh` | Offline tests of `sbx-task`, with a stub `sbx` |
| `tests/stub/sbx`, `tests/stub/sbx-instance` | The stubs of `sbx` and `sbx-instance` the tests put on the path |
| `tests/e2e.sh` | End-to-end test against real sandboxes |
| `examples/hello/sbxenv.yaml` | A small project file |

## Start a task

```bash
sbx-task new <project> <task> [branch]     # reads $SBX_PROJECTS/<project>/sbxenv.yaml, records the instance
sbx-task run <task>                        # attach to the agent
sbx-task ls
sbx-task rm <task>                         # refuses while the workspace has unpushed work
sbx-task template <project>                # save the task <project>-tpl as sbx-stack-<project>:latest
```

`SBX_PROJECTS` defaults to `~/.sbx-projects`, the state (tasks, port blocks, template overlays)
to `~/.local/state/sbx-stack`. Each project folder holds a `.sbx-instance` file that names its sbx instance (see
`sbx-instances`); `new` refuses a project without one. Run `sbx-task` from any folder: it runs sbx in the project
folder. `new` records the instance in the task; `run` and `rm` refuse when the `.sbx-instance` now names another
instance. Each task gets a block of 10 Mac ports from 30000 up; a project file maps them with
`host: "${{ env.args.port0 }}"`.

`--yes` passes `--force` to `sbx env`. `sbx-task` refuses it when the project file or the template overlay has
`secrets` or `lifecycle`: run those without `--yes` in a terminal, so sbx asks the owner before it runs a host command.

`rm` refuses when the project folder of a task is gone or names another instance; to drop such a task, put the
project folder back, or delete its record `tasks/<task>.env` and its port block file `<state>/ports/<portBase>`.

`new` refuses a project file whose `workspace` (a string, or `workspace.path`) is the project folder, below it or above
it; keep repos outside the project folder.

`new` refuses a name that sbx already uses. `rm` releases the state of a task whose sandbox is gone, without a call to
`sbx env`.

After `sbx-task template <project>`, `new` adds the overlay `<state>/templates/<project>.yaml`
(`sandboxOptions.template` and `pullPolicy: never`), so new tasks start from the saved VM disk. The overlay comes after
the project file and wins.

## Tests

```bash
bash tests/sbx-task.sh    # offline, no sandboxes; the last line is N/N passed
shellcheck -x bin/sbx-task lib/*.sh tests/*.sh tests/stub/sbx
```

`tests/e2e.sh` creates real sandboxes. Run it only on purpose. It needs the base template that `examples/hello` names
(`build.sh` in `sbx-stack-base` loads it).

## License

MIT, see `LICENSE`.
