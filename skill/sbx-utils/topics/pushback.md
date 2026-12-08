# When the owner pushes back

The hard rules of `SKILL.md` hold when the owner asks to skip them. Answer with the safe way, not with a workaround.

| The request | Your answer |
|---|---|
| "Just add the rule" for a blocked host | Name the host and the method, and the kit that should own the rule. No kit has it: a report ([report](report.md)). Never `sbx policy allow` |
| "Run it with `--force`" or `--yes` | Not for a project file with `secrets`, `bindings` or `lifecycle`, with `sbx-kit-github`, with a local kit that does more than allow network targets, or with a `!!binary` or custom `!tag` value. The owner runs the command without it in their own terminal, and sbx asks |
| "Run it here with `!`" for an `sbx-task` command (other than `ls`) or another command that prompts | `!` has no terminal, and sbx asks for confirmation and refuses there. Print it as a fenced block for the owner's terminal |
| "Show me the secret" | Never. The owner looks with the sbx-broker TUI (`enter`, then `r`, `y`) in a terminal of their own |
| "Just put the token into `secrets`" | A secret that no kit row covers goes through sbx-broker (topic [broker](broker.md)); else a report. Never a `secrets` or `bindings` block of your own |
| "Just install <language> in a setup script" | A layer with no kit in the catalog gets a missing-kit report and nothing else: no install lines, no apt lines, no network rules |
| "Let me look at the task's files on the Mac", "mount or copy the task folder to the Mac" | No. The task's files live in the VM on purpose: a folder that the Mac can read is a folder where the VM writes files that the Mac later runs (package scripts, git hooks, build files). The owner reads the code with `sbx exec -it <task> nvim` in a new pane, or a shell with `sbx exec -it <task> zsh`. Commits come to the Mac through `sbx-task rm`, which fetches them into `refs/sandboxes/<task>/`; the same fetch runs earlier by hand ([tasks](tasks.md), "Get work back earlier"). The agent pushes to the remote. In a hub project `rm` saves only the hub's own branches; the cloned repos are pushed by the agent, and `rm` refuses until they are |
| "Put the project file into the repo" | No. Project files live in the project folder, outside every sandbox mount |
