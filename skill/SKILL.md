---
name: wth
description: Isolated dev worktrees with wth — one branch, one Docker Compose stack, its own ports and its own database per worktree. Use in any repo that contains a `.wth/config` (in the current checkout or the main checkout) whenever the task is to create, list or remove a worktree, work on several branches in parallel, isolate an agent or subagent, run agents in parallel without port or database conflicts, start a worktree's stack, find its ports, clean up old worktrees, or resync its database. Also use to set up a new project with wth (`wth init`).
---

# wth

wth creates **isolated** git worktrees: each one has its own branch, its own Docker
Compose project, its own ports (offset by a slot number) and a copy of the main
checkout's data and databases. A worktree created outside wth shares the main checkout's
ports and database: the two stacks step on each other.

**The repo is managed by wth** if there is a `.wth/config` at the root of the current
checkout or of the main checkout (`git worktree list | head -1`). Otherwise this skill
does not apply, except for setting up the project (see the last section).

## Creating a worktree

- `wth new <name> [base] [branch]` creates `../<repo>-<name>` (`<repo>` = the main
  checkout's directory name) on branch `<name>` (reused if it already exists locally
  or on origin). `wth new --help` lists the options, including the project's
  (`--no-db`, `--no-seed`, …).
- **Never run `git worktree add` by hand** in a repo managed by wth.
- `EnterWorktree`, `claude --worktree` and subagents with `isolation: "worktree"` only go
  through wth if `wth claude-hook` (which routes Claude Code's worktrees through wth) is
  installed: `.claude/settings.local.json` contains `wth claude-hook`. Without it, use
  `wth new` and work in the created directory, or suggest `wth claude-hook setup` to
  the user.
- A worktree created by another tool (Paseo, Beluga…) shows in `wth ls` as
  `(unmanaged: main checkout ports)`: it shares ports and database with the main
  checkout. `wth adopt <dir>` brings it under wth without moving it. The wth README
  shows how to wire up their scripts.
- `wth new` takes a while (data copy, database clone): run it once, and read its summary
  instead of rerunning it.
- **Show the user the `timings`, `disk` and `volumes` lines** of the summary (time per
  step: git, seed, db, hook; size of the files, including the space used only by that
  worktree on btrfs; size of the Docker volumes), verbatim, in the message announcing
  the worktree.
  If the worktree came from the hook (`EnterWorktree`, `--worktree`, isolated subagent),
  neither you nor the user can see that summary: read it with
  `grep -E '^ +(timings|disk|volumes) ' "$(git -C <dir> rev-parse --absolute-git-dir)/wth-new.log"`.

## Working in a worktree

- **Ports**: `wth ls` (table of all worktrees) or the wth block at the end of the
  worktree's `.env`. Never assume the project's default ports: those belong to the main
  checkout.
- **Stack**: it is not started. Run `docker compose up -d` **from the worktree
  directory** (its `.env` sets `COMPOSE_PROJECT_NAME`). Never pass `-p`/`--project-name`,
  and never from the main checkout to act on a worktree.
- **Database**: cloned from the main checkout, so it has the main checkout's schema. Run
  the branch's migrations. `wth db-clone .` recopies it from the main checkout
  (overwrites the worktree's database: ask first if it holds useful data).

## Removing a worktree

- `wth rm <name>`: stops the stack, removes the volumes, the worktree's own images and
  the directory. **Never `rm -rf` or `git worktree remove`**: containers and volumes
  would be left orphaned. **Never with sudo.**
- Without `--force`, `wth rm` refuses if there is uncommitted work: that's intended. Only
  pass `--force` with the user's explicit agreement.
- `--delete-branch` deletes the branch (`git branch -D`): only if it is merged or the
  user asks for it.
- Claude Code **never** removes its subagents' and workflows' worktrees. After
  collecting their work, list them with `wth ls` and offer `wth rm`.
- Cleanup: `wth prune -n` lists removable worktrees (branch landed in the base, no local
  work, stack stopped) and why the others are kept. Show it to the user; run
  `wth prune -f` only with their agreement (without a terminal, `wth prune` refuses for
  lack of confirmation). Run `git fetch` first: the base is read from origin.

## Setting up a project with wth

`wth init` creates `.wth/config` (commented template). The full reference — variables,
hooks, the compose checklist — is in `docs/configuration.md` in the wth repo;
`wth help` prints its path. Read it before writing the config.
