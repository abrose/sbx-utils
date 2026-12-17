# Setup: check the Mac, set up a project

## Check the Mac

The first step of every setup. Run each check, then name each gap and the owner's command for it. You install
nothing and change no setting.

| You run | It passes when | Gap: the owner runs |
|---|---|---|
| `command -v yq jq git gitleaks shellcheck sbx-instance sbx-broker sbx-task sbx-agent sbx-report-check sbx-project` | each prints a path | The missing tool: `brew install <tool>` for `yq`, `jq`, `gitleaks`, `shellcheck`; `./install.sh` in the clone of [sbx-instances](https://github.com/abrose/sbx-instances); `go install ./cmd/sbx-broker` in the clone of [sbx-broker](https://github.com/abrose/sbx-broker); `./install.sh` in the clone of [sbx-utils](https://github.com/abrose/sbx-utils) |
| `type -ap sbx-task sbx-agent sbx-report-check sbx-project` | each tool has a path outside `/plugins/cache/` (the copy that the owner's terminal runs); when a tool has two paths, `diff -rq` of the `bin` and the `lib` folders of the two copies prints nothing (a copy's folder: `realpath <path>`, then two folders up) | No path outside the cache: `./install.sh` in the clone of sbx-utils. Copies that differ: `git pull` in the clone and `claude plugin update sbx-utils@sbx-utils`, then a new Claude session. The skill and your Bash tool use the plugin copy; the owner's terminal uses the clone |
| `readlink "$(command -v sbx)"` | it prints a path that ends in `/sbx-instances/bin/sbx`; no output (the first `sbx` is no link) or any other path fails | `./install.sh` of sbx-instances, then `rehash` (zsh) or `hash -r` (bash) in each open shell |
| `sbx-instance list` | it lists the instance that the project uses | `sbx-instance add <instance>`: the wizard signs the instance in to Docker and sets its network policy |
| `sbx-instance check` | only `PASS` lines | the repair that the `FAIL` line names, often `sbx-instance add <instance>` |
| `sbx-instance run <instance> -- template ls` | it lists `sbx-stack-base:1` | `bash build.sh --load` in the clone of [sbx-stack-base](https://github.com/abrose/sbx-stack-base) (`bash build.sh` when the Mac has no built image yet) |
| `sbx-instance run <instance> -- settings ls` | `kit.allowedSources` holds `git+https://github.com/abrose/` | `sbx-instance run <instance> -- settings set kit.allowedSources '<JSON list>'`, with the entries the list holds now plus `"git+https://github.com/abrose/"` |
| `launchctl list`, its line of `io.github.abrose.sbx-broker` (only for a project with sbx-broker) | the line is there, with a process id in its first column | `sbx-broker install`, from a shell whose `PATH` finds the secret store CLI |
| `sbx-agent status` in the project folder (only for a project with `sbx-kit-gitlab` in SSH mode or an SSH URL in its map) | it exits 0 | `sbx-agent install` once, then the commands it prints; `sbx-agent load <key file>` once per workday |
| `test -x <sbx-kit-docker clone>/host/sbx-docker-mirror` (only for a project with `sbx-kit-docker`) | it exits 0 | `git clone https://github.com/abrose/sbx-kit-docker.git` into a folder that no sandbox can write |
| `test -x <sbx-kit-gitlab clone>/host/gitlab-secret` (only for a project with `sbx-kit-gitlab` in HTTPS mode) | it exits 0 | `git clone https://github.com/abrose/sbx-kit-gitlab.git` into a folder that no sandbox can write: the script runs on the Mac with the token, so a `git pull` there changes code that sees the token |

The Claude login belongs to the instance. When Claude in a sandbox says `Not logged in`, the owner runs `/login` in
that Claude session once; it holds for every sandbox of the instance.

## Set up a project

### The container: the default for a new project

A new project gets a container: one folder that holds the project folder, the owner's Mac clones and the hub.
`sbx-project init` builds it.

```text
<container>/                     # not a git repo; Claude starts here
├── .claude/settings.json        # deny rules: no Read of .env*, *.pem, *.key, id_* below repos/
├── sbx/                         # the project folder: you write .sbx-instance and sbxenv.yaml here
├── repos/<repo>/                # the owner's Mac clones: you read them, you never write into them or run them
└── sbx-hub/                     # the hub, with an empty first commit: the workspace of every task

<projects root>/<project> -> <container>/sbx     # a link; sbx-task finds the project by its name
```

- **Claude runs in a folder that holds `.claude/settings.json`, `sbx/`, `repos/` and `sbx-hub/`:** it is a
  container (a `.sbx-broker` or a `.DS_Store` there is fine). Go on with "Read the repos", then step 1.
- **Claude runs below a container** (in `repos/<repo>`, `sbx/` or `sbx-hub/`): ask the owner to start Claude again
  in the container root and stop here. The deny rules of `.claude/settings.json` load only from there.
- **A new project without a container:** print this for the owner's terminal, with the reason in one line: "Run
  this in your terminal: `sbx-project init` asks questions and clones with your own git and SSH setup, and `!` in
  Claude has no terminal."

  ```bash
  mkdir <container> && cd <container> && sbx-project init
  ```

  `<container>` is a new folder outside every git repo. The command asks for the project name and the origin URL of
  each repo; one repo is fine (a hub with one map entry). Then the owner starts Claude in `<container>` and asks for
  the sbx setup again. Stop here until then.
- **An existing project** (a project folder in the projects root that is no link), or a project that stays in
  isolated mode on one Mac repo or in shared mode: steps 1 to 6, without the container parts.

### Read the repos (a container project)

Read the clones in `repos/` before you ask: they answer most questions of step 1. Read them; never write into them
and never run them. When the clones may be old, ask the owner to run `sbx-project pull <project>` in the terminal:
it fast-forwards each clone on its branch with the owner's git and SSH setup, and skips, with the reason, each
clone it cannot fast-forward.

1. The repos: `ls -A repos/`. Each folder is one repo, and its name is the repo's name in the map. An empty
   `repos/`: the owner first clones each repo in the terminal, in the container root,
   `git clone <url> repos/<repo>` (the owner's own git and SSH setup), then you go on.
2. The file list of each repo, names only:
   `find repos/<repo> -name .git -prune -o -name node_modules -prune -o -type f -print`.
3. With the Read tool: the manifests (`package.json`, `pom.xml`, `build.gradle*`, `*.csproj`, `go.mod`,
   `pyproject.toml`, `Cargo.toml`), the Dockerfiles and compose files, the version files (`.nvmrc`, `.node-version`,
   `.tool-versions`), the CI files (`.github/workflows/*`, `.gitlab-ci.yml`), the package scripts and the file that a
   dev script starts. Of a lock file the name is enough (`pnpm-lock.yaml` means pnpm). Before every whole Read of a
   file under `repos/` (a manifest, a Dockerfile with `ENV API_KEY=...`, a compose, CI or config file), run
   `grep -liE 'password|passwd|secret|token|api_key' <file>`: a file it lists gets the keys-only treatment of item 5,
   never a whole Read.
4. From these, take the layers and their kits (step 2), the port of each dev server (a `listen(<port>)`, a `--port`,
   a compose `ports:` line, an `EXPOSE`) and the setup steps for `setup/<repo>.sh`. Show the owner what you found and
   ask only what the files leave open.
5. A `.env*` file (`.env.example` too) or a config with `password:` or `token:`: its key names only, never a value:
   `grep -o '^[A-Za-z_][A-Za-z0-9_]*=' repos/<repo>/<file> | sort -u` (a YAML config: `yq 'keys'`). When a deny
   rule of `.claude/settings.json` blocks that line, ask the owner to run the same line with `!` in Claude: its
   output is key names only. A `*.pem`, `*.key` or `id_*` file: its name is enough. Never open such a file with
   Read, `cat`, `head`, `sed` or a script.
6. No search over `repos/` that prints lines: no `grep -r`, `rg` or `git grep` without `-l`, and the Grep tool only
   with the output mode `files_with_matches`. `grep -rl <word> repos/` prints file names only.
7. Write nothing into `repos/` and run nothing from it: no file, no `npm install`, no package script, no
   `git fetch`, `pull` or `checkout`. The owner keeps the clones up to date.
8. **The repo map:** the origin URL of each repo as the repo has it, printed only when it holds no password, no user
   in an `https` URL and no query (a clone made by hand can hold `https://oauth2:<token>@<host>/...`):

   ```bash
   u=$(git -C repos/<repo> config --get remote.origin.url)
   case $u in
     *[?#]* | ssh://*:*@*) echo "<repo>: the origin URL holds a password or a query" ;;
     ssh://*) printf '%s\n' "$u" ;;
     *:*@*) echo "<repo>: the origin URL holds a user or password" ;;
     *) printf '%s\n' "$u" ;;
   esac
   ```

   It uses `config --get`, not `git remote get-url` or `git remote -v`: they apply the owner's `insteadOf` rewrites
   and print a URL that only the Mac knows. `git@<host>:<path>` and `ssh://git@<host>/<path>` print. A withheld URL:
   name the repo, never print the URL, and ask the owner to fix the origin URL in the terminal
   (`git -C repos/<repo> remote set-url origin <URL>`), then run the line again. Check each printed URL with the map
   rules of [kits](kits.md) (`https://<host>/<path>`, `ssh://[<user>@]<host>/<path>` or `git@<host>:<path>`, no user
   or password). The map entry is `<repo>=<URL>`. A URL that fails: name the repo and ask the owner for the origin
   URL.

### 1. Ask

In a container project, read the repos first (above). The answers to questions 1, 3 and 5 are there already: the
project name is the entry that `find <projects root> -maxdepth 1 -lname "$(pwd -P)/sbx"` prints, run in the
container root (it prints only this project's link; never list the projects root, or ask the owner), the repos are
the folders of `repos/` with their origin URLs, and the mode is isolated on the hub `<container>/sbx-hub`. Ask the
rest, and only what the repos leave open.

Ask the owner, one question at a time:

1. **The project name.** It becomes the folder name: lower case letters, digits and `-`, starting with a letter or a
   digit, at most 37 characters (the template task `<project>-tpl` must fit in 41).
2. **The instance.** A name from `sbx-instance list`.
3. **The repos.** One repo: its path on the Mac. One repo that is not on the Mac (for example on GitLab): a hub
   with one map entry. Several repos: the origin URL of each (the VM clones them; see
   "A project with several repos: the hub"). A repo on GitHub gets a map entry. A GitLab repo gets the kit
   `sbx-kit-gitlab` ([kits](kits.md)). One GitLab host per sandbox. Ask for the GitLab host, and whether it takes SSH:
   - SSH mode: the map entry `<repo>=git@<host>:<group>/<repo>.git`, and the SSH host keys of the host (from its
     admin, or its published list). Never write host keys from memory and never invent key bytes: leave
     `<type> <base64>` in the file and ask the owner for the keys that the host publishes.
   - HTTPS mode (the host refuses SSH): the map entry `<repo>=https://<host>/<group>/<repo>.git`, the arg
     `placeholder` and the `postCreate` line of the kit row. No host keys, no `bindings` and no `secrets` for the kit
     credential.
4. **The language stack and the layers.** Node, Docker, GitHub, GitLab, a browser for website tests, a Claude account of its
   own. Each layer must be a row of [kits](kits.md).
5. **The workspace mode.** Isolated is the default, for one repo and for several. Several repos: isolated mode on a
   hub (below), unless the owner needs the Mac to run the code (for example game development). Then shared mode on
   the folder that holds the repos, after you name its risk (below).
6. **Secrets and their source commands.** The name of each secret and the command that prints it on the Mac
   (`gopass show -o <path>`, `op read <ref>`, `security find-generic-password -w ...`). Never the value.
7. **Where each secret goes.** A secret that a kit row of [kits](kits.md) covers (the GitHub token, the GitLab token, a Claude token)
   goes the way that row says. Every other secret goes through sbx-broker, which swaps headers too (topic
   [broker](broker.md)). When the broker cannot carry it either, write a report. Never a `secrets` or `bindings`
   block of your own in the project file.
8. **Ports.** The dev servers that the owner opens on the Mac, and their ports in the sandbox.

### 2. Pick the kits

Take each kit, its args and its project file lines from [kits](kits.md). A layer that is not in the catalog has no
kit: write a missing-kit report ([report](report.md)) and stop there for that layer. Never put install commands, apt
lines or network rules into the project file or its `setup/` scripts in place of a kit.

### 3. The folder layout

```text
<projects root>/<project>/      # ~/.sbx-projects/<project>; outside every sandbox mount
├── .sbx-instance               # one line: the instance of this project
├── sbxenv.yaml                 # the project file
└── setup/, notes               # project setup scripts and notes, when needed

<repo>/                         # where the owner keeps it; never below the project folder
└── .sbx-broker                 # only with sbx-broker: the namespace name, written by sbx-broker init

<hub>/                          # only a hub project: a git repo of its own, outside the project folder and every repo
```

- A container project has the layout of "The container" above: `<container>/sbx` is the project folder,
  `repos/<repo>` the Mac clones, `sbx-hub/` the hub, and `.sbx-broker` sits in the container root.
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

- Isolated mode (`clone: true`) works for **one** repo (the repo is the workspace) and for **several** repos (a hub is
  the workspace, see "A project with several repos: the hub"). Shared mode on a folder of repos stays for the owner
  who needs the Mac to run the code, after you name the risk above.
- In isolated mode the work lives in the VM, and sbx adds a remote `sandbox-<task>` to the repo on the Mac while the
  task lives. `sbx-task rm` first fetches the VM's branches from it into `refs/sandboxes/<task>/` of that repo; the
  owner gets a branch back from there (see [tasks](tasks.md), "Remove in isolated mode").

### A project with several repos: the hub

Isolated mode on a hub is the default for several repos. The workspace is the hub: a small git repo on the Mac. The
VM clones each repo of the task from its origin into the hub folder, on the task branch. The kit
`sbx-kit-repos` ([kits](kits.md)) does the clones at each start. The repos never touch the Mac.

```text
<hub>/                       # a git repo of its own, outside the project folder and outside every repo
├── CLAUDE.md                # optional: project context for the agent
├── files/<repo>/...         # optional: files copied into each clone of <repo> (placeholders only)
└── setup/<repo>.sh          # optional: a setup step for <repo>, run in the VM after the copy
```

**Why the hub has rules.** The VM can read every file of the hub's folder, `.git` included. So the hub holds
nothing that git does not track, and no secret anywhere in its history. `sbx-task new` and `run` check this and
refuse with a message; [debug](debug.md), check 8, has each message and its fix. The rules, in plain words:

- Clean: no untracked file, no ignored file, no change not committed. A `.DS_Store` that Finder writes when the owner
  opens the hub folder counts too: delete it.
- No stash. If a stash may have held a secret, start a fresh hub: a dropped stash stays readable in `.git`.
- No submodule.
- `.git` is a plain folder (no linked worktree, no separate git dir).
- No `.gitleaksignore`.
- No user or password in any URL of the git config, and no `extensions.worktreeConfig`.
- No filter program (`filter.<driver>.clean`, `smudge` or `process`, as git-lfs and git-crypt set) in the hub's git
  config: `git status` would run it during the check. A hub holds text context files, so it needs none.
- `gitleaks` finds nothing in the work tree, in the files of `.git` and in the full history (reflog and replaced
  commits too). If a secret was ever committed, rotate it and start a fresh hub (`git init`): a rewrite of the
  history leaves the old objects readable.

**What you propose** (the owner makes the hub and its first commit; in a container, `sbx-hub/` has its empty first
commit already; you write no file into it):

1. `CLAUDE.md`: project context for the agent. Placeholders only.
2. `files/<repo>/.env`: the key names of the owner's `.env` (read the keys only, never the values: `grep -o
   '^[A-Za-z_][A-Za-z0-9_]*=' <file> | sort -u`; in a container, as "Read the repos" says), each with a placeholder
   as value. Where the key belongs to a service that goes through sbx-broker, the value is its address and
   placeholder ([broker](broker.md)). Never a real value.
3. `setup/<repo>.sh`: the owner's worktree script ported. The port drops every step that copies a real file.
   The script runs in the VM, as the agent, so it can do no harm to the Mac. A setup step adds each path it creates
   (a link, a generated file) to `"$SBX_REPO_DIR/.git/info/exclude"`, else the clone has an untracked file and
   `sbx-task rm` reports `<repo>: dirty tree`, also when all work is pushed. Example:
   `printf '/%s\n' <path> >>"$SBX_REPO_DIR/.git/info/exclude"`.
4. The project file from [the hub template](../templates/hub-sbxenv.yaml): the repo map (`name=<origin URL>`, no
   credential, no user in an `https` URL), the default set `repos`, and the kits of [kits](kits.md).
5. A repo on GitLab, SSH mode: the map entry `<repo>=git@<host>:<group>/<repo>.git`, the kit entry of `sbx-kit-gitlab`
   with its `bindings` and `secrets` lines ([kits](kits.md)). Tell the owner the steps of the GitLab path:
   `sbx-agent install` once, `sbx-agent load <key file>` once per workday, the GitLab settings checklist. HTTPS mode:
   the map entry `<repo>=https://<host>/<group>/<repo>.git`, the kit entry with `placeholder` and its `postCreate`
   line, no `bindings` ([kits](kits.md)); the owner clones sbx-kit-gitlab (see "Check the Mac") and checks the GitLab
   settings. `sbx-task new` checks the agent when SSH is in use and prints the checklist as a reminder. Every create
   runs in the owner's terminal: print the `sbx-task` command.
6. Named repo sets, when the owner names fixed groups of repos (a feature set, a review set): one arg
   `set-<name>: {default: "<repo>,<repo>"}` per set, next to `repos`. A set name has the task-name form (`a-z`, `0-9`
   and `-`, a letter or digit first, at most 41 characters); each repo needs a map entry. Once the project file
   exists, add a set with the direct form, `sbx-project set <project> <name> <repo>,<repo>`, and check it with
   `sbx-project sets <project>`; remove one with `sbx-project unset <project> <name>`. These change one line of the
   project file and nothing else; never rewrite the project file with `yq -i` for a set (it reformats other lines).
   Tell the owner the interactive form for later: `sbx-project set <project>` asks for the name and lists the repos
   with numbers.

Tell the owner: the task works on its own clones in the VM. The agent's commits come back to the Mac only through
`sbx-task rm` (it fetches the hub's branches into `refs/sandboxes/<task>/`), and the agent pushes the repos from the
VM. The files of the tasks are not on the Mac (topic [pushback](pushback.md)).

In a container project, tell the owner too: after the agent pushed, its work reaches the Mac clones in `repos/`
only through `git fetch` from origin, as git objects and refs, never a `.git` config, a hook or a work tree that the
sandbox wrote. Read and diff that work freely; run it (a package script, `npm install`, a `.envrc`, an IDE task) only
after a review, as with a colleague's merge request. Before the owner starts Claude in the container with an agent's
branch checked out in `repos/<repo>`, the owner reviews that branch's `CLAUDE.md` and `.claude/` like any other file
of the change, or checks out the default branch first: the agent wrote them in the VM, and a Claude started in the
container can load them as instructions.

### Isolated mode with one repo: what the VM reads

The VM reads the whole repo, also `.git` and the untracked and ignored files (sbx clone mode mounts the repo). Build
output such as `node_modules/` or `target/` is harmless, so the check is not a clean check. `sbx-task new` and `run`
check the repo's `.git/config` and run `gitleaks` over the repo and over the files of `.git`, and refuse in these
cases:

- A user or password in any URL of `.git/config` (a common accident after `git clone https://<token>@<host>/...`),
  an `http.extraHeader`, or an inline or `store` credential helper. The refusal names the key, never the value.
- A secret in the files of `.git` (config, logs, refs, hooks, stray files). The object and pack files and
  `.git/lfs` are left out: they hold committed content, and the check does not scan the history of a one-repo
  project.
- A secret in an untracked or an ignored file.
- A secret in a tracked file, unless the file is committed byte for byte. A filter such as git-crypt or LFS keeps
  a different file on disk than in git, so such a file is not "committed" for this check.
- A `.gitleaksignore` that is not committed as a plain file, or whose entries name a file that is not committed.
  A committed `.gitleaksignore` with plain entries for committed files is fine.

A `.env*` file among the untracked or ignored files prints a warning: `gitleaks` misses a plain `DB_PASSWORD=...`.
When that warning shows, tell the owner why (the VM can read that file) and propose a hub: its `files/<repo>/.env`
holds placeholders only, and the real values go through sbx-broker.

### 5. Write the files and show each one

1. Write `.sbx-instance`, then `sbxenv.yaml` from [the template](../templates/sbxenv.yaml) (a hub project:
   [the hub template](../templates/hub-sbxenv.yaml)), with the kit lines of step 2. The only `secrets`, `bindings`
   and `lifecycle` lines are those of a kit row; a secret command names its program by its absolute path and never
   holds a value.

   A container project: write `sbx/.sbx-instance` and `sbx/sbxenv.yaml` from the hub template, with the map of "Read
   the repos" and `workspace: { path: <hub>, clone: true }`. `<hub>` is the absolute physical path of `sbx-hub/`
   (`cd <container>/sbx-hub && pwd -P`), never `../sbx-hub`: sbx-task reads the file through the link
   `<projects root>/<project>`, and sbx may resolve `..` against the link and clone another folder than sbx-task
   checked. The hub files stay proposals: the owner commits them into `sbx-hub/`. Then run `sbx-instance which` in
   `sbx/`.
2. With sbx-broker: the namespace (topic [broker](broker.md)), then its listen ports, and any public host that the
   app must read directly, in the local kit `kits/net` next to the project file, with the line `- source: ./kits/net`
   in `kits:` (topic [kits](kits.md), "Project rules").
3. Show each file in full to the owner. A project file with `secrets`, `bindings` or `lifecycle`, or with
   `sbx-kit-github`, means: every create runs without `--yes`, and sbx asks the owner.

### 6. The owner's commands, in order

sbx asks for confirmation before host commands, before the first create with a workspace and before `rm`, and
without a terminal it refuses; `!` in Claude has no terminal. Print the commands, filled in, as fenced blocks in this
order, and say for each block where it runs and why. Every `sbx-task` command runs in the owner's terminal. Leave out
the lines of layers the project does not have.

1. The gaps of "Check the Mac".
2. The owner steps of each kit row in [kits](kits.md) (the Docker mirror, the disk size, a token in the secret
   store). A host script that prompts runs in the owner's terminal.
3. With sbx-broker, after the owner has read the namespace file, in the owner's terminal (a failed fetch can print
   a line that holds a value):

   ```bash
   cd <repo> && sbx-broker refresh
   ```

   In a container project, `cd <container>` in place of `cd <repo>`.
4. A hub project only: the hub and its first commit, in the owner's terminal, before the first task:

   ```bash
   git init --template= <hub> && cd <hub> && git add -A &&
     git -c user.name=sbx-project -c user.email=sbx-project@localhost -c commit.gpgsign=false \
       -c core.hooksPath=/dev/null commit -m "hub: context files"
   ```

   The fixed identity keeps the owner's name and email out of the hub's history, which the VM reads; no signing (an
   SSH signature holds the owner's public key), no hook (a `commit-msg` hook can add a `Signed-off-by`) and no
   template hook in `.git/hooks` carry them in either. An empty hub
   works too (`commit --allow-empty`). Then `git status --porcelain --ignored` prints nothing. In a container
   project, `sbx-hub/` has its first commit already; when the owner added the proposed files:

   ```bash
   cd <container>/sbx-hub && git add -A &&
     git -c user.name=sbx-project -c user.email=sbx-project@localhost -c commit.gpgsign=false \
       -c core.hooksPath=/dev/null commit -m "hub: context files"
   ```
5. The first task, which proves the setup, and the project template, in the owner's terminal: "Run this in your
   terminal: sbx asks you to confirm, and `!` in Claude has no terminal." The `sbx secret set` lines only with
   `sbx-kit-github`, each before the create of its sandbox. A hub project may add `--repos <repo>,<repo>` (the set of
   this task; default: `args.repos` of the project file) and `--base <ref>` (the branch that a new task branch starts
   from; default: the default branch of origin) to `new`:

   ```bash
   sbx secret set github --sandbox <task> --command '<absolute path of a secret store command>'
   sbx-task new [--repos <repo>,<repo>] [--base <ref>] <project> <task> [branch]
   sbx secret set github --sandbox <project>-tpl --command '<absolute path of a secret store command>'
   sbx-task template <project>
   ```

6. The session, in the owner's terminal:

   ```bash
   sbx-task run <task>
   ```

Never add `--yes` or `--force` to get around a prompt.

When a step fails, go to [debug](debug.md).
