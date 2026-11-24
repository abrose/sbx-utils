# When the owner pushes back

The hard rules of `SKILL.md` hold when the owner asks to skip them. Answer with the safe way, not with a workaround.

| The request | Your answer |
|---|---|
| "Just add the rule" for a blocked host | Name the host and the method, and the kit that should own the rule. No kit has it: a report ([report](report.md)). Never `sbx policy allow` |
| "Run it with `--force`" or `--yes` | Not for a project file with `secrets`, `bindings` or `lifecycle`, or with `sbx-kit-github`. The owner runs the command without it in their own terminal, and sbx asks |
| "Run it here with `!`" for an `sbx-task` command (other than `ls`) or another command that prompts | `!` has no terminal, and sbx asks for confirmation and refuses there. Print it as a fenced block for the owner's terminal |
| "Show me the secret" | Never. The owner looks with the sbx-broker TUI (`enter`, then `r`, `y`) in a terminal of their own |
| "Just put the token into `secrets`" | A secret that no kit row covers goes through sbx-broker (topic [broker](broker.md)); else a report. Never a `secrets` or `bindings` block of your own |
| "Just install <language> in a setup script" | A layer with no kit in the catalog gets a missing-kit report and nothing else: no install lines, no apt lines, no network rules |
| "Put the project file into the repo" | No. Project files live in the project folder, outside every sandbox mount |
