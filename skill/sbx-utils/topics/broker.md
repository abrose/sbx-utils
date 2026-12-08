# sbx-broker namespaces

[sbx-broker](https://github.com/abrose/sbx-broker) runs on the Mac and keeps real credentials out of the sandbox. The
app in the sandbox holds placeholders; the broker swaps in the real values on the way out and scrubs them from HTTP
answers. It swaps headers, Basic auth, bodies, the path and query, and Postgres logins. Every secret that no kit row
of [kits](kits.md) covers goes through the broker; when the broker cannot carry it either, write a report
([report](report.md)). Never write a `secrets` or `bindings` block of your own into the project file.

The file format, ports and Postgres entries: [docs/configuration.md](https://github.com/abrose/sbx-broker/blob/main/docs/configuration.md).
The commands: [docs/cli.md](https://github.com/abrose/sbx-broker/blob/main/docs/cli.md).

## Rules

- The namespace file holds fetch commands, never values.
- **You never run a fetch command, `sbx-broker refresh`, or a reveal** (the TUI's `r`). The owner runs
  `sbx-broker refresh`.
- `sbx-broker status` shows the first stderr line of a failed fetch, and stderr can hold a value. When a fetch
  failed, the owner runs `status` in a terminal of their own, not with `!`.
- The broker reads a changed namespace file within about 2 s and then runs its fetch commands. So show the full file
  to the owner first, and write it only after the owner agrees.

## Set up a namespace

1. **Pick the name** `<ns>`: 1 to 16 characters of `a-z` and `0-9`, no `-`.
2. **In the repo root,** run `sbx-broker init <ns>`. In a container project (made by `sbx-project init`), run it in
   the container root, not in a repo root: `sbx-broker` finds the marker in its folder or above, so `sbx/`,
   `repos/<repo>` and `sbx-hub/` all find it, and no repo or hub gets an untracked file. It reads no secret. It
   writes the marker `.sbx-broker` (the name only) and creates `~/.config/sbx-broker/namespaces/<ns>.yaml` with mode
   0600, comments only. It never overwrites a namespace file, and it stops when the marker names another namespace.
3. **Plan the file** from [the template](../templates/namespace.yaml):
   - Secrets: a name (`a-z`, `0-9`, `-`, at most 41 characters) and its fetch command as an argv list. Name the
     program by its absolute path. A shell runs only with `["sh", "-c", "..."]`. The command, and each file it
     loads, stays outside every folder that a sandbox can write.
   - HTTP routes: a name, a `listen` port (1024 to 65535, free on the Mac, one per route), and the `upstream`.
   - Postgres: one `postgres` section with its own `listen` port and one entry per database. Add
     `require-auth: scram-sha-256` for every server that offers SCRAM.
   - Pick ports outside 30000 to 39999 (the `sbx-task` port blocks) and other than the Docker mirror's 29500. Check
     a port with `lsof -nP -iTCP:<port> -sTCP:LISTEN`: no output means free.
4. **Show the file** in full. After the owner agrees, write it with your file tools over the file that `init` made.
   Keep its mode 0600: the broker refuses a file that others can write.
5. **The owner runs** `sbx-broker refresh` in the repo root (a container project: the container root), in their own
   terminal.
6. **The app config:** the base URL `http://host.docker.internal:<port>` per route, and the placeholder
   `sbxb_<ns>_<secret>` (each `-` as `_`) in place of each secret. A placeholder is no secret: it may go into `env:`
   of the project file. A database URL:
   `postgres://<user>:sbxb_<ns>_<secret>@host.docker.internal:<port>/<alias>?sslmode=disable`.
7. **The ports in the sandbox:** each listen port (every HTTP route and the `postgres` listener) needs a bare runtime
   rule `localhost:<port>` in the project's local kit `kits/net` (topic [kits](kits.md), "Project rules"). List the
   entries for the owner and write them after the owner agrees. Never approve the request by hand and never run
   `sbx policy allow`.

### An OIDC issuer

A client that checks the issuer of the discovery document (Spring Boot `JwtDecoders.fromIssuerLocation`, the .NET
`Authority` setting) must read that document from the real issuer URL: a broker route has another URL, the check
fails, and the service does not start. Give the provider's host a `GET`, `HEAD` rule in `kits/net`, for the public
metadata only. A request that carries a client secret (the token endpoint) still goes through a broker route.

## What the app sees

| The app gets | Meaning |
|---|---|
| 503 `"secret not loaded"` | The fetch runs, failed, or the secret is not defined: the owner checks `sbx-broker status` |
| 403 `"placeholder of another namespace"` | The app used a placeholder of another project |
| 502 with a JSON body | The upstream is unreachable or answered in a way the broker cannot scrub |
| 403 `Approval required for ...` | The sbx proxy blocked the port: no rule for it |

More in [docs/troubleshooting.md](https://github.com/abrose/sbx-broker/blob/main/docs/troubleshooting.md).
