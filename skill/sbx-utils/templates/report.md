# Report: <short topic, no project fact; the same words as the short topic of the file name>

<!-- Fill each <...> of this template and delete the parts that do not apply, also this comment. Every project fact
becomes a placeholder of the list at the end; the same fact keeps the same placeholder in the whole report. Topic
report. -->

- **Kind:** `missing kit` | `problem`
- **Date:** <yyyy-mm-dd>
- **Job:** <the job of SKILL.md: Check the Mac, Set up a project, Add a layer, Parallel tasks, Task care, Debug, Update>
- **Step:** <the topic and step, for example "setup, 6. The owner's commands, 4", or "debug, check 3">

## Tools and versions

| Tool | Version | From |
|---|---|---|
| sbx | <version> | `sbx version` |
| `sbx-task` | <short commit> | `git -C "$(dirname "$(readlink "$(command -v sbx-task)")")/.." rev-parse --short HEAD` |
| sbx-broker | <commit, or "not used"> | the `vcs.revision` line of `go version -m "$(command -v sbx-broker)"` |
| Base template | `sbx-stack-base:0` or `sbx-stack-<project>:latest` | `sandboxOptions.template` of the project file, or the overlay |

## Kit pins

The `kits` entries of the project file. A pin is public; an arg value of the project is a placeholder.

```yaml
kits:
  - docker.io/docker/sbx-kit-claude:latest
  - git+https://github.com/abrose/sbx-kit-<layer>.git#ref=<40-hex sha>
```

## Missing kit

Only for the kind `missing kit`: a layer, a rule or a capability that no kit of the catalog has.

- **Layer:** <the language, tool or service, by its public name>
- **Versions the project needs:** <for example: the runtime major version, the package manager version>
- **Hosts the install needs:** <public hosts by name, project hosts as `<host-a>`; the method of each>
- **Technical use:** <build, test, dev server, a CLI the agent runs; no word on what the project is or does>

## Problem

Only for the kind `problem`.

### Error text

```text
<the lines that show the error, copied, each project fact as its placeholder; never a secret value, never an
environment dump>
```

### What was tried

1. <a check or command, and what it showed>

### Suspected cause

<the kit, sbx-broker, `sbx-task` or sbx, and why>

## Placeholders

Each placeholder stands for one project fact of its kind. This list names the kinds, never the facts. Keep only the
rows the report uses. Pick each kind from the list of topic report; `sbx-report-check` checks any other `<...>` as
plain words.

| Placeholder | Stands for |
|---|---|
| `<project>` | the project |
| `<repo-a>`, `<repo-b>` | a repo |
| `<host-a>`, `<host-b>` | a project host |
| `<port-a>`, `<port-b>` | a project port |
| `<secret-a>`, `<secret-b>` | a secret name |
| `<ns>` | the sbx-broker namespace |
| `<task-a>`, `<branch-a>` | a task name, a branch name |
| `<org-a>` | the GitHub owner or another organisation |
