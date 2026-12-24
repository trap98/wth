# shellcheck shell=bash
#
# Helpers partagés par wth et ses sous-commandes (intégrées ou propres à un projet).
# Sourcé, jamais exécuté. Le sourcer charge aussi la config du projet (.wth/config).
#

# Normalement exportés par le dispatcher. Le fallback couvre l'appel direct d'une
# sous-commande (commands/new …), qui reste possible pour du debug.
: "${WTH_LIB:=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)}"
: "${WTH:=$(cd "$WTH_LIB/.." && pwd)/wth}"
export WTH WTH_LIB

# --- Sortie ---------------------------------------------------------------------

die() { printf '\033[31merror:\033[0m %s\n' "$*" >&2; exit 1; }
info() { printf '\033[36m▸\033[0m %s\n' "$*"; }
ok() { printf '\033[32m✓\033[0m %s\n' "$*"; }

# --- Chronométrage ------------------------------------------------------------------
# Millisecondes depuis l'epoch. EPOCHREALTIME (bash ≥ 5) suit la locale pour le
# séparateur décimal (« , » en fr_FR) : on le retire quel qu'il soit. Sous bash 4,
# repli sur SECONDS, précis à la seconde seulement.
now_ms() {
  if [ -n "${EPOCHREALTIME:-}" ]; then
    local us=${EPOCHREALTIME/[.,]/}
    printf '%s' $((10#$us / 1000))
  else
    printf '%s' $((SECONDS * 1000))
  fi
}

# Durée lisible : 0.4s, 8.2s, 42s, 3m05s.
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

# --- Aide ------------------------------------------------------------------------
# Chaque sous-commande définit USAGE puis appelle `handle_help "$@"` avant de parser
# ses arguments, pour que `wth <cmd> --help` réponde sans rien exécuter.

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

# --- Registre des projets ----------------------------------------------------------
# Checkouts principaux des projets sous wth, un par ligne, pour `wth ls --all`. Rempli
# automatiquement plus bas : un projet s'inscrit à sa première commande wth.

WTH_REGISTRY="${XDG_STATE_HOME:-$HOME/.local/state}/wth/projects"

# Une commande qui travaille hors de tout dépôt (`ls --all`) pose WTH_NO_REPO=true
# avant de sourcer ce fichier : elle n'a que les helpers ci-dessus.
if [ "${WTH_NO_REPO:-false}" = true ]; then return 0; fi

# --- Worktrees --------------------------------------------------------------------

git rev-parse --git-dir >/dev/null 2>&1 || die "pas dans un dépôt git"

# Checkout principal = premier worktree listé par git. C'est la source par défaut de
# tous les seeds : lui seul a deps/, la DB de référence, etc.
main_worktree() {
  local m
  m=$(git worktree list --porcelain | awk '/^worktree /{print $2; exit}')
  [ -n "$m" ] || die "impossible de localiser le checkout principal"
  printf '%s' "$m"
}

MAIN=$(main_worktree)
HERE=$(git rev-parse --show-toplevel)

worktree_paths() { git worktree list --porcelain | awk '/^worktree /{print $2}'; }

# Chemin qu'aurait le worktree <nom>, qu'il existe ou non : à côté du principal.
wt_path() { printf '%s/%s-%s' "$(dirname "$MAIN")" "$(basename "$MAIN")" "$1"; }

# Résout un argument utilisateur — nom court, chemin, ou "." — en chemin absolu d'un
# worktree existant.
resolve_wt() {
  case "$1" in
    . | ..) (cd "$1" && pwd) ;;
    */*)
      [ -d "$1" ] || die "dossier introuvable : $1"
      (cd "$1" && pwd)
      ;;
    *)
      local guess wt
      guess=$(wt_path "$1")
      if [ -d "$guess" ]; then
        printf '%s' "$guess"
        return
      fi
      # Worktree adopté (`wth adopt`) : rangé par l'outil qui l'a créé, hors de
      # ../<principal>-<nom>. On le retrouve par le nom wth de son marqueur.
      while IFS= read -r wt; do
        if [ "$(wt_meta "$wt" WTH_NAME)" = "$1" ]; then
          printf '%s' "$wt"
          return
        fi
      done < <(worktree_paths)
      die "worktree introuvable : $1 (ni $guess, ni nom wth d'un worktree)"
      ;;
  esac
}

# Marqueur slot/nom/branche. Il vit dans le git-dir privé du worktree
# (.git/worktrees/<id>/wth-meta) : rien à gitignorer côté projet, et il disparaît
# avec `git worktree remove`.
meta_file() { printf '%s/wth-meta' "$(git -C "$1" rev-parse --absolute-git-dir)"; }

# Lit une clé du marqueur d'un worktree (chaîne vide si absent).
wt_meta() { sed -n "s/^$2=//p" "$(meta_file "$1")" 2>/dev/null || true; }

# Taille sur disque d'un dossier, pour le récapitulatif de `new`. Sur btrfs, `du`
# compte en entier les extents partagés par `cp --reflink` : un worktree tout juste
# seedé paraîtrait aussi lourd que le principal. `btrfs filesystem du` (sans root)
# sépare ce qui lui est propre. Ailleurs (ext4, tmpfs…), la copie est réelle : du suffit.
# `disk_usage <dir> court` : forme pour une colonne de `ls` (« 1.20GiB (34.00MiB propres) »).
disk_usage() {
  local line total excl
  if command -v btrfs >/dev/null 2>&1 &&
    [ "$(stat -f -c %T "$1" 2>/dev/null)" = btrfs ] &&
    line=$(btrfs filesystem du -s "$1" 2>/dev/null | tail -1) && [ -n "$line" ]; then
    read -r total excl _ <<<"$line"
    if [ "${2:-}" = court ]; then
      printf '%s (%s propres)' "$total" "$excl"
    else
      printf '%s dont %s propres (reste partagé en CoW)' "$total" "$excl"
    fi
  else
    du -sh "$1" 2>/dev/null | cut -f1
  fi
}

# Taille lisible d'un nombre de Kio (sortie de du -sk) : 512K, 66.3M, 1.2G.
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

# Taille des volumes Docker d'un worktree, pour le récapitulatif de `new`.
# `docker system df -v` les donne tous, mais scanne toute la machine (≈ 30 s) ; et
# leurs dossiers sous /var/lib/docker exigent root. On mesure donc chaque volume
# depuis un conteneur démarré de la stack qui le monte (`du` y est presque toujours).
# Les volumes du projet que rien de démarré ne monte sont comptés « non mesurés ».
# Sortie : « pgdata 66.3M · minio 12.0M », vide si le projet n'a aucun volume.
# `volume_usage <dir> <projet> court` : le total seul, pour une colonne de `ls`
# (« 78.3M » ; « 78.3M +1? » : un volume de plus, que rien de démarré ne monte ;
# « 2? » : stack arrêtée ; vide : aucun volume).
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
  if [ "$mode" = court ]; then
    if [ -n "$out" ]; then printf '%s' "$(fmt_kb "$total")"; fi
    if [ "$rest" -gt 0 ]; then printf '%s%d?' "${out:+ +}" "$rest"; fi
    return 0
  fi
  if [ -n "$out" ]; then
    if [[ $out == *" · "* ]]; then out="total $(fmt_kb "$total") — $out"; fi
    printf '%s' "$out"
  fi
  if [ "$rest" -gt 0 ]; then
    printf '%s%d non mesuré(s) : conteneur arrêté' "${out:+ · }" "$rest"
  fi
}

has_compose() {
  local f
  for f in compose.yaml compose.yml docker-compose.yaml docker-compose.yml; do
    [ -f "$1/$f" ] && return 0
  done
  # COMPOSE_FILE posé dans le .env (fichiers aux noms non standard).
  grep -q '^COMPOSE_FILE=' "$1/.env" 2>/dev/null
}

# --- Configuration du projet -----------------------------------------------------
# Référence complète : docs/configuration.md. Valeurs par défaut d'abord, puis la
# config du worktree courant (ou du principal) les écrase.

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

  # Inscription au registre. Best-effort : un HOME en lecture seule ne doit pas
  # empêcher de travailler. Un doublon (deux inscriptions simultanées) est sans effet,
  # `ls --all` dédoublonne.
  if ! grep -Fxqs "$MAIN" "$WTH_REGISTRY"; then
    { mkdir -p "$(dirname "$WTH_REGISTRY")" && printf '%s\n' "$MAIN" >>"$WTH_REGISTRY"; } 2>/dev/null || true
  fi
fi

# Nom Compose : minuscules, chiffres, - et _ uniquement (contrainte de Compose).
: "${WTH_PROJECT:=$(basename "$MAIN" | tr '[:upper:]' '[:lower:]' | tr -c 'a-z0-9_\n-' '-')}"

# Base par défaut : la branche par défaut d'origin, sinon la branche du principal.
if [ -z "$WTH_DEFAULT_BASE" ]; then
  WTH_DEFAULT_BASE=$(git symbolic-ref --quiet --short refs/remotes/origin/HEAD 2>/dev/null |
    sed 's|^origin/||') || true
  : "${WTH_DEFAULT_BASE:=$(git -C "$MAIN" rev-parse --abbrev-ref HEAD)}"
fi

for _p in "${WTH_PORTS[@]}"; do
  [[ $_p =~ ^[A-Z_][A-Z0-9_]*=[0-9]+$ ]] || die "WTH_PORTS : entrée invalide « $_p » (attendu VAR=port)"
done
for _o in "${WTH_OPTIONS[@]}"; do
  [[ ${_o%%|*} =~ ^[a-z][a-z0-9-]*$ ]] || die "WTH_OPTIONS : nom invalide « ${_o%%|*} »"
done
unset _p _o

# --- Ports --------------------------------------------------------------------------
# Source unique de la table des ports : `new` s'en sert pour écrire le .env, `ls`
# pour afficher. Port d'un slot = port de base + numéro de slot (principal = 0).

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
  die "port inconnu : $1 (absent de WTH_PORTS)"
}

# Vrai si le port TCP est déjà pris sur l'hôte. Les slots sont alloués par dépôt :
# sans ce test, deux projets sous wth (ou un service système) se marchent dessus.
# ss voit les docker-proxy ; docker ps couvre un Docker sans userland-proxy.
port_busy() {
  if command -v ss >/dev/null 2>&1; then
    [ -n "$(ss -Htln "sport = :$1" 2>/dev/null)" ] && return 0
  elif (exec 3<>"/dev/tcp/127.0.0.1/$1") 2>/dev/null; then
    return 0
  fi
  command -v docker >/dev/null 2>&1 &&
    docker ps --format '{{.Ports}}' 2>/dev/null | tr ',' '\n' | grep -q ":$1->"
}

# Premier port du slot déjà pris sur l'hôte (vide si tous sont libres).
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

# --- Verrou d'allocation des slots ---------------------------------------------------
# mkdir est atomique : c'est le verrou, sans dépendance (flock n'existe pas sur macOS).
# Il vit dans le git-dir commun, partagé par tous les worktrees du dépôt. Relâché par
# unlock_slots, ou à la sortie du script (die compris) grâce au trap.

SLOT_LOCK=""

lock_slots() {
  local dir pid tries=0
  dir="$(cd "$(git rev-parse --git-common-dir)" && pwd)/wth-slots.lock"
  until mkdir "$dir" 2>/dev/null; do
    pid=$(cat "$dir/pid" 2>/dev/null || true)
    # Détenteur mort (kill -9, terminal fermé) : verrou périmé, on le reprend. Un pid
    # encore vide veut dire que le détenteur vient de le créer : on attend.
    if [ -n "$pid" ] && ! kill -0 "$pid" 2>/dev/null; then
      info "verrou des slots abandonné par le processus $pid — repris"
      rm -rf "$dir"
      continue
    fi
    if [ "$tries" -eq 0 ]; then info "un autre wth new alloue un slot — attente…"; fi
    [ "$tries" -lt 600 ] || die "verrou des slots toujours pris après 2 min — s'il est orphelin : rm -r '$dir'"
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

# --- Options de projet ---------------------------------------------------------------
# Une option "no-build" déclarée dans WTH_OPTIONS devient --no-build sur `wth new`, et
# la variable WTH_OPT_NO_BUILD=true|false dans l'environnement des hooks.

opt_var() { printf 'WTH_OPT_%s' "$(printf '%s' "$1" | tr 'a-z-' 'A-Z_')"; }

# wth_opt <nom> : vrai si l'option a été passée. Utilisable dans les hooks.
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
