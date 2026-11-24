# Setup: check the Mac, set up a project

## Check the Mac

The first step of every setup. Run each check, then name each gap and the owner's command for it. You install
nothing and change no setting.

| You run | It passes when | Gap: the owner runs |
|---|---|---|
| `command -v yq jq git gitleaks shellcheck sbx-instance sbx-broker sbx-task sbx-report-check` | each prints a path | The missing tool: `brew install <tool>` for `yq`, `jq`, `gitleaks`, `shellcheck`; `./install.sh` in the clone of [sbx-instances](https://github.com/abrose/sbx-instances); `go install ./cmd/sbx-broker` in the clone of [sbx-broker](https://github.com/abrose/sbx-broker); `./install.sh --skills <claude config folder>` in the clone of sbx-utils |
| `type -a sbx` | the first `sbx` is the link to `sbx-instances/bin/sbx` | `./install.sh` of sbx-instances, then `rehash` (zsh) or `hash -r` (bash) in each open shell |
| `sbx-instance list` | it lists the instance that the project uses | `sbx-instance add <instance>`: the wizard signs the instance in to Docker and sets its network policy |
| `sbx-instance check` | only `PASS` lines | the repair that the `FAIL` line names, often `sbx-instance add <instance>` |
| `sbx-instance run <instance> -- template ls` | it lists `sbx-stack-base:0` | `bash build.sh --load` in the clone of [sbx-stack-base](https://github.com/abrose/sbx-stack-base) (`bash build.sh` when the Mac has no built image yet) |
| `sbx-instance run <instance> -- settings ls` | `kit.allowedSources` holds `git+https://github.com/abrose/` | `sbx-instance run <instance> -- settings set kit.allowedSources '<JSON list>'`, with the entries the list holds now plus `"git+https://github.com/abrose/"` |
| `launchctl print gui/$(id -u)/io.github.abrose.sbx-broker` (only for a project with sbx-broker) | `state = running` | `sbx-broker install`, from a shell whose `PATH` finds the secret store CLI |

The Claude login belongs to the instance. When Claude in a sandbox says `Not logged in`, the owner runs `/login` in
that Claude session once; it holds for every sandbox of the instance.

## Set up a project

### 1. Ask

Ask the owner, one question at a time:

1. **The project name.** It becomes the folder name: lower case letters, digits and `-`, starting with a letter or a
   digit, at most 37 characters (the template task `<project>-tpl` must fit in 41).
2. **The instance.** A name from `sbx-instance list`.
3. **The repos.** Their paths on the Mac. A project file has one workspace: one repo, or a folder that holds the
   repos (the unpushed-work check of `sbx-task rm` looks two folders deep).
4. **The language stack and the layers.** Node, Docker, GitHub, a browser for website tests, a Claude account of its
   own. Each layer must be a row of [kits](kits.md).
5. **The workspace mode.** Isolated is the default. Shared only when the owner picks it, after you name its risk
   (below).
6. **Secrets and their source commands.** The name of each secret and the command that prints it on the Mac
   (`gopass show -o <path>`, `op read <ref>`, `security find-generic-password -w ...`). Never the value.
7. **sbx-broker needs.** A service whose credential is not a plain header (a form or JSON body, Basic auth, a query
   parameter), a Postgres login, or an upstream that echoes the secret: these go through sbx-broker (topic
   [broker](broker.md)).
8. **Ports.** The dev servers that the owner opens on the Mac, and their ports in the sandbox.

### 2. Pick the kits

Take each kit, its args and its project file lines from [kits](kits.md). A layer that is not in the catalog has no
kit: write a missing-kit report (`topics/report.md`) and stop there for that layer. Never put install commands, apt
lines or network rules into the project file or its `setup/` scripts in place of a kit.

### 3. The folder layout

```text
<projects root>/<project>/      # ~/.sbx-projects/<project>; outside every sandbox mount
├── .sbx-instance               # one line: the instance of this project
├── sbxenv.yaml                 # the project file
└── setup/, notes               # project setup scripts and notes, when needed

<repo>/                         # where the owner keeps it; never below the project folder
└── .sbx-broker                 # only with sbx-broker: the namespace name, written by sbx-broker init
```

- The projects root and the project folder are not inside a repo, a workspace or the folder of the sbx repo clones.
  Check: `git -C <projects root> rev-parse --show-toplevel` fails.
- A workspace path is not the project folder, not a folder above it, not a folder below it, and not another project
  folder. Write it as a plain path, relative to the project file or absolute. `sbx-task new` refuses an alias, a
  tag, a list and a `${{ }}` expression there.
- After you write `.sbx-instance`, run `sbx-instance which` in the project folder: it prints the instance.

### 4. The workspace modes

| Mode | `sbxenv.yaml` | Who can run the code | Isolation |
|---|---|---|---|
| **Isolated** (default) | `workspace: { path: ..., clone: true }` | only the VM | full |
| **Shared** | `workspace: <host repo path>` | the VM and the Mac (for example game development) | **less isolated**: the VM writes files that the Mac later runs (package scripts, git hooks, build files). The owner accepts this per project. The skill names the risk when a project picks this mode |

In isolated mode the work lives in the VM until it is pushed: `sbx-task rm` refuses while it is not.

### 5. Write the files and show each one

1. Write `.sbx-instance`, then `sbxenv.yaml` from [the template](../templates/sbxenv.yaml), with the kit lines of
   step 2. Secrets go in as source commands with an absolute program path, never as values.
2. With sbx-broker: the namespace (topic [broker](broker.md)).
3. Show each file in full to the owner. A project file with `secrets` or `lifecycle` means: every create runs
   without `--yes`, and sbx asks the owner.

### 6. The owner's commands, in order

Print these for the owner, filled in, in this order. Leave out the lines of layers the project does not have.

1. The gaps of "Check the Mac".
2. The owner steps of each kit row in [kits](kits.md) (the Docker mirror, the disk size, a token in the secret
   store).
3. With sbx-broker: `sbx-broker refresh` in the repo root, after the owner has read the namespace file.
4. With `sbx-kit-github`: the token for the first task, before its create:
   `sbx secret set github --sandbox <task> --command '<absolute path of a secret store command>'`
5. The first task, which proves the setup: `sbx-task new <project> <task> [branch]`
6. With `sbx-kit-github`: the token for the template task, `sbx secret set github --sandbox <project>-tpl --command '<absolute path of a secret store command>'`
7. The project template: `sbx-task template <project>`
8. The session, in a terminal: `sbx-task run <task>`

When a step fails, go to `topics/debug.md`.
