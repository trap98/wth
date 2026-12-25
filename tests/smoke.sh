#!/usr/bin/env bash
#
# smoke.sh — end-to-end smoke test of wth on throwaway repositories.
#
# Part 1 needs only bash and git: install, help, init, new (ports, .env, seeding), ls,
# prune (merged and cherry-picked branches), rm, adopt, argument errors, uninstall.
# Part 2 also needs Docker with Compose v2: a real Postgres stack, database cloning,
# isolation between worktrees, db-clone, and a teardown that leaves no container or
# volume. It runs when Docker works; WTH_SMOKE_DOCKER=0 skips it, =1 makes a missing
# Docker an error (CI).
#
# Nothing outside a temporary directory is touched: HOME, XDG_STATE_HOME and the Claude
# config point into it, so the install, the skill link and the `wth ls --all` registry
# stay out of the real ones. Git ignores the user's global config. The Compose project
# names are unique per run, so a real project can't be joined or torn down.
# Host ports used: 24000-24003 and 25432-25433.
#
set -euo pipefail

REPO=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)
TMP=$(mktemp -d)
# Keep the real Docker config (CLI plugins, context, registry auth) before moving HOME.
export DOCKER_CONFIG="${DOCKER_CONFIG:-$HOME/.docker}"
export HOME="$TMP/home" XDG_STATE_HOME="$TMP/state"
unset CLAUDE_CONFIG_DIR
# Exported Compose settings (direnv, shell rc) would override the project name wth writes
# to .env, and make the test join a real stack. DOCKER_HOST and the context are kept.
unset COMPOSE_PROJECT_NAME COMPOSE_FILE COMPOSE_PROFILES COMPOSE_ENV_FILES COMPOSE_PATH_SEPARATOR
# A global or system git config (signing, merge.ff=false…) must not change the results.
export GIT_CONFIG_GLOBAL=/dev/null GIT_CONFIG_NOSYSTEM=1
mkdir -p "$HOME"
export PATH="$TMP/bin:$PATH"

# Compose projects created by the Docker part, torn down even if a check fails.
PROJECTS=()
cleanup() {
  local p
  for p in ${PROJECTS[@]+"${PROJECTS[@]}"}; do
    docker compose -p "$p" down -v --remove-orphans >/dev/null 2>&1 || true
  done
  rm -rf "$TMP"
}
trap cleanup EXIT

FAILS=0
step() { printf '\n\033[1m== %s\033[0m\n' "$*"; }
ok() { printf '  \033[32mok\033[0m   %s\n' "$*"; }
ko() {
  printf '  \033[31mFAIL\033[0m %s\n' "$*"
  FAILS=$((FAILS + 1))
}
indent() { sed 's/^/       | /'; }
# Stops the run with the summary: for setup steps that later checks depend on.
abort() {
  ko "$1"
  [ -z "${2:-}" ] || printf '%s\n' "$2" | indent
  printf '\n\033[31maborted after %d failure(s)\033[0m\n' "$FAILS"
  exit 1
}
# check <description> <command…>: records a failure instead of aborting, so one run
# reports every broken check. The output is shown only on failure.
check() {
  local desc=$1 out
  shift
  if out=$("$@" 2>&1); then
    ok "$desc"
  else
    ko "$desc"
    [ -z "$out" ] || printf '%s\n' "$out" | indent
  fi
}
# out_has <description> <needle> <command…>: the command succeeds and prints needle.
out_has() {
  local desc=$1 needle=$2 out
  shift 2
  if out=$("$@" 2>&1) && grep -qF -- "$needle" <<<"$out"; then
    ok "$desc"
  else
    ko "$desc"
    printf '%s\n' "$out" | indent
  fi
}
# fails_with <description> <needle> <command…>: the command fails and prints needle.
fails_with() {
  local desc=$1 needle=$2 out
  shift 2
  if ! out=$("$@" 2>&1) && grep -qF -- "$needle" <<<"$out"; then
    ok "$desc"
  else
    ko "$desc"
    printf '%s\n' "$out" | indent
  fi
}
# equals <description> <expected> <command…>: the command prints exactly expected.
equals() {
  local desc=$1 expected=$2 out
  shift 2
  if out=$("$@" 2>&1) && [ "$out" = "$expected" ]; then
    ok "$desc"
  else
    ko "$desc (expected: $expected)"
    printf '%s\n' "$out" | indent
  fi
}

new_repo() {
  rm -rf "$1"
  mkdir -p "$1"
  cd "$1"
  git init -q -b main
  git config user.email smoke@example.invalid
  git config user.name smoke
}

# --- Part 1: no Docker ---------------------------------------------------------------
step "install and help"
# Fatal: if the install failed, the real ~/.local/bin/wth (maybe another checkout) would
# be the one tested.
out=$("$REPO/install.sh" --prefix "$TMP/bin" 2>&1) || abort "install.sh --prefix" "$out"
ok "install.sh --prefix"
check "wth is linked" test -L "$TMP/bin/wth"
check "skill is linked" test -L "$HOME/.claude/skills/wth"
out_has "wth help lists commands" "prune" wth help
fails_with "unknown command is rejected" "unknown command" wth no-such-command
for f in "$REPO"/commands/*; do
  out_has "wth $(basename "$f") --help" "usage:" wth "$(basename "$f")" --help
done

step "init"
P="$TMP/proj"
new_repo "$P"
printf '.env\ndeps/\n' >.gitignore
printf 'SECRET_KEY=dev\n' >.env
mkdir deps && echo built >deps/lib.txt
git add -A && git commit -qm init
check "wth init" wth init
check "template is valid bash" bash -n .wth/config
fails_with "init refuses to overwrite" "already exists" wth init
printf 'WTH_PORTS=(APP_PORT=24000)\nWTH_SEED=(deps)\n' >>.wth/config
git add -A && git commit -qm "wth config"

step "new"
out_has "wth new a" "worktree ready" wth new a
A="$TMP/proj-a"
check "worktree directory exists" test -d "$A"
check ".env copies the main checkout's" grep -qx 'SECRET_KEY=dev' "$A/.env"
check ".env has the offset port" grep -qx 'APP_PORT=24001' "$A/.env"
check ".env sets the Compose project" grep -qx 'COMPOSE_PROJECT_NAME=proj-a' "$A/.env"
check "WTH_SEED paths are copied" grep -qx built "$A/deps/lib.txt"
check "seeded files are copies, not hardlinks" test ! "$A/deps/lib.txt" -ef "$P/deps/lib.txt"
out_has "second worktree takes slot 2" "24002" wth new b
fails_with "duplicate name is refused" "already exists" wth new a
fails_with "unknown option is refused" "unknown option" wth new c --bogus
fails_with "invalid name is refused" "invalid name" wth new 'x/y'

step "ls"
out_has "ls shows the main checkout" "(main checkout)" wth ls
out_has "ls shows worktree a" "APP=24001" wth ls
out_has "ls --all finds the project" "proj-a" wth ls --all

step "prune"
# b lands in main by fast-forward (the ancestor test), c by cherry-pick (a different
# commit, caught by git cherry). a has no commits and must be kept.
git -C "$TMP/proj-b" commit -q --allow-empty -m "work on b"
git merge -q --ff-only b
out_has "wth new c" "worktree ready" wth new c
echo c >"$TMP/proj-c/c.txt"
git -C "$TMP/proj-c" add c.txt
git -C "$TMP/proj-c" commit -q -m "work on c"
# main moves on first, or the cherry-pick would recreate c's commit hash for hash.
git commit -q --allow-empty -m "main moves on"
git cherry-pick c >/dev/null
out_has "prune -n keeps a branch with no commits" "kept: new branch, no commits" wth prune -n
out_has "prune -n picks the merged branch" "to remove (merged)" wth prune -n
out_has "prune -n picks the cherry-picked branch" "to remove (rebased)" wth prune -n
fails_with "prune without -f needs a terminal" "no terminal" wth prune </dev/null
check "b survives the refused prune" test -d "$TMP/proj-b"
check "prune -f" wth prune -f
check "b's directory is gone" test ! -e "$TMP/proj-b"
check "c's directory is gone" test ! -e "$TMP/proj-c"
equals "b and c's branches are gone" "" git branch --list b c
check "a is kept" test -d "$A"

step "rm"
echo dirty >"$A/untracked"
fails_with "rm refuses uncommitted work" "uncommitted" wth rm a
fails_with "rm refuses the main checkout" "main checkout" wth rm .
check "rm --force --delete-branch" wth rm a --force --delete-branch
check "a's directory is gone" test ! -e "$A"
equals "a's branch is gone" "" git branch --list a

step "adopt"
# A worktree made by another tool (plain git worktree add), then handed to wth.
X="$TMP/ext"
git worktree add -q -b ext "$X"
out_has "wth adopt" "worktree ready" wth adopt "$X"
check "adopted worktree has the offset port" grep -qx 'APP_PORT=24001' "$X/.env"
check "adopted worktree is seeded" grep -qx built "$X/deps/lib.txt"
out_has "adopt again does nothing" "already managed" wth adopt "$X"
out_has "ls shows it as managed" "proj-ext" wth ls
fails_with "adopt refuses the main checkout" "main checkout" wth adopt "$P"
check "rm the adopted worktree" wth rm "$X" --force --delete-branch
check "its directory is gone" test ! -e "$X"

# --- Part 2: a real Postgres stack ---------------------------------------------------
docker_ok() { docker compose version >/dev/null 2>&1 && docker info >/dev/null 2>&1; }
case "${WTH_SMOKE_DOCKER:-auto}" in
0) RUN_DOCKER= ;;
1)
  if docker_ok; then RUN_DOCKER=1; else
    ko "Docker required (WTH_SMOKE_DOCKER=1) but unavailable"
    RUN_DOCKER=
  fi
  ;;
*) if docker_ok; then RUN_DOCKER=1; else RUN_DOCKER=; fi ;;
esac

if [ -n "$RUN_DOCKER" ]; then
  step "stack: setup"
  # Unique per run: Compose derives the project (and volume) names from the directory.
  NAME="wthsmoke$$"
  S="$TMP/$NAME"
  W="$S-w"
  new_repo "$S"
  cat >compose.yaml <<'EOF'
services:
  db:
    image: postgres:16-alpine
    environment:
      POSTGRES_PASSWORD: postgres
    ports: ["127.0.0.1:${DB_PORT:-25432}:5432"]
    volumes: [pgdata:/var/lib/postgresql/data]
volumes:
  pgdata:
EOF
  printf '.env\n' >.gitignore
  : >.env
  mkdir .wth
  cat >.wth/config <<'EOF'
WTH_DEFAULT_BASE=main
WTH_PORTS=(DB_PORT=25432)
WTH_DB_SERVICE=db
WTH_DBS=(shop_dev)
EOF
  git add -A && git commit -qm init
  PROJECTS+=("$NAME" "$NAME-w")

  psql_in() { # psql_in <dir> <sql>: runs SQL in that checkout's stack, prints the result
    (cd "$1" && docker compose exec -T db psql -U postgres -d shop_dev -tAc "$2")
  }
  count_in() { psql_in "$1" 'SELECT count(*) FROM products'; }
  # VOLUMES column of a worktree's row in `wth ls --size` (PORTS is the last column).
  ls_volumes() { wth ls --size | awk -v n="$1" '$1 == n { print $(NF - 1) }'; }

  out=$(docker compose up -d db 2>&1) || abort "start the main stack" "$out"
  ready=
  for _ in $(seq 60); do
    if docker compose exec -T db pg_isready -h 127.0.0.1 -q 2>/dev/null; then
      ready=1
      break
    fi
    sleep 1
  done
  [ -n "$ready" ] || abort "postgres not ready after 60s" "$(docker compose logs db 2>&1 | tail -20)"
  out=$(docker compose exec -T db psql -U postgres -qc 'CREATE DATABASE shop_dev' 2>&1) ||
    abort "create the main database" "$out"
  out=$(psql_in "$S" "CREATE TABLE products(id serial PRIMARY KEY, name text);
    INSERT INTO products(name) SELECT 'p' || g FROM generate_series(1, 500) g;" 2>&1) ||
    abort "populate the main database" "$out"
  equals "main database is populated" 500 count_in "$S"

  step "stack: new clones the database"
  out_has "wth new w" "worktree ready" wth new w
  check ".env has the offset DB port" grep -qx 'DB_PORT=25433' "$W/.env"
  equals "worktree database has the rows" 500 count_in "$W"
  check "delete rows in the worktree" psql_in "$W" "DELETE FROM products WHERE id > 100"
  equals "the worktree has 100 rows left" 100 count_in "$W"
  equals "writes stay in the worktree" 500 count_in "$S"
  check "worktree has its own volume" docker volume inspect "$NAME-w_pgdata"
  vols=$(ls_volumes "$NAME-w") || vols=
  if [ -n "$vols" ] && [ "$vols" != "-" ]; then
    ok "ls --size measures the worktree's volumes ($vols)"
  else
    ko "ls --size measures the worktree's volumes"
    wth ls --size 2>&1 | indent
  fi

  step "stack: db-clone resyncs"
  check "wth db-clone w" wth db-clone w
  equals "worktree database is back to 500 rows" 500 count_in "$W"

  step "stack: rm tears down"
  check "wth rm w --delete-branch" wth rm w --delete-branch
  equals "no container left" "" docker ps -aq --filter "label=com.docker.compose.project=$NAME-w"
  equals "no volume left" "" docker volume ls -q --filter "label=com.docker.compose.project=$NAME-w"
  check "the worktree's volume is gone" bash -c '! docker volume inspect "$1"' _ "$NAME-w_pgdata"
  equals "main database is untouched" 500 count_in "$S"
else
  step "stack: skipped (no Docker)"
fi

step "uninstall"
check "install.sh --uninstall" "$REPO/install.sh" --prefix "$TMP/bin" --uninstall
check "wth link is gone" test ! -e "$TMP/bin/wth"
check "skill link is gone" test ! -e "$HOME/.claude/skills/wth"

echo
if [ "$FAILS" -eq 0 ]; then
  printf '\033[32mall checks passed\033[0m\n'
else
  printf '\033[31m%d check(s) failed\033[0m\n' "$FAILS"
  exit 1
fi
