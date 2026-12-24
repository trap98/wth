# Configurer un projet pour wth

Ce document est la référence pour brancher un projet sur `wth`. Il s'adresse surtout aux
agents (LLM) chargés d'adapter un projet, et sert aussi de doc humaine. Lis-le en entier
avant d'écrire une config : la plupart des échecs viennent du **compose du projet**, pas
de la config wth (voir « Checklist d'adaptation »).

## Modèle mental

`wth new <nom>` crée `../<principal>-<nom>`, un worktree git avec sa propre branche et
sa **propre stack Docker Compose**. Trois mécanismes donnent l'isolation :

1. **Projet Compose distinct.** `COMPOSE_PROJECT_NAME=<WTH_PROJECT>-<nom>` est écrit dans
   le `.env` du worktree. Compose préfixe alors conteneurs, réseau et **volumes nommés**
   par ce nom : chaque worktree a ses propres volumes (DB, stockage…), sans config.
2. **Ports décalés.** Chaque worktree reçoit un *slot* N (1, 2, …, le principal étant 0).
   Chaque port de `WTH_PORTS` vaut `base + N` et est écrit dans le `.env`. Le compose
   doit **lire ces variables**, sinon deux stacks se battent pour le même port.
3. **Seeds depuis le principal.** Ce qui n'est pas dans git (deps compilées, base de dev,
   fichiers uploadés…) est copié depuis le checkout principal : chemins de `WTH_SEED`,
   bases de `WTH_DBS`, et tout le reste via le hook `wth_post_create`.

Un slot est sauté si l'un de ses ports est déjà pris sur l'hôte (autre projet, service
système) : deux projets sous wth ne se marchent pas dessus.

## Fichiers côté projet

```
<projet>/
  .wth/
    config            # bash sourcé : variables + fonctions hooks (versionné)
    commands/<cmd>    # optionnel : sous-commandes propres au projet (`wth <cmd>`)
```

- `wth init` crée `.wth/config` à partir d'un modèle commenté.
- La config est lue dans le worktree courant, sinon dans le principal.
- Le marqueur d'un worktree (slot, nom, branche, projet Compose) est stocké dans
  `.git/worktrees/<id>/wth-meta`, pas dans l'arbre de travail. Il n'y a rien à gitignorer
  pour wth. En revanche, `.env` **doit** être gitignoré, puisque wth y recopie les secrets
  du principal.

## Référence des variables (`.wth/config`)

Toutes sont optionnelles. Les tableaux sont des tableaux bash : `VAR=(a b "c d")`.

| Variable | Type | Défaut | Effet |
| --- | --- | --- | --- |
| `WTH_PROJECT` | chaîne | nom du dossier principal, en minuscules | Préfixe du projet Compose : `<WTH_PROJECT>-<nom>`. |
| `WTH_DEFAULT_BASE` | ref git | branche par défaut d'`origin`, sinon branche du principal | Base d'une nouvelle branche si `[base]` est omis. |
| `WTH_PORTS` | tableau `VAR=port` | `()` | Ports host. Dans le worktree au slot N, `VAR=port+N` est écrit dans `.env` et exporté pour les hooks. Noms en `MAJUSCULES`, suffixe `_PORT` conseillé (`wth ls` l'abrège). |
| `WTH_OPTIONS` | tableau `"nom\|description"` | `()` | Options en plus de `wth new` : `--nom` pose `WTH_OPT_NOM=true` (tirets → `_`). Sont affichées dans `wth new --help`. |
| `WTH_SEED` | tableau `"chemin"` ou `"chemin\|option"` | `()` | Chemins relatifs copiés depuis le principal (`cp -a --reflink=auto`). Le contenu d'un dossier est fusionné dans le dossier cible s'il existe déjà (dossier versionné avec un `.gitkeep`). Une entrée est sautée si `--option` est passé ; `--no-seed` les saute toutes. |
| `WTH_MKDIRS` | tableau de chemins | `()` | Dossiers créés vides, par exemple la cible d'un bind mount que Docker créerait sinon en root. |
| `WTH_RECLAIM_DIRS` | tableau de chemins | `()` | Dossiers que des conteneurs root peuvent remplir. `wth rm` les re-chowne via un conteneur alpine avant de supprimer, sans sudo. |
| `WTH_DB_SERVICE` | chaîne | vide | Service Compose Postgres. Vide = pas de clonage de base. |
| `WTH_DB_USER` | chaîne | `postgres` | Superutilisateur pour `pg_dump`/`psql` dans le conteneur. |
| `WTH_DBS` | tableau | `()` | Bases clonées par `wth new` et par défaut par `wth db-clone`. |
| `WTH_CLAUDE_NEW_ARGS` | tableau | `()` | Options passées à `wth new` quand Claude Code crée le worktree (`wth claude-hook create`), par exemple `(--no-db)`. Voir le README, « Avec Claude Code ». |

Le `.env` d'un worktree est la copie de celui du principal, suivie d'un bloc ajouté par
wth (la dernière définition gagne avec Compose) :

```
COMPOSE_PROJECT_NAME=<WTH_PROJECT>-<nom>
<VAR>=<port+N>            # une ligne par entrée de WTH_PORTS
<sortie de wth_env>       # si le hook existe
```

## Hooks (fonctions optionnelles dans `.wth/config`)

Ce sont des fonctions bash définies dans la config.

| Hook | Appelé par | Moment | cwd | Sortie | Échec |
| --- | --- | --- | --- | --- | --- |
| `wth_env` | `new` | à l'écriture du `.env` | celui de l'appelant | ses lignes stdout sont ajoutées au `.env` | interrompt `new` |
| `wth_post_create` | `new` | après seeds, `.env`, dossiers et clonage DB | le worktree | affichée telle quelle | signalé, le worktree reste créé |
| `wth_pre_rm` | `rm` (et `prune`, qui passe par `rm`) | avant `compose down -v --rmi local` | le worktree | affichée | signalé, la suppression continue |
| `wth_next_steps` | `new` | dans le résumé final | celui de l'appelant | une étape par ligne | — |

Environnement disponible dans tous les hooks :

| Variable | Contenu |
| --- | --- |
| `WTH_NAME` | nom court du worktree |
| `WTH_DEST` | chemin absolu du worktree |
| `WTH_MAIN` | chemin absolu du checkout principal (source des seeds) |
| `WTH_SLOT` | numéro de slot |
| `WTH_BRANCH` | branche checkoutée |
| `WTH_COMPOSE_PROJECT` | nom du projet Compose |
| `<VAR>` de `WTH_PORTS` | port du slot (`new` uniquement) |
| `WTH_OPT_<NOM>` | `true`/`false` pour chaque option de `WTH_OPTIONS` (`new` uniquement) |
| `WTH` | chemin du dispatcher : `"$WTH" <cmd>` appelle une autre commande wth |

Plus les fonctions de `lib/common.sh` (voir plus bas), notamment `wth_opt <nom>`.

Points d'attention :
- `wth_post_create` et `wth_pre_rm` tournent sous `if`, ce qui **désactive `set -e`** dans
  la fonction. Propage les échecs explicitement (`cmd || return 1`) ou fais de l'appel
  fautif la dernière commande.
- `wth_env` tourne avant la création de la stack : il ne doit **rien démarrer**, juste
  écrire des lignes `CLE=valeur`.
- Les hooks s'exécutent à chaque `wth new` ou `wth rm`. Garde-les idempotents et rapides,
  et mets un traitement long (copie de gigaoctets) dans une commande de projet que le hook
  appelle, pour qu'on puisse le relancer seul.

## Commandes de projet (`.wth/commands/<cmd>`)

Pour un seed lourd ou spécifique (stockage objet, fixtures, index de recherche…), écris
une sous-commande exécutable. Elle devient `wth <cmd>`, apparaît dans `wth help`, et
**masque** une commande intégrée du même nom : un projet MySQL peut ainsi fournir son
propre `db-clone`.

Squelette à respecter :

```bash
#!/usr/bin/env bash
#
# assets-clone — recopie le volume d'assets d'un worktree vers un autre
#
set -euo pipefail

# shellcheck source=/dev/null
source "${WTH_LIB:?à lancer via wth assets-clone}/common.sh"

USAGE=$(
  cat <<'EOF'
usage: wth assets-clone <cible> [--from <source>]
EOF
)

handle_help "$@"
[ $# -ge 1 ] || die_usage "cible manquante"
# … parse des arguments, puis :
DEST=$(resolve_wt "$1")
SRC=$MAIN
```

- La ligne 3 `# <cmd> — <description>` (tiret cadratin) sert de description dans
  `wth help`.
- `chmod +x` est obligatoire, sinon la commande n'est pas vue.
- Accepte `<cible>` comme nom court, chemin ou `.` via `resolve_wt`, et `--from` avec la
  même syntaxe, `$MAIN` par défaut. C'est la convention de toutes les commandes de clonage.
- Pour viser le conteneur d'un worktree, lance `docker compose` **depuis son dossier**
  (`(cd "$DEST" && docker compose ps -q <svc>)`). Le nom de projet vient de son `.env`,
  ne le devine pas.

## Helpers de `lib/common.sh`

Ils sont disponibles dans les hooks et les commandes de projet.

| Helper | Rôle |
| --- | --- |
| `die msg` / `die_usage msg` | erreur fatale (avec usage pour `die_usage`) |
| `info msg` / `ok msg` | messages de progression / succès |
| `handle_help "$@"` | répond à `-h/--help` avec `$USAGE` |
| `resolve_wt arg` | nom court, chemin ou `.` → chemin absolu d'un worktree existant |
| `wt_path nom` | chemin qu'aurait le worktree `nom` |
| `wt_meta <dossier> <CLE>` | lit le marqueur (`WTH_SLOT`, `WTH_NAME`, `WTH_BRANCH`, `WTH_BASE`, `WTH_COMPOSE_PROJECT`) |
| `worktree_paths` | chemins de tous les worktrees, le principal en premier |
| `slot_port VAR N` | port `VAR` du slot `N` |
| `port_vars` | noms des variables de `WTH_PORTS` |
| `port_busy port` | vrai si le port est déjà pris sur l'hôte |
| `has_compose dossier` | vrai si le dossier a un fichier compose |
| `wth_opt nom` | vrai si `--nom` a été passé à `wth new` |
| `$MAIN`, `$HERE` | checkout principal / racine du worktree courant |

## Checklist d'adaptation d'un projet

À dérouler dans l'ordre. Chaque point « compose » est une modification du projet,
pas de wth.

1. **`.env` gitignoré.** wth y écrit des secrets. `git check-ignore .env` doit répondre.
2. **Ports host paramétrés.** Chaque `ports:` publié sur l'hôte doit lire une variable
   avec un défaut égal au port du principal : `"${APP_PORT:-4000}:4000"`, et
   `"127.0.0.1:${DB_PORT:-5432}:5432"`. Déclare la même variable dans `WTH_PORTS`
   (`APP_PORT=4000`). Pense aux fichiers d'override (`compose.override.yaml`) : un port
   en dur dans l'override annule tout.
3. **Pas de `container_name:`** dans le compose. Un nom fixe interdit deux stacks
   simultanées. Supprime-le, ou rends-le variable (`${COMPOSE_PROJECT_NAME}-db`).
4. **Pas de `name:` en dur en tête du compose**, sinon `COMPOSE_PROJECT_NAME` est ignoré.
   Même chose pour un `external: true` sur un volume ou un réseau qui devrait être propre
   au worktree.
5. **`network_mode: host`.** La section `ports:` ne sert plus à rien et l'application
   écoute directement sur l'hôte. Il faut alors :
   - lui faire lire son port depuis l'environnement (`PORT: ${APP_PORT:-4000}` dans le
     compose, et l'app qui lit `PORT`) ;
   - lui faire joindre les autres services par `localhost:<port décalé>`, en général avec
     une URL complète générée par `wth_env` :
     `echo "DATABASE_URL=ecto://postgres:postgres@localhost:$DB_PORT/app_dev"`.
     Vérifie que la config de l'app **préfère** cette variable à une URL codée en dur
     (par exemple `config/runtime.exs` qui lit `DATABASE_URL`, ou `config/dev.exs`).
   - pour tout ce qui se connecte à l'app depuis l'hôte (CLI, client, navigateur),
     prévoir un moyen de cibler le port du worktree.
6. **URLs inter-services.** Dans un réseau Compose normal, `db:5432` reste valable dans
   chaque stack, il n'y a rien à faire. Seules les URLs vues **depuis l'hôte** utilisent
   les ports décalés.
7. **Où vivent les données.**
   - Un *volume nommé* est isolé automatiquement (préfixé par le projet). Pour une base
     Postgres, utilise `WTH_DB_SERVICE`/`WTH_DBS`. Pour un autre volume, écris une
     commande de projet appelée depuis `wth_post_create`.
   - Un *bind mount relatif* (`./data:/data`) pointe dans le worktree, qui est vide au
     départ. Copie-le avec `WTH_SEED` s'il est gitignoré, ou crée-le avec `WTH_MKDIRS`.
     S'il doit être partagé entre worktrees, fais-le pointer vers le principal avec
     `wth_env` (`echo "DATA_DIR=$WTH_MAIN/data"`), en sachant que plusieurs instances
     écriront alors dans les mêmes fichiers.
   - Les dépendances compilées dans un *volume nommé* (`deps:/app/deps`) sont isolées
     mais vides : soit on accepte une compilation à froid, soit on écrit un seed de
     volume.
8. **Ne jamais hardlinker** une dépendance compilée. Une dep native qui recompile dans
   son arbre corromprait l'inode partagé avec le principal. `WTH_SEED` copie toujours
   (en CoW si le système de fichiers le permet).
9. **Fichiers écrits en root** par un conteneur dans un bind mount : liste ces dossiers
   dans `WTH_RECLAIM_DIRS`. Mieux encore, fais tourner le conteneur avec l'UID de l'hôte
   (`wth_env` peut écrire `UID`/`GID`).
10. **Tester** :
    ```sh
    wth new essai --no-seed      # puis vérifier le résumé (ports, base)
    cd ../<principal>-essai && docker compose config | grep -E '^name:|published'
    docker compose up -d && docker compose ps
    cd - && wth rm essai --delete-branch
    ```
    Sur un projet en `network_mode: host`, `published` ne montre rien : vérifie plutôt
    que l'app répond sur `http://localhost:$APP_PORT`.

## Exemples

### Minimal (app web + Postgres en réseau Compose)

```bash
WTH_DEFAULT_BASE=main
WTH_PORTS=(APP_PORT=3000 DB_PORT=5432)
WTH_SEED=(node_modules)
WTH_DB_SERVICE=db
WTH_DBS=(app_development)
```

### Phoenix, deps sur l'hôte, options de seed, stockage objet

```bash
WTH_PROJECT=monapp
WTH_DEFAULT_BASE=preprod
WTH_PORTS=(APP_PORT=4000 DB_PORT=5432 S3_PORT=3900)
WTH_OPTIONS=(
  "no-build|Ne pas copier _build/ — compile à froid"
  "no-s3|Ne pas cloner le stockage objet"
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

### App en `network_mode: host`

Le compose lit `PORT: ${APP_PORT:-4000}` pour l'app et publie la base sur
`"127.0.0.1:${DB_PORT:-5432}:5432"`.

```bash
WTH_PORTS=(APP_PORT=4000 DB_PORT=5432)
WTH_DB_SERVICE=postgres
WTH_DBS=(app_dev)

wth_env() {
  echo "DATABASE_URL=ecto://postgres:postgres@localhost:$DB_PORT/app_dev"
}
```

## Ce que wth ne fait pas

- Il ne démarre pas la stack applicative, pour te laisser le choix de ce que tu lances.
  Il démarre seulement le service de base le temps du clonage.
- Il ne lance pas les migrations. Une base clonée porte le schéma du principal : lance
  ensuite les migrations de la branche.
- Il ne rebase pas une branche reprise : `pull --ff-only` seulement, une divergence est
  signalée et laissée en l'état.
- Il ne partage aucun service entre worktrees : l'isolation est totale, au prix de
  l'espace disque.
- Il n'isole pas une image taguée. Un service avec `image:` et `build:` construit le
  même tag dans tous les worktrees : une branche qui change le `Dockerfile` le remplace
  pour les autres. Sans `image:`, Compose nomme l'image `<projet>-<service>`, elle est
  propre au worktree et `wth rm` la supprime.

## Dépannage

| Symptôme | Cause probable |
| --- | --- |
| `port is already allocated` au `docker compose up` | port en dur dans le compose ou l'override (checklist, point 2), ou service démarré hors wth sur un port de slot |
| Le worktree utilise les conteneurs/volumes du principal | `name:` en dur dans le compose, ou `.env` non lu (`docker compose config \| grep ^name:`) |
| `db-clone` : « même conteneur » | `COMPOSE_PROJECT_NAME` absent du `.env` cible (worktree créé hors wth) |
| `wth ls` affiche « hors wth » | worktree créé par `git worktree add` : pas de slot, il utilise les ports du principal |
| `wth rm` : permission denied | dossier écrit en root absent de `WTH_RECLAIM_DIRS`. Ne pas utiliser sudo : `docker run --rm -v <dir>:/x alpine chown -R $(id -u):$(id -g) /x` |
| `wth rm` refuse de supprimer | travail non committé dans le worktree, ou fichier généré non gitignoré : commit, gitignore, ou `--force` |
