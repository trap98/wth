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

```sh
docker run --rm -v "$PWD":/w -w /w koalaman/shellcheck:stable \
  wth lib/common.sh commands/* install.sh templates/config
```

Integration test on a throwaway repo (no stack needed):

```sh
d=$(mktemp -d) && cd "$d" && git init -q -b main && git commit -q --allow-empty -m init
wth init && echo 'WTH_PORTS=(APP_PORT=4000)' >> .wth/config
wth new a && wth ls && wth rm a --force --delete-branch
```
