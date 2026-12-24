---
name: wth
description: Worktrees de dev isolés avec wth — une branche, une stack Docker Compose, ses propres ports et sa base par worktree. À utiliser dans tout dépôt qui contient un `.wth/config` (dans le checkout courant ou le principal) dès qu'il s'agit de créer, lister ou supprimer un worktree, travailler sur plusieurs branches en parallèle, isoler un agent ou un sous-agent, démarrer la stack d'un worktree, trouver ses ports ou resynchroniser sa base. Aussi pour brancher un nouveau projet sur wth (`wth init`).
---

# wth

wth crée des worktrees git **isolés** : chacun a sa branche, son projet Docker Compose,
ses ports (décalés d'un numéro de slot) et une copie des données et des bases du
checkout principal. Un worktree créé hors de wth partage les ports et la base du
principal : les deux stacks se marchent dessus.

**Le dépôt est sous wth** s'il y a un `.wth/config` à la racine du checkout courant ou
du checkout principal (`git worktree list | head -1`). Sinon, ce skill ne s'applique pas,
sauf pour brancher le projet (voir la fin).

## Créer un worktree

- `wth new <nom> [base] [branche]` crée `../<principal>-<nom>` sur la branche `<nom>`
  (reprise si elle existe déjà en local ou sur origin). `wth new --help` liste les
  options, y compris celles du projet (`--no-db`, `--no-seed`, …).
- **Jamais `git worktree add` à la main** dans un dépôt sous wth.
- `EnterWorktree`, `claude --worktree` et les sous-agents en `isolation: "worktree"` ne
  passent par wth que si les hooks sont installés : `.claude/settings.local.json`
  contient `wth claude-hook`. Sans eux, utiliser `wth new` et travailler dans le dossier
  créé, ou proposer `wth claude-hook setup` à l'utilisateur.
- Un worktree créé par un autre outil (Paseo, Beluga… : absent de `wth ls` ou sans
  slot) partage ports et base avec le principal : `wth adopt <dossier>` le passe sous
  wth sans le déplacer. Le README de wth montre le branchement de leurs scripts.
- `wth new` dure (copie de données, clonage de base) : le lancer une fois, et lire son
  récapitulatif plutôt que de le relancer.
- **Montrer à l'utilisateur les lignes `durées`, `disque` et `volumes`** du
  récapitulatif (temps par étape : git, seed, base, hook ; taille des fichiers, dont la
  part propre sur btrfs ; taille des volumes Docker), telles quelles, dans le message
  qui annonce le worktree. Si le worktree vient du hook (`EnterWorktree`,
  `--worktree`, sous-agent isolé), ce récapitulatif n'est visible ni par toi ni par
  l'utilisateur : le lire avec
  `grep -E '^ +(durées|disque|volumes) ' "$(git -C <dossier> rev-parse --absolute-git-dir)/wth-new.log"`.

## Travailler dans un worktree

- **Ports** : `wth ls` (tableau de tous les worktrees) ou le bloc wth à la fin du `.env`
  du worktree. Ne jamais supposer les ports par défaut du projet : ce sont ceux du
  principal.
- **Stack** : elle n'est pas démarrée. `docker compose up -d` **depuis le dossier du
  worktree** (le `.env` y pose `COMPOSE_PROJECT_NAME`). Jamais `-p` ni `--project-name`,
  et jamais depuis le principal pour agir sur un worktree.
- **Base** : clonée depuis le principal, donc avec le schéma du principal. Lancer les
  migrations de la branche. `wth db-clone .` la recopie depuis le principal (écrase la
  base du worktree : demander avant si elle contient des données utiles).

## Supprimer un worktree

- `wth rm <nom>` : arrête la stack, supprime volumes, images propres au worktree et
  dossier. **Jamais `rm -rf` ni `git worktree remove`** : conteneurs et volumes
  resteraient orphelins. **Jamais avec sudo.**
- Sans `--force`, `wth rm` refuse s'il reste du travail non committé : c'est voulu. Ne
  passer `--force` qu'avec l'accord explicite de l'utilisateur.
- `--delete-branch` supprime la branche (`git branch -D`) : seulement si elle est
  fusionnée ou si l'utilisateur le demande.
- Claude Code ne supprime **jamais** les worktrees de ses sous-agents et workflows. Après
  avoir récupéré leur travail, les lister avec `wth ls` et proposer `wth rm`.
- Ménage : `wth prune -n` liste les worktrees supprimables (branche intégrée à la base,
  aucun travail local, stack arrêtée) et la raison de garder les autres. Le montrer à
  l'utilisateur ; `wth prune -f` seulement avec son accord (sans terminal, `wth prune`
  refuse faute de confirmation). Faire `git fetch` avant : la base est lue sur origin.

## Brancher un projet sur wth

`wth init` crée `.wth/config` (modèle commenté). La référence complète — variables,
hooks, checklist d'adaptation du compose — est dans `docs/configuration.md` du dépôt
wth ; `wth help` affiche son chemin. La lire avant d'écrire la config.
