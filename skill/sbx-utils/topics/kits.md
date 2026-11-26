# The kit catalog

Last updated: 2026-11-26 (`sbx-kit-repos` added; its pin is pending).

The only source of kits for a project file. Each pin is the commit of `origin/main` of the kit repo on that date.
Every project file starts with the agent kit `docker.io/docker/sbx-kit-claude:latest` (the base image decides the
Claude Code version, not this tag). The layers follow it.

A layer that is not in this table has no kit: write a missing-kit report (topic [report](report.md)), and install nothing in
its place.

| Kit | What it gives | Args | Host scripts and owner steps | Pin |
|---|---|---|---|---|
| [sbx-kit-node](https://github.com/abrose/sbx-kit-node) | pnpm through corepack (the version of `packageManager`); a `node_modules` of the sandbox's own over each one of the workspace; runtime rule `registry.npmjs.org` `GET`, `HEAD`. node comes from the base image | `corepackDownloadPrompt`: `"0"` (default, no prompt) or `"1"` | none | `git+https://github.com/abrose/sbx-kit-node.git#ref=2d29beff030819f54f9c7d144562e7d9873b186c` |
| [sbx-kit-docker](https://github.com/abrose/sbx-kit-docker) | Docker Hub pulls through one mirror on the Mac; Docker Hub rules (pull only); a disk warning; agent context. Docker, Compose and Testcontainers run in every sandbox already | `mirrorPort`: default `29500` | `host/sbx-docker-mirror` with `up`, `status`, `down` or `purge`. The owner runs `host/sbx-docker-mirror up` once per Mac (Docker Desktop running), and sets the image disk: `sbx-instance run <instance> -- settings set sandbox.disk.dockerVolume 25g`. "Check the Mac" checks that a clone exists. The host script is not pinned: a `git pull` in that clone changes code that runs on the Mac | `git+https://github.com/abrose/sbx-kit-docker.git#ref=8f997b9be58b64292b82b4afd532753dcee183d0` |
| [sbx-kit-github](https://github.com/abrose/sbx-kit-github) | `git` and `gh` for the repos of one GitHub owner; the token stays on the Mac side of the sbx proxy; SSH remotes read as HTTPS in the VM | `owner` (required): the GitHub user or organisation | none. The owner makes a fine-grained token for the project's repos only, and binds it before each create: `sbx secret set github --sandbox <task> --command '<absolute path of a secret store command>'`. The command and each file it loads stay outside every folder that a sandbox can write. Never list a repo with a self-hosted runner on a machine of the owner's; protect the default branch | `git+https://github.com/abrose/sbx-kit-github.git#ref=ccd65013401fa13a1a8d2a6d605e7157831a00d6` |
| [sbx-kit-repos](https://github.com/abrose/sbx-kit-repos) | The hub of a project with several repos: at each start the VM clones the repos of the task (`TASK_REPOS`) from the origin URLs of the map into the hub, on the task branch; copies `files/<repo>/` and runs `setup/<repo>.sh`; writes `~/.sbx-repos/status`. The kit allows no host: `sbx-kit-github` allows GitHub | `map` (required for a task with repos): `name=url` pairs with commas, origin URLs with no credential | The owner makes the hub (a git repo with a first commit, topic [setup](setup.md), "A project with several repos: the hub"). A GitLab repo has no kit yet: `sbx-kit-gitlab` is being built (its own plan), so a GitLab repo stays out of the map | **not pushed yet:** `git+https://github.com/abrose/sbx-kit-repos.git#ref=<sha>`. The skill shows a project file with this placeholder and says that the pin is pending; it never invents a sha |
| [sbx-kit-playwright](https://github.com/abrose/sbx-kit-playwright) | A headless Chromium in the VM through the Playwright MCP server `playwright`, to test a website; install rules only | `mcpVersion`: default `0.0.85`, or `latest` | none | `git+https://github.com/abrose/sbx-kit-playwright.git#ref=1a2622b827e57f25d2224a6afcc388db694582ca` |
| [sbx-kit-claude-token](https://github.com/abrose/sbx-kit-claude-token) | A Claude subscription token for one sandbox (another account than the instance's login); model calls only | none | none. The owner runs `claude setup-token` and stores the token in a secret store, and unlocks the secret store before the create (a create without a token gives a 401 later) | `git+https://github.com/abrose/sbx-kit-claude-token.git#ref=39bb915840588ae6cc03fa234d4ff477de192791` |
| [sbx-broker](https://github.com/abrose/sbx-broker) | Not a kit: a service on the Mac. The app in the sandbox holds placeholders; the broker swaps in the real values (headers, Base64, bodies, path, query, Postgres logins) and scrubs HTTP answers | none | the `sbx-broker` CLI and its launchd agent (`sbx-broker install`). The owner runs `sbx-broker refresh`. See topic [broker](broker.md) | no pin; docs as of commit `6c4ddca024ae198dd284b86c64b0b68f48a338d6` |

## Project file lines

### sbx-kit-node

```yaml
kits:
  - git+https://github.com/abrose/sbx-kit-node.git#ref=2d29beff030819f54f9c7d144562e7d9873b186c
```

A new sandbox starts with empty `node_modules`: run `pnpm install` once in it.

### sbx-kit-docker

```yaml
kits:
  - git+https://github.com/abrose/sbx-kit-docker.git#ref=8f997b9be58b64292b82b4afd532753dcee183d0
```

- Optional, when the owner wants the mirror repaired at each task start (a host command: sbx then asks at each create
  and run, so every create and run goes to the owner's terminal, never with `--yes`):

  ```yaml
  lifecycle:
    initialize:
      - command: <absolute path of the sbx-kit-docker clone>/host/sbx-docker-mirror up || true
  ```

- Only Docker Hub has rules. Images of other registries, and hosts that containers fetch data from, need rules that
  no catalog kit has: a report, no rule.
- An invalid `/etc/docker/daemon.json` stops the sandbox from starting: remove the task and create it again.

### sbx-kit-github

```yaml
kits:
  - source: git+https://github.com/abrose/sbx-kit-github.git#ref=ccd65013401fa13a1a8d2a6d605e7157831a00d6
    args:
      owner: <GitHub owner of the repos>
```

- The token is fine-grained, for the project's repos only. Never a classic token, never the token of `gh auth
  token`, never a repo whose code runs on the Mac. The fields are in the kit's README.
- Bind the token **before** each create, also for `<project>-tpl`. With the kit and no bound token, the proxy lets a
  token through that code in the VM brings itself. `sbx env rm` removes the binding with the sandbox.
- One owner per sandbox. Commits from the sandbox are unsigned.

### sbx-kit-repos

```yaml
args:
  base: {default: ""}
  repos: {default: "<repo-a>,<repo-b>"}
kits:
  - source: git+https://github.com/abrose/sbx-kit-repos.git#ref=<sha>
    args:
      map: "<repo-a>=https://github.com/<owner>/<repo-a>.git,<repo-b>=https://github.com/<owner>/<repo-b>.git"
workspace:
  path: <path of the hub>
  clone: true
env:
  TASK_BASE: ${{ env.args.base }}
  TASK_REPOS: ${{ env.args.repos }}
```

- The full file is [the hub template](../templates/hub-sbxenv.yaml). `sbx-task` refuses a project file that names the
  kit without the args `repos` and `base`, the four `env` lines, or a workspace in clone mode.
- The map holds origin URLs, never a credential: `https://<host>/<path>`, `ssh://<host>/<path>` or `git@<host>:<path>`.
  `sbx-task` refuses userinfo on an `https` URL, a `<word>::` prefix and any other scheme.
- Pair it with `sbx-kit-github` for GitHub repos: the kit itself allows no host.
- A failed clone does not stop the start: the hook writes `~/.sbx-repos/status` and `sbx-task` reads it (topic
  [debug](debug.md), check 8).
- GitLab: no kit yet. `sbx-kit-gitlab` is being built (its own plan); until it ships, a GitLab repo stays out of the
  map and gets a report.

### sbx-kit-playwright

```yaml
kits:
  - git+https://github.com/abrose/sbx-kit-playwright.git#ref=1a2622b827e57f25d2224a6afcc388db694582ca
```

- The dev server listens on the VM's interface, not only on loopback (for example `--host`). Publish its port
  through `ports` with `host: ${{ env.args.port0 }}`.
- Never enable the official `playwright` plugin of Claude Code in the same sandbox.
- About 1 GB of disk and 45 s more per create; a project template keeps it.
- It owns the apt archive rule: sbx refuses the same rule in two kits. It works beside `sbx-kit-node`.

### sbx-kit-claude-token

```yaml
kits:
  - source: git+https://github.com/abrose/sbx-kit-claude-token.git#ref=39bb915840588ae6cc03fa234d4ff477de192791
bindings:
  claude-subscription:
    apiKey:
      domains:
        - api.anthropic.com
secrets:
  claude-subscription:
    command: <absolute path of a secret store command>   # runs on the Mac at the create; never a value here
    snapshot: true
```

- The owner unlocks the secret store before the create: a create without a token gives a 401 later, not an error.
- `secrets` and `bindings` here mean: every create runs in the owner's terminal, without `--yes`.
- Model calls only: no artifacts, no claude.ai connectors, no Claude in Chrome in that sandbox.
- The proxy sets the token on every request to `api.anthropic.com`, also for other code in the VM.
- Never `sbx env rm --prune-bindings`: it removes the approval of every sandbox with this kit.

### sbx-broker

No kit line. The app gets `http://host.docker.internal:<port>` and placeholders `sbxb_<ns>_<secret>` (each `-` as
`_`) in its config or in `env:` of the project file. A sandbox reaches a broker port only through a runtime rule
`localhost:<port>` in a kit; no catalog kit carries such a rule. List the ports for the owner and write a report;
add no rule.

## Kit sources

`kit.allowedSources` of the instance must allow `git+https://github.com/abrose/` (topic [setup](setup.md), "Check
the Mac"). A kit is always pinned by `#ref=<40-hex sha>`: without a pin each create takes the newest commit, and the
install hooks run as root in the VM. The one exception is a pin that the table marks as pending (`#ref=<sha>`): the
kit repo is not pushed yet. Show the file with the placeholder, say so, and let the owner fill the sha after the push.
