# luaWork — bibliothèque d'outils IA en Lua

Des workflows écrits en **Lua ordinaire** : lire un fichier ou des emails, appeler une IA, enregistrer, notifier,
demander une validation… Chaque appel d'outil est affiché dans la console et, si on le souhaite, tracé dans un
fichier JSON qui permet de **reprendre** un workflow interrompu. Les workflows peuvent être **planifiés**
(`every "08:00"`) ou **déclenchés** par un événement (nouveau fichier, nouvel email, commande Telegram…).

Il n'y a pas d'orchestrateur : un workflow est un script lancé directement avec `lua5.4`.

Référence complète : [`cdc.md`](cdc.md) (cahier des charges, exigences EF1 à EF14).

---

## Sommaire

1. [Installation et configuration](#1-installation-et-configuration)
2. [Premier workflow](#2-premier-workflow)
3. [Deux modes : autonome et suivi](#3-deux-modes--autonome-et-suivi)
4. [Le message qui circule entre les outils](#4-le-message-qui-circule-entre-les-outils)
5. [Fonctions du workflow](#5-fonctions-du-workflow)
6. [Outils](#6-outils)
7. [Notifications et questions](#7-notifications-et-questions)
8. [Planification : `every`](#8-planification--every)
9. [Déclencheurs : `every_new_file`, `every_new_email`…](#9-déclencheurs)
10. [Le planificateur](#10-le-planificateur) (et le tableau de bord)
11. [Reprise d'un workflow](#11-reprise-dun-workflow)
12. [Écrire un outil ou un canal](#12-écrire-un-outil-ou-un-canal)
13. [Fichiers du projet](#13-fichiers-du-projet)
14. [Tests](#14-tests)

---

## 1. Installation et configuration

- **Lua 5.4** (`lua5.4` sous Linux ; `lua54` ou `lua` sous Windows) et **curl** (fourni avec Windows 10/11).
- Aucune autre dépendance : JSON, MIME, IMAP, SMTP… sont dans `luaWork/`.
- **Windows : activer l'UTF-8** pour les chemins avec accents (`move_to = "Traités"`…) : `intl.cpl` → onglet
  *Administration* → *Modifier les paramètres régionaux du système* → cocher « Bêta : Utiliser Unicode UTF-8 », puis
  redémarrer. Sans lui, Lua écrit ces noms dans l'ancienne page de codes (« TraitÃ©s ») ; chaque exécution le
  signale (`⚠ Windows : page de codes 1252, pas UTF-8…`).
- Facultatifs : **bubblewrap** (`bwrap`, Linux) pour le bac à sable de `run { isolated = … }` et `agent` ; **git** et
  **gh** (GitHub CLI) pour `git`, `new_branch`, `commit_ai`, `push`, `pull_request` et `pull_request_ai`.
- Les scripts se lancent **depuis la racine du projet** : `lua5.4 workflows/mon_workflow.lua`.

Configuration : copier `.env.example` en `.env` et remplir ce qui sert (le `.env` ne doit jamais être partagé).
Une variable définie dans le shell est prioritaire sur le `.env`.

| Clés | Sert à |
|---|---|
| `AI_ENGINE` | moteur des appels IA : `api` (défaut) ou `claude` (Claude Code, `claude -p`, avec l'abonnement Claude, sans clé) |
| `AI_BASE_URL`, `AI_MODEL`, `AI_API_KEY` | `ai` : toute API compatible OpenAI (OpenRouter par défaut, OpenAI, Mistral, Ollama…) ; avec `claude`, `AI_MODEL` vaut `sonnet` (défaut), `opus`, `haiku`… |
| `CLAUDE_BIN` | commande de Claude Code, si `claude` n'est pas dans le `PATH` |
| `SMTP_SERVEUR`, `SMTP_USER`, `SMTP_MDP`, `SMTP_PORT`, `SMTP_CERTIFICAT` | `send_email`, canal `email` (sans eux : brouillon `brouillon.eml`) |
| `IMAP_SERVEUR`, `IMAP_USER`, `IMAP_MDP`, `IMAP_PORT`, `IMAP_CERTIFICAT` | `read_emails`, `every_new_email` |
| `TELEGRAM_TOKEN`, `TELEGRAM_CHAT_ID` | canal `telegram`, questions Telegram, `every_telegram_command` |
| `SLACK_WEBHOOK` | canal `slack` |
| `NOTIF_EMAIL` | destinataires du canal `email` |
| `LUAWORK_NOM`, `LUAWORK_ICONE` | signature de ce que luaWork publie sur GitHub (défaut `🤖 luaWork`) ; icône : emoji ou adresse d'image ; `LUAWORK_NOM` est aussi l'auteur des commits sans `GIT_AUTEUR` |
| `AGENT_MODEL`, `AGENT_ENGINE` | modèle et moteur de `agent` (sinon `AI_MODEL`, `AI_ENGINE`) |
| `GIT_AUTEUR`, `GIT_PUSH_BRANCHES` | auteur des commits de `git` ; branches que `git` peut pousser (défaut `agent/*`) |
| `GH` | chemin de `gh` (GitHub CLI) pour `pull_request` et `pull_request_ai`, s'il n'est pas dans le `PATH` |
| `LUAWORK_CACHE` | racine des workdirs par défaut (sinon `~/.cache/luawork`) |

`*_CERTIFICAT` : fichier `.pem` d'un serveur à certificat auto-signé, par exemple **Proton Mail Bridge**
(IMAP `127.0.0.1:1143`, SMTP `127.0.0.1:1025`) :

```
openssl s_client -starttls imap -connect 127.0.0.1:1143 </dev/null | openssl x509 > proton_bridge.pem
```

---

## 2. Premier workflow

```lua
-- exemples/notes_reunion.lua      lancement : lua5.4 exemples/notes_reunion.lua
require "luaWork"
start_workflow "notes_reunion"      -- active le suivi JSON

read_file "exemples/reunion.txt"
ai "Rédige des notes concises : Participants, Décisions, Actions, Points ouverts."
save("notes_" .. os.date("%Y-%m-%d") .. ".txt")
show()
confirm "Envoyer ces notes ?"
send_email "equipe@exemple.fr"

end_workflow()
```

Chaque outil reçoit la donnée produite par le précédent : `read_file` lit le texte, `ai` le reçoit et le
transforme, `save` l'écrit, `show` l'affiche… Console :

```
=== Workflow notes_reunion — exemples/executions/notes_reunion_2026-10-02_14-03-12.json ===
▶ read file : exemples/reunion.txt
✓ read file : exemples/reunion.txt  (0 s)
▶ ai : Rédige des notes concises : Participants, Décisions…
✓ ai : Rédige des notes concises : Participants, Décisions…  (4 s)
...
=== Terminé : 6 étapes, 9 s — exemples/executions/notes_reunion_2026-10-02_14-03-12.json ===
```

Entre deux outils, on écrit du **Lua classique** (calculs, conditions, boucles) ; il ne crée aucune étape :

```lua
read_file "exemples/reunion.txt"
local minutes = math.ceil(select(2, previous.data:gsub("%S+", "")) / 150)
confirm(("Envoyer ces notes (~%d min de lecture) ?"):format(minutes))
```

---

## 3. Deux modes : autonome et suivi

| | Mode autonome (par défaut) | Mode suivi (après `start_workflow`) |
|---|---|---|
| Fichier JSON | aucun | `<dossier du script>/executions/<nom>_<date-heure>.json` |
| Affichage des étapes | oui | oui |
| Outil en erreur | renvoie le message `error`, **le script continue** | **arrêt du script**, code de sortie 1 |
| Usage | un outil ponctuel dans n'importe quel script | workflow complet, traçable, reprenable |

Mode autonome : on teste soi-même le résultat.

```lua
require "luaWork"
local r = ai { prompt = "Traduis en anglais.", data = "Bonjour à tous" }
if r.status == "ok" then print(r.data) else print("Échec : " .. r.errorMessage) end
```

---

## 4. Le message qui circule entre les outils

Chaque outil renvoie un message :

```lua
{ status = "ok", data = <texte, nombre, table…>, steps = { … } }          -- réussite
{ status = "error", data = "", errorMessage = "fichier introuvable : x" }  -- échec
```

- `data` est toujours présent (`""` s'il n'y a rien).
- `steps` est le journal des étapes (outil, état, `startedAt`, `endedAt`…).

Pour fournir une donnée à **un seul** appel : champ `data` dans l'argument table, ex.
`ai { prompt = "Résume", data = texte }`. Pour remplacer la donnée qui circule : `set_data(valeur)`.

---

## 5. Fonctions du workflow

### `require "luaWork"`
Charge la bibliothèque. Les outils deviennent appelables par leur nom, chacun chargé à son premier appel.

### `start_workflow(nom [, entree])`
Active le **mode suivi** pour la suite du script.
- Crée `executions/<nom>_<AAAA-MM-JJ_HH-MM-SS>.json` dans le dossier du script (`workflows/executions/`) et y enregistre le script, ses arguments (`arg`),
  chaque étape et la sortie de chaque outil.
- `entree` (facultative) est la donnée initiale, reçue par le premier outil : `start_workflow("notes", arg[1])`.
- **Renvoie l'entrée** ; avec un déclencheur, c'est ce qui a déclenché (chemin du fichier, UID des emails…), puis le nom du
  déclencheur (`every_new_issue`…), utile avec plusieurs déclencheurs.
- Si un argument du script est un JSON d'exécution de ce workflow, passe en **reprise** (§ 11).
- Crée le **workdir** du workflow, `~/.cache/luawork/<nom>` : voir `workdir` ci-dessous.
- À appeler avant le premier outil, une seule fois.

### `workdir(chemin)` / `workdir { clone = url }`
Le **dossier de travail** du workflow. `start_workflow` en crée un par défaut, `~/.cache/luawork/<nom>` (racine
réglable par `LUAWORK_CACHE`). **Tous les chemins relatifs des outils partent du workdir** : `read_file`, `save`,
`read_text`, `run`, `agent`, `git`, `commit_ai`… Les fichiers du moteur (`workflows/executions/`) et les contextes
(`context/`) restent à leur place.
```lua
start_workflow "rapport"
workdir "~/rapports"                       -- un autre dossier, créé s'il manque
```
```lua
start_workflow "erreurs_app"
workdir { clone = "https://github.com/o/depot.git" }   -- le workdir par défaut devient un clone de ce dépôt
```
- Après `start_workflow`, avant le premier outil, une seule fois. Chemin relatif : depuis le dossier de lancement.
- Avec `clone` : cloné s'il est vide ; s'il contient autre chose qu'un clone de cette adresse, erreur. Seul un tel
  clone, **réservé au workflow**, peut être remis au propre par `new_branch` : ton propre dépôt n'est jamais touché.
- Sans `start_workflow` (mode autonome), pas de workdir : les chemins partent du dossier de lancement.

### `script_dir` et `launch_path(chemin)`
`script_dir` : dossier du script, en chemin absolu, pour un fichier livré avec lui. `launch_path(p)` : le chemin
`p` vu depuis le dossier où le script a été lancé (un argument de la ligne de commande, par exemple), en absolu.
```lua
read_file(script_dir .. "/../exemples/reunion.txt")
read_file(launch_path(arg[1]))
```

### `end_workflow()`
Clôt le workflow : affiche le résumé, ajoute `finishedAt` et **enregistre la réussite** dans
`workflows/executions/last_run.json` (date `lastRun`, chemin `lastExecution`, curseur du déclencheur). Facultatif, mais
sans lui `last_run` n'avance pas et un déclencheur retraitera le même événement.

### `previous`
Copie du dernier message : `previous.data`, `previous.status`. La modifier n'a aucun effet.

### `results`
Le dernier message de chaque outil, par nom : `results.read_file.data`, `results.ai.data`.

### `last_run`
Début (UTC, ISO 8601) de la **dernière exécution réussie** de ce workflow, ou `nil`. Usage typique :
`read_emails(last_run or 7)` → les emails arrivés depuis la dernière fois, sinon 7 jours. Une exécution en
échec ne le fait pas avancer : rien n'est perdu.

### `context_file`
Les contextes sont rangés dans le sous-dossier `context/` du dossier des workflows :

| Fichier | Envoyé par | Rôle |
|---|---|---|
| `context/_commun.md` | `ai`, `classify`, `agent` | commun à **tous** les workflows du dossier |
| `context/<nom>.md` | `ai`, `classify`, `agent` | propre au workflow (`context_file`), après le commun |
| `context/_commit.md` | `commit_ai` | consignes des commits de tous les workflows (Conventional Commits…) |
| `context/<nom>.commit.md` | `commit_ai` | facultatif, ajouté après `_commit.md` |
| `context/_pr.md` | `pull_request_ai` | consignes des PR de tous les workflows |
| `context/<nom>.pr.md` | `pull_request_ai` | facultatif, ajouté après `_pr.md` |

Les fichiers communs et `<nom>.md` sont créés au premier appel s'ils manquent (`_commun.md` ne contient alors
qu'un commentaire : il n'envoie rien tant qu'il n'est pas rempli) ; `<nom>.commit.md` et `<nom>.pr.md` ne sont
jamais créés. Les commentaires `<!-- … -->` ne sont pas envoyés. `context_file = "autre.md"` change le fichier
propre au workflow, `context_file = nil` n'envoie plus que le commun ; `context = false` sur un appel : aucun.

### `memory(id)` et `memory_dir([id])`
Une mémoire qui reste d'une exécution à l'autre, partageable entre workflows (même id) :
`<dossier du script>/memoire/<id>/`, de simples fichiers, lisibles et modifiables à la main.
```lua
memory "monappli"                          -- mémoire du projet, commune à plusieurs workflows
local i = start_workflow "support"
memory("monappli/issue-" .. i.issue)       -- en plus : celle de cette issue (id tiré de l'entrée)
read_emails { uids = i, save_attachments = memory_dir() .. "/fichiers" }   -- memory_dir() : la première choisie
```
| Dans la mémoire | Rôle |
|---|---|
| `notes.md` | ce qu'il faut savoir durablement (conventions, décisions, préférences, pièges) ; envoyé en contexte à `ai`, `classify`, `commit_ai`, `pull_request_ai` et `agent` (20 000 caractères au plus) ; l'agent le complète |
| `journal/` | un fichier par appel d'agent réussi : date, workflow, consigne, réponse, changements |
| `fichiers/` | documents déposés : emails, journaux d'erreurs… (à la main ou par un outil) |

- **id** : des noms (`lettres, chiffres, . _ -`) séparés par `/`, 5 niveaux au plus. `memory` s'appelle avant ou
  après `start_workflow`, plusieurs fois (une mémoire générale et une précise, par exemple).
- **L'agent** voit chaque mémoire en `/memoire/<id>` (moteur `claude` : son vrai chemin), **en écriture même en mode
  lecture** ; sa consigne lui dit de lire `notes.md`, de chercher dans `journal/` et `fichiers/`, et de noter ce qui
  servira plus tard (jamais de secret). Ce qu'il y écrit n'est pas un changement du projet (pas de commit).
- Ajout à la main : déposer un fichier dans `fichiers/`, écrire dans `notes.md` (les commentaires `<!-- -->` ne sont
  pas envoyés). Rien n'est supprimé automatiquement. Dossier ignoré par git (données personnelles).

### `notify_by(canaux)`
Choisit les canaux des `notify` suivants et des questions (`ask`, `confirm`) : voir § 7.

### `every(frequence)` et les déclencheurs `every_…`
Planification et déclenchement : voir § 8 et § 9.

### `manual(raison)`
Réserve le workflow aux lancements **à la main avec `--force`**, par exemple pendant ses essais. Avant
`start_workflow`, seul ou avec `every` / un déclencheur :
```lua
require "luaWork"
every_new_issue { "proprietaire/depot", author = "moi" }
manual "en test"                       -- à retirer quand le workflow est prêt
local issue = start_workflow "issues"
```
- Sans `--force` : arrêt aussitôt, sans rien écrire (`◷ issues : réservé aux lancements à la main avec --force
  (en test)`). Lancé par le planificateur : arrêt silencieux, même s'il y a un événement ou si c'est l'heure.
- `lua5.4 workflows/issues.lua --force` : exécuté, comme avec `--now` (l'heure d'`every` est ignorée ; un
  déclencheur est vérifié, et il faut toujours un événement). Une reprise demande aussi `--force`.

### `no_retry(raison)`
Après un échec, un workflow planifié ou déclenché est **réessayé depuis le début** (30 min plus tard, puis 1 h,
2 h…). Quand il a déjà publié quelque chose (push, PR, commentaire), un nouvel essai le referait. `no_retry`,
après `start_workflow`, marque ce point : à partir de là, un échec ne donne plus de nouvel essai.
```lua
push()
no_retry "branche poussée"          -- un échec plus loin (ex. notify) ne relance pas l'agent, la PR…
pull_request_ai { base = "main" }
comment_issue { reponse, issue = n }
no_retry "réponse publiée"          -- (déjà posé : sans effet ; utile sur un chemin sans push)
notify { title = "Fait" }
```
- Avec un déclencheur : l'événement est **mis de côté** aussitôt (`⚠ … mis de côté sans nouvel essai (no_retry :
  branche poussée)`, signalé par les canaux de `notify_by`), le curseur avance ; de même après un arrêt brutal
  (processus tué, erreur Lua), au passage suivant.
- Avec `every` : l'échec n'est pas compté, la prochaine exécution est à sa date normale.
- Le placer **après** l'action publiée : un `push` qui échoue n'a rien publié, un nouvel essai est sans risque.
- Le JSON d'exécution le note (`noRetry` : heure, nombre d'étapes avant, raison) ; une reprise à la main reste
  possible. `tableau.lua detail` l'affiche. Hors suivi (sans `start_workflow`) : erreur.

### `read_text(chemin)`
Fonction standard, pas un outil (ni étape, ni suivi) : le contenu d'un fichier, ou `nil` s'il n'existe pas. Pour
lire des fichiers internes au workflow sans les recopier dans le JSON d'exécution.
```lua
local etat = json.decode(read_text("etat.json") or "{}")
```

### `hash(texte)`
Fonction standard : l'empreinte d'un texte (FNV-1a 64 bits), 16 caractères hexadécimaux. Le même texte donne
toujours la même empreinte : pour nommer une branche, un fichier, ou reconnaître ce qui a déjà été traité. Elle
identifie, elle ne protège pas (pas une fonction cryptographique).
```lua
local cle = hash(erreur.classe .. "|" .. erreur.message)   --> "3f9c0a71b2e4d856"
```

### `tool`, `ok`, `fail`
Pour écrire un outil : voir § 12.

### Coûts des appels IA : `executions/couts.json`
Chaque appel `ai`, `classify`, `commit_ai`, `pull_request_ai` et `agent` (toute sa boucle = un appel) est compté dans
`couts.json`, à côté de `last_run.json` : cumul, puis mois par mois, par workflow et par modèle (`moteur/modèle`).
```json
{ "total": { "appels": 412, "jetons": 18400000, "cout_usd": 63.1 },
  "mois": { "2026-12": { "total": { … }, "workflows": { "support": { "appels": 30, "jetons": 2100000, "cout_usd": 9.2 } },
                         "modeles": { "claude/opus": { … } } } } }
```
`cout_usd` : moteur `claude`, le coût donné par Claude Code (avec un abonnement : l'équivalent au tarif de l'API,
pas une facture) ; moteur `api`, seulement si l'API le renvoie (OpenRouter). `sans_cout` : appels au coût inconnu.
Écrit sous un verrou court (plusieurs workflows en même temps) ; une erreur d'écriture n'arrête jamais le workflow.

### Options de lancement
Retirées de `arg` avant que le script ne les voie :
- `--now` : exécuter tout de suite, même si ce n'est pas l'heure (`every`) ou en dehors des moments de
  vérification d'un déclencheur ;
- `--auto` : utilisé par le planificateur ; arrêts silencieux, et un script sans `every` ni déclencheur ne
  s'exécute pas ;
- `--force` : exécuter un workflow réservé aux lancements à la main (`manual`) ; vaut aussi `--now`. Sans effet
  avec `--auto` : le planificateur ne force jamais rien ;
- `--verbose` : avec `--auto`, la raison d'un arrêt s'affiche quand même ; pour `start_all`, le détail de la
  passe (automatique dans un terminal).

---

## 6. Outils

Dans un workflow, tout chemin relatif passé à un outil part du **workdir** (§ 5).

### `read_file(chemin)`
Lit un fichier texte. `data` = son contenu (fins de ligne Windows ramenées à LF).
```lua
read_file "exemples/reunion.txt"
```

### `save(chemin)`
Écrit `data` dans un fichier. `data` transmis inchangé.
```lua
save("notes_" .. os.date("%Y-%m-%d") .. ".txt")
```

### `show([valeur])`
Affiche `data`, ou la valeur passée. `data` transmis inchangé. Refait lors d'une reprise (on revoit ce qu'on
valide).
```lua
show()
show(results.read_file)
```

### `set_data(valeur)`
Remplace `data` par une valeur calculée en Lua (texte, nombre, table).
```lua
set_data(previous.data:upper())
```

### `ai(consigne)` / `ai { … }`
Envoie `data` à l'IA avec une consigne. `data` = la réponse (texte).
```lua
ai "Résume ce texte en trois points."
ai { prompt = "Traduis en anglais.", data = texte, model = "openai/gpt-4o", context = false }
```
- `prompt` : la consigne ; `data` : le texte pour cet appel seulement ; `model` : autre modèle que `AI_MODEL` ;
  `context = false` : sans le fichier de contexte.
- Délai maximal : 10 min. Configuration : `AI_*`.

### `classify { texte, categories = … }`
Classe un texte dans une catégorie, par l'IA ; `data` = le nom de la catégorie choisie.
```lua
local action = classify { c.body, categories = {
  modification = "demande une modification du code",
  question = "pose une question",
  rien = "ni l'un ni l'autre" } }.data
if action == "rien" then end_workflow() return end
```
- `categories` : `{ nom = description }` ou une liste de noms (`{ "urgent", "normal" }`), au moins deux.
- Texte : le premier élément (ou `text`), sinon `data` du message précédent. La raison du choix est affichée.
- Réponse hors des catégories : redemandée une fois, puis échec. `context = false`, `model` : comme `ai`.

### `read_emails(depuis)` / `read_emails { … }`
Lit les emails d'une boîte IMAP **sans rien y changer** (les non lus restent non lus).
```lua
read_emails(7)                          -- les 7 derniers jours
read_emails(last_run or 7)              -- depuis la dernière exécution réussie
read_emails "2026-12-18T08:00:00Z"      -- depuis une date UTC
read_emails { since = 7, mailbox = "INBOX", unread = true, max = 100, text_max = 5000, mark_read = false }
read_emails { uids = { 812, 815 } }     -- ces emails-là (ceux signalés par every_new_email), tous : max ne
                                        -- s'applique que s'il est donné
read_emails { uids = uids, save_attachments = "~/journaux", gunzip = true }   -- pièces jointes enregistrées
```
- `save_attachments` : dossier où enregistrer les pièces jointes (créé au besoin ; un fichier du même nom est
  remplacé ; nom réduit à un nom de fichier simple). L'email est alors lu en entier (64 Mo au plus) ; chaque email
  a `saved`, la liste des chemins enregistrés. `gunzip = true` : une pièce `.gz` est décompressée, sans
  l'extension (gzip, Linux).
- `unread` : seulement les non lus ; `max` : nombre maximal (les plus récents, 100 par défaut) ;
  `text_max` : longueur maximale du texte ; `mark_read = true` : les laisser marqués lus.
- `data` : liste du plus ancien au plus récent, chaque email
  `{ uid, date, from, to, cc, subject, text, attachments, saved, unread, truncated }`.
- Décodage MIME complet (encodages, multipart, HTML converti en texte, pièces jointes listées par nom).

### `send_email(destinataires)` / `send_email { … }`
Envoie `data` par email (SMTP). `data` = compte rendu d'envoi.
```lua
send_email "a@exemple.fr, b@exemple.fr"
send_email { to = "a@exemple.fr", subject = "Notes de réunion" }
```
Sujet par défaut : première ligne de `data`. Sans `SMTP_SERVEUR`/`SMTP_USER`/`SMTP_MDP`, le mail est seulement
écrit dans `brouillon.eml`.

### `notify(titre)` / `notify { … }`
Envoie une notification (titre + `data`) sur les canaux choisis par `notify_by`. `data` transmis inchangé.
```lua
notify "Résumé des emails"
notify { title = "Alerte", data = "Disque plein", channels = "slack" }
```

### `ask(question)` / `ask { … }`
Pose une question à un humain, **attend la réponse et la renvoie** (texte), suivie du message de l'étape.
`data` transmis inchangé.
```lua
if ask "Envoyer le résumé à l'équipe ?" == "oui" then send_email "equipe@exemple.fr" end
local choix = ask { "Que faire ?", options = { "Envoyer", "Archiver", "Rien" } }
local objet = ask { "Objet de l'email ?", free_text = true }
```
- Oui / non par défaut (`o`, `n`, `yes`, `no` acceptés) ; un choix est renvoyé tel qu'écrit dans `options`.
- `options` : liste de choix ; `free_text = true` : réponse écrite ; `wait = "30 min"` : attente sur Telegram
  (1 h par défaut, 24 h au plus) ; `default` : réponse retenue si personne ne répond ; `channels` : canal pour
  cet appel.
- En reprise, une question déjà répondue n'est pas reposée.

### `confirm(question)` / `confirm { … }`
Oui ou non, comme `ask`. « oui » : `data` transmis ; sinon `error` « annulé par l'utilisateur » (en mode suivi,
le workflow s'arrête là).
```lua
confirm "Envoyer ces notes ?"
confirm { "Envoyer ces notes ?", wait = "2 h", default = "non" }
```

### `fetch_remote { … }`
Rapatrie des fichiers d'un serveur par **rsync sur ssh** (ex. les journaux de la production) :
```lua
fetch_remote { "prod:app/storage/logs/", pattern = "laravel-*.log", to = "~/logs/prod", skip_today = true }
```
- Source : `"hôte:dossier/"`, l'hôte étant un alias de `~/.ssh/config` (ou `utilisateur@serveur`) ; un dossier local
  est accepté aussi. Seuls les fichiers du dossier comptent (pas les sous-dossiers) ; `pattern` : `*` et `?`.
- **Clé SSH seulement** (`BatchMode=yes` : jamais de mot de passe demandé) ; la clé du serveur est vérifiée par
  `~/.ssh/known_hosts`. Mise en place : `ssh-keygen -t ed25519 -f ~/.ssh/prod_logs -N ""`, `ssh-copy-id -i
  ~/.ssh/prod_logs.pub prod`, et dans `~/.ssh/config` : `Host prod` / `HostName …` / `User …` /
  `IdentityFile ~/.ssh/prod_logs` / `IdentitiesOnly yes`.
- Dates gardées (`rsync -t`) : seuls les fichiers nouveaux ou modifiés sont transférés ; chacun est écrit sous un
  nom caché puis renommé (`every_new_file` ne le voit jamais à moitié copié). Droits `600` (données personnelles).
- `skip_today = true` : les fichiers modifiés aujourd'hui sont laissés (journal du jour incomplet, copié le
  lendemain). `to` : créé au besoin. `RSYNC` (`.env`) : chemin de rsync.
- `data = { copied, skipped, listed, to }` : noms copiés, noms laissés, nombre de fichiers vus, dossier local.

### `run(commande)` / `run { … }`
Lance une commande ou un script et récupère sa sortie : `data` = sortie standard et erreurs (texte).
```lua
run "./scripts/sauvegarde.sh"
run "df -h /"
run { "python3 analyse.py", args = { fichier }, dir = "scripts" }
run { "grep -c ERREUR app.log", ok_codes = { 0, 1 } }    -- grep rend 1 s'il ne trouve rien
set_data(texte)
run { "wc -w", stdin = true }                            -- data envoyé sur l'entrée standard
```
- `command` (ou le premier élément) : ligne de commande passée telle quelle au shell (sh ; Windows : `cmd.exe`),
  depuis le workdir (sans `start_workflow` : le dossier où le script est lancé).
- `args` : arguments ajoutés à la commande, **chacun protégé** (espaces, guillemets…). À utiliser pour toute
  valeur venue d'ailleurs (sujet d'email, nom de fichier, réponse de l'IA) : ne jamais la coller dans `command`.
- `dir` : dossier où lancer la commande ; `stdin = true` : `data` envoyé sur l'entrée standard (texte, ou JSON
  pour une table). Sans `stdin`, l'entrée est vide : un script qui attend une saisie ne bloque pas le workflow.
- `ok_codes` : codes de sortie acceptés (`{ 0 }` par défaut). Un autre code est une erreur qui cite le code et
  les 10 dernières lignes de la sortie ; en mode suivi, le workflow s'arrête.
- Fins de ligne CRLF ramenées à LF, retours à la ligne finaux ôtés. En reprise, une commande réussie n'est pas
  relancée : sa sortie est réutilisée.
- Pas de délai maximal : une commande qui ne se termine pas bloque le workflow (le verrou évite qu'il soit relancé
  par-dessus), sauf dans le bac à sable.
- `isolated = "lecture"` (ou `true`), `"jetable"`, `"ecriture"` : commande lancée **dans le bac à sable** (Linux,
  bubblewrap). Elle ne voit que `dir` (monté en `/projet`, dossier courant), sans réseau, sans dossier personnel
  ni variables d'environnement ; `.env*`, `*.pem`, `*.key`, les clés SSH et `.git` y sont masqués.
  ```lua
  run { "php -l app/Models/User.php", isolated = true, dir = "/chemin/app" }
  run { "./vendor/bin/psalm", isolated = "jetable", dir = app, exclude = { "*.log", "backups/" },
        ro = { ["/projet/vendor"] = cache_vendor }, timeout = 120 }
  ```
  - `lecture` : rien n'est modifiable ; `jetable` : les modifications sont jetées à la fin ; `ecriture` : elles
    restent, dans `dir` seulement.
  - `exclude` : motifs masqués en plus (`*.log` : tout fichier `.log` ; `backups/` : tout dossier `backups` ;
    `a/b*` : chemin depuis `dir`) ; `ro` : dossiers ajoutés en lecture seule ; `timeout` : 60 s par défaut.
  - Limites : sortie lue jusqu'à 100 000 octets, mémoire 2 Go, 256 processus, `/tmp` de 256 Mo ; aucun processus
    ne survit à la commande.
  - Sans bubblewrap utilisable (ou sous Windows) : erreur, la commande **n'est pas lancée**.

### `git { … }`
Lance une commande git ; `data` = sa sortie. Chaque argument est protégé.
```lua
git { "fetch", "origin", dir = depot }
git { "worktree", "add", "-b", "agent/fix-12", "/tmp/fix-12", "origin/beta", dir = depot }
git { "commit", "-am", "fix: corrige la recherche BSDA", dir = "/tmp/fix-12" }
git { "push", "-u", "origin", "agent/fix-12", dir = "/tmp/fix-12" }
git "status --short"                     -- forme texte : découpée aux espaces
```
- Commits signés `GIT_AUTEUR` (`.env`, défaut `luaWork agent <agent@luawork.invalid>`), sans toucher à ta
  configuration git. « Rien à valider » donne une erreur claire.
- **Push protégé** : seulement vers une branche de `GIT_PUSH_BRANCHES` (défaut `agent/*`), nommée explicitement ;
  refusés : `--force`, `-f`, `--force-with-lease`, `--delete`, `-d`, `--mirror`, `--all`, `--tags`, `--prune`,
  `+branche`, `source:cible`.

### `pull_request { … }`
Ouvre une pull request GitHub avec `gh` (connecté à ton compte) ; `data` = son adresse.
```lua
pull_request { title = "fix: …", body = rapport, base = "beta", head = "agent/fix-12", dir = depot }
```
- Brouillon par défaut (`draft = false` pour une PR prête) ; `body` : `data` s'il est absent, passé par un
  fichier temporaire.
- Une PR déjà ouverte pour `head` n'est pas dupliquée : son adresse est renvoyée. `GH` dans `.env` : chemin de
  `gh` s'il n'est pas dans le `PATH`.

### `agent { … }`
Confie une tâche à l'IA, qui la mène **en lançant elle-même des commandes dans le bac à sable** (comme
`run { isolated = … }`), puis répond. Linux seulement (bubblewrap).
```lua
agent { "Explique comment fonctionne la reprise d'un workflow.", dir = "/home/moi/projets/luawork" }
agent { "Trouve la cause de cette erreur et corrige-la.\n\n" .. trace, dir = worktree, mode = "ecriture",
        format = "json", max_steps = 30, ro = { ["/prod"] = code_prod }, exclude = { "*.log" } }
print(previous.data.answer)
```
- À chaque tour, le modèle répond par **un** bloc ```` ```bash ````, exécuté dans le bac à sable ; il reçoit le
  code et la sortie (coupée au-delà de 10 000 caractères). Un message sans bloc est sa réponse finale.
- `dir` : dossier de travail, vu en `/projet` (défaut : le workdir) ; `mode` : `lecture` (défaut), `jetable`,
  `ecriture` : l'agent ne modifie rien sans `mode = "ecriture"` ; `ro`, `exclude`, `timeout` : comme `run` isolé.
- `files = { chemins }` : fichiers ou dossiers fournis **en lecture seule**, chacun vu en `/donnees/<son nom>`
  (`files = { "/var/log/app" }` → `/donnees/app`).
- `diff = "origin/beta"` (une branche, une étiquette ou un commit) : les commits de `base..HEAD` et le diff
  `base...HEAD` du dossier de travail sont calculés **avant** l'agent et lui sont fournis en
  `/donnees/changements.diff` (effacé après). C'est ainsi qu'un agent de **revue** voit les changements, avec les
  deux moteurs : il n'a pas `.git` dans le bac à sable, ni de règle git avec `claude`. Le diff commence par la
  liste des fichiers touchés (`--stat`) ; au-delà de 400 Ko (une grosse mise en production), il est coupé, et
  l'agent lit les fichiers restants lui-même.
- **Compte rendu** : en mode `ecriture` (sauf `format = "json"`), la réponse finale est un JSON
  `{ summary, changes = { { title, description, files } } }` ; `data.answer` = le résumé, `data.changes` = la
  liste des changements, que `commit_ai` transforme en un commit chacun.
- `max_steps` (20) ; `max_tokens` (facultatif) ; `format = "json"` : réponse finale en objet JSON (redemandée
  une fois) ; `model` (sinon `AGENT_MODEL`, sinon `AI_MODEL`) ; `context = false` : sans le contexte du workflow ;
  `data` : texte joint à la tâche.
- `transcript = "chemin.json"` : la conversation complète est écrite, pour relire le travail de l'agent.
- `data` produit : `{ answer, steps = { { command, code, output } }, turns, tokens, model }`. Une ligne
  `  · commande` s'affiche pour chaque commande.
- Tout ce que l'agent lit part chez le fournisseur du modèle : exclus ce qui est sensible (`exclude`), ou
  utilise un modèle local. L'agent n'a ni réseau, ni clés, ni `.git` : c'est le workflow qui fait le git.
- **Moteur `claude`** (`AI_ENGINE` ou `AGENT_ENGINE=claude`, ou `engine = "claude"`) : Claude Code
  (`claude -p`) fait tout le travail, avec ton abonnement Claude, dans le dossier `dir` lui-même (pas de bac à
  sable bwrap). Ses droits sont réduits :
  - lire et chercher (`Read`, `Grep`, `Glob`) dans `dir` et les `files` (dans la consigne, `/donnees/<nom>` et
    `/projet` lui sont traduits en vrais chemins) ; jamais les `.env*` ;
  - modifier (`Edit`, `Write`) seulement en mode `ecriture`, seulement dans `dir`, ni `.git` ni les `files` ;
  - une seule commande shell : `php -l` (`allow = { "Bash(composer validate:*)" }` en ajoute) ; ni réseau, ni
    serveur MCP, ni tes réglages ou ton `CLAUDE.md`. Ce qui n'est pas permis lui est refusé, sans question.
  - **pas de règle git dans `allow`** (refusée) : `Bash(git diff:*)` laisserait passer `git diff --output=<fichier>`,
    qui écrit n'importe où, même en lecture. Claude Code permet déjà git en lecture, en contrôlant ses options ;
    pour une revue, `diff = "origin/<base>"`.
  - `max_steps` → tours de Claude (30 par défaut) ; `max_duration` : durée maximale en secondes (1800) ; mode
    `jetable` impossible ; compte rendu garanti par un schéma JSON. `data` a en plus `cost` (indicatif : avec
    l'abonnement, c'est ton quota qui est consommé).

### `new_branch { … }`
Prépare la branche de travail dans le workdir **cloné** (`workdir { clone = … }`), sinon erreur.
```lua
new_branch { "agent/erreurs-php", from = "beta" }
```
- `git fetch --prune` (une branche supprimée sur GitHub l'est aussi dans le clone), puis le clone est **remis au propre** (`reset --hard`, `clean -fd`), puis la branche :

  | Sur `origin` | Ce que fait `new_branch` |
  |---|---|
  | absente | créée depuis `origin/<from>` |
  | tous ses commits déjà dans `origin/<from>` (PR mergée, branche pas supprimée) | **repart de `origin/<from>`** : jamais d'une vieille base, source de conflits ; le push est une avance rapide |
  | des commits à elle, une PR ouverte | reprise là où elle en est (ex. une issue qui continue) |
  | des commits à elle, aucune PR ouverte (fermée, mergée en squash…) | reprise, et `origin/<from>` y est **fusionnée** ; en conflit : échec, rien n'est poussé (supprimer la branche sur GitHub, puis relancer) |

  Les PR ouvertes sont demandées à `gh` ; s'il est indisponible, la branche est reprise telle quelle (avertissement).
- Elle doit pouvoir être poussée (`GIT_PUSH_BRANCHES`, défaut `agent/*`). Elle devient celle de `commit_ai`,
  `push` et `pull_request_ai`. `data = { branch, from, created, commit, restarted, updated, saved }` (`restarted` :
  repartie de `origin/<from>` ; `updated` : `origin/<from>` fusionnée).
- Des **commits locaux jamais poussés** sur la branche (ex. un workflow qui ne publie pas) ne sont pas perdus : ils
  sont gardés dans une branche `sauvegarde/<branche>-<date>` (jamais poussée), signalée, et `data.saved` la nomme.
- Ne change rien au mode de l'agent : on peut créer la branche, puis analyser sans rien modifier.

### `commit_ai(compte_rendu)` / `commit_ai { … }`
Valide les modifications du workdir, avec des messages de commit écrits par l'IA d'après le diff.
```lua
local r = agent { consigne, mode = "ecriture" }
commit_ai(r)                                   -- un commit par changement du compte rendu
commit_ai()                                    -- un seul commit avec tout
commit_ai { r, context = "commits.md", stop = false }
```
- Avec le compte rendu d'un agent : **un commit par changement**, avec ses fichiers. Deux changements qui
  touchent un même fichier n'en font qu'un ; un fichier modifié qu'aucun changement ne cite part dans un dernier
  commit, signalé. Un fichier **renommé** (avec ou sans `git mv`) est validé sous ses deux noms dans le même commit.
- Le message suit le **contexte du commit** : `context/_commit.md`, commun à tous les workflows, créé avec des
  consignes par défaut s'il manque (Conventional Commits, en français, moins de 64 caractères, sans signature),
  puis `context/<nom>.commit.md` s'il existe. `context = "x.md"` : un autre fichier à la place ; `false` : aucun.
- Refus, rien n'est validé : fichier sensible modifié (`.env`, clé, certificat…) ou fichier de plus de 1 Mo.
- **Rien à valider** : le workflow s'arrête là, réussi (`stop = false` pour continuer).
- `data = { commits = { { commit, title, files } }, branch, unlisted }`.

### `push()`
Pousse la branche de `new_branch` (sinon la branche courante) vers `origin`, jamais en force, avec les mêmes
garde-fous que `git push` (`GIT_PUSH_BRANCHES`). `data = { branch, remote, commit }`.

### `pull_request_ai { … }`
Ouvre ou met à jour la pull request de la branche, titre et description écrits par l'IA d'après ses commits.
```lua
local pr = pull_request_ai { base = "beta" }
notify { title = "PR prête", data = pr.data.url }
```
- Contexte : `context/_pr.md`, commun à tous les workflows, créé avec des consignes par défaut (sections Résumé,
  Changements, Comment tester), puis `context/<nom>.pr.md` s'il existe.
- **PR déjà ouverte** pour la branche : titre et description réécrits pour couvrir toute la branche ; sinon
  nouvelle PR, en brouillon (`draft = false` : prête à relire). La branche doit avoir été poussée.
- `base` : défaut le `from` de `new_branch` ; `head` : la branche de `new_branch`. `data = { url, title, created }`.
  `url` est toujours là : si gh ne l'affiche pas, elle est redemandée (`gh pr list`), sinon l'étape échoue
  (relancer le workflow retrouve la PR).
- `about = "…"` : le but de la branche (ex. le texte de l'issue traitée), donné à l'IA avec les commits ;
  `footer = "Issue #42"` : ajouté tel quel à la fin de la description (GitHub relie alors la PR à l'issue).

### `comment_pr(…)`
Ajoute un commentaire à une pull request, par exemple la revue d'un second agent.
```lua
local revue = agent { "Fais la revue de sécurité de la PR…", diff = "origin/beta" }
comment_pr { revue, title = "## Revue de sécurité (automatique)" }   -- la réponse de l'agent (data.answer)
comment_pr { "Texte libre", pr = 263 }                              -- pr : numéro ou adresse
```
- PR par défaut : celle de `pull_request_ai`, sinon la PR ouverte de la branche de `new_branch` (`gh pr view`).
- Signature en première ligne : icône et nom (`LUAWORK_ICONE`, `LUAWORK_NOM` ; défaut `🤖 **luaWork**`), le
  workflow, et `by` s'il est donné : ``🤖 **luaWork** · `erreurs_app` · revue de sécurité``. Même signature
  en tête des descriptions de `pull_request_ai`. Une marque invisible (`<!-- luawork -->`) suit chaque commentaire.
- Texte : une chaîne, ou le message d'un outil (`data.answer` d'un agent). Commentaire vide : erreur ; au-delà
  de 60 000 caractères, il est coupé. `data = { pr, url }` (`url` : adresse du commentaire).

### `comment_issue { … }`
Le même que `comment_pr`, sur une issue (`gh issue comment`) : même signature, même marque, même découpe.
```lua
comment_issue { reponse, issue = 42, by = "réponse à alice" }   -- issue : numéro ou adresse, obligatoire
comment_issue { "Texte", issue = 42, repo = "o/depot" }         -- repo : sans clone du dépôt dans le workdir
```
`data = { issue, url }`. `repo` existe aussi pour `comment_pr`.

### `read_issue(issue)`
Une issue et toute sa conversation, par exemple pour qu'un agent réponde au dernier commentaire.
```lua
local fil = read_issue(i).data.text        -- i : l'entrée de every_new_issue ou every_issue_comment
read_issue(42)                             -- dépôt cloné dans le workdir
read_issue { 42, repo = "o/depot" }        -- sans clone
```
`data = { issue, url, title, author, state, labels, body, created_at, comments, text }` ; chaque commentaire
`{ author, body, created_at, url, luawork }` (`luawork` : posté par un workflow). `text` : le fil en Markdown,
réponses de luaWork marquées « réponse automatique de l'agent », sans signature ni marque.

### `checkout_pr(pr)`
Place le workdir **cloné** sur le code d'une pull request, pour la relire.
```lua
checkout_pr(pr)          -- l'entrée de every_new_pr
checkout_pr(263)         -- un numéro
```
- `git fetch` de la PR (`pull/<n>/head` : marche aussi pour une PR venue d'un fork), clone remis au propre, HEAD
  détachée sur son dernier commit. Rien n'est poussé (pour modifier : `new_branch`).
- La PR devient celle de `comment_pr`. `data = { pr, commit, base, ref }`.

### `extract_actions()`
Garde les lignes de `data` qui contiennent le mot « action ». `data` = liste de lignes.

### `format_list(titre)`
Met une liste (`data`) en forme Markdown sous un titre.
```lua
extract_actions()
format_list "Actions"
save "actions.md"
```

---

## 7. Notifications et questions

### `notify_by`
```lua
notify_by "telegram"
notify_by "telegram, slack"
notify_by { "telegram", "email" }
```
- Vaut pour tous les `notify` qui suivent. **Sans `notify_by` : la console** (notification affichée encadrée).
- Chaque canal est vérifié aussitôt (nom connu, clés présentes dans `.env`) : sinon erreur avant tout travail.

| Canal | Configuration | Envoi |
|---|---|---|
| `console` | — | affichage encadré |
| `telegram` | `TELEGRAM_TOKEN`, `TELEGRAM_CHAT_ID` | message du bot (découpé au-delà de 4 096 caractères) |
| `slack` | `SLACK_WEBHOOK` | webhook entrant |
| `email` | `NOTIF_EMAIL` + `SMTP_*` | email texte, sujet = titre |

### Questions
`ask` et `confirm` passent par le **premier** canal choisi qui sait poser une question : `console` ou
`telegram` (boutons sous le message). Lancé par le planificateur (`--auto`), personne n'est au clavier : la
console est sautée. Avec `notify_by "console, telegram"`, la question est donc posée dans la console quand on
lance le workflow soi-même, et sur Telegram quand il tourne tout seul.

---

## 8. Planification : `every`

```lua
require "luaWork"
every "Monday 08:00"
start_workflow "rapport_hebdo"
```
Placé **avant** `start_workflow` : le workflow ne s'exécute que si son heure est venue ; sinon le script
s'arrête sans rien écrire.

| Fréquence | Prochaine exécution |
|---|---|
| `"1 day"`, `"7 days"`, `"2 weeks"`, `"1 month"`, `"3 months"` | N jours, semaines ou mois après le dernier essai |
| `"Monday"` … `"Sunday"` (ou `"Mon"` … `"Sun"`) | chaque semaine ce jour-là |
| `"12:15"` | chaque jour à cette heure |
| `"Monday 08:00"`, `"1 day 12:15"`, `"1 month 09:00"` | jour ou intervalle, puis heure |

- Pas de fréquence en minutes ou en heures (utiliser un déclencheur).
- Exécution manquée (ordinateur éteint) : rattrapée au lancement suivant, une fois.
- Échec : nouvel essai 30 min plus tard, puis 1 h, 2 h, 4 h…
- Lancé à la main hors de son heure : affiche la prochaine exécution ; `--now` force l'exécution.

---

## 9. Déclencheurs

Un déclencheur lance le workflow **quand un événement s'est produit**. Comme `every`, il se place avant
`start_workflow`, qui **renvoie ce qui a déclenché**. S'il ne s'est rien passé, le script s'arrête aussitôt.

```lua
require "luaWork"
every_new_file { "~/Notes", pattern = "*.txt" }
notify_by "telegram"
local fichier = start_workflow "notes"   -- s'arrête ici s'il n'y a pas de nouveau fichier

read_file(fichier)
ai "Extrais de ces notes la liste des actions : qui, quoi, pour quand."
notify("Actions : " .. fichier)

end_workflow()                            -- le fichier est noté comme traité
```

| Déclencheur | Événement | Valeur renvoyée par `start_workflow` |
|---|---|---|
| `every_new_file "dossier"` | un fichier est apparu | son chemin |
| `every_file_update "fichier"` | le fichier (ou un fichier du dossier) a changé | son chemin |
| `every_new_email()` | des emails sont arrivés | la liste de leurs UID |
| `every_telegram_command "/cmd"` | la commande a été envoyée au bot | le texte qui suit la commande |
| `every_new_line "journal"` | de nouvelles lignes ont été écrites | ces lignes (texte) |
| `every_success_of "workflow"` | l'autre workflow vient de réussir | sa donnée finale |
| `every_condition(fonction)` | la fonction renvoie une nouvelle valeur | cette valeur |
| `every_pr_comment "o/depot"` | un commentaire a été posté sur une pull request | `{ pr, url, author, body, head, base, state, title, … }` |
| `every_open_pr_comment "o/depot"` | le même, sur une PR encore ouverte | idem |
| `every_new_issue "o/depot"` | une issue a été ouverte | `{ issue, url, author, title, body, labels, created_at }` |
| `every_new_pr "o/depot"` | une PR est prête à relire | `{ pr, url, author, title, body, base, head, labels, draft, created_at }` |
| `every_issue_comment "o/depot"` | un commentaire a été posté sur une issue | `{ issue, url, author, body, state, title, labels, issue_author, … }` |
| `every_dependabot_alert "o/depot"` | de nouvelles alertes de sécurité sur un paquet | `{ package, manifest, severity, slug, numbers, patched, text, alerts, … }` |

### Règles communes
- **Plusieurs déclencheurs = l'un OU l'autre** (voir plus bas), combinables avec `every` (au plus une
  exécution par période).
- **Première activation** : ce qui existe déjà sert de référence, sans exécution (sauf `existing = true`).
- **Rien n'est perdu** : l'événement n'est noté comme traité qu'à `end_workflow()`. Après un échec, il revient
  30 min plus tard, puis 1 h, 2 h, 4 h ; au 5ᵉ échec, il est mis de côté et signalé. Les autres événements
  n'attendent pas.
- **Un événement par exécution**, le plus ancien d'abord (sauf emails et lignes : par lots).
- **Vérification impossible** (dossier absent, serveur arrêté…) : rien ne s'exécute ; signalé après une heure,
  puis au retour.
- Les signalements partent par les canaux de `notify_by`, sinon dans la console.
- Un workflow planifié ou déclenché ne tourne **jamais deux fois en même temps** (verrou
  `workflows/executions/<nom>.lock`).
- Chemins : `~` = dossier personnel ; un chemin relatif part de la racine du projet.

### Options communes

| Option | Effet |
|---|---|
| `check = "15 min"` | intervalle entre deux vérifications (par défaut : à chaque lancement) |
| `hours = "08:00-20:00"` | vérifier seulement dans cette plage (peut passer minuit : `"22:00-06:00"`) |
| `days = "Mon-Fri"` | jours de vérification (`"Sat-Sun"`, `"Mon,Wed,Fri"`) |
| `at_most = "2 h"` | au plus une exécution par durée |
| `when = function(e) … end` | condition sur l'événement (son entrée) : refusé (`false`/`nil`), il est passé sans exécution |

`--now` ignore ces options (et `every`, et l'attente après un échec), mais pas l'absence d'événement.

`when` sert de **ET** : l'événement ET une condition. Une erreur dans la fonction laisse l'événement en attente
(affichée), sans le passer.
```lua
every_issue_comment { "o/depot", when = function(c) return c.state == "OPEN" and not c.body:find("^/ignore") end }
```

### Plusieurs déclencheurs (OR)
```lua
every_new_issue     { "o/depot", author = "client" }
every_issue_comment { "o/depot", author = "client" }
local e, quel = start_workflow "support"   -- quel : "every_new_issue" ou "every_issue_comment"
```
- Un événement par exécution, d'un déclencheur ou de l'autre, dans l'ordre des déclarations. Chacun garde son
  curseur, ses filtres et ses options `days`, `hours`, `check`, `when` ; `at_most` vaut pour le workflow (le plus
  court).
- Ajouter, retirer ou modifier un déclencheur : nouvelle première activation pour tous.
- Entrée imposée en argument du script : celle du seul déclencheur qui en accepte une (sinon : aucune).

### `every_new_file`
```lua
every_new_file "~/Scans"
every_new_file { "~/Scans", pattern = { "*.pdf", "*.jpg" }, recursive = true }
every_new_file { "~/Entrée", move_to = "Traités", failed_to = "Erreurs" }
```
- `pattern` : motif(s) avec `*` et `?`, majuscules indifférentes ; `recursive` : sous-dossiers compris.
- Ignorés : fichiers cachés, temporaires (`*.part`, `*.tmp`, `~$*`…) et en cours d'écriture (modifiés il y a
  moins d'une minute).
- `move_to` : après une réussite, le fichier part dans ce sous-dossier (` (2)` ajouté si le nom existe) ; un
  fichier mis de côté part dans `failed_to` (`Erreurs` par défaut). Avec `move_to`, les fichiers déjà présents
  sont traités. À réserver à un dossier dédié.
- Un fichier renommé est un nouveau fichier.
- **Fichier imposé** : `lua5.4 workflows/scans.lua ~/autre/facture.pdf` exécute le workflow tout de suite avec
  ce fichier pour entrée (chemin absolu), à la place du prochain nouveau fichier : pratique pour rejouer un fichier
  ou en tester un. Le suivi du dossier n'est pas touché (le fichier n'est ni noté comme traité, ni déplacé).

### `every_file_update`
```lua
every_file_update "~/notes/todo.md"
every_file_update { "~/notes", pattern = "*.md" }
every_file_update { "~/export.csv", content = true }
```
Changement de date ou de taille (avec `content = true` : du contenu), stable depuis une minute. Un fichier
supprimé ne déclenche rien ; recréé, il compte comme modifié.

### `every_new_email`
```lua
every_new_email()
every_new_email { from = "chef@exemple.fr", subject = "facture", mailbox = "INBOX" }

local uids = start_workflow "emails_chef"
read_emails { uids = uids }
```
Détection par `STATUS` IMAP : aucun email n'est lu tant qu'il n'y a rien de nouveau. `from` et `subject`
filtrent (texte contenu, majuscules indifférentes). Tous les nouveaux emails arrivent dans la même exécution.

**Un email précis**, déjà reçu : son UID, ou `dernier` (le plus récent qui passe `from` et `subject`), en argument
du script ; il est traité tout de suite, sans toucher au curseur (avec `manual` : ajouter `--force`).
```sh
lua5.4 workflows/emails_chef.lua dernier
lua5.4 workflows/emails_chef.lua 812
```

### `every_telegram_command`
```lua
every_telegram_command "/resume"
every_telegram_command { "/resume", max_age = "1 h" }

local texte = start_workflow "resume_emails"   -- "/resume 3" → "3", "/resume" → ""
```
- Seul le chat `TELEGRAM_CHAT_ID` compte ; `/resume@NomDuBot` est accepté.
- Le bot répond `▶ <nom> lancé`, modifié à la fin en `✅ <nom> terminé (12 s)` ou `✗ <nom> : <erreur>`.
- Une commande en échec n'est pas retentée (il suffit de la renvoyer) ; une commande plus vieille que
  `max_age` (1 h) est ignorée avec une réponse.
- Les messages ne sont pas consommés : le bot reste partageable avec d'autres programmes.

### `every_pr_comment`
```lua
every_pr_comment "proprietaire/depot"                       -- toutes les PR du dépôt
every_pr_comment { "proprietaire/depot", pr = 263, contains = "@agent", author = "alice" }
every_open_pr_comment { "proprietaire/depot", head = "agent/*" }   -- PR ouvertes des branches agent/*

local c = start_workflow "reponse_pr"   -- c.pr, c.author, c.body, c.url, c.head, c.base, c.state, c.title
```
- Compte : un commentaire de la conversation d'une PR (pas les issues, ni les commentaires de ligne d'une revue de
  code). Les commentaires postés par `comment_pr` sont ignorés : une revue postée par un workflow ne le relance pas.
- `pr` : une seule PR ; `contains` : texte cherché (majuscules indifférentes) ; `author` : un compte ou une liste ;
  `head` : motif de la branche de la PR (`"agent/*"`). `every_open_pr_comment` : seulement les PR ouvertes. Un
  commentaire écarté par `head` ou par l'état de la PR ne lance rien.
- Première activation : les commentaires existants servent de référence. Un commentaire par exécution, le plus
  ancien d'abord ; en échec, retenté 3 fois au plus. Avec `gh`, connecté à un compte qui voit le dépôt.

### `every_new_issue`
```lua
every_new_issue "proprietaire/depot"                          -- toute nouvelle issue
every_new_issue { "proprietaire/depot", label = "agent" }     -- seulement avec ce label
every_new_issue { "o/depot", author = { "alice", "bob" }, contains = "@agent" }

local i = start_workflow "issue"   -- i.issue, i.title, i.body, i.author, i.url, i.labels
```
- Compte : une issue ouverte (pas une PR) créée après la première activation ; déjà fermée au moment de la
  vérification : passée. `label` : au moins un de ces labels ; `author` : un compte ou une liste ; `contains` :
  texte cherché dans le titre ou le corps (majuscules indifférentes).
- Une par exécution, la plus ancienne d'abord ; en échec, retentée 3 fois au plus. Lit les 100 dernières issues
  et PR à chaque vérification. Avec `gh`.
- **Une issue précise**, déjà ouverte ou à traiter de nouveau : son numéro (ou son adresse) en argument du script ;
  traitée tout de suite, sans filtre, curseur intact (avec `manual` : ajouter `--force`). Une PR ou une issue
  fermée : erreur.
- Exemples : `exemples/issue.lua` ; `exemples/support.lua` (avec `every_issue_comment`).

### `every_issue_comment`
```lua
every_issue_comment "o/depot"                                       -- toutes les issues du dépôt
every_issue_comment { "o/depot", issue = 42 }                       -- une issue
every_issue_comment { "o/depot", author = "alice", label = "bug", contains = "@agent" }

local c = start_workflow "suite_issue"   -- c.issue, c.author, c.body, c.state, c.title, c.labels, c.issue_author
read_issue(c)                            -- le fil complet, pour l'agent
```
- Le pendant de `every_pr_comment` pour les issues : les commentaires postés par `comment_issue` sont ignorés (la
  réponse d'un workflow ne le relance pas). Issue ouverte ou fermée : `state` (`OPEN`, `CLOSED`), à filtrer avec
  `when`. `label` : l'issue porte au moins un de ces labels.
- Un commentaire par exécution, le plus ancien d'abord ; en échec, retenté 3 fois au plus. Avec `gh`.

### `every_new_pr`
Pour une revue de code automatique de chaque nouvelle pull request.
```lua
every_new_pr "o/depot"                                          -- toute nouvelle PR prête à relire
every_new_pr { "o/depot", base = "beta", author = { "alice", "bob" } }
every_new_pr { "o/depot", head = "feature/*", label = "revue", contains = "api" }
every_new_pr { "o/depot", draft = true }                        -- les brouillons aussi, dès leur ouverture

local pr = start_workflow "revue_pr"
checkout_pr(pr)                                                 -- le code de la PR dans le clone
local revue = agent { "Fais la revue de code…", diff = "origin/" .. pr.base }
comment_pr { revue, title = "## Revue de code" }                -- sur cette PR
```
- Compte : une PR ouverte créée après la première activation. Un **brouillon** compte quand il est marqué prêt à
  relire (`draft = true` : dès son ouverture). Les PR ouvertes par les workflows (`pull_request_ai`, marque
  `<!-- luawork -->`) ne comptent pas : pas de revue en boucle.
- `base`, `head` : motifs de branche (`*`, `?`) ; `author`, `label` : un nom ou une liste ; `contains` : texte
  cherché dans le titre ou la description.
- Une par exécution, la plus ancienne d'abord ; en échec, retentée 3 fois au plus. Lit les 100 dernières PR
  ouvertes à chaque vérification. Avec `gh`.
- **Une PR précise**, déjà ouverte ou à relire de nouveau : son numéro (ou son adresse) en argument du script,
  `lua5.4 workflows/revue.lua 265` : relue aussitôt, sans filtre, sans toucher au curseur.
- Exemple : `exemples/revue_pr.lua` ; avec `base = "main"`, il relit les PR de mise en production (sécurité,
  migrations, configuration, régressions, « à faire au déploiement »).

### `every_dependabot_alert`
Pour faire corriger les vulnérabilités signalées par Dependabot par un agent.
```lua
every_dependabot_alert "o/depot"                                -- toute nouvelle alerte ouverte
every_dependabot_alert { "o/depot", severity = "high" }         -- gravité minimale : low, medium, high, critical
every_dependabot_alert { "o/depot", scope = "runtime", ecosystem = "npm", ignore = { "resources/theme/" },
                         check = "1 h" }

local a = start_workflow "dependabot"
new_branch { "agent/dependabot-" .. a.slug, from = "develop" }
local travail = agent { "Corrige ces vulnérabilités :\n\n" .. a.text, mode = "ecriture" }
```
- **Un événement par paquet et par fichier de dépendances** : les nouvelles alertes d'un même paquet dans un même
  fichier (souvent plusieurs, qu'une seule montée de version ferme) arrivent ensemble.
- Entrée : `{ repo, ecosystem, package, manifest, scope, relationship, severity` (la plus grave)`, slug` (pour un
  nom de branche : `node-forge`, `tinymce-theme` hors de la racine)`, url, numbers, patched` (versions corrigées)`,
  text, alerts }` ; chaque alerte : `{ number, url, severity, ghsa, cve, summary, description, cvss, cwes, references,
  vulnerable_range, patched, created_at }`.
- `text` : les mêmes alertes en texte, prêtes pour la consigne d'un agent ou la description d'une PR (paquet,
  fichier, puis pour chaque alerte : gravité, GHSA, CVE, CVSS, CWE, résumé, versions touchées et corrigée,
  description, lien ; les descriptions se partagent 12 000 caractères).
- `scope = "runtime"` écarte les outils de développement (une portée inconnue, sans fichier lock, est gardée) ;
  `ecosystem` : `npm`, `composer`, `pip`… (un nom ou une liste) ; `ignore` : débuts de chemin des fichiers de
  dépendances à écarter.
- Première activation : les alertes existantes sont la référence. Une par exécution, la plus ancienne d'abord ; en
  échec, retentée 3 fois au plus. Un paquet traité ne fait pas attendre les autres, et ceux qui attendent (essai
  à venir) ne sont jamais sautés.
- Lit toutes les alertes ouvertes à chaque vérification (une requête par centaine) : `check = "1 h"` suffit. Les
  alertes sont à activer dans le dépôt (*Settings → Code security*) ; désactivées : « vérification impossible ».
- **Une alerte précise** (le stock d'avant la référence) : son numéro en argument du script,
  `lua5.4 workflows/dependabot.lua 249` : son paquet, avec ses autres alertes ouvertes du même fichier, traité
  aussitôt, sans filtre, sans toucher au curseur.
- Une alerte reste ouverte tant que la correction n'est pas sur la branche par défaut du dépôt (souvent `main`) :
  elle n'est pas retraitée pour autant. Exemple : `exemples/dependabot.lua`.

### `every_new_line`
```lua
every_new_line "/var/log/app.log"
every_new_line { "/var/log/app.log", match = "ERROR" }
```
Les nouvelles lignes complètes (1 000 au plus par exécution), filtrées par le motif Lua `match`, converties en
UTF-8. Une rotation du journal est détectée.

### `every_success_of`
```lua
every_success_of "resume_emails"
local donnee = start_workflow "archiver_resume"
```
S'exécute après chaque réussite de l'autre workflow (la dernière s'il y en a eu plusieurs) et reçoit sa donnée
finale.

### `every_condition`
```lua
every_condition { function()              -- un nouveau commit sur main
  local p = io.popen("git -C ~/projet rev-parse main")
  local commit = p:read("l")
  p:close()
  return commit
end, check = "5 min" }
```
S'exécute quand la fonction renvoie une valeur différente de la dernière traitée ; `nil` ou `false` remet à
zéro. Une erreur dans la fonction est une vérification impossible.

---

## 10. Le planificateur

`luaWork/planificateur.lua` lance, avec `--auto`, chaque workflow de `workflows/` qui utilise `every` ou un
déclencheur ; ceux dont ce n'est pas le moment s'arrêtent sans rien afficher. Un workflow déclenché qui vient de
s'exécuter est relancé tant qu'il a des événements (10 fois au plus par passage). À lancer **chaque minute**
depuis la racine du projet.

**Depuis un script** : la fonction `start_all()` fait la même passe sur les autres workflows du dossier du
script (ou d'un dossier donné : `start_all "workflows"`). C'est ce que fait `workflows/start_all.lua`, le script à
appeler chaque minute :
```lua
require "luaWork"
start_all()
```
Le script ne se relance pas lui-même ; `start_all` s'appelle sans `start_workflow`.

**Lancé dans un terminal** (ou avec `--verbose`), il montre chaque workflow examiné et ce qui s'est passé :
```
── erreurs_app.lua
◷ erreurs_app : pas encore l'heure, prochaine exécution demain à 08:00 (every "08:00")
── issue_app.lua
◷ issue_app : rien de nouveau (every_new_issue o/depot)
── resume_emails.lua
… (sortie de l'exécution)
  → exécuté
·  essai.lua : ni every ni déclencheur, jamais lancé par start_all
3 workflow(s) examiné(s), 1 exécution(s)
```
Sous cron (sortie vers un fichier), il reste muet : seuls les workflows qui affichent quelque chose laissent une
trace. `lua5.4 workflows/start_all.lua --verbose >> …log` garde tout dans le journal.

Linux, timer systemd de l'utilisateur :
```
~/.config/systemd/user/lua_work.service
  [Service]
  Type=oneshot
  WorkingDirectory=/chemin/vers/lua_work
  ExecStart=/usr/bin/lua5.4 workflows/start_all.lua

~/.config/systemd/user/lua_work.timer
  [Timer]
  OnCalendar=minutely
  [Install]
  WantedBy=timers.target
```
puis `systemctl --user enable --now lua_work.timer` ; journal : `journalctl --user -u lua_work`.

Cron : `* * * * * cd /chemin/vers/lua_work && lua5.4 workflows/start_all.lua >> workflows/executions/planificateur.log 2>&1`

Windows : Planificateur de tâches, programme `lua54`, argument `luaWork\planificateur.lua`, « Commencer dans » :
le dossier du projet, répété toutes les minutes.

### Tableau de bord : `tableau.lua`

Pour voir ce qui tourne et où en est chaque workflow, depuis la racine du projet :

```
lua5.4 tableau.lua                  menu : n° = détail, r = rafraîchir, c = coûts, l = planificateur.log, q = quitter
lua5.4 tableau.lua status           la liste, une fois
lua5.4 tableau.lua detail support   le détail d'un workflow (nom ou n°)
lua5.4 tableau.lua couts            les coûts du mois (par workflow, par modèle) et des mois passés
lua5.4 tableau.lua journal 60       les 60 dernières lignes de planificateur.log
                    --dir exemples  un autre dossier de workflows (défaut : workflows)
```

```
 4 ● support                    en cours depuis 7 min (pid 603021)
                                étape : agent : Tu maintiens le code… (depuis 7 min)
                                #271 @client : import des formulaires
                                every_new_issue + every_issue_comment
 5 ✗ erreurs                    dernière exécution 13:24 ✗ échec
                                ↻ essai 1 en échec, nouvel essai 14:24 : laravel.log
```

`●` en cours (son verrou est tenu par un processus vivant), `✗` dernière exécution en échec ou essai en attente,
`○` planifié, `◇` `manual`, `‖` déclencheur commenté, `·` lancé à la main. Le détail montre les étapes de la
dernière exécution (celle en cours comprise), les essais en attente et leur erreur, les mémoires, les dernières
exécutions et les coûts du mois. Rien n'est jamais écrit : on peut le lancer pendant que les workflows tournent.

---

## 11. Reprise d'un workflow

Un workflow en échec se reprend en passant son JSON d'exécution au script :
```
lua5.4 exemples/notes_reunion.lua exemples/executions/notes_reunion_2026-10-02_14-03-12.json
```
- Les étapes déjà réussies ne sont pas refaites (`↷ … déjà fait`) : leur sortie enregistrée est réutilisée.
- Une étape dont l'appel a changé (ex. consigne `ai` modifiée), et toutes les suivantes, sont réexécutées.
- Les arguments d'origine sont rétablis dans `arg` ; l'entrée initiale (ou l'événement du déclencheur) est
  réutilisée.

---

## 12. Écrire un outil ou un canal

### Un outil
Déposer `luaWork/outils/<nom>.lua` ; il est aussitôt appelable par son nom.

```lua
-- luaWork/outils/compter_mots.lua
return tool("compter_mots", function(input, arg)
  if type(input.data) ~= "string" then return fail("texte attendu") end
  local _, n = input.data:gsub("%S+", "")
  return ok(n)
end)
```
- `input` : le message reçu (`input.data`) ; `arg` : l'argument de l'appel (texte, table ou `nil`).
- Renvoyer `ok(data)` ou `fail("message")`. Étapes, affichage, JSON et reprise sont pris en charge par `tool`.
- `tool(nom, fonction, { affichage = true })` : outil refait lors d'une reprise (comme `show`).
- Un outil qui appelle un service passe par `require("systeme").curl { … }` (options de curl, `_` à la place de
  `-`), jamais par `os.execute` : il fonctionne alors sous Linux et Windows, sans secret sur la ligne de
  commande.
- Noms en anglais, `snake_case`, verbe d'action.

### Un canal de notification
Déposer `luaWork/canaux/<nom>.lua` qui renvoie une table : `config` (clés de `.env` nécessaires), `envoyer`
(fonction qui reçoit `{ title, text }` et renvoie `true` ou `nil, erreur`), et éventuellement `demander` pour
poser des questions. Voir `luaWork/notification.lua` et `luaWork/canaux/telegram.lua`.

---

## 13. Fichiers du projet

| Chemin | Contenu |
|---|---|
| `luaWork/init.lua` | le moteur : suivi JSON, `every`, déclencheurs, chargement des outils |
| `luaWork/outils/` | un fichier par outil |
| `luaWork/canaux/` | un fichier par canal : `console`, `telegram`, `slack`, `email` |
| `luaWork/declencheurs.lua`, `luaWork/declencheurs/` | mécanisme commun et un fichier par déclencheur |
| `luaWork/planificateur.lua` | lance les workflows planifiés ou déclenchés |
| `tableau.lua`, `luaWork/tableau.lua` | tableau de bord : ce qui tourne, les essais, les coûts |
| `luaWork/*.lua` | modules internes : `systeme` (tout ce qui dépend de l'OS), `json`, `env`, `mime`, `planning`, `smtp`, `imap`, `notification`, `question`, `registre`, `ia` (appel au modèle), `travail` (workdir), `depot` (commandes git) |
| `luaWork/tests/run.lua` | tests automatisés |
| `workflows/` | les workflows ; leurs contextes dans `workflows/context/` (`_commun.md`, `_commit.md`, `_pr.md`, `<nom>.md`…) |
| `~/.cache/luawork/<nom>/` | le workdir de chaque workflow : ses fichiers produits, son clone |
| `exemples/` | des workflows d'exemple à copier dans `workflows/` (voir ci-dessous), leurs contextes dans `exemples/context/` |
| `workflows/executions/` | le JSON de chaque exécution, `last_run.json` (état des workflows) ; ignoré par git, comme `exemples/executions/` |
| `.env`, `.env.example` | la configuration |
| `cdc.md` | le cahier des charges |

### Exemples

Copier un exemple dans `workflows/`, remplir les valeurs en tête (dépôt, branche, dossier…) et le `.env` ; ceux
qui touchent à GitHub s'arrêtent (« exemple à configurer ») tant que `DEPOT` vaut `proprietaire/depot`.

| Exemple | Ce qu'il montre |
|---|---|
| `demo.lua`, `notes_reunion.lua`, `autonome.lua` | outils de base, suivi JSON et reprise, mode autonome |
| `tri_emails.lua` | `every_new_email`, `read_emails`, `classify` dans une boucle, `notify` |
| `erreurs_logs.lua` | `every_new_file` (ou un fichier en argument), `workdir { clone }`, `new_branch`, `agent` en écriture, `commit_ai`, `push`, `pull_request_ai`, revue de sécurité par un second agent (`comment_pr`) ; `PUBLIER = false` par défaut |
| `commentaire_pr.lua` | `every_open_pr_comment { head = "agent/*" }`, `classify`, agent en lecture ou en écriture, réponse et revue sur la PR |
| `issue.lua` | `every_new_issue { label = "agent" }`, branche par issue, PR avec `about` et `footer`, `comment_issue` |
| `revue_pr.lua` | `every_new_pr`, `manual`, `checkout_pr`, revue de code par un agent en lecture seule, `comment_pr` |
| `support.lua` | deux déclencheurs (`every_new_issue` OU `every_issue_comment`), `when`, `read_issue`, `classify` sur tout le fil, branche par issue reprise à chaque message, `comment_issue` |
| `start_all.lua` | le script de la crontab qui lance les autres (`start_all()`) |
| `context/_commun.md`, `_commit.md`, `_pr.md` | contexte commun, consignes Conventional Commits (64 caractères), consignes des PR |

---

## 14. Tests

```
lua5.4 luaWork/tests/run.lua          (Windows : lua54 luaWork\tests\run.lua)
```
Sans réseau, sans clé, sans email : le code est copié dans un dossier temporaire sans le `.env` du projet ;
l'API IA, le serveur IMAP et Telegram sont simulés, l'horloge est décalée pour tester délais et planification.
