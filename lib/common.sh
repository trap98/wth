# shellcheck shell=bash
#
# Helpers shared by wth and its subcommands (built-in or project-specific).
# Sourced, never executed. Sourcing it also loads the project config (.wth/config).
#

# Normally exported by the dispatcher. The fallback covers calling a subcommand
# directly (commands/new …), which remains possible for debugging.
: "${WTH_LIB:=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)}"
: "${WTH:=$(cd "$WTH_LIB/.." && pwd)/wth}"
export WTH WTH_LIB

# --- Output ---------------------------------------------------------------------

die() { printf '\033[31merror:\033[0m %s\n' "$*" >&2; exit 1; }
info() { printf '\033[36m▸\033[0m %s\n' "$*"; }
ok() { printf '\033[32m✓\033[0m %s\n' "$*"; }

# --- Timing -----------------------------------------------------------------------
# Milliseconds since the epoch. EPOCHREALTIME (bash ≥ 5) follows the locale for the
# decimal separator ("," in fr_FR): strip it whatever it is. Under bash 4, fall
# back to SECONDS, accurate to the second only.
now_ms() {
  if [ -n "${EPOCHREALTIME:-}" ]; then
    local us=${EPOCHREALTIME/[.,]/}
    printf '%s' $((10#$us / 1000))
  else
    printf '%s' $((SECONDS * 1000))
  fi
}

# Human-readable duration: 0.4s, 8.2s, 42s, 3m05s.
fmt_ms() {
  local ms=$1
  if [ "$ms" -lt 10000 ]; then
    printf '%d.%ds' $((ms / 1000)) $((ms % 1000 / 100))
  elif [ "$ms" -lt 60000 ]; then
    printf '%ds' $((ms / 1000))
  else
    printf '%dm%02ds' $((ms / 60000)) $((ms % 60000 / 1000))
  fi
}

# --- Help ------------------------------------------------------------------------
# Each subcommand defines USAGE then calls `handle_help "$@"` before parsing its
# arguments, so that `wth <cmd> --help` answers without executing anything.

usage() { printf '%s\n' "${USAGE:-}"; }

die_usage() {
  printf '\033[31merror:\033[0m %s\n\n' "$*" >&2
  usage >&2
  exit 1
}

handle_help() {
  local arg
  for arg in "$@"; do
    case "$arg" in -h | --help)
      usage
      exit 0
      ;;
    esac
  done
}

# --- Project registry -------------------------------------------------------------
# Main checkouts of projects managed by wth, one per line, for `wth ls --all`. Filled
# automatically below: a project registers itself on its first wth command.

WTH_REGISTRY="${XDG_STATE_HOME:-$HOME/.local/state}/wth/projects"

# A command that works outside any repo (`ls --all`) sets WTH_NO_REPO=true before
# sourcing this file: it only gets the helpers above.
if [ "${WTH_NO_REPO:-false}" = true ]; then return 0; fi

# --- Worktrees --------------------------------------------------------------------

git rev-parse --git-dir >/dev/null 2>&1 || die "not in a git repository"

# Main checkout = first worktree listed by git. It is the default source for all
# seeds: only it has deps/, the reference DB, etc.
main_worktree() {
  local m
  m=$(git worktree list --porcelain | awk '/^worktree /{print $2; exit}')
  [ -n "$m" ] || die "cannot locate the main checkout"
  printf '%s' "$m"
}

MAIN=$(main_worktree)
HERE=$(git rev-parse --show-toplevel)

worktree_paths() { git worktree list --porcelain | awk '/^worktree /{print $2}'; }

# Path the worktree <name> would have, whether it exists or not: next to the main checkout.
wt_path() { printf '%s/%s-%s' "$(dirname "$MAIN")" "$(basename "$MAIN")" "$1"; }

# Resolve a user argument — short name, path, or "." — to the absolute path of an
# existing worktree.
resolve_wt() {
  case "$1" in
    . | ..) (cd "$1" && pwd) ;;
    */*)
      [ -d "$1" ] || die "directory not found: $1"
      (cd "$1" && pwd)
      ;;
    *)
      local guess wt
      guess=$(wt_path "$1")
      if [ -d "$guess" ]; then
        printf '%s' "$guess"
        return
      fi
      # Adopted worktree (`wth adopt`): placed by the tool that created it, outside
      # ../<repo>-<name>. Find it by the wth name in its marker.
      while IFS= read -r wt; do
        if [ "$(wt_meta "$wt" WTH_NAME)" = "$1" ]; then
          printf '%s' "$wt"
          return
        fi
      done < <(worktree_paths)
      die "worktree not found: $1 (no directory $guess, and no worktree with that wth name)"
      ;;
  esac
}

# Slot/name/branch marker. It lives in the worktree's private git-dir
# (.git/worktrees/<id>/wth-meta): nothing to gitignore in the project, and it goes
# away with `git worktree remove`.
meta_file() { printf '%s/wth-meta' "$(git -C "$1" rev-parse --absolute-git-dir)"; }

# Read a key from a worktree's marker (empty string if missing).
wt_meta() { sed -n "s/^$2=//p" "$(meta_file "$1")" 2>/dev/null || true; }

# Disk size of a directory, for the `new` summary. On btrfs, `du` counts extents
# shared by `cp --reflink` in full: a freshly seeded worktree would look as heavy as
# the main checkout. `btrfs filesystem du` (no root needed) separates what is
# exclusive to it. Elsewhere (ext4, tmpfs…), the copy is real: du is enough.
# `disk_usage <dir> short`: form for an `ls` column ("1.20GiB (34.00MiB exclusive)").
disk_usage() {
  local line total excl
  if command -v btrfs >/dev/null 2>&1 &&
    [ "$(stat -f -c %T "$1" 2>/dev/null)" = btrfs ] &&
    line=$(btrfs filesystem du -s "$1" 2>/dev/null | tail -1) && [ -n "$line" ]; then
    read -r total excl _ <<<"$line"
    if [ "${2:-}" = short ]; then
      printf '%s (%s exclusive)' "$total" "$excl"
    else
      printf '%s, %s exclusive (rest shared via CoW)' "$total" "$excl"
    fi
  else
    du -sh "$1" 2>/dev/null | cut -f1
  fi
}

# Human-readable size from a KiB count (du -sk output): 512K, 66.3M, 1.2G.
fmt_kb() {
  local kb=$1
  if [ "$kb" -lt 1024 ]; then
    printf '%dK' "$kb"
  elif [ "$kb" -lt 1048576 ]; then
    printf '%d.%dM' $((kb / 1024)) $((kb % 1024 * 10 / 1024))
  else
    printf '%d.%dG' $((kb / 1048576)) $((kb % 1048576 * 10 / 1048576))
  fi
}

# Size of a worktree's Docker volumes, for the `new` summary.
# `docker system df -v` gives them all, but scans the whole machine (≈ 30 s); and
# their directories under /var/lib/docker require root. So each volume is measured
# from a running container of the stack that mounts it (`du` is almost always there).
# Project volumes that nothing running mounts are counted as "not measured".
# Output: "pgdata 66.3M · minio 12.0M", empty if the project has no volume.
# `volume_usage <dir> <project> short`: the total only, for an `ls` column
# ("78.3M"; "78.3M +1?": one more volume that nothing running mounts;
# "2?": stack stopped; empty: no volume).
volume_usage() {
  local dir=$1 project=$2 mode=${3:-} cid name dest kb out="" seen=" " total=0 rest=0
  command -v docker >/dev/null 2>&1 || return 0
  for cid in $(cd "$dir" && docker compose ps -q 2>/dev/null); do
    while read -r name dest; do
      if [ -z "$name" ] || [[ $seen == *" $name "* ]]; then continue; fi
      seen+="$name "
      kb=$(docker exec -u 0 "$cid" du -sk "$dest" 2>/dev/null | cut -f1) || kb=""
      if [ -z "$kb" ]; then continue; fi
      total=$((total + kb))
      out+="${out:+ · }${name#"${project}"_} $(fmt_kb "$kb")"
    done < <(docker inspect -f '{{range .Mounts}}{{if eq .Type "volume"}}{{.Name}} {{.Destination}}{{println}}{{end}}{{end}}' "$cid" 2>/dev/null)
  done
  while read -r name; do
    if [ -n "$name" ] && [[ $seen != *" $name "* ]]; then
      rest=$((rest + 1))
    fi
  done < <(docker volume ls -q --filter "label=com.docker.compose.project=$project" 2>/dev/null)
  if [ "$mode" = short ]; then
    if [ -n "$out" ]; then printf '%s' "$(fmt_kb "$total")"; fi
    if [ "$rest" -gt 0 ]; then printf '%s%d?' "${out:+ +}" "$rest"; fi
    return 0
  fi
  if [ -n "$out" ]; then
    if [[ $out == *" · "* ]]; then out="total $(fmt_kb "$total") — $out"; fi
    printf '%s' "$out"
  fi
  if [ "$rest" -gt 0 ]; then
    printf '%s%d not measured (no running container)' "${out:+ · }" "$rest"
  fi
}

has_compose() {
  local f
  for f in compose.yaml compose.yml docker-compose.yaml docker-compose.yml; do
    [ -f "$1/$f" ] && return 0
  done
  # COMPOSE_FILE set in the .env (files with non-standard names).
  grep -q '^COMPOSE_FILE=' "$1/.env" 2>/dev/null
}

# --- Project configuration --------------------------------------------------------
# Full reference: docs/configuration.md. Defaults first, then the config of the
# current worktree (or the main checkout) overrides them.

WTH_PROJECT=""
WTH_DEFAULT_BASE=""
WTH_PORTS=()
WTH_OPTIONS=()
WTH_SEED=()
WTH_MKDIRS=()
WTH_RECLAIM_DIRS=()
WTH_DB_SERVICE=""
WTH_DB_USER=postgres
WTH_DBS=()
WTH_CLAUDE_NEW_ARGS=()

if [ -f "$HERE/.wth/config" ]; then
  WTH_CONFIG="$HERE/.wth/config"
elif [ -f "$MAIN/.wth/config" ]; then
  WTH_CONFIG="$MAIN/.wth/config"
else
  WTH_CONFIG=""
fi

if [ -n "$WTH_CONFIG" ]; then
  # shellcheck source=/dev/null
  source "$WTH_CONFIG"

  # Registry entry. Best-effort: a read-only HOME must not prevent working.
  # A duplicate (two simultaneous registrations) is harmless, `ls --all`
  # deduplicates.
  if ! grep -Fxqs "$MAIN" "$WTH_REGISTRY"; then
    { mkdir -p "$(dirname "$WTH_REGISTRY")" && printf '%s\n' "$MAIN" >>"$WTH_REGISTRY"; } 2>/dev/null || true
  fi
fi

# Compose name: lowercase, digits, - and _ only (a Compose constraint).
: "${WTH_PROJECT:=$(basename "$MAIN" | tr '[:upper:]' '[:lower:]' | tr -c 'a-z0-9_\n-' '-')}"

# Default base: origin's default branch, else the main checkout's branch.
if [ -z "$WTH_DEFAULT_BASE" ]; then
  WTH_DEFAULT_BASE=$(git symbolic-ref --quiet --short refs/remotes/origin/HEAD 2>/dev/null |
    sed 's|^origin/||') || true
  : "${WTH_DEFAULT_BASE:=$(git -C "$MAIN" rev-parse --abbrev-ref HEAD)}"
fi

for _p in "${WTH_PORTS[@]}"; do
  [[ $_p =~ ^[A-Z_][A-Z0-9_]*=[0-9]+$ ]] || die "WTH_PORTS: invalid entry \"$_p\" (expected VAR=port)"
done
for _o in "${WTH_OPTIONS[@]}"; do
  [[ ${_o%%|*} =~ ^[a-z][a-z0-9-]*$ ]] || die "WTH_OPTIONS: invalid name \"${_o%%|*}\""
done
unset _p _o

# --- Ports --------------------------------------------------------------------------
# Single source of the port table: `new` uses it to write the .env, `ls` to display.
# A slot's port = base port + slot number (main checkout = 0).

port_vars() {
  local p
  for p in "${WTH_PORTS[@]}"; do printf '%s\n' "${p%%=*}"; done
}

slot_port() {
  local p
  for p in "${WTH_PORTS[@]}"; do
    if [ "${p%%=*}" = "$1" ]; then
      printf '%s' $((${p#*=} + $2))
      return
    fi
  done
  die "unknown port: $1 (not in WTH_PORTS)"
}

# True if the TCP port is already taken on the host. Slots are allocated per repo:
# without this check, two projects managed by wth (or a system service) would collide.
# ss sees docker-proxy; docker ps covers a Docker without userland-proxy.
port_busy() {
  if command -v ss >/dev/null 2>&1; then
    [ -n "$(ss -Htln "sport = :$1" 2>/dev/null)" ] && return 0
  elif (exec 3<>"/dev/tcp/127.0.0.1/$1") 2>/dev/null; then
    return 0
  fi
  command -v docker >/dev/null 2>&1 &&
    docker ps --format '{{.Ports}}' 2>/dev/null | tr ',' '\n' | grep -q ":$1->"
}

# First port of the slot already taken on the host (empty if all are free).
slot_busy_port() {
  local var port
  while IFS= read -r var; do
    port=$(slot_port "$var" "$1")
    if port_busy "$port"; then
      printf '%s=%s' "$var" "$port"
      return
    fi
  done < <(port_vars)
}

# --- Slot allocation lock -----------------------------------------------------------
# mkdir is atomic: it is the lock, with no dependency (flock doesn't exist on macOS).
# It lives in the common git-dir, shared by all of the repo's worktrees. Released by
# unlock_slots, or on script exit (die included) thanks to the trap.

SLOT_LOCK=""

lock_slots() {
  local dir pid tries=0
  dir="$(cd "$(git rev-parse --git-common-dir)" && pwd)/wth-slots.lock"
  until mkdir "$dir" 2>/dev/null; do
    pid=$(cat "$dir/pid" 2>/dev/null || true)
    # Holder is dead (kill -9, terminal closed): stale lock, take it over. A pid
    # still empty means the holder has just created it: wait.
    if [ -n "$pid" ] && ! kill -0 "$pid" 2>/dev/null; then
      info "taking over stale slot lock left by dead process $pid"
      rm -rf "$dir"
      continue
    fi
    if [ "$tries" -eq 0 ]; then info "another wth new is allocating a slot — waiting…"; fi
    [ "$tries" -lt 600 ] || die "slot lock still held after 2 min — if it is stale, remove it: rm -r '$dir'"
    sleep 0.2
    tries=$((tries + 1))
  done
  printf '%s\n' "$$" >"$dir/pid"
  SLOT_LOCK=$dir
  trap unlock_slots EXIT
}

unlock_slots() {
  if [ -n "$SLOT_LOCK" ]; then
    rm -rf "$SLOT_LOCK"
    SLOT_LOCK=""
  fi
}

# --- Project options -----------------------------------------------------------------
# An option "no-build" declared in WTH_OPTIONS becomes --no-build on `wth new`, and
# the variable WTH_OPT_NO_BUILD=true|false in the hooks' environment.

opt_var() { printf 'WTH_OPT_%s' "$(printf '%s' "$1" | tr 'a-z-' 'A-Z_')"; }

# wth_opt <name>: true if the option was passed. Usable in hooks.
wth_opt() {
  local var
  var=$(opt_var "$1")
  [ "${!var:-false}" = true ]
}

project_option() {
  local o
  for o in "${WTH_OPTIONS[@]}"; do
    [ "${o%%|*}" = "$1" ] && return 0
  done
  return 1
}
