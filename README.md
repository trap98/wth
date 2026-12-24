# wth — un worktree git, une stack Docker

Tu lances trois agents en parallèle sur la même app. Ils se battent pour le port 5432,
finissent sur la même base, et chacun migre le schéma sous les pieds des autres.

**wth donne à chaque worktree git sa propre stack Docker Compose : ses ports, sa base
clonée depuis le principal, ses volumes.** Une commande pour créer, une pour détruire.

![wth new, wth ls, wth rm](docs/demo.svg)

## Pourquoi pas juste `git worktree` ?

`git worktree add` isole le code, pas ce qui tourne autour : la seconde stack réclame
les mêmes ports, le `.env` et les dépendances gitignorés manquent, la base est vide ou
partagée, et un `rm -rf` laisse conteneurs et volumes orphelins. wth fait le reste.

## Limites

- **Bash 4+, git, Docker Compose v2**, et rien d'autre. Pas de Windows natif.
- **Testé sur Linux** (Arch). macOS n'est pas testé : `cp --reflink` et `stat -c`
  supposent les coreutils GNU.
- **L'isolation coûte du disque** : chaque worktree a sa base et ses volumes. Les
  fichiers copiés sont partagés en CoW sur btrfs et xfs, pas ailleurs.

## Installation

Prérequis : bash 4+, git 2.13+, Docker avec Compose v2 (`docker compose`).

```sh
git clone https://github.com/trap98/wth.git ~/Projects/wth
~/Projects/wth/install.sh            # liens ~/.local/bin/wth et ~/.claude/skills/wth → dépôt
```

- `install.sh --prefix <dossier>` installe le lien ailleurs. `install.sh --uninstall`
  retire les liens.
- Le second lien est un **skill Claude Code** (`skill/SKILL.md`) : dans un dépôt sous
  wth, Claude passe par `wth new` / `wth rm` plutôt que `git worktree add`, et sait où
  trouver les ports. `--no-skill` pour s'en passer.
- Ce sont des **liens symboliques** : un `git pull` dans le dépôt met à jour l'outil et
  le skill.
- `~/.local/bin` doit être dans le `PATH` (le script prévient sinon).

## Brancher un projet

```sh
cd monprojet
wth init                   # crée .wth/config (modèle commenté), à adapter et versionner
```

La référence complète est dans **[docs/configuration.md](docs/configuration.md)** :
variables, hooks, commandes propres au projet, checklist d'adaptation du compose et
exemples. C'est le document à donner à un agent chargé de brancher un projet.

## Commandes

| Commande | Effet |
| --- | --- |
| `wth new <nom> [base] [branche] [--no-seed] [--no-db] [options du projet]` | crée le worktree `../<principal>-<nom>` prêt à l'emploi |
| `wth adopt [dossier] [options de new]` | passe sous wth un worktree créé par un autre outil (Paseo, Beluga…) : tout `wth new` sauf le `git worktree add` (voir plus bas) |
| `wth ls [--all] [--size]` | liste les worktrees avec slot, projet Compose et ports ; `--all` : tous les projets sous wth de la machine, depuis n'importe où ; `--size` : taille disque (part propre sur btrfs) et volumes Docker de chaque worktree |
| `wth rm <nom> [--delete-branch] [--force]` | `compose down -v --rmi local` (conteneurs, volumes, images propres au worktree), puis supprime le worktree (et la branche) |
| `wth prune [-n] [-f] [--base <ref>]` | comme `docker … prune` : supprime (via `wth rm --delete-branch`) les worktrees dont la branche est intégrée à la base — fusionnée, rebasée ou squashée — sans travail local ni stack démarrée ; `-n` montre ce qui partirait et pourquoi le reste est gardé |
| `wth db-clone <cible> [--from <src>] [--db <nom>]…` | (re)copie des bases Postgres entre worktrees (dump logique, à chaud) |
| `wth init` | crée `.wth/config` |
| `wth claude-hook <create\|remove\|setup>` | branche les worktrees de Claude Code sur wth (voir plus bas) |
| `wth <cmd-du-projet>` | commandes de `<projet>/.wth/commands/` |

`wth help` liste tout, y compris les commandes du projet courant. `wth <cmd> --help`
détaille les options.

Pour `wth ls --all`, chaque commande wth lancée dans un projet configuré inscrit son
checkout principal dans `${XDG_STATE_HOME:-~/.local/state}/wth/projects`. Il n'y a rien à
déclarer : un projet apparaît après sa première commande wth, et `ls --all` retire ceux
dont le checkout ou le `.wth/config` a disparu.

## Ce que fait `wth new`

1. **Branche.** Si `<branche>` (par défaut `<nom>`) existe en local, elle est reprise
   puis mise à jour par `pull --ff-only`. Si elle n'existe que sur `origin`, elle est
   créée en la trackant (après un fetch ciblé). Sinon, elle est créée depuis `[base]`
   (par défaut `WTH_DEFAULT_BASE`). Une branche déjà checkoutée dans un autre worktree
   est refusée avec un message clair.
2. **Slot.** C'est le plus petit entier libre dont tous les ports sont libres sur l'hôte.
   Les ports valent `base + slot`, le principal étant au slot 0. L'allocation est sous
   verrou : des `wth new` lancés en parallèle (agents) obtiennent des slots distincts.
3. **Seeds.** Les chemins de `WTH_SEED` sont copiés depuis le principal, en CoW sur
   btrfs/xfs et jamais en hardlink.
4. **`.env`.** C'est une copie de celui du principal (secrets), à laquelle s'ajoutent
   `COMPOSE_PROJECT_NAME`, les ports et le hook `wth_env`.
5. **Bases.** Les bases `WTH_DBS` sont clonées depuis le principal (`--no-db` pour sauter).
6. **Hook `wth_post_create`.** Il fait les seeds propres au projet.

Le marqueur du worktree (slot, nom, branche…) vit dans `.git/worktrees/<id>/wth-meta` :
rien à gitignorer côté projet, et il disparaît avec le worktree.

## Avec Claude Code

Claude Code crée ses propres worktrees (`claude --worktree`, sous-agents en
`isolation: "worktree"`, workflows, sessions en arrière-plan) avec un simple
`git worktree add` : ports et base partagés avec le principal. Ses hooks
`WorktreeCreate`/`WorktreeRemove` permettent de les faire passer par wth :

```sh
cd monprojet
wth claude-hook setup      # écrit les deux hooks dans .claude/settings.local.json
```

- C'est un réglage **personnel** (`settings.local.json`, non versionné) : le mettre dans
  le `settings.json` du projet casserait la création de worktrees chez qui n'a pas wth.
- Le nom choisi par Claude Code devient le nom du worktree. La branche garde le nom
  d'origine quand git l'accepte (`feature/auth` → dossier `…-feature-auth`, branche
  `feature/auth`).
- `WTH_CLAUDE_NEW_ARGS` (dans `.wth/config`) ajoute des options à ces `wth new`, par
  exemple `(--no-db)` pour des agents qui n'ont pas besoin de la base.
- À la sortie d'une session, Claude Code appelle `wth rm` sans `--force` et sans
  supprimer la branche : un worktree avec du travail non committé est gardé.
- **Les worktrees des sous-agents et workflows ne sont jamais supprimés par Claude
  Code** (limite de Claude Code, pas de hook). `wth ls` les montre ; `wth rm` après coup.
- La stack n'est pas démarrée et l'agent ne voit pas le récapitulatif de `wth new` : les
  ports sont dans le `.env` du worktree et dans `wth ls`. La sortie complète, avec les
  lignes `durées` (temps par étape), `disque` et `volumes`, est gardée dans
  `<git-dir>/wth-new.log` ; le skill demande à l'agent de les lire et de les afficher.

## Avec Paseo, Beluga et autres orchestrateurs d'agents

Ces outils créent leurs worktrees eux-mêmes (`git worktree add` dans leur propre
dossier) puis lancent un script de setup du projet, et parfois un script de teardown
avant la suppression. `wth adopt` est fait pour le setup : il garde le dossier et la
branche de l'outil et fait le reste de `wth new` (slot, ports, seeds, `.env`, base,
hook). Le nom wth est celui du dossier, suffixé `-2`, `-3`… s'il est déjà pris. Relancé
sur un worktree déjà sous wth, il ne fait rien.

Paseo (`paseo.json` à la racine du principal ; Paseo le recopie dans chaque nouveau
worktree, même non versionné) :

```json
{
  "worktree": {
    "setup": "wth adopt",
    "teardown": "cd \"$PASEO_SOURCE_CHECKOUT_PATH\" && wth rm \"$PASEO_WORKTREE_PATH\""
  }
}
```

- Réglage **personnel**, comme les hooks Claude Code : ajouter `/paseo.json` à
  `.git/info/exclude`. Sinon `paseo.json` est un fichier non suivi du worktree, et
  `wth rm` refuse la suppression.
- Le teardown appelle `wth rm` sans `--force` : avec du travail non committé, `wth rm`
  refuse. Paseo archive quand même le workspace (avertissement dans son journal) mais
  le dossier, la stack et la base restent : `wth ls` les montre, `wth rm <dossier>`
  après coup.
- Beluga (`beluga.json`, `"scripts": {"setup": "wth adopt"}`) n'a pas de teardown :
  supprimer avec `wth rm <dossier>` avant de le faire dans Beluga, sinon conteneurs et
  volumes restent.

## Garde-fous

- `wth rm` refuse de supprimer un worktree avec du travail non committé (sauf `--force`),
  ainsi que le checkout principal.
- **Ne jamais lancer `wth rm` avec sudo.** Les fichiers écrits en root par les conteneurs
  sont re-chownés via Docker (`WTH_RECLAIM_DIRS`). Un `sudo git worktree remove` laisse un
  dossier orphelin.
- Une base clonée porte le schéma du principal : lance les migrations de la branche après
  coup.
- `db-clone` écrase la base cible (`DROP DATABASE … WITH (FORCE)`). On peut le relancer à
  tout moment pour resynchroniser.

## Développer wth

Voir [AGENTS.md](AGENTS.md).

## Origine

wth a d'abord été développé comme outil interne chez Gassagosso, par Gaston et
Rodrigue Villetard, puis publié en logiciel libre avec l'accord de la coopérative.

## Licence

Copyright © 2026 Gassagosso.

wth est un logiciel libre : vous pouvez le redistribuer et le modifier selon les
termes de la [GNU General Public License](LICENSE) telle que publiée par la Free
Software Foundation, version 3 ou (à votre choix) toute version ultérieure.
Il est distribué sans aucune garantie. Voir [LICENSE](LICENSE).
