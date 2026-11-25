# sbx-utils

A skill and tools that put a project on Docker Sandboxes (sbx): the agent skill `sbx-utils`, and `sbx-task`, which
starts, attaches to and removes one sandbox per task of a project.

## Layout

| Path | What it is |
|---|---|
| `bin/sbx-task` | The task tool: new, run, ls, rm, template |
| `bin/sbx-report-check` | The report check: prints the project words a report still holds |
| `lib/unpushed.sh` | Check for unpushed work, used by `sbx-task rm` |
| `lib/paths.sh` | Path helpers: `stack_state`, `norm_path`, `workspace_of`, `clone_of`, `overlaps` |
| `lib/public-words.txt` | Public technology names that `sbx-report-check` lets pass as parts of project words |
| `install.sh` | The installer: checks the prerequisites, links the tools and the skill |
| `skill/sbx-utils/` | The agent skill (see "The skill") |
| `tests/install.sh` | Offline tests of `install.sh`, in a temp HOME |
| `tests/sbx-task.sh` | Offline tests of `sbx-task`, with a stub `sbx` |
| `tests/sbx-report-check.sh` | Offline tests of `sbx-report-check`, in a temp HOME |
| `tests/stub/sbx`, `tests/stub/sbx-instance` | The stubs of `sbx` and `sbx-instance` the tests put on the path |
| `tests/e2e.sh` | End-to-end test against real sandboxes |
| `tests/skill/` | Scenarios for the skill with fresh agents: `scenarios.md`, `results.md`, the world builder `make-env.sh`, its stubs, samples and fixtures |
| `examples/hello/sbxenv.yaml` | A small project file |

## Install

```bash
git clone <repo> sbx-utils && cd sbx-utils
./install.sh --skills <claude config folder>
```

`install.sh` links `sbx-task` and `sbx-report-check` into `~/.local/bin` (or `SBX_UTILS_BIN`), and with `--skills` the
skill into `<claude config folder>/skills/sbx-utils`. To update, run `git pull`: the links point into the clone. To
remove, delete the links.

It installs no tool. It checks first and reports every missing part, and it links nothing when one is missing:

- `yq`, `jq`, `git`, `gitleaks`, `shellcheck`
- `sbx-instance` and `sbx-broker` on the PATH
- the first `sbx` on the PATH is the wrapper of `sbx-instances` (`sbx-instances/bin/sbx`)

A file or link of another install at a target path is refused and left as it is.

## Start a task

```bash
sbx-task new <project> <task> [branch]     # reads $SBX_PROJECTS/<project>/sbxenv.yaml, records the instance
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
command): run those without `--yes` in a terminal, so sbx asks the owner before it runs a host command. sbx asks for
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
reflog. Push or delete them, or pick another name.

`new` refuses a project file whose `workspace` (a string, or `workspace.path`) is the project folder, below it or above
it; keep repos outside the project folder.

`new` refuses a name that sbx already uses. `rm` releases the state of a task whose sandbox is gone, without a call to
`sbx env`.

After `sbx-task template <project>`, `new` adds the overlay `<state>/templates/<project>.yaml`
(`sandboxOptions.template` and `pullPolicy: never`), so new tasks start from the saved VM disk. The overlay comes after
the project file and wins.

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
- Weak words come from the project folder: all files at its top level (`sbxenv.yaml`, `.sbx-instance` with the
  instance name, notes) and below `setup/`, but not the reports (`report-*.md`); the task and branch names of the
  project's task records in `$SBX_STACK_STATE/tasks/`; the namespace files; the folders between a shared-mode
  workspace and its repos. They are skipped when they are generic: a word of `/usr/share/dict/words`, or of a file
  that git tracks in this clone in `skill/`, `examples/` or this README. So an instance named `check` or the `feature`
  of a branch `feature/ab-1` passes, and a word that is only in a project file there by mistake stays a project word.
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
  repo name in its path do.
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
| `skill/sbx-utils/topics/kits.md` | The kit catalog: what each kit gives, its args, host scripts and pinned commit |
| `skill/sbx-utils/topics/broker.md` | sbx-broker namespaces |
| `skill/sbx-utils/topics/pushback.md` | The answers when the owner asks to skip a rule |
| `skill/sbx-utils/topics/debug.md` | The debug checks, in order |
| `skill/sbx-utils/topics/report.md` | The sanitized report and `sbx-report-check` |
| `skill/sbx-utils/templates/` | Skeletons of `sbxenv.yaml`, of an sbx-broker namespace file and of a report |

`install.sh --skills <claude config folder>` links the folder into `<claude config folder>/skills/sbx-utils`. To
update it, run `git pull` in the clone. When a kit or sbx-broker gets a new capability, the same change updates
`topics/kits.md`: the pin is the commit of `origin/main` of the kit repo, and the "Last updated" line gets the date.

## Tests

```bash
bash tests/sbx-task.sh    # offline, no sandboxes; the last line is N/N passed
bash tests/sbx-report-check.sh
bash tests/install.sh
shellcheck -x install.sh bin/* lib/*.sh tests/*.sh tests/stub/* tests/skill/make-env.sh tests/skill/stub/*
```

`tests/e2e.sh` creates real sandboxes. Run it only on purpose. It needs the base template that `examples/hello` names
(`build.sh` in `sbx-stack-base` loads it).

`tests/skill/` tests the skill with fresh agents: `scenarios.md` names each scenario and its pass rule, `make-env.sh`
builds the world of one run (a fake HOME, a projects root, the sample repos, the stubs of `tests/skill/stub` first in
`PATH`), and `results.md` records the runs. It needs an agent, not a script: see `scenarios.md`.

## License

MIT, see `LICENSE`.
