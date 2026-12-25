# wth — notes for developing the tool

A generic bash tool (no dependencies beyond bash 4, git, Docker Compose v2). To
**configure a project** that uses wth, see `docs/configuration.md` instead.

## Layout

```
wth                 dispatcher — resolves the install symlink, exports WTH/WTH_LIB, routes
                    to <project>/.wth/commands/<cmd> then commands/<cmd>. No logic.
lib/common.sh       helpers (sourced) + project config loading + port table
commands/<cmd>      one built-in subcommand = one executable file
templates/config    template copied by `wth init` (must stay valid bash, fully commented)
docs/configuration.md  public contract: variables, hooks, helpers, checklist
skill/SKILL.md      Claude Code skill (how an agent uses wth), linked into ~/.claude/skills/wth
install.sh          symlinks into ~/.local/bin and ~/.claude/skills
LICENSE             GPL-3.0-or-later
docs/demo/          record.sh replays the README demo, render.py renders it to docs/demo.svg
tests/smoke.sh      end-to-end smoke test, run by CI (.github/workflows/ci.yml)
```

## Conventions

- A subcommand: header `# <cmd> — <description>` on line 3 (read by `wth help`),
  `set -euo pipefail`, sources `"$WTH_LIB/common.sh"`, defines `USAGE` then calls
  `handle_help "$@"` before any parsing.
- Argument errors → `die_usage`, runtime errors → `die`. Unknown options are rejected
  (otherwise they end up taken as a positional argument).
- Commands call each other via `"$WTH" <cmd>`, never by path.
- Messages and comments in English; comments explain the **why**.
- Under `set -e`, avoid `[ test ] && action` as the last command of a loop or a
  function: prefer `if`.
- The port table is defined in one place only (`slot_port`/`port_vars` in
  `common.sh`): `new` and `ls` must always display the same thing.

## Public contract

`docs/configuration.md` is the API: names of the `WTH_*` variables, hooks, marker keys
and listed helpers. A change that breaks an existing config must be flagged in the
commit message, with the docs updated in the same commit.

## Testing

CI (`.github/workflows/ci.yml`) runs both checks below on every push to `main` and every
pull request. Run them before committing:

```sh
docker run --rm -v "$PWD":/w -w /w koalaman/shellcheck:v0.12.0 \
  wth lib/common.sh commands/* install.sh templates/config docs/demo/record.sh tests/smoke.sh
tests/smoke.sh
```

`tests/smoke.sh` works in throwaway repositories, with `HOME`, `XDG_STATE_HOME` and the
Claude config redirected into a temporary directory, git's global config ignored and
exported `COMPOSE_*` variables cleared; its Compose project names are unique per run.
Part 1 needs only bash and git (install, help, init, new, seeding, ls, prune, rm,
adopt, argument errors, uninstall). Part 2 runs a real Postgres stack (cloning,
isolation, `db-clone`, teardown) when Docker is available; `WTH_SMOKE_DOCKER=0` skips
it, `=1` makes it mandatory (as in CI). It uses host ports 24000-24003 and 25432-25433.
The shellcheck version is pinned here and in the workflow: bump both together.
A new command or behavior gets a check there.
