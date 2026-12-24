# wth — notes pour développer l'outil

Outil bash générique (aucune dépendance au-delà de bash 4, git, Docker Compose v2). Pour
**configurer un projet** qui utilise wth, ce n'est pas ici : voir `docs/configuration.md`.

## Organisation

```
wth                 dispatcher — résout le lien d'install, exporte WTH/WTH_LIB, aiguille
                    vers <projet>/.wth/commands/<cmd> puis commands/<cmd>. Aucune logique.
lib/common.sh       helpers (sourcé) + chargement de la config du projet + table des ports
commands/<cmd>      une sous-commande intégrée = un fichier exécutable
templates/config    modèle copié par `wth init` (doit rester un bash valide, tout commenté)
docs/configuration.md  contrat public : variables, hooks, helpers, checklist
skill/SKILL.md      skill Claude Code (usage de wth par un agent), lié dans ~/.claude/skills/wth
install.sh          liens symboliques dans ~/.local/bin et ~/.claude/skills
LICENSE             GPL-3.0-or-later
docs/demo/          record.sh rejoue la démo du README, render.py la rend en docs/demo.svg
```

## Conventions

- Une sous-commande : en-tête `# <cmd> — <description>` en ligne 3 (lu par `wth help`),
  `set -euo pipefail`, source `"$WTH_LIB/common.sh"`, définit `USAGE` puis appelle
  `handle_help "$@"` avant tout parsing.
- Erreurs d'argument → `die_usage`, erreurs d'exécution → `die`. Les options inconnues
  sont refusées (sinon elles finissent prises pour un argument positionnel).
- Les commandes s'appellent entre elles via `"$WTH" <cmd>`, jamais par chemin.
- Messages et commentaires en français ; les commentaires expliquent le **pourquoi**.
- Sous `set -e`, éviter `[ test ] && action` en dernière commande d'une boucle ou
  d'une fonction : préférer `if`.
- La table des ports n'existe qu'une fois (`slot_port`/`port_vars` dans `common.sh`) :
  `new` et `ls` doivent toujours afficher la même chose.

## Contrat public

`docs/configuration.md` est l'API : noms des variables `WTH_*`, des hooks, des clés du
marqueur et des helpers listés. Un changement qui casse une config existante doit être
signalé dans le message de commit et la doc mise à jour dans le même commit.

## Vérifier

```sh
docker run --rm -v "$PWD":/w -w /w koalaman/shellcheck:stable \
  wth lib/common.sh commands/* install.sh templates/config
```

Test d'intégration sur un dépôt jetable (aucune stack nécessaire) :

```sh
d=$(mktemp -d) && cd "$d" && git init -q -b main && git commit -q --allow-empty -m init
wth init && echo 'WTH_PORTS=(APP_PORT=4000)' >> .wth/config
wth new a && wth ls && wth rm a --force --delete-branch
```
