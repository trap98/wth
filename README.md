# wth — one git worktree, one Docker stack

You run three agents in parallel on the same app. They fight over port 5432, end up
sharing one database, and each one migrates the schema out from under the others.

**wth gives every git worktree its own Docker Compose stack: its own ports, its own
database cloned from the main checkout, its own volumes.** One command to create, one to
tear down.

![wth new, wth ls, wth rm](docs/demo.svg)

## Why not just `git worktree`?

`git worktree add` isolates the code, not what runs around it: the second stack wants
the same ports, the gitignored `.env` and dependencies are missing, the database is
either empty or shared, and an `rm -rf` leaves containers and volumes orphaned. wth
handles the rest.

## Limitations

- **Bash 4+, git, Docker Compose v2**, nothing else. No native Windows.
- **Tested on Linux** (Arch). macOS is untested: `cp --reflink` and `stat -c` assume GNU
  coreutils.
- **Isolation costs disk space**: each worktree has its own database and volumes. Copied
  files are shared via CoW on btrfs and xfs, not elsewhere.

## Installation

Requirements: bash 4+, git 2.13+, Docker with Compose v2 (`docker compose`).

```sh
git clone https://github.com/trap98/wth.git ~/Projects/wth
~/Projects/wth/install.sh            # links ~/.local/bin/wth and ~/.claude/skills/wth → repo
```

- `install.sh --prefix <dir>` installs the link elsewhere. `install.sh --uninstall`
  removes the links.
- The second link is a **Claude Code skill** (`skill/SKILL.md`): in a repo managed by
  wth, Claude uses `wth new` / `wth rm` instead of `git worktree add`, and knows where to
  find the ports. Pass `--no-skill` to skip it.
- These are **symlinks**: a `git pull` in the repo updates both the tool and the skill.
- `~/.local/bin` must be on your `PATH` (the script warns you otherwise).

## Setting up a project

```sh
cd myproject
wth init                   # creates .wth/config (commented template) — adapt it and commit it
```

The full reference is in **[docs/configuration.md](docs/configuration.md)**: variables,
hooks, project commands, a checklist for adapting your compose file, and examples. That's
the document to hand to an agent tasked with setting up a project.

## Commands

| Command | Effect |
| --- | --- |
| `wth new <name> [base] [branch] [--no-seed] [--no-db] [project options]` | creates a ready-to-use worktree at `../<main>-<name>` |
| `wth adopt [dir] [new options]` | brings a worktree created by another tool (Paseo, Beluga…) under wth: everything `wth new` does except `git worktree add` (see below) |
| `wth ls [--all] [--size]` | lists worktrees with slot, Compose project and ports; `--all`: every wth-managed project on the machine, from anywhere; `--size`: disk usage (exclusive share on btrfs) and Docker volumes of each worktree |
| `wth rm <name> [--delete-branch] [--force]` | `compose down -v --rmi local` (the worktree's containers, volumes and images), then removes the worktree (and the branch) |
| `wth prune [-n] [-f] [--base <ref>]` | like `docker … prune`: removes (via `wth rm --delete-branch`) worktrees whose branch has landed in the base — merged, rebased or squashed — with no local work and no running stack; `-n` shows what would go and why the rest is kept |
| `wth db-clone <target> [--from <src>] [--db <name>]…` | (re)copies Postgres databases between worktrees (logical dump, while running) |
| `wth init` | creates `.wth/config` |
| `wth claude-hook <create\|remove\|setup>` | routes Claude Code's worktrees through wth (see below) |
| `wth <project-cmd>` | commands from `<project>/.wth/commands/` |

`wth help` lists everything, including the current project's commands. `wth <cmd> --help`
details the options.

For `wth ls --all`, every wth command run inside a configured project records its main
checkout in `${XDG_STATE_HOME:-~/.local/state}/wth/projects`. Nothing to declare: a
project shows up after its first wth command, and `ls --all` drops those whose checkout
or `.wth/config` has disappeared.

## What `wth new` does

1. **Branch.** If `<branch>` (default: `<name>`) exists locally, it is reused and
   updated with `pull --ff-only`. If it only exists on `origin`, it is created tracking
   it (after a targeted fetch). Otherwise it is created from `[base]` (default:
   `WTH_DEFAULT_BASE`). A branch already checked out in another worktree is refused with
   a clear message.
2. **Slot.** The smallest free integer whose ports are all free on the host. Ports are
   `base + slot`, the main checkout being slot 0. Allocation is locked: `wth new` runs in
   parallel (agents) get distinct slots.
3. **Seeds.** The paths in `WTH_SEED` are copied from the main checkout, CoW on
   btrfs/xfs, never hardlinked.
4. **`.env`.** A copy of the main checkout's (secrets), plus `COMPOSE_PROJECT_NAME`, the
   ports and the output of the `wth_env` hook.
5. **Databases.** The `WTH_DBS` databases are cloned from the main checkout (`--no-db`
   to skip).
6. **`wth_post_create` hook.** Runs the project-specific seeds.

The worktree's marker (slot, name, branch…) lives in `.git/worktrees/<id>/wth-meta`:
nothing to gitignore in the project, and it disappears with the worktree.

## With Claude Code

Claude Code creates its own worktrees (`claude --worktree`, subagents with
`isolation: "worktree"`, workflows, background sessions) with a plain
`git worktree add`: ports and database shared with the main checkout. Its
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
- **Subagent and workflow worktrees are never removed by Claude Code** (a Claude Code
  limitation: no hook). `wth ls` shows them; `wth rm` them afterwards.
- The stack isn't started and the agent doesn't see the `wth new` summary: the ports are
  in the worktree's `.env` and in `wth ls`. The full output, including the `timings`
  (time per step), `disk` and `volumes` lines, is kept in `<git-dir>/wth-new.log`; the
  skill tells the agent to read and display them.

## With Paseo, Beluga and other agent orchestrators

These tools create their worktrees themselves (`git worktree add` in their own
directory), then run a project setup script, and sometimes a teardown script before
removal. `wth adopt` is built for the setup step: it keeps the tool's directory and
branch and does the rest of `wth new` (slot, ports, seeds, `.env`, database, hook). The
wth name is the directory name, suffixed `-2`, `-3`… if already taken. Run again on a
worktree already managed by wth, it does nothing.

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
  `wth rm` refuses to remove it.
- The teardown calls `wth rm` without `--force`: with uncommitted work, `wth rm`
  refuses. Paseo archives the workspace anyway (with a warning in its log), but the
  directory, stack and database remain: `wth ls` shows them, `wth rm <dir>` afterwards.
- Beluga (`beluga.json`, `"scripts": {"setup": "wth adopt"}`) has no teardown: remove
  with `wth rm <dir>` before doing it in Beluga, or containers and volumes are left
  behind.

## Safeguards

- `wth rm` refuses to remove a worktree with uncommitted work (unless `--force`), and
  refuses to remove the main checkout.
- **Never run `wth rm` with sudo.** Files written as root by containers are chowned
  back via Docker (`WTH_RECLAIM_DIRS`). A `sudo git worktree remove` leaves an orphaned
  directory.
- A cloned database carries the main checkout's schema: run the branch's migrations
  afterwards.
- `db-clone` overwrites the target database (`DROP DATABASE … WITH (FORCE)`). You can
  rerun it at any time to resync.

## Developing wth

See [AGENTS.md](AGENTS.md).

## Origin

wth was first developed as an internal tool at Gassagosso by Gaston and Rodrigue
Villetard, then released as free software with the cooperative's agreement.

## License

Copyright © 2026 Gassagosso.

wth is free software: you can redistribute it and/or modify it under the terms of the
[GNU General Public License](LICENSE) as published by the Free Software Foundation,
either version 3 of the License, or (at your option) any later version.
It is distributed without any warranty. See [LICENSE](LICENSE).
