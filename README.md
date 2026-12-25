# wth — one git worktree, one Docker stack

[![CI](https://github.com/trap98/wth/actions/workflows/ci.yml/badge.svg)](https://github.com/trap98/wth/actions/workflows/ci.yml)

You run three coding agents (Claude Code, Codex…) in parallel on the same app, each in
its own git worktree. The second `docker compose up` dies on port 5432 — or all three
share one database, and each migrates the schema out from under the others.

**wth gives every git worktree its own Docker Compose stack: its own ports, its own
database cloned from the main checkout, its own volumes.** After a one-time setup, it takes one command to create a worktree and one to tear it down.

![wth new, wth ls, wth rm](docs/demo.svg)

## Why not just `git worktree`?

`git worktree add` isolates the code, not what runs around it: the second stack wants
the same ports, the gitignored `.env` and dependencies are missing, the database is
either empty or shared, and an `rm -rf` leaves containers and volumes orphaned. wth
handles all of that: offset ports, a copied `.env` and dependencies, a cloned database,
and a clean teardown.

## Quick start

Requirements: bash 4+, git 2.22+ (2.38+ for squash detection in `wth prune`), Docker
with Compose v2 (`docker compose`).

```sh
git clone https://github.com/trap98/wth.git ~/.local/share/wth
~/.local/share/wth/install.sh      # links ~/.local/bin/wth and the Claude Code skill
cd myproject && wth init           # creates .wth/config, a commented template
```

Declare your host ports and your dev database in `.wth/config`:

```bash
WTH_PORTS=(APP_PORT=3000 DB_PORT=5432)   # main checkout's ports; slot N gets +N
WTH_SEED=(node_modules)                  # gitignored paths copied from the main checkout
WTH_DB_SERVICE=db                        # Postgres service in your compose file
WTH_DBS=(app_development)                # databases cloned into each worktree
```

Make your compose file read those ports, defaulting to the main checkout's values, and
remove any `container_name:`. wth targets containerized local development: the app runs
in the stack and reaches the database by its service name (`db:5432`), which stays valid
in every worktree. An app running on the host would connect to the main checkout's
database: containerize it.

```yaml
services:
  app:
    ports: ["${APP_PORT:-3000}:3000"]
  db:
    ports: ["127.0.0.1:${DB_PORT:-5432}:5432"]
```

Commit your compose file and `.wth/config` on your base branch: a new worktree is checked
out from that branch, not from your working copy, so uncommitted changes don't reach it.
Then:

```sh
wth new checkout-flow              # ../myproject-checkout-flow, e.g. on ports 3001 and 5433
cd ../myproject-checkout-flow && docker compose up -d
```

The worktree gets the lowest unused slot whose ports are all free on the host, so the
offset may be higher than 1: `wth new` prints the ports it picked, and `wth ls` lists them.

The full reference is in **[docs/configuration.md](docs/configuration.md)**: every
variable, the hooks, project commands, a checklist for preparing your compose file
(`network_mode: host`, bind mounts, root-owned files…) and examples. That's the document
to hand to an agent tasked with setting up a project.

## Limitations

- **The stack isn't started and migrations aren't run.** wth only starts the database
  service to clone it. A cloned database carries the main checkout's schema: run the
  branch's migrations yourself.
- **A tagged image is shared.** A service with both `image:` and `build:` builds the
  same tag in every worktree, so a branch that changes the `Dockerfile` replaces it for
  the others. Without `image:`, the image is per-worktree.
- **Tested on Linux** (Arch) only. On macOS the system bash (3.2) is too old and BSD
  `cp` lacks `--reflink`. It may work with Homebrew's bash and coreutils, but that is
  untested.
  No native Windows.
- **Isolation costs disk space**: each worktree has its own database and volumes. On
  btrfs and xfs, copied files share blocks (copy-on-write); elsewhere they are full
  copies.

## Installation details

- `install.sh --prefix <dir>` puts the `wth` link in another directory.
  `install.sh --uninstall` removes the links.
- The second link is a **Claude Code skill** (`skill/SKILL.md`): in a repo managed by
  wth, Claude uses `wth new` / `wth rm` instead of `git worktree add`, and knows where to
  find the ports. Pass `--no-skill` to skip it.
- These are **symlinks**: a `git pull` in the repo updates both the tool and the skill.
- `~/.local/bin` (or the `--prefix` directory) must be on your `PATH` (the script warns
  you otherwise).

## Commands

| Command | Effect |
| --- | --- |
| `wth new <name> [base] [branch] [--no-seed] [--no-db] [project options]` | creates a ready-to-use worktree at `../<repo>-<name>` (`<repo>` = the main checkout's directory name) |
| `wth adopt [dir] [new options]` | puts a worktree created by another tool (Paseo, Beluga…) under wth's management: everything `wth new` does except `git worktree add` (see below) |
| `wth ls [--all] [--size]` | lists worktrees with slot, Compose project and ports; `--all`: every wth-managed project on the machine, from anywhere; `--size`: disk usage (on btrfs, also the space used only by that worktree) and Docker volumes of each worktree |
| `wth rm <name> [--delete-branch] [--force]` | `compose down -v --rmi local` (the worktree's containers, volumes and images), then removes the worktree (and, with `--delete-branch`, the branch) |
| `wth prune [-n] [-f] [--base <ref>]` | like `docker … prune`: removes (via `wth rm --delete-branch`) worktrees whose branch has landed in the base — merged, rebased or squashed — with no local work and no running stack; `-n` shows what would go and why the rest is kept |
| `wth db-clone <target> [--from <src>] [--db <name>]… [--keep-source-up]` | (re)copies Postgres databases between worktrees (logical dump, while running) |
| `wth init` | creates `.wth/config` |
| `wth claude-hook <create\|remove\|setup>` | routes Claude Code's worktrees through wth (see below) |
| `wth <project-cmd>` | commands from `<project>/.wth/commands/` |

`wth help` lists everything, including the current project's commands. `wth <cmd> --help`
details the options.

For `wth ls --all`, every wth command run inside a configured project records its main
checkout in `${XDG_STATE_HOME:-~/.local/state}/wth/projects`. There's nothing to
register: a project shows up after its first wth command, and `ls --all` drops those whose checkout
or `.wth/config` has disappeared.

## What `wth new` does

1. **Branch.** If `<branch>` (default: `<name>`) exists locally, it is reused and
   updated with `pull --ff-only`. If it only exists on `origin`, a local branch is
   created to track it (after fetching just that branch). Otherwise it is created from `[base]` (default:
   `WTH_DEFAULT_BASE`). A branch already checked out in another worktree is refused with
   a clear message.
2. **Slot.** The lowest slot number not used by another worktree and whose ports are
   all free on the host. Ports are `base + slot`; the main checkout is slot 0. Allocation
   is locked, so parallel `wth new` runs (agents) get distinct slots.
3. **Seeding.** The paths in `WTH_SEED` (gitignored files such as dependencies) are
   copied from the main checkout, copy-on-write on btrfs/xfs, never hardlinked.
4. **`.env`.** A copy of the main checkout's `.env` (with its secrets), followed by
   `COMPOSE_PROJECT_NAME`, the ports and the output of the `wth_env` hook.
5. **Databases.** The `WTH_DBS` databases are cloned from the main checkout (`--no-db`
   to skip).
6. **`wth_post_create` hook.** Runs any project-specific seeding (object storage,
   fixtures…).

The worktree's marker, a small metadata file (slot, name, branch…), lives in
`.git/worktrees/<id>/wth-meta`: nothing to gitignore in the project, and it disappears
with the worktree.

## With Claude Code

Claude Code creates its own worktrees (`claude --worktree`, subagents with
`isolation: "worktree"`, workflows, background sessions) with a plain
`git worktree add`, so they share ports and the database with the main checkout. Its
`WorktreeCreate`/`WorktreeRemove` hooks let you route them through wth:

```sh
cd myproject
wth claude-hook setup      # writes both hooks to .claude/settings.local.json
```

- This is a **personal** setting (`settings.local.json`, not committed): putting it in
  the project's `settings.json` would break worktree creation for anyone without wth.
- The name Claude Code picks becomes the worktree name. The branch keeps its original
  name when git accepts it (`feature/auth` → directory `…-feature-auth`, branch
  `feature/auth`).
- `WTH_CLAUDE_NEW_ARGS` (in `.wth/config`) adds options to these `wth new` calls, e.g.
  `(--no-db)` for agents that don't need the database.
- When a session exits, Claude Code calls `wth rm` without `--force` and without
  deleting the branch: a worktree with uncommitted work is kept.
- **Subagent and workflow worktrees are never removed by Claude Code** (Claude Code
  fires no hook for them). `wth ls` lists them; remove them with `wth rm` when done.
- The stack isn't started and the agent doesn't see the `wth new` summary: the ports are
  in the worktree's `.env` and in `wth ls`. The full output, including the `timings`
  (time per step), `disk` and `volumes` lines, is kept in `<git-dir>/wth-new.log`; the
  skill tells the agent to read and display them.

## With Paseo, Beluga and other agent orchestrators

These tools create their worktrees themselves (`git worktree add` in their own
directory), then run a project setup script, and sometimes a teardown script before
removal. `wth adopt` is built for the setup step: it keeps the tool's directory and
branch and does the rest of `wth new` (slot, ports, seeding, `.env`, database, hook). The
wth name is the directory name, with `-2`, `-3`… appended if it is already taken.
Running it on a worktree that wth already manages does nothing.

Paseo (`paseo.json` at the root of the main checkout; Paseo copies it into every new
worktree, even if it isn't committed):

```json
{
  "worktree": {
    "setup": "wth adopt",
    "teardown": "cd \"$PASEO_SOURCE_CHECKOUT_PATH\" && wth rm \"$PASEO_WORKTREE_PATH\""
  }
}
```

- A **personal** setting, like the Claude Code hooks: add `/paseo.json` to
  `.git/info/exclude`. Otherwise `paseo.json` is an untracked file in the worktree, and
  `wth rm` refuses to remove the worktree.
- The teardown calls `wth rm` without `--force`: with uncommitted work, `wth rm`
  refuses. Paseo archives the workspace anyway (with a warning in its log), but the
  directory, stack and database remain: `wth ls` shows them; remove them later with
  `wth rm <dir>`.
- Beluga (`beluga.json`, `"scripts": {"setup": "wth adopt"}`) has no teardown: run
  `wth rm <dir>` before deleting the worktree in Beluga, or containers and volumes are
  left behind.

## Safeguards

- `wth rm` refuses to remove a worktree with uncommitted work (unless `--force`), and
  refuses to remove the main checkout.
- **Never run `wth rm` with sudo.** Files written as root by containers are chowned
  back via Docker (`WTH_RECLAIM_DIRS`). Removing a worktree by hand (`sudo git worktree
  remove`, `rm -rf`) skips the stack teardown and leaves its containers and volumes
  behind.
- `db-clone` overwrites the target database (`DROP DATABASE … WITH (FORCE)`). You can
  rerun it at any time to resync.

## Developing wth

See [AGENTS.md](AGENTS.md). `tests/smoke.sh` runs the end-to-end smoke test (with a real
Postgres stack when Docker is available); CI runs it and shellcheck on every push to `main`
and every pull request.

## Origin

wth was first developed as an internal tool at Gassagosso, a cooperative, by Gaston BRADEL
and Rodrigue Villetard, then released as free software with the cooperative's agreement.

## License

Copyright © 2026 Gassagosso and wth contributors.

wth is free software: you can redistribute it and/or modify it under the terms of the
[GNU General Public License](LICENSE) as published by the Free Software Foundation,
either version 3 of the License, or (at your option) any later version.
It is distributed without any warranty. See [LICENSE](LICENSE).
