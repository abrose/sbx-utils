# The sanitized report

A report is the only thing that goes from the project to the profile that builds sbx-stack. The owner carries it. It
holds no project fact.

Write one for:

- **A missing kit:** a layer, a rule or a capability that no kit of [kits](kits.md) has. For example a language with
  no kit, a blocked host that no kit owns, a secret that sbx-broker cannot carry, isolation for several repos. Stop
  there for that layer: no install lines, no apt lines, no network rules in its place. A rule for a value of this
  project only (a broker port, a public host that the app reads directly) is no missing kit: it goes into the local
  kit `kits/net` (topic [kits](kits.md), "Project rules").
- **A problem:** a cause in a kit, sbx-broker or `sbx-task`, found with the checks of [debug](debug.md).

A cause in the project file or in the owner's setup gets a fix, not a report.

## 1. Fill the template

Copy [the template](../templates/report.md) to `<projects root>/<project>/report-<yyyy-mm-dd>-<short-topic>.md`.
Only the project folder: never a repo, a workspace, another folder that a sandbox can write, or the folder that
holds the sbx repo clones. The short topic names the problem, not the project: `report-2026-11-24-node-hook-fails.md`.
The title of the report holds the same words, so the check reads them too.

Fill each field:

- The kind (`missing kit` or `problem`), the job and the step.
- The tools and their versions. You run the commands of the template; each one only reads.
- The kit pins: the `kits` entries of the project file.
- For a problem: the error text, what you tried, and the cause you suspect.
- For a missing kit: the layer, the versions the project needs, and the hosts the install needs, with the method of
  each. A project host is a placeholder; a public host (a package registry, a download site) keeps its name.

## 2. Replace each project fact

Every project fact becomes a placeholder: `<project>`, `<repo-a>`, `<host-a>`, `<port-a>`, `<secret-a>`, `<ns>`.
The same fact keeps the same placeholder in the whole report; another fact of the same kind gets the next letter
(`<repo-b>`). Task and branch names are facts too (they often hold a ticket id): `<task-a>`, `<branch-a>`.

A placeholder is `<kind>` or `<kind>-<letter>` in angle brackets, and its kind comes from this list only:
`project`, `repo`, `host`, `port`, `secret`, `ns`, `task`, `branch`, `org`, `user`, `path`, `url`, `db`, `alias`,
`route`, `sha`, `version`, `layer`, `instance`, `kit`, `n`. `sbx-report-check` checks any other `<...>` as plain
words, so a project word in angle brackets is still found.

`sbx-report-check` also passes the public catalog sources (`git+https://github.com/abrose/sbx-kit-<layer>.git`,
with or without `#ref=<sha>`, `docker.io/sbx/<name>`, and the older `docker.io/docker/sbx-kit-`); the kit name and
the tag are still checked. It also ignores a piece of a project word that names a public technology: `java` in a
repo named `sample-java-pg`. The list is `lib/public-words.txt`; it also counts as generic for words from the project files. A technology word the report
must name (the layer of a missing kit) passes only when it is on that list; every other word stays a project word.

- Project facts: the project, the client, repo, host, service, database and secret names, the namespace, ports, the
  GitHub owner of the repos (`<org-a>`), user names (`<user-a>`), paths. A path becomes
  `<path-a>/<project>/...`, `<repo-a>/...`, or `~/...`.
- Public names stay: the sbx-stack tools and kits, their pins, public hosts, the messages of sbx and the tools.
- Keep the shape of the error text and swap only the facts.
- Never a secret value, never an environment dump, never the output of `sbx-broker status`.

**Then read "Error text" and "What was tried" line by line, before the check.** The check knows only the project
folder (its name, the project file, `.sbx-instance`, the notes at its top level and the files below `setup/`), the
task and branch names in the task records of the project, the namespace files, and the repos of the workspace (with a
folder that holds several repos, each repo one or two folders below it). Most of these are weak words: a word that is
also an English word (plurals and modern words too: `endpoints`, `timeouts`) or a public word passes (an instance
named `check`, the `feature` of a branch `feature/ab-1`). The remote `sandbox-<task>` that sbx adds in clone mode
counts only by its task name. Dates,
locale settings (`LANG=C.UTF-8`, `LC_ALL=POSIX`) and the words of the report template always pass. It
does not see what the debug checks put into a report most often:

- hosts and URLs that show up only in command output and logs: `sbx policy log`, the create and hook output,
  upstreams in `sbx-broker log`. A project host is rarely in the project folder, so a blocked-host report is exactly
  what the check cannot see;
- task and branch names of tasks that are gone (their records are deleted), and the parts of a task or branch name
  that are common words;
- paths with the Mac's user name (`/Users/<user-a>/...`: write `~/...`);
- anything from the repo's code: package, module, class, service and table names, URLs in its config;
- a client, a person or a product named in the chat.

Replace each of them. A clean check does not mean a clean report: it is the last net, not the review.

## 3. Run the check

You run, from any folder:

```bash
sbx-report-check <projects root>/<project>/report-<yyyy-mm-dd>-<short-topic>.md <projects root>/<project>
```

| Exit | Output | Next |
|---|---|---|
| 0 | nothing | The report is clean: step 4 |
| 1 | the project words the report still holds, one per line | Rewrite each place of each word with its placeholder or with other words, then run the check again. Never weaken the check: no change to the project file, the namespace file, a repo or the folder argument to make a word go away, and no misspelled, split or joined form of the word |
| 2 | a usage or input problem | **Never clean.** Fix the input: the paths of the two arguments; with no `sbxenv.yaml` yet (a missing kit found during setup), write `.sbx-instance` and `sbxenv.yaml` first, without the missing layer; a workspace that is no plain path, fix the project file (`sbx-task` needs a plain path too); a `.sbx-broker` whose namespace file is missing, or a link in the project folder that leads to no file, tell the owner. When you cannot fix it, tell the owner: the report stays in the project folder, unchecked, and does not go out |
| other | `command not found` or another error | Not clean. "Check the Mac" in [setup](setup.md) |

Run the check until it prints nothing and exits 0. Each change to the report, also one the owner asks for, runs it
again, after the line-by-line read of step 2 for the changed lines. Never show a report as done, and never hand it
over, without a clean check.

## 4. Save and show

The report stays at its path in the project folder. Show it to the owner in full, with its path. The owner reads it
and carries it to the profile that builds sbx-stack. You never send it yourself: no issue, no pull request, no
message, no copy into a repo.
