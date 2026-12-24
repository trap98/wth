#!/usr/bin/env bash
#
# record.sh — rejoue la démo du README sur un projet jetable et régénère docs/demo.svg.
#
# Sorties réelles de wth : seuls les chemins absolus sont réécrits (~/code/…) pour
# ne pas afficher le dossier temporaire. Besoin de Docker (postgres:16-alpine,
# alpine:3.22) et de python3. Ports 3000-3002 et 6543-6545 libres.
#
set -euo pipefail

HERE=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
WTH_BIN="$HERE/../../wth"
TMP=$(mktemp -d)
P="$TMP/boutique"
CAP="$TMP/cap"

cleanup() {
  (cd "$P" && "$WTH_BIN" rm recherche --force --delete-branch >/dev/null 2>&1) || true
  (cd "$P" && docker compose down -v >/dev/null 2>&1) || true
  rm -rf "$TMP"
  # Le projet jetable s'est inscrit au registre de `wth ls --all` : on l'en retire.
  local reg="${XDG_STATE_HOME:-$HOME/.local/state}/wth/projects"
  if [ -f "$reg" ]; then sed -i "\|^$P\$|d" "$reg"; fi
}
trap cleanup EXIT

# --- Projet de démo : une app et un Postgres peuplé --------------------------------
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
WTH_DBS=(boutique_dev)
EOF
git add -A
git commit -qm init

docker compose up -d db >/dev/null 2>&1
until docker compose exec -T db pg_isready -h 127.0.0.1 -q 2>/dev/null; do sleep 1; done
docker compose exec -T db psql -U postgres -qc 'CREATE DATABASE boutique_dev'
docker compose exec -T db psql -U postgres -d boutique_dev -qc "
  CREATE TABLE produits(id serial PRIMARY KEY, nom text);
  CREATE TABLE commandes(id serial PRIMARY KEY, produit_id int);
  CREATE TABLE clients(id serial PRIMARY KEY, email text);
  INSERT INTO produits(nom) SELECT 'p' || g FROM generate_series(1, 5000) g;"

# --- Capture ---------------------------------------------------------------------
i=0
for cmd in "new paiement" "new recherche" "ls" "rm paiement --delete-branch"; do
  i=$((i + 1))
  printf '%s\n' "$cmd" >"$CAP/$i.cmd"
  # shellcheck disable=SC2086 # découpage voulu : la commande et ses arguments
  "$WTH_BIN" $cmd 2>&1 | sed "s|$TMP|~/code|g" >"$CAP/$i.out"
done

python3 "$HERE/render.py" "$CAP" "$HERE/../demo.svg"
