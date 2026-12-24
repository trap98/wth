# Configuring a project for wth

This document is the reference for setting up a project with `wth`. It is aimed mainly at
agents (LLMs) tasked with setting up a project, and doubles as human documentation. Read it
in full before writing a config: most failures come from the **project's compose file**,
not the wth config (see "Project checklist").

## Mental model

`wth new <name>` creates `../<repo>-<name>` (`<repo>` = the main checkout's directory
name), a git worktree with its own branch and its
**own Docker Compose stack**. Three mechanisms provide the isolation:

1. **Separate Compose project.** `COMPOSE_PROJECT_NAME=<WTH_PROJECT>-<name>` is written to
   the worktree's `.env`. Compose then prefixes containers, network and **named volumes**
   with that name: each worktree gets its own volumes (DB, storage…), with no extra configuration.
2. **Offset ports.** Each worktree gets a *slot* N (1, 2, …, the main checkout being 0).
   Each port in `WTH_PORTS` becomes `base + N` and is written to `.env`. The compose file
   must **read these variables**, otherwise two stacks fight over the same port.
3. **Data copied from the main checkout.** Whatever isn't in git (compiled deps, dev database,
   uploaded files…) is copied from the main checkout: paths in `WTH_SEED`, databases in
   `WTH_DBS`, and everything else via the `wth_post_create` hook.

A slot is skipped if any of its ports is already taken on the host (another project, a
system service): two wth-managed projects don't step on each other.

## Project-side files

```
<project>/
  .wth/
    config            # sourced bash: variables + hook functions (committed)
    commands/<cmd>    # optional: project-specific subcommands (`wth <cmd>`)
```

- `wth init` creates `.wth/config` from a commented template.
- The config is read from the current worktree, otherwise from the main checkout.
- A worktree's marker, a small metadata file (slot, name, branch, Compose project), is stored in
  `.git/worktrees/<id>/wth-meta`, not in the working tree. There is nothing to gitignore
  for wth. However, `.env` **must** be gitignored, since wth copies the main
  checkout's secrets into it.

## Variable reference (`.wth/config`)

All are optional. Arrays are bash arrays: `VAR=(a b "c d")`.

| Variable | Type | Default | Effect |
| --- | --- | --- | --- |
| `WTH_PROJECT` | string | main checkout's directory name, lowercased, other characters replaced with `-` | Compose project prefix: `<WTH_PROJECT>-<name>`. |
| `WTH_DEFAULT_BASE` | git ref | `origin`'s default branch, otherwise the branch checked out in the main checkout | Base for a new branch when `[base]` is omitted. |
| `WTH_PORTS` | array of `VAR=port` | `()` | Host ports. In the worktree at slot N, `VAR=port+N` is written to `.env` and exported for hooks. Names in `UPPERCASE`; a `_PORT` suffix is recommended (`wth ls` drops it to save space). |
| `WTH_OPTIONS` | array of `"name\|description"` | `()` | Extra `wth new` options: `--name` sets `WTH_OPT_NAME=true` (dashes → `_`). Shown in `wth new --help`. |
| `WTH_SEED` | array of `"path"` or `"path\|option"` | `()` | Relative paths copied from the main checkout (`cp -a --reflink=auto`). A directory's contents are merged into the target directory if it already exists (e.g. a committed directory holding a `.gitkeep`). An entry is skipped if `--option` is passed; `--no-seed` skips them all. |
| `WTH_MKDIRS` | array of paths | `()` | Directories created empty, e.g. the target of a bind mount that Docker would otherwise create as root. |
| `WTH_RECLAIM_DIRS` | array of paths | `()` | Directories where containers running as root may write files. `wth rm` chowns them back via an alpine container before removing, without sudo. |
| `WTH_DB_SERVICE` | string | empty | Postgres Compose service. Empty = no database cloning. |
| `WTH_DB_USER` | string | `postgres` | Superuser for `pg_dump`/`psql` inside the container. |
| `WTH_DBS` | array | `()` | Databases cloned by `wth new` and, by default, by `wth db-clone`. |
| `WTH_CLAUDE_NEW_ARGS` | array | `()` | Options passed to `wth new` when Claude Code creates the worktree (`wth claude-hook create`), e.g. `(--no-db)`. See the README, "With Claude Code". |

A worktree's `.env` is a copy of the main checkout's, followed by a block added by wth
(with Compose, the last definition wins):

```
COMPOSE_PROJECT_NAME=<WTH_PROJECT>-<name>
<VAR>=<port+N>            # one line per WTH_PORTS entry
<wth_env output>          # if the hook exists
```

## Hooks (optional functions in `.wth/config`)

These are bash functions defined in the config.

| Hook | Called by | When | cwd | Output | Failure |
| --- | --- | --- | --- | --- | --- |
| `wth_env` | `new` | when writing `.env` | the caller's | its stdout lines are appended to `.env` | aborts `new` |
| `wth_post_create` | `new` | after seeding, `.env`, directories and DB cloning | the worktree | shown as-is | reported; the worktree is kept |
| `wth_pre_rm` | `rm` (and `prune`, which goes through `rm`) | before `compose down -v --rmi local` | the worktree | shown | reported, removal continues |
| `wth_next_steps` | `new` | in the final summary | the caller's | one step per line | — |

Environment available in every hook:

| Variable | Content |
| --- | --- |
| `WTH_NAME` | short name of the worktree |
| `WTH_DEST` | absolute path of the worktree |
| `WTH_MAIN` | absolute path of the main checkout (source of copied files) |
| `WTH_SLOT` | slot number |
| `WTH_BRANCH` | checked-out branch |
| `WTH_COMPOSE_PROJECT` | Compose project name |
| `<VAR>` from `WTH_PORTS` | the slot's port (`new` only) |
| `WTH_OPT_<NAME>` | `true`/`false` for each option in `WTH_OPTIONS` (`new` only) |
| `WTH` | path of the dispatcher: `"$WTH" <cmd>` calls another wth command |

Plus the functions from `lib/common.sh` (see below), notably `wth_opt <name>`.

Watch out for:
- `wth_post_create` and `wth_pre_rm` run under `if`, which **disables `set -e`** inside
  the function. Propagate failures explicitly (`cmd || return 1`) or make the failing
  call the last command.
- `wth_env` runs before the stack is created: it must **not start anything**, only print
  `KEY=value` lines.
- Hooks run on every `wth new` or `wth rm`. Keep them idempotent and fast, and put any
  long-running work (copying gigabytes) in a project command that the hook calls, so it
  can be rerun on its own.

## Project commands (`.wth/commands/<cmd>`)

For heavy or project-specific seeding (object storage, fixtures, search index…), write an
executable subcommand. It becomes `wth <cmd>`, shows up in `wth help`, and **overrides** a
built-in command of the same name: a MySQL project can ship its own `db-clone` this way.

Skeleton to follow:

```bash
#!/usr/bin/env bash
#
# assets-clone — copy the assets volume from one worktree to another
#
set -euo pipefail

# shellcheck source=/dev/null
source "${WTH_LIB:?run via wth assets-clone}/common.sh"

USAGE=$(
  cat <<'EOF'
usage: wth assets-clone <target> [--from <source>]
EOF
)

handle_help "$@"
[ $# -ge 1 ] || die_usage "missing target"
# … argument parsing, then:
DEST=$(resolve_wt "$1")
SRC=$MAIN
```

- Line 3, `# <cmd> — <description>` (em dash), is used as the description in
  `wth help`.
- `chmod +x` is required, otherwise the command isn't picked up.
- Accept `<target>` as a short name, path or `.` via `resolve_wt`, and `--from` with the
  same syntax, defaulting to `$MAIN`. That is the convention for every clone command.
- To target a worktree's container, run `docker compose` **from its directory**
  (`(cd "$DEST" && docker compose ps -q <svc>)`). The project name comes from its `.env`;
  don't guess it.

## `lib/common.sh` helpers

Available in hooks and project commands.

| Helper | Purpose |
| --- | --- |
| `die msg` / `die_usage msg` | fatal error (with usage for `die_usage`) |
| `info msg` / `ok msg` | progress / success messages |
| `handle_help "$@"` | answers `-h/--help` with `$USAGE` |
| `resolve_wt arg` | short name, path or `.` → absolute path of an existing worktree |
| `wt_path name` | path the worktree `name` would have |
| `wt_meta <dir> <KEY>` | reads the marker (`WTH_SLOT`, `WTH_NAME`, `WTH_BRANCH`, `WTH_BASE`, `WTH_COMPOSE_PROJECT`) |
| `worktree_paths` | paths of all worktrees, main checkout first |
| `slot_port VAR N` | port `VAR` for slot `N` |
| `port_vars` | names of the `WTH_PORTS` variables |
| `port_busy port` | true if the port is already taken on the host |
| `has_compose dir` | true if the directory has a compose file |
| `wth_opt name` | true if `--name` was passed to `wth new` |
| `$MAIN`, `$HERE` | main checkout / root of the current worktree |

## Project checklist

Go through it in order. Most items are changes to the project's compose file, not to the
wth config.

1. **`.env` gitignored.** wth writes secrets to it. `git check-ignore .env` must print `.env`.
2. **Parameterized host ports.** Every `ports:` entry published on the host must read a
   variable whose default is the main checkout's port: `"${APP_PORT:-4000}:4000"`, and
   `"127.0.0.1:${DB_PORT:-5432}:5432"`. Declare the same variable in `WTH_PORTS`
   (`APP_PORT=4000`). Don't forget override files (`compose.override.yaml`): a hard-coded
   port in the override undoes everything.
3. **No `container_name:`** in the compose file. A fixed name prevents two stacks from
   running at once. Remove it, or make it variable (`${COMPOSE_PROJECT_NAME}-db`).
4. **No hard-coded top-level `name:`** in the compose file, otherwise
   `COMPOSE_PROJECT_NAME` is ignored. Same for `external: true` on a volume or network
   that should belong to the worktree.
5. **If you use `network_mode: host`**, `ports:` is ignored and the app listens
   directly on the host. You then need to:
   - make it read its port from the environment (`PORT: ${APP_PORT:-4000}` in the
     compose file, and the app reading `PORT`);
   - make it reach the other services via `localhost:<offset port>`, usually with a full
     URL generated by `wth_env`:
     `echo "DATABASE_URL=ecto://postgres:postgres@localhost:$DB_PORT/app_dev"`.
     Check that the app's config **prefers** this variable over a hard-coded URL (for
     example `config/runtime.exs` reading `DATABASE_URL`, or `config/dev.exs`);
   - for anything connecting to the app from the host (CLI, client, browser), provide a
     way to target the worktree's port.
6. **Inter-service URLs.** On a normal Compose network, `db:5432` stays valid in every
   stack; nothing to do. Only URLs seen **from the host** use the offset ports.
7. **Where data lives.**
   - A *named volume* is isolated automatically (prefixed with the project name). For a
     Postgres database, use `WTH_DB_SERVICE`/`WTH_DBS`. For any other volume, write a
     project command called from `wth_post_create`.
   - A *relative bind mount* (`./data:/data`) points into the worktree, which starts out
     empty. Copy it with `WTH_SEED` if it is gitignored, or create it with `WTH_MKDIRS`.
     If it must be shared between worktrees, point it at the main checkout with
     `wth_env` (`echo "DATA_DIR=$WTH_MAIN/data"`), bearing in mind that every worktree
     will then write to the same files.
   - Compiled dependencies in a *named volume* (`deps:/app/deps`) are isolated but
     empty: either accept building from scratch, or write a project command that copies the
     volume.
8. **Never hardlink** a compiled dependency. A native dep that recompiles in its tree
   would corrupt the inode shared with the main checkout. `WTH_SEED` always copies (CoW
   if the filesystem supports it).
9. **Files written as root** by a container into a bind mount: list those directories in
   `WTH_RECLAIM_DIRS`. Better yet, run the container with the host's UID (`wth_env` can
   print `UID`/`GID`).
10. **Commit, then test.** A worktree is checked out from the base branch, not from your
    working copy: commit the compose file and `.wth/config` before trying it.
    ```sh
    wth new trial --no-seed      # then check the summary (ports, database)
    cd ../<repo>-trial && docker compose config | grep -E '^name:|published'
    docker compose up -d && docker compose ps
    cd - && wth rm trial --delete-branch
    ```
    On a `network_mode: host` project, `published` shows nothing: check instead that the
    app responds on `http://localhost:$APP_PORT`.

## Examples

### Minimal (web app + Postgres on a Compose network)

```bash
WTH_DEFAULT_BASE=main
WTH_PORTS=(APP_PORT=3000 DB_PORT=5432)
WTH_SEED=(node_modules)
WTH_DB_SERVICE=db
WTH_DBS=(app_development)
```

### Phoenix, deps on the host, seed options, object storage

```bash
WTH_PROJECT=myapp
WTH_DEFAULT_BASE=preprod
WTH_PORTS=(APP_PORT=4000 DB_PORT=5432 S3_PORT=3900)
WTH_OPTIONS=(
  "no-build|Don't copy _build/ (full recompile)"
  "no-s3|Don't clone object storage"
)
WTH_SEED=(deps "_build|no-build" assets/node_modules)
WTH_MKDIRS=(uploads)
WTH_RECLAIM_DIRS=(uploads)
WTH_DB_SERVICE=db
WTH_DBS=(app_dev)

wth_env() {
  echo "UID=$(id -u)"
  echo "GID=$(id -g)"
}

wth_post_create() {
  wth_opt no-s3 && return 0
  "$WTH" s3-clone "$WTH_DEST" --from "$WTH_MAIN"   # .wth/commands/s3-clone
}

wth_next_steps() {
  echo "docker compose up -d"
  echo "docker compose run --rm app mix ecto.migrate"
}
```

### App with `network_mode: host`

The compose file reads `PORT: ${APP_PORT:-4000}` for the app and publishes the database on
`"127.0.0.1:${DB_PORT:-5432}:5432"`.

```bash
WTH_PORTS=(APP_PORT=4000 DB_PORT=5432)
WTH_DB_SERVICE=postgres
WTH_DBS=(app_dev)

wth_env() {
  echo "DATABASE_URL=ecto://postgres:postgres@localhost:$DB_PORT/app_dev"
}
```

## What wth doesn't do

- It doesn't start the application stack, so you choose what to run. It only starts the
  database service for the duration of the clone.
- It doesn't run migrations. A cloned database carries the main checkout's schema: run
  the branch's migrations afterwards.
- It doesn't rebase a reused branch: `pull --ff-only` only; a divergence is reported and
  left as-is.
- It doesn't share any service between worktrees: isolation is complete, at the cost of
  disk space.
- It doesn't isolate a tagged image. A service with both `image:` and `build:` builds the
  same tag in every worktree: a branch that changes the `Dockerfile` replaces it for the
  others. Without `image:`, Compose names the image `<project>-<service>`; it belongs to
  the worktree and `wth rm` removes it.

## Troubleshooting

| Symptom | Likely cause |
| --- | --- |
| `port is already allocated` on `docker compose up` | hard-coded port in the compose file or override (checklist, item 2), or a service started outside wth on a slot's port |
| The worktree uses the main checkout's containers/volumes | hard-coded `name:` in the compose file, or `.env` not read (`docker compose config \| grep ^name:`) |
| `db-clone`: "source and target use the same container" | `COMPOSE_PROJECT_NAME` missing from the target's `.env` (worktree created outside wth) |
| `wth ls` shows "(unmanaged: main checkout ports)" | worktree created with `git worktree add`: no slot, it uses the main checkout's ports |
| `wth rm`: permission denied | root-written directory missing from `WTH_RECLAIM_DIRS`. Don't use sudo: `docker run --rm -v <dir>:/x alpine chown -R $(id -u):$(id -g) /x` |
| `wth rm` refuses to remove | uncommitted work in the worktree, or a generated file not gitignored: commit, gitignore, or `--force` |
