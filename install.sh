#!/usr/bin/env bash
#
# install.sh — makes `wth` available on the command line via a symlink to this repo.
#
# A link rather than a copy: a `git pull` in the repo updates the tool.
#
set -euo pipefail

USAGE="usage: ./install.sh [--prefix <dir>] [--no-skill] [--uninstall]

  --prefix <dir>       Bin directory for the link (default: ~/.local/bin).
  --no-skill           Don't install the Claude Code skill (~/.claude/skills/wth).
  --uninstall          Remove the links (CLI and skill)."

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
# The Claude Code skill is linked too, so it follows repo updates.
SKILL_LINK="${CLAUDE_CONFIG_DIR:-$HOME/.claude}/skills/wth"

if $UNINSTALL; then
  for l in "$LINK" "$SKILL_LINK"; do
    if [ -L "$l" ]; then
      rm "$l"
      echo "✓ link removed: $l"
    else
      echo "nothing to remove ($l is not a link)"
    fi
  done
  exit 0
fi

# Requirements: bash 4+ (associative arrays), git 2.22+ (`branch --show-current`;
# 2.38+ for `merge-tree --write-tree` in prune), Docker Compose v2 (`docker compose`).
[ "${BASH_VERSINFO[0]}" -ge 4 ] || { echo "bash 4+ required" >&2; exit 1; }
command -v git >/dev/null || { echo "git required" >&2; exit 1; }
docker compose version >/dev/null 2>&1 || echo "warning: \`docker compose\` (v2) not found — required at runtime"

if [ -e "$LINK" ] && [ ! -L "$LINK" ]; then
  echo "$LINK exists and is not a link — aborting" >&2
  exit 1
fi

mkdir -p "$BIN_DIR"
chmod +x "$REPO/wth" "$REPO"/commands/*
ln -sfn "$REPO/wth" "$LINK"
echo "✓ $LINK → $REPO/wth"

if $SKILL; then
  if [ -e "$SKILL_LINK" ] && [ ! -L "$SKILL_LINK" ]; then
    echo "warning: $SKILL_LINK exists and is not a link — skill not installed"
  else
    mkdir -p "$(dirname "$SKILL_LINK")"
    ln -sfn "$REPO/skill" "$SKILL_LINK"
    echo "✓ $SKILL_LINK → $REPO/skill (Claude Code skill)"
  fi
fi

case ":$PATH:" in
  *":$BIN_DIR:"*) ;;
  *) echo "warning: $BIN_DIR is not in PATH — add it to your shell config" ;;
esac
