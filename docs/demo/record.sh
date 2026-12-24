#!/usr/bin/env bash
#
# record.sh — replays the README demo on a throwaway project and regenerates docs/demo.svg.
#
# Real wth output: only absolute paths are rewritten (~/code/…) so the temporary
# directory doesn't show. Needs Docker (postgres:16-alpine, alpine:3.22) and python3.
# Ports 3000-3002 and 6543-6545 must be free.
#
set -euo pipefail

HERE=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
WTH_BIN="$HERE/../../wth"
TMP=$(mktemp -d)
P="$TMP/shop"
CAP="$TMP/cap"

cleanup() {
  (cd "$P" && "$WTH_BIN" rm search --force --delete-branch >/dev/null 2>&1) || true
  (cd "$P" && docker compose down -v >/dev/null 2>&1) || true
  rm -rf "$TMP"
  # The throwaway project registered itself for `wth ls --all`: remove it.
  local reg="${XDG_STATE_HOME:-$HOME/.local/state}/wth/projects"
  if [ -f "$reg" ]; then sed -i "\|^$P\$|d" "$reg"; fi
}
trap cleanup EXIT

# --- Demo project: an app and a populated Postgres ---------------------------------
mkdir -p "$P" "$CAP"
cd "$P"
git init -q -b main
cat >compose.yaml <<'EOF'
services:
  app:
    image: alpine:3.22
    command: sleep infinity
    ports: ["${APP_PORT:-3000}:3000"]
  db:
    image: postgres:16-alpine
    environment:
      POSTGRES_PASSWORD: postgres
    ports: ["127.0.0.1:${DB_PORT:-6543}:5432"]
    volumes: [pgdata:/var/lib/postgresql/data]
volumes:
  pgdata:
EOF
printf '.env\n' >.gitignore
printf 'SECRET_KEY=dev\n' >.env
mkdir .wth
cat >.wth/config <<'EOF'
WTH_DEFAULT_BASE=main
WTH_PORTS=(APP_PORT=3000 DB_PORT=6543)
WTH_DB_SERVICE=db
WTH_DBS=(shop_dev)
EOF
git add -A
git commit -qm init

docker compose up -d db >/dev/null 2>&1
until docker compose exec -T db pg_isready -h 127.0.0.1 -q 2>/dev/null; do sleep 1; done
docker compose exec -T db psql -U postgres -qc 'CREATE DATABASE shop_dev'
docker compose exec -T db psql -U postgres -d shop_dev -qc "
  CREATE TABLE products(id serial PRIMARY KEY, name text);
  CREATE TABLE orders(id serial PRIMARY KEY, product_id int);
  CREATE TABLE customers(id serial PRIMARY KEY, email text);
  INSERT INTO products(name) SELECT 'p' || g FROM generate_series(1, 5000) g;"

# A second worktree, created off camera, so that `wth ls` shows several.
"$WTH_BIN" new search >/dev/null 2>&1

# --- Capture -------------------------------------------------------------------------
i=0
for cmd in "new payments" "ls" "rm payments --delete-branch"; do
  i=$((i + 1))
  printf '%s\n' "$cmd" >"$CAP/$i.cmd"
  # shellcheck disable=SC2086 # intentional word splitting: the command and its arguments
  "$WTH_BIN" $cmd 2>&1 | sed "s|$TMP|~/code|g" >"$CAP/$i.out"
done

python3 "$HERE/render.py" "$CAP" "$HERE/../demo.svg"
