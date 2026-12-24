#!/usr/bin/env bash
#
# install.sh — rend `wth` accessible en CLI via un lien symbolique vers ce dépôt.
#
# Un lien plutôt qu'une copie : un `git pull` dans le dépôt met l'outil à jour.
#
set -euo pipefail

USAGE="usage: ./install.sh [--prefix <dossier>] [--no-skill] [--uninstall]

  --prefix <dossier>   Dossier bin où poser le lien (défaut : ~/.local/bin).
  --no-skill           Ne pas installer le skill Claude Code (~/.claude/skills/wth).
  --uninstall          Retire les liens (CLI et skill)."

BIN_DIR="$HOME/.local/bin"
UNINSTALL=false
SKILL=true
while [ $# -gt 0 ]; do
  case "$1" in
    --prefix)
      shift
      [ $# -gt 0 ] || { echo "$USAGE" >&2; exit 1; }
      BIN_DIR=$1
      ;;
    --uninstall) UNINSTALL=true ;;
    --no-skill) SKILL=false ;;
    -h | --help)
      echo "$USAGE"
      exit 0
      ;;
    *)
      echo "$USAGE" >&2
      exit 1
      ;;
  esac
  shift
done

REPO=$(cd "$(dirname "$(readlink -f "${BASH_SOURCE[0]}")")" && pwd)
LINK="$BIN_DIR/wth"
# Skill Claude Code, lié lui aussi : il suit les mises à jour du dépôt.
SKILL_LINK="${CLAUDE_CONFIG_DIR:-$HOME/.claude}/skills/wth"

if $UNINSTALL; then
  for l in "$LINK" "$SKILL_LINK"; do
    if [ -L "$l" ]; then
      rm "$l"
      echo "✓ lien retiré : $l"
    else
      echo "rien à retirer ($l n'est pas un lien)"
    fi
  done
  exit 0
fi

# Prérequis : bash 4+ (tableaux associatifs), git 2.13+ (--absolute-git-dir),
# Docker Compose v2 (`docker compose`).
[ "${BASH_VERSINFO[0]}" -ge 4 ] || { echo "bash 4+ requis" >&2; exit 1; }
command -v git >/dev/null || { echo "git requis" >&2; exit 1; }
docker compose version >/dev/null 2>&1 || echo "attention : \`docker compose\` (v2) introuvable — requis à l'usage"

if [ -e "$LINK" ] && [ ! -L "$LINK" ]; then
  echo "$LINK existe et n'est pas un lien — abandon" >&2
  exit 1
fi

mkdir -p "$BIN_DIR"
chmod +x "$REPO/wth" "$REPO"/commands/*
ln -sfn "$REPO/wth" "$LINK"
echo "✓ $LINK → $REPO/wth"

if $SKILL; then
  if [ -e "$SKILL_LINK" ] && [ ! -L "$SKILL_LINK" ]; then
    echo "attention : $SKILL_LINK existe et n'est pas un lien — skill non installé"
  else
    mkdir -p "$(dirname "$SKILL_LINK")"
    ln -sfn "$REPO/skill" "$SKILL_LINK"
    echo "✓ $SKILL_LINK → $REPO/skill (skill Claude Code)"
  fi
fi

case ":$PATH:" in
  *":$BIN_DIR:"*) ;;
  *) echo "attention : $BIN_DIR n'est pas dans le PATH — ajoute-le à ton shell" ;;
esac
