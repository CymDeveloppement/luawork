# Cahier des charges — Bibliothèque d'outils IA en Lua avec suivi JSON

> Version 0.57 — 2026-12-30 — **Statut : v1, déclencheurs (EF14), git (EF15), isolement (EF16), agent (EF17) et
> workdir (EF18) développés**
>
> - v0.2 : noms des outils en anglais ; contrat d'échange JSON entre outils (`status` / `data` / `errorMessage`).
> - v0.3 : journal des étapes `steps` alimenté par chaque outil (début + fin sans erreur).
> - v0.4 : décisions Q7 (arrêt sur erreur) et Q8 (clés de l'état en anglais).
> - v0.5 : décision Q9 (horodatage `startedAt` / `endedAt` de chaque étape).
> - v0.6 : décisions Q1, Q2, Q4, Q5, Q6 (`data` toujours présent, même vide). Q3 reste à réfléchir.
> - v0.7 : Lua classique dans le workflow (calculs, conversions), outil `set_data`, variable `previous`.
> - v0.8 : suppression de l'orchestrateur. Les outils forment une bibliothèque utilisable dans
>   n'importe quel script ; le suivi JSON est activé en début de script par `start_workflow`.
> - v0.9 : décisions Q10 (on garde `ai`) et Q11 (pas de lanceur) ; `start_workflow` enregistre les arguments
>   du script ; proposition de reprise (Q3).
> - v0.10 : décision Q3 — **reprise d'un workflow** en passant son JSON au script ; identifiant `id` par étape ;
>   sorties de chaque outil enregistrées dans le JSON (`outputs`).
> - v0.11 : une étape réexécutée **invalide toutes les suivantes** ; l'argument texte d'un outil entre dans son `id`.
> - v0.12 : les étapes sont **affichées automatiquement dans la console avec `print`**, dans les deux modes.
> - v0.13 : `ai` compatible **API OpenAI** (OpenRouter, OpenAI, Mistral, Ollama…) ; configuration dans un fichier **`.env`**.
> - v0.14 : suppression d'ENF1 (limites de lignes) ; `results` sans `steps` et copies allégées (coût linéaire en
>   mode autonome) ; `id` **chaîné** à l'appel précédent (D19) ; `show` réaffiché lors d'une reprise (D20) ;
>   `ai` : délai maximal et clé manquante signalée ; `send_email` : en-têtes complets, sujet encodé, CRLF,
>   identifiants entre guillemets, `SMTP_PORT` ; tests automatisés `tests/run.lua`.
> - v0.15 : **portabilité Linux / Windows** : tout ce qui dépend du système est isolé dans `systeme.lua` (qui
>   remplace `shell.lua`) ; `ai` et `send_email` passent toutes leurs options à `curl` par un fichier de
>   configuration (`curl -q -K`) ; fichiers ouverts en binaire, `read_file` ramène CRLF à LF ; tests portables ;
>   règle d'écriture d'un outil qui appelle un service (EF3, ENF5, ENF7, D21, D22, critères 28 et 29).
> - v0.16 : outil **`read_emails`** (IMAP, EF9) ; variable **`last_run`** : début de la dernière exécution réussie
>   du workflow, pour traiter « ce qui est arrivé depuis la dernière fois » (EF2, D23, D24, critères 30 à 33) ;
>   serveurs à certificat auto-signé comme Proton Mail Bridge (`IMAP_CERTIFICAT`, `SMTP_CERTIFICAT`, D25,
>   critère 34).
> - v0.17 : **planification** : `every "1 day"` (ou `"Monday 08:00"`, `"12:15"`, `"1 month"`…) avant
>   `start_workflow` ; le workflow ne s'exécute que si son heure est venue, d'après son dernier essai ; nouvel
>   essai après un échec ; `planificateur.lua`, à lancer toutes les minutes, lance les workflows planifiés
>   (EF10, D26 à D29, critères 35 à 38).
> - v0.18 : **contexte des appels IA** : le fichier Markdown `<script>.md` de chaque workflow, créé au premier
>   appel `ai` s'il n'existe pas, est envoyé avant la consigne à chaque appel ; `ai { context = false }` pour un
>   appel sans contexte (EF11, D30, critère 39).
> - v0.19 : **un seul fichier d'état**, `executions/last_run.json` : par workflow, la dernière réussite (`lastRun`)
>   et, avec `every`, le dernier essai et les échecs ; `executions/every.json` disparaît (D31, critère 40).
> - v0.20 : **dossier `luaWork/`** : tout le code de la bibliothèque (le moteur `init.lua`, ex `outils.lua`, les
>   modules, les outils, le planificateur, les tests) ; les workflows font `require "luaWork"` ; la racine ne
>   contient plus que le projet : workflows, exemples, exécutions, configuration (§ 6, D32, critère 41).
> - v0.21 : outil **`notif`** : notification sur un ou plusieurs canaux, un fichier par canal dans
>   `luaWork/canaux/` (`telegram`, `slack`, `email`) ; envoi SMTP commun à `send_email` et au canal `email`
>   (`luaWork/smtp.lua`) ; `resume_emails` envoie son résumé par `notif` (EF12, D33, critère 42).
> - v0.22 : `notif` devient **`notify`** ; **`notify_by "telegram"`** en début de script choisit les canaux des
>   `notify` qui suivent ; sans `notify_by`, le canal **`console`** affiche la notification ; `NOTIF_CANAUX`
>   disparaît ; chaque canal déclare les clés de `.env` dont il a besoin, vérifiées dès `notify_by` (EF12, D33,
>   critère 42).
> - v0.23 : outil **`ask`** : une question à un humain (oui / non, un choix parmi des options, ou une réponse
>   écrite), posée dans la console ou sur Telegram selon `notify_by` ; le workflow attend la réponse, qui est
>   renvoyée au script, notée dans l'étape (`answer`) et réutilisée en reprise ; `confirm` passe par le même
>   mécanisme (EF3, EF13, D34, critère 43).
> - v0.24 : la question Telegram affiche son **heure limite** (« Réponse attendue jusqu'à 09:42. ») ; une fois
>   close, elle ne garde que son texte et la réponse retenue. Le maximum de 24 h de `wait` est un garde-fou :
>   Telegram n'impose pas de délai (EF13, critère 43).
> - v0.25 : spécification des **déclencheurs** : le workflow s'exécute quand un événement s'est produit
>   (`every_new_file`, `every_file_update`, `every_new_email`, `every_telegram_command`, `every_new_line`,
>   `every_success_of`, `every_condition`) ; verrou par workflow ; `read_emails { uids = … }`. `every_url_change`
>   est mis de côté, les flux RSS écartés (EF14, D35 à D40, critères 44 à 51).
> - v0.26 : **déclencheurs développés** : mécanisme commun dans `luaWork/declencheurs.lua`, un fichier par
>   déclencheur dans `luaWork/declencheurs/` ; `luaWork/registre.lua` écrit `last_run.json` (d'un seul coup, sous
>   un verrou court) ; `luaWork/imap.lua` est commun à `read_emails` et `every_new_email`. Précisions : la ligne
>   `◆ <déclencheur> : <événement>` sous le titre de l'exécution ; `--now` ignore aussi l'attente après un échec ;
>   un arrêt brutal compte comme un échec ; `every_file_update` et `every_condition` avancent leur curseur sans
>   comparer de dates (un fichier restauré peut être plus ancien, une horloge peut reculer) ; le planificateur
>   reconnaît une exécution à son nouveau JSON d'exécution ; `lastExecution` est noté pour tout workflow (EF14, D41,
>   critères 44 à 51 vérifiés).
> - v0.27 : outil **`run`** : lance une commande ou un script, sa sortie devient `data` ; un code de sortie non
>   accepté est une erreur (EF4, D42, critère 52).
> - v0.28 : **spécifiés, pas encore développés** : outils `git` et `pull_request` (EF15), isolement des commandes
>   par bubblewrap (EF16), outil `agent` qui lance lui-même des commandes dans le bac à sable (EF17), avec
>   l'exemple des erreurs PHP d'une application Laravel corrigées par une PR vers `beta` (D43 à D47, critères
>   53 à 60).
> - v0.29 : **isolement développé** (EF16) : `systeme.isoler`, option `isolated` de `run`. Précisions : en mode
>   `lecture`, le dossier est monté par un overlay temporaire repassé en lecture seule (les points de montage de
>   `ro` se créent sans toucher au vrai dossier ; en mode `ecriture`, ils sont créés dans le dossier) ; `systemd-run`
>   reçoit `--expand-environment=no` (sinon il remplace les `$VARIABLE` de la commande) ; critères 55 à 57 vérifiés.
> - v0.52 : **mémoire** (critère 80) : `memory "id"` (avant ou après `start_workflow`, plusieurs), dossier
>   `<dossier du script>/memoire/<id>/` (`notes.md`, `journal/`, `fichiers/`) ; `notes.md` en contexte des appels IA ;
>   l'agent la voit en `/memoire/<id>`, en écriture même en lecture (bwrap `--bind` ; claude : `--add-dir`, Edit/Write
>   permis là, `./**` refusé) ; journal de chaque appel d'agent ; `memory_dir`. **Coûts** : `executions/couts.json`
>   (cumul, mois, workflow, modèle ; agent = un appel ; coût Claude Code, ou de l'API s'il est fourni).
> - v0.53 : **tableau de bord** (critère 81) : `tableau.lua` à la racine (pas `luaWork.lua` : ce nom masquerait la
>   bibliothèque pour `require "luaWork"`), module `luaWork/tableau.lua`, lecture seule : menu (rafraîchi par `r`),
>   `status`, `detail`, `couts`, `journal` ; en cours = verrou tenu par un processus vivant, avec l'étape en cours ;
>   essais en attente et date du prochain (`declencheurs.reessai`) ; déclencheurs, `manual`, déclencheur commenté,
>   mémoires lus dans le script.
> - v0.54 : **`no_retry(raison)`** (critère 82) : après lui, un échec ne donne plus de nouvel essai (un nouvel essai
>   rejoue tout, publications comprises) : événement mis de côté et signalé, curseur avancé, aussi après un arrêt brutal
>   (`noRetry` noté dans l'essai de `last_run.json`) ; avec `every`, échec non compté ; `noRetry` dans le JSON
>   d'exécution. Appliqué après `push` et après les commentaires publiés dans les exemples.
> - v0.55 : **`new_branch`, branche existante** (critère 83) : déjà entièrement dans `origin/<from>` (PR mergée, branche
>   pas supprimée) : repart de `origin/<from>` (avant : reprise sur une base de plusieurs jours, PR en conflit) ; commits
>   à elle et PR ouverte (gh) : reprise ; sans PR ouverte : `origin/<from>` fusionnée, conflit → échec sans push ; gh
>   indisponible : reprise ; `data.restarted`, `data.updated`. Jamais de push forcé. `fetch --prune` : une branche
>   supprimée sur GitHub est recréée depuis `from`.
> - v0.57 : **`every_dependabot_alert`** (critère 85) : nouvelles alertes Dependabot ouvertes (`gh api --paginate`),
>   regroupées par paquet et fichier de dépendances (un événement, clé `d:<écosystème>:<paquet>@<fichier>`), en table
>   et en texte (`text`) ; filtres
>   `severity`, `scope`, `ecosystem`, `ignore` ; curseur `{ number, done }` : les paquets traités sont notés, le
>   curseur ne dépasse jamais une alerte qui attend ; alerte imposée en argument ; alertes désactivées → vérification
>   impossible.
> - v0.56 : **`fetch_remote`** (critère 84) : rsync sur ssh (clé seulement, `BatchMode=yes`, known_hosts), liste
>   distante filtrée (`pattern`, `skip_today`), copie des seuls fichiers nouveaux ou modifiés, dates gardées, droits
>   600 ; `data = { copied, skipped, listed, to }` ; `RSYNC` dans `.env`.
> - v0.51 : **plusieurs déclencheurs (OR)** (critère 79) : déclarés ensemble, combinés en une règle
>   (`declencheurs.combiner`) : un curseur chacun (`{ t1, t2, … }`), `days`/`hours`/`check` propres, `at_most` commun
>   (le plus court), événements dans l'ordre des déclarations ; `start_workflow` renvoie aussi le nom du déclencheur.
>   Option commune **`when`** (ET : condition sur l'entrée ; refusé : passé par le curseur, sauf si un événement plus
>   ancien attend ; erreur : laissé en attente). **`every_issue_comment`** (fabrique de `pr_comment` pour les issues :
>   `issue`, `label`, entrée avec `state`, `labels`, `issue_author`). Outil **`read_issue`** (fil complet, `text` en
>   Markdown). `every_new_issue` : issue imposée en argument. Exemple `support`.
> - v0.50 : **pièces jointes** (critère 78) : `read_emails { save_attachments = dossier, gunzip = true }` enregistre
>   les pièces jointes (email lu en entier, 64 Mo au plus ; nom assaini ; `.gz` décompressé), chemins dans `saved` ;
>   `mime.lire(brut, true)` rend leur contenu. `every_new_email` : email imposé en argument (UID ou `dernier`).
> - v0.49 : **`every_new_pr`** (critère 77) : une PR prête à relire (brouillon : quand il est marqué prêt, sauf
>   `draft = true`), filtres `base`, `head`, `author`, `label`, `contains` ; PR des workflows ignorées (marque
>   `<!-- luawork -->`, ajoutée aux descriptions de `pull_request_ai`) ; curseur `{ number, drafts }`. Outil
>   **`checkout_pr`** : le code d'une PR (`pull/<n>/head`) dans le clone, PR de `comment_pr`. Exemple `revue_pr`.
>   PR imposée en argument du script. `agent { diff }` : `--stat` en tête, diff coupé au-delà de 400 Ko au lieu
>   d'un échec (« sortie trop longue » au-delà de 800 Ko).
> - v0.48 : **`start_all` bavard dans un terminal** (ou `--verbose`) : chaque workflow examiné, la raison de son
>   arrêt (`◷ …`, affichée malgré `--auto` grâce à `--verbose`, sans les conseils), `→ exécuté`, ceux jamais lancés,
>   un bilan ; sous cron, muet comme avant (critère 72).
> - v0.47 : **`manual "raison"`** (critère 76), avant `start_workflow`, seul ou avec `every` / un déclencheur : le
>   workflow ne s'exécute qu'à la main avec `--force` (qui vaut aussi `--now`) ; sans : arrêt sans rien écrire ; le
>   planificateur (`--auto`) ne force jamais, il le passe en silence. Pour les essais d'un workflow planifié.
> - v0.46 : **suite de la revue** (critère 75) : verrou abandonné repris sous un second verrou (`<verrou>.reprise`),
>   en relisant son contenu : deux processus ne le prennent plus tous les deux (aussi pour `last_run.json.lock`) ;
>   `creer_seul` ne prend plus un verrou qui vient de disparaître pour l'absence de liens durs ; `new_branch` garde
>   les commits non poussés dans `sauvegarde/<branche>-<date>` ; `commit_ai` valide un renommage sous ses deux noms
>   dans un même commit ; `read_emails { uids }` lit tous les emails demandés (max seulement s'il est donné) ;
>   `every_success_of` retrouve le JSON de `lastExecution` dans le dossier des exécutions, quel que soit le dossier
>   de lancement ; `pull_request_ai` ne rend jamais `url = nil` (redemandée à gh, sinon échec).
> - v0.45 : **revue de code** (critère 74) : `agent { diff = "origin/beta" }` fournit commits et diff, calculés avant l'agent, en
>   `/donnees/changements.diff` (les revues de sécurité tournaient à vide avec le moteur `api`, `.git` étant caché) ;
>   moteur `claude` : règle `allow` git refusée (`Bash(git diff:*)` laissait passer `--output`, vérifié) ; exemples
>   `commentaire_pr` et `issue` : filtre `author` obligatoire (le texte devient la consigne d'un agent en écriture).
> - v0.44 : **exécutions dans le dossier du script** : `executions/` (JSON de chaque exécution, `last_run.json`,
>   verrous) est créé à côté du script : `workflows/executions/`, `exemples/executions/` ; ignoré par git.
> - v0.43 : **déclencheur `every_new_issue`** (critère 73) : une nouvelle issue GitHub ouverte (filtres `label`,
>   `author`, `contains`) ; **`comment_issue`** (critère 73) : commentaire sur une issue, code commun avec
>   `comment_pr` (`luaWork/commentaire.lua`, option `repo` pour les deux) ; `pull_request_ai` : options `about`
>   (but de la branche donné à l'IA) et `footer` (fin de la description) ; workflow `issue_app`.
> - v0.42 : **contextes dans `context/`** (EF11) : `context/_commun.md` (commun à tous les workflows du dossier,
>   envoyé par `ai`, `classify`, `agent` avant `context/<nom>.md`), `context/_commit.md` et `context/_pr.md`
>   (communs à tous les `commit_ai` / `pull_request_ai`), complétés par `<nom>.commit.md` / `<nom>.pr.md` s'ils
>   existent ; critères 39, 65 et 66 adaptés.
> - v0.41 : **signature GitHub** : commentaires (`comment_pr`) et descriptions de PR (`pull_request_ai`)
>   commencent par l'icône et le nom de luaWork (`LUAWORK_ICONE`, `LUAWORK_NOM`, défaut `🤖 luaWork`), le workflow
>   et une précision (`by`) ; `LUAWORK_NOM` est l'auteur des commits sans `GIT_AUTEUR`.
> - v0.40 : **`start_all()`** (critère 72) : une passe du planificateur depuis un script (les autres workflows de
>   son dossier) ; `workflows/start_all.lua`, appelé chaque minute par la crontab.
> - v0.39 : **outil `classify`** (critère 71) : classe un texte dans une catégorie (`{ nom = description }`),
>   par l'IA ; `data` = le nom choisi ; réponse hors catégories redemandée une fois.
> - v0.38 : **`every_open_pr_comment`** et option `head` (motif de branche) : seulement les PR ouvertes, des
>   branches choisies ; entrée enrichie de `head`, `base`, `state`, `title` ; workflow `commentaire_pr_app`.
> - v0.37 : **déclencheur `every_pr_comment`** (critère 70) : un nouveau commentaire sur une pull request GitHub
>   (filtres `pr`, `contains`, `author`), sauf ceux de `comment_pr`, marqués `<!-- luawork -->`.
> - v0.36 : **`comment_pr`** (critère 69) : commentaire sur une pull request (par défaut celle de
>   `pull_request_ai`) ; `erreurs_app` y poste la revue de sécurité d'un second agent, en lecture seule.
> - v0.35 : **moteur claude** (critère 68) : `AI_ENGINE=claude` fait passer les appels IA (`ai`, `commit_ai`,
>   `pull_request_ai`) et l'agent par Claude Code (`claude -p`), avec l'abonnement Claude de l'utilisateur ;
>   l'agent y garde des droits réduits (lecture, écriture en mode `ecriture` dans `dir` seulement, `php -l`).
> - v0.34 : **fichier imposé à `every_new_file`** (critère 67) : `lua5.4 script.lua chemin/du/fichier` exécute
>   le workflow aussitôt avec ce fichier pour entrée, à la place du prochain nouveau fichier ; curseur, essais et
>   `move_to` ne sont pas touchés.
> - v0.33 : **dossier de travail et chaîne git** (EF18, D48 à D52, critères 61 à 66) : `start_workflow` crée un
>   workdir par défaut (`~/.cache/luawork/<nom>`), d'où partent **tous** les chemins relatifs des outils ;
>   `workdir` le remplace, ou en fait un clone réservé au workflow (`workdir { clone = url }`). Nouveaux outils
>   `new_branch`, `commit_ai` (un commit par changement), `push` et `pull_request_ai` ; `agent` reçoit `files`
>   (fichiers fournis en lecture seule sous `/donnees`) et rend, en mode écriture, un compte rendu
>   `{ summary, changes }`. Fonctions standard `script_dir` et `launch_path`. Exemple `workflows/erreurs_app.lua`,
>   linéaire, à la place de `erreurs_laravel.lua`.
> - v0.32 : **fonctions standard** `read_text(chemin)` (contenu d'un fichier, ou `nil` ; ni étape ni suivi, octets
>   exacts) et `hash(texte)` (empreinte FNV-1a 64 bits, 16 caractères hexadécimaux, celle des `id` d'étapes), à
>   côté des outils : pour la mécanique interne d'un script, sans la recopier dans le JSON d'exécution.
> - v0.31 : **exemple Laravel écrit et essayé** (sans push ni PR) : la plus fréquente des erreurs (231 fois) est
>   diagnostiquée et corrigée en une ligne, vérifiée par `php -l`. L'essai a demandé : un `vendor/` sans
>   `composer.lock` (blocage des avis de sécurité levé, paquet commercial retiré, `--no-autoloader`) ; un agent
>   tolérant au format des commandes, et relancé quand le modèle annonce une action sans la faire ; l'option
>   `transcript` (EF17).
> - v0.30 : **`git`, `pull_request` et `agent` développés** (EF15, EF17, critères 53, 54, 58, 59 vérifiés). `ai` et
>   `agent` partagent `luaWork/ia.lua`. Toute lecture de la sortie d'une commande est **plafonnée** : `run` sans
>   isolement lit au plus 10 Mo (au-delà : erreur, commande interrompue), `systeme.isoler` 100 000 octets ; une
>   commande qui écrit sans fin ne peut plus remplir la mémoire (un banc d'essai sans ce plafond a saturé la
>   machine). `git` : la forme texte (`git "status --short"`) est découpée aux espaces ; une option globale avant
>   la sous-commande (`-c`, `--version`) est refusée.

---

## 1. Contexte et objectif

Disposer d'un moyen **extrêmement simple** d'automatiser des tâches du quotidien qui mêlent IA et outils.

**Cas d'usage de référence** : à partir de la transcription d'une réunion, produire des notes
structurées par IA, les faire valider par un humain, puis les envoyer par email.

**Principe directeur** : écrire un workflow doit être aussi simple qu'écrire une liste de tâches,
et chaque outil doit rester utilisable seul, comme une fonction Lua ordinaire.

## 2. Principe retenu : pas d'orchestrateur, une bibliothèque d'outils

Il n'y a **pas de programme orchestrateur**. Un workflow est un **script Lua ordinaire**, lancé directement
avec Lua 5.4 (`lua5.4` ; sous Windows `lua54` ou `lua` selon l'installation). Il charge la bibliothèque
d'outils, puis appelle les outils les uns après les autres, mélangés librement avec du Lua classique.

Chaque outil a un **fonctionnement standard** (§ 4, EF3) : il reçoit le message de l'outil précédent,
fait son travail, ajoute son étape au journal et produit un message pour l'outil suivant.

### 2.1 Deux modes d'utilisation

| | **Mode autonome** (par défaut) | **Mode suivi** (après `start_workflow`) |
|---|---|---|
| Déclenchement | simple `require "luaWork"` | `start_workflow "<nom>"` en début de script |
| Fichier JSON | aucun | `workflows/executions/<nom>_<date-heure>.json`, écrit au début et à la fin de chaque étape |
| Chaînage des messages | en mémoire | **relu depuis le fichier JSON** avant chaque outil (D6) |
| Affichage des étapes (`print`) | **oui**, automatique | **oui**, automatique |
| Outil en erreur | renvoie le message `error`, **le script continue** et décide | **arrêt du script**, code de sortie 1 (D2) |
| Usage typique | utiliser un outil ponctuellement dans un script quelconque | workflow complet, traçable |

Dans les deux modes, le **message produit est identique** (§ 3) : seul le suivi change.

### 2.2 Exemple : workflow en mode suivi

```lua
-- exemples/notes_reunion.lua      lancement : lua5.4 exemples/notes_reunion.lua
require "luaWork"
start_workflow "notes_reunion"      -- active le suivi JSON

read_file "exemples/reunion.txt"

-- Lua classique : calculs, aucune étape créée
local nb_mots = select(2, previous.data:gsub("%S+", ""))
local minutes = math.ceil(nb_mots / 150)

ai "Rédige des notes concises : Participants, Décisions, Actions, Points ouverts."
save("notes_" .. os.date("%Y-%m-%d") .. ".txt")
show()
confirm(("Envoyer ces notes (~%d min de lecture) ?"):format(minutes))
send_email "equipe@exemple.fr"

end_workflow()                      -- facultatif : clôture et résumé
```

### 2.3 Exemple : outil utilisé seul (mode autonome)

```lua
-- un script quelconque, sans suivi
require "luaWork"

local texte = io.open("compte_rendu.txt"):read("a")

-- On fournit la donnée explicitement avec le champ "data"
local r = ai { prompt = "Traduis en anglais.", data = texte }

if r.status == "ok" then
  print(r.data)
else
  print("Échec : " .. r.errorMessage)   -- le script continue, à lui de décider
end
```

### 2.4 Lua classique dans le script

Entre deux outils, le script peut contenir **n'importe quel code Lua** (Lua complet, sans restriction) :
calculs, conversions, texte, conditions, boucles, fonctions locales.

- Ce code **ne crée aucune étape** dans `steps` et n'écrit rien dans le JSON : seuls les outils le font.
- Il peut **lire** le message courant via `previous` (ex. `previous.data`) et les anciens via `results`.
  Ce sont des copies : les modifier n'a aucun effet.
- Pour faire passer une valeur calculée en Lua aux outils suivants :

| Besoin | Comment | Exemple |
|---|---|---|
| Utiliser une valeur comme **argument** | N'importe quelle expression Lua | `save("notes_" .. os.date("%Y-%m-%d") .. ".txt")` |
| Fournir la donnée d'**un seul** appel | Champ `data` dans l'argument table | `ai { prompt = "Résume", data = texte }` |
| Remplacer le **`data`** qui circule | Outil `set_data(valeur)` (crée une étape `set data`) | `set_data(texte:upper())` |
| **Lire** un résultat | `previous.data` ou `results.<outil>.data` | `local n = #previous.data` |

- Ce qui passe par `set_data` ou `data` doit être sérialisable en JSON (texte, nombre, booléen, liste, table).
- Une action faite en Lua classique (ex. `io.open`) n'apparaît **pas** dans `steps` ; pour qu'elle soit
  tracée, utiliser l'outil équivalent (`read_file`, `save`…).

## 3. Contrat d'échange entre outils (message JSON)

**Chaque outil reçoit un message de l'outil précédent et en produit un pour l'outil suivant.**
Le format est unique et identique pour tous les outils, dans les deux modes.

### 3.1 Format

**Succès avec contenu**
```json
{
  "status": "ok",
  "data": "Réunion projet site web...",
  "steps": [
    { "label": "read file : exemples/reunion.txt", "status": "ok",
      "startedAt": "2026-10-02T14:03:12Z", "endedAt": "2026-10-02T14:03:12Z" }
  ]
}
```

**Succès sans contenu** : `data` est présent mais vide
```json
{ "status": "ok", "data": "", "steps": [ ... ] }
```

**Erreur** : `data` est présent mais vide
```json
{
  "status": "error",
  "data": "",
  "errorMessage": "fichier introuvable : exemples/reunion.txt",
  "steps": [
    { "label": "read file : exemples/reunion.txt", "status": "error",
      "startedAt": "2026-10-02T14:03:12Z", "endedAt": "2026-10-02T14:03:12Z" }
  ]
}
```

### 3.2 Règles

| Champ | Type | Règle |
|---|---|---|
| `status` | `"ok"` ou `"error"` | **Obligatoire**, toujours présent |
| `data` | texte, nombre, booléen, liste ou objet | **Obligatoire**, toujours présent. Vaut `""` s'il n'y a pas de contenu ou si `status = "error"` |
| `errorMessage` | texte non vide | **Obligatoire** si `status = "error"`, absent sinon |
| `steps` | liste d'étapes (§ 3.3) | **Obligatoire**, toujours présent |

- Aucun autre champ n'est autorisé à la racine du message (les informations supplémentaires vont dans `data`).
- **Un message sans `data` est invalide** (D8) : « pas de contenu » s'écrit `"data": ""`.
- Un outil qui a besoin de contenu et reçoit un `data` vide renvoie l'erreur `"aucune donnée en entrée"`.
- Les messages d'erreur sont rédigés pour un humain : ce qui a échoué et, si possible, pourquoi.

### 3.3 Journal des étapes (`steps`)

`steps` est le **fil d'exécution** : il est transmis d'outil en outil et chaque appel d'outil y ajoute
son étape. En fin de script, il contient l'historique complet.

**Format d'une étape**

```json
{
  "id": "9f2c4e1a7b3d5f60",
  "label": "read file : exemples/reunion.txt",
  "status": "ok",
  "startedAt": "2026-10-02T14:03:12Z",
  "endedAt": "2026-10-02T14:03:12Z"
}
```

| Champ | Valeurs | Signification |
|---|---|---|
| `id` | 16 caractères hexadécimaux | Identifiant de l'appel, calculé à partir du nom de l'outil et de son argument (EF8) |
| `label` | texte | `<nom de l'outil en mots> : <argument>` |
| `status` | `"running"` | L'outil a commencé et n'est pas terminé |
| | `"ok"` | L'outil est **terminé sans erreur** |
| | `"error"` | L'outil s'est terminé en erreur (détail dans `errorMessage`) |
| `startedAt` | ISO 8601 UTC à la seconde (`2026-10-02T14:03:12Z`) | Début de l'étape — toujours présent |
| `endedAt` | même format | Fin de l'étape — absent tant que `running` |
| `replayed` | `true` | Présent seulement lors d'une reprise : l'outil n'a pas été exécuté, sa sortie enregistrée a été renvoyée (EF8) |
| `answer` | texte | Présent seulement pour une étape qui a obtenu la réponse d'un humain (`ask`, `confirm`) : cette réponse (EF13) |

**Cycle de vie** — géré **automatiquement** par la partie standard de chaque outil (EF3), l'auteur
d'un outil n'a rien à écrire :

1. au début de l'appel : calcul de l'`id`, étape ajoutée en `running` avec `startedAt` ;
2. à la fin : étape passée à `ok` ou `error` avec `endedAt`.

**Règles du `label`**

| Appel | `label` |
|---|---|
| `read_file "exemples/reunion.txt"` | `read file : exemples/reunion.txt` |
| `ai "Rédige des notes concises : Participants…"` | `ai : Rédige des notes concises : Participants, Décisions…` |
| `ai { prompt = "Traduis", data = texte }` | `ai : Traduis` |
| `show()` | `show` |
| `send_email "equipe@exemple.fr"` | `send email : equipe@exemple.fr` |

- Nom de l'outil en mots (`_` → espace), puis ` : ` et l'argument (pour une table : son champ principal,
  ex. `prompt`). Tronqué à 60 caractères avec `…`.
- **Jamais de secret** ni de contenu volumineux (le champ `data` d'un argument table n'est jamais affiché).

**Affichage dans la console**

Chaque étape est **affichée automatiquement avec `print`** par la partie standard de l'outil (EF3),
**dans les deux modes** (autonome et suivi). Ni l'auteur du script ni l'auteur de l'outil n'ont rien à écrire.

| Moment | Ligne affichée |
|---|---|
| Début de l'outil | `▶ <label>` |
| Fin sans erreur | `✓ <label>  (<durée> s)` ; `ask` et `confirm` ajoutent `  →  <réponse>` |
| Fin en erreur | `✗ <label>  (<durée> s)  →  <errorMessage>` |
| Étape rejouée (reprise) | `↷ <label>  (déjà fait, sortie précédente réutilisée)` ; `ask` et `confirm` ajoutent `  →  <réponse>` |
| `start_workflow` | `=== Workflow <nom> — <chemin du JSON> ===` (+ `(reprise)` si EF8) |
| `end_workflow` | `=== Terminé : <n> étapes, <durée> s — <chemin du JSON> ===` |
| `every` (EF10) | `◷ <nom> : pas encore l'heure, prochaine exécution le <date>` (lancement manuel) ; `◷ prochaine exécution le <date>` (fin) ; `↻ nouvel essai le <date>` (échec) |
| Déclencheur (EF14) | `◆ <déclencheur> : <événement>` (sous la ligne `start_workflow`) ; `◷ <nom> : rien de nouveau (<déclencheur>)` (lancement manuel) ; `◷ <nom> : première vérification ; l'état présent sert de référence (<déclencheur>)` ; `◷ <nom> : déjà en cours (depuis <heure>)` ; `↻ nouvel essai le <date> (<déclencheur> : <événement>)` (échec) ; `⚠ <nom> : vérification impossible : <raison>` ; `⚠ <nom> : <événement> mis de côté après 5 échecs` |

- La ligne de début est affichée **avant** le travail de l'outil : on voit en direct quel outil tourne
  (utile pour `ai`, qui peut prendre plusieurs secondes).
- Les affichages propres à un outil (ex. le texte affiché par `show`, la question de `confirm`) apparaissent
  entre sa ligne `▶` et sa ligne `✓`.
- Le `label` affiché est le même que dans le JSON : tronqué, sans secret, sans `data` volumineux.

Exemple :

```
=== Workflow notes_reunion — exemples/executions/notes_reunion_2026-10-02_14-03-12.json ===
▶ read file : exemples/reunion.txt
✓ read file : exemples/reunion.txt  (0 s)
▶ ai : Rédige des notes concises : Participants, Décisions…
✗ ai : Rédige des notes concises : Participants, Décisions…  (0 s)  →  AI_BASE_URL manquant (fichier .env)
```

Lors d'une reprise (EF8), une étape déjà faite s'affiche ainsi :
```
↷ read file : exemples/reunion.txt  (déjà fait, sortie précédente réutilisée)
```

### 3.4 Exemple d'enchaînement (mode suivi)

Message produit par `send_email` en cas d'échec (horodatages omis pour la lisibilité) :

```json
{
  "status": "error",
  "data": "",
  "errorMessage": "échec SMTP : authentification refusée",
  "steps": [
    { "label": "read file : exemples/reunion.txt", "status": "ok" },
    { "label": "ai : Rédige des notes concises : Participants, Décisions…", "status": "ok" },
    { "label": "save : notes_2026-10-02.txt", "status": "ok" },
    { "label": "show", "status": "ok" },
    { "label": "confirm : Envoyer ces notes (~2 min de lecture) ?", "status": "ok" },
    { "label": "send email : equipe@exemple.fr", "status": "error" }
  ]
}
```

⇒ arrêt du script, code de sortie 1.

## 4. Exigences fonctionnelles

### EF1 — Bibliothèque d'outils
- `require "luaWork"` charge la bibliothèque : son moteur `luaWork/init.lua`, qui trouve à côté de lui ses
  modules et ses outils (§ 6, D32).
- Les outils deviennent alors **appelables directement par leur nom** (`read_file`, `ai`…), sans autre
  déclaration ; chaque outil `luaWork/outils/<nom>.lua` est chargé à son premier appel.
- La bibliothèque expose aussi : `start_workflow`, `end_workflow`, `every`, `notify_by`, `previous`, `results`, `last_run`, `context_file`, `tool`, `ok`, `fail`,
  et les déclencheurs `every_new_file`, `every_file_update`, `every_new_email`,
  `every_telegram_command`, `every_new_line`, `every_success_of`, `every_condition` (EF14).
- Appeler un outil qui n'existe pas produit l'erreur Lua habituelle (`attempt to call a nil value (global 'xxx')`).

### EF2 — Mode suivi : `start_workflow` / `end_workflow`
- `start_workflow(nom [, entree])` **active le suivi JSON** pour le reste du script :
  - crée `executions/<nom>_<AAAA-MM-JJ_HH-MM-SS>.json` dans le dossier du script, ex.
    `workflows/executions/` (un fichier par exécution, D4 ; `last_run.json` et les verrous y sont aussi) ;
  - écrit l'état initial : `{ "workflow": nom, "previous": { "status": "ok", "data": entree or "", "steps": [] }, "results": {} }` ;
  - `entree` est facultative (ex. `start_workflow("notes_reunion", arg[1])` pour passer un fichier en ligne de commande).
  - avec un déclencheur (EF14), l'entrée est ce qui l'a déclenché (ex. le chemin d'un nouveau fichier) ;
    `start_workflow` renvoie l'entrée (v0.25).
- `start_workflow` **enregistre automatiquement les arguments du script** dans l'état, en les lisant dans la
  table `arg` que Lua remplit au lancement (rien à passer) :
  - `script` : le chemin du script (`arg[0]`) ;
  - `args` : la liste des arguments (`arg[1]`, `arg[2]`…), `[]` s'il n'y en a pas.

  Exemple : `lua5.4 exemples/notes_reunion.lua exemples/reunion.txt equipe@exemple.fr` donne
  ```json
  {
    "workflow": "notes_reunion",
    "script": "exemples/notes_reunion.lua",
    "args": ["exemples/reunion.txt", "equipe@exemple.fr"],
    "previous": { "status": "ok", "data": "", "steps": [] },
    "results": {},
    "outputs": {}
  }
  ```
  Le script, lui, lit ses arguments comme d'habitude en Lua : `arg[1]`, `arg[2]`…
- **Sorties des outils** : après chaque outil terminé en `ok`, son message de sortie (`status` + `data`) est
  enregistré dans `outputs`, **indexé par l'`id` de l'étape** :
  ```json
  "outputs": {
    "9f2c4e1a7b3d5f60": { "status": "ok", "data": "Réunion projet site web..." },
    "41d07a9be2c8f315": { "status": "ok", "data": "Participants : Alice, Bob, Chloé..." }
  }
  ```
  Les sorties en `error` ne sont pas enregistrées dans `outputs` (l'outil sera réexécuté lors d'une reprise).
- Si un argument du script est un **JSON d'exécution valide**, `start_workflow` passe en **reprise** (EF8).
- Doit être appelée **avant le premier outil** ; l'appeler deux fois dans un même script est une erreur.
- Une fois actif, avant chaque outil, le message d'entrée est **relu depuis le fichier JSON** (D6) ;
  après chaque outil, `previous` et `results` sont mis à jour et enregistrés.
- `results` garde le **dernier** message de chaque outil, **sans `steps`** (`status`, `data`, `errorMessage`) (D5) ;
  l'historique complet est dans `previous.steps`.
- `end_workflow()` affiche un résumé (nombre d'étapes, durée totale, chemin du JSON), ajoute `"finishedAt"` à
  l'état et **enregistre l'exécution comme réussie** (`last_run`, ci-dessous). Il est facultatif : sans lui, le
  fichier JSON reste valide et complet, mais `last_run` n'avance pas.
- **`last_run`** : début (`startedAt`, UTC ISO 8601) de la **dernière exécution réussie** de ce workflow, c'est-à-dire
  terminée par `end_workflow()` ; `nil` s'il n'y en a pas encore, et en mode autonome. Il sert à traiter ce qui est
  arrivé depuis la dernière fois : `read_emails(last_run or 7)` (D23).
  - `end_workflow()` l'enregistre dans `workflows/executions/last_run.json`, le fichier d'état des workflows : une entrée
    par workflow, `{"resume_emails": {"lastRun": "…", "lastExecution": "workflows/executions/resume_emails_….json"}}`
    (`lastExecution` : le JSON de cette exécution, que lit `every_success_of`, EF14), avec en plus l'état de la
    planification si le workflow utilise `every` (EF10, D31) et celui de son déclencheur (`trigger`, EF14) ; la
    date n'y recule jamais (ex. reprise tardive d'une vieille exécution) ;
  - une exécution en échec ne le change pas : la suivante repart de la dernière réussite, rien n'est perdu ;
  - sa valeur est enregistrée dans l'état (`lastRun`) : une reprise retrouve la même valeur, donc les mêmes `id` ;
  - on repart du **début** de l'exécution précédente : ce qui est arrivé pendant qu'elle tournait est repris.
- Clés de l'état en anglais : `workflow`, `script`, `args`, `input`, `startedAt`, `lastRun`, `previous`, `results`,
  `outputs`, `resumedAt`, `finishedAt`, et `trigger` avec un déclencheur (EF14) (D1).
- `input` conserve l'entrée initiale passée à `start_workflow` : lors d'une reprise, c'est elle qui est réutilisée
  (l'argument passé alors à `start_workflow` est ignoré, car `arg[1]` vaut encore le chemin du JSON à ce moment-là).

### EF3 — Fonctionnement standard d'un outil
- Un outil = **un fichier** `luaWork/outils/<nom>.lua` qui déclare son travail avec la fonction commune `tool` :

  ```lua
  -- outils/read_file.lua
  return tool("read_file", function(input, path)
    local f = io.open(path, "rb")
    if not f then return fail("fichier introuvable : " .. path) end
    local texte = f:read("a")
    f:close()
    return ok(texte)
  end)
  ```

  - `input` : le message reçu (format § 3) ;
  - second paramètre : l'argument de l'appel (texte, table ou `nil`) ;
  - la fonction renvoie `ok(data)` (`data` omis → `""`) ou `fail(texte)`.
- La **partie standard**, commune à tous les outils et fournie par `tool`, fait à chaque appel :
  1. détermine le message d'entrée : relu du JSON (mode suivi) ou dernier message en mémoire (mode autonome) ;
     si l'argument est une table avec un champ `data` **et sans champ `status`**, ce `data` remplace `input.data`
     pour cet appel (une table avec `status` est un message, ex. `show(results.read_file)` : elle ne remplace rien) ;
  2. calcule l'`id` de l'appel (EF8) ; **en reprise, si `outputs[id]` existe, l'outil n'est pas exécuté** :
     l'étape est ajoutée directement en `ok` avec `"replayed": true`, affichée avec `print` (`↷`), et la sortie enregistrée
     est renvoyée (on passe à l'étape 5) ; seul un outil d'affichage est refait (voir plus bas) ;
  3. ajoute l'étape en `running` avec `startedAt`, l'affiche avec `print` (`▶`) ; en mode suivi, enregistre le JSON ;
  4. exécute la fonction de l'outil dans un appel protégé (`pcall`) ;
  5. construit le message de sortie et clôt l'étape (`ok` / `error`, `endedAt`) ;
  6. met à jour `previous`, `results` et, si `ok`, `outputs[id]` ; affiche avec `print` (`✓` / `✗`) ; en mode suivi, enregistre le JSON ;
  7. en cas d'`error` : **mode suivi** → arrêt du script (code 1, D2) ; **mode autonome** → renvoie le message ;
  8. sinon renvoie le message au script.
- **Filets de sécurité** (dans la partie standard) :
  - l'outil plante (erreur Lua) → message `error` `"<outil> : <erreur Lua>"` ;
  - l'outil ne renvoie ni `ok(...)` ni `fail(...)` → message `error` `"<outil> : réponse invalide"` ;
  - aucune étape ne reste en `running` après un appel.
- Les outils « transparents » (`show`, `save`, `confirm`, `notify`, `ask`) renvoient `ok(input.data)` : le `data`
  est transmis inchangé, mais leur étape est bien ajoutée.
- **Réponse d'un humain** (`ask`, `confirm`) : l'outil la renvoie en second, `return ok(input.data), reponse`. La
  partie standard la note dans l'étape (`answer`) et dans `outputs`, l'affiche sur la ligne `✓` et la rend au
  script : l'appel d'outil renvoie le message, puis cette réponse. En reprise, l'étape rejouée renvoie la réponse
  enregistrée (EF8). Le message garde son format (§ 3.2) : la réponse n'est ni dans `data` ni à sa racine.
- Ajouter un outil = déposer un fichier dans `luaWork/outils/`, rien d'autre.
- **Outil qui appelle un service** (API, SMTP, IMAP…) : il passe par `systeme.curl`, dont les options sont
  celles de `curl` avec `_` à la place de `-` ; `systeme.contenu(texte)` fournit un corps de requête ou un
  fichier à envoyer. Il n'utilise jamais `os.execute` ni `io.popen`, et ouvre ses fichiers en binaire : il
  fonctionne alors tel quel sous Linux et Windows, sans secret sur la ligne de commande (ENF5, ENF7).
  `systeme.sortie()` désigne un fichier que curl remplit (option `output`) : son contenu est lu après l'appel.
  `systeme.curl(options, { t1, t2, … })` enchaîne plusieurs transferts dans une même connexion (`curl --next`).

  ```lua
  local systeme = require("systeme")
  local sortie, reussi = systeme.curl {
    url = "https://api.exemple.fr/v1/resume",
    header = { "Content-Type: application/json", "Authorization: Bearer " .. cle },
    data_binary = systeme.contenu(json.encode(requete)),
    max_time = 60,
  }
  if not reussi then return fail("service injoignable : " .. sortie) end
  ```
- **Outil d'affichage** : `tool(nom, fonction, { affichage = true })` (ex. `show`). Lors d'une reprise, il est
  **refait** au lieu d'être sauté : on revoit ce qui va être validé. Sa sortie enregistrée reste utilisée et la
  phase de rejeu continue (D20).
- **Noms des outils en anglais**, `snake_case`, verbe d'action ; ils ne doivent pas masquer une fonction Lua
  de base (ex. `show` plutôt que `print`).

### EF4 — Outils fournis en v1

| Outil | Rôle | `data` produit |
|---|---|---|
| `read_file` | Lit un fichier texte (fins de ligne CRLF ramenées à LF) | contenu du fichier |
| `save` | Écrit `data` dans un fichier | inchangé |
| `show` | Affiche `data` (ou une valeur passée en argument) | inchangé |
| `confirm` | Demande oui / non, dans la console ou sur Telegram, comme `ask` (EF13) | inchangé si « oui », `error` « annulé par l'utilisateur » sinon |
| `ask` | Pose une question (oui / non, options, réponse écrite) dans la console ou sur Telegram, attend la réponse et la renvoie au script (EF13) | inchangé |
| `ai` | Envoie `data` à une API compatible OpenAI (configurée dans `.env`) avec une consigne (`ai "consigne"` ou `ai { prompt = ..., data = ..., model = ..., context = false }`), précédée du contexte du workflow (EF11) | réponse de l'IA (texte) |
| `send_email` | Envoie `data` par email (SMTP) ; brouillon `.eml` si SMTP non configuré | compte rendu d'envoi (texte) |
| `notify` | Envoie une notification (un titre et `data`) sur les canaux choisis par `notify_by` : console par défaut, Telegram, Slack, email… (EF12) | inchangé |
| `extract_actions` | Extrait les lignes contenant « action » | liste de textes |
| `format_list` | Met une liste en forme Markdown | texte |
| `set_data` | Remplace `data` par une valeur calculée en Lua (§ 2.4) | la valeur passée (`""` si `nil`) |
| `read_emails` | Lit les emails d'une boîte IMAP arrivés depuis une date (EF9) | liste d'emails |
| `run` | Lance une commande ou un script (`run "./script.sh"` ou `run { command, args = {…}, dir = …, stdin = true, ok_codes = {…} }`) ; un code de sortie hors `ok_codes` (0 par défaut) est une erreur, avec la fin de la sortie (D42) | sortie standard et erreurs (texte, LF, sans retours à la ligne finaux) |

### EF5 — Erreurs
- **Erreur d'outil** : voir EF3 (arrêt en mode suivi, message renvoyé en mode autonome).
- **Erreur de syntaxe** dans le script : signalée par Lua avec le numéro de ligne, **avant** toute exécution
  (Lua compile tout le fichier avant de le lancer) ; aucun fichier d'exécution n'est créé.
- **Erreur Lua hors outil** (ex. calcul sur `nil`) : signalée par Lua avec le numéro de ligne, code de sortie 1.
  Elle n'apparaît **pas** dans le JSON (limite acceptée, D13).

### EF6 — Validation humaine
- Tout envoi vers l'extérieur (email, etc.) doit pouvoir être précédé d'une étape `confirm`.
- La validation peut se faire à distance : après `notify_by "telegram"`, `confirm` (comme `ask`) pose sa question
  sur Telegram et attend la réponse (EF13).
- Le workflow d'exemple `notes_reunion.lua` **doit** inclure cette confirmation.

### EF8 — Reprise d'un workflow
- **Déclenchement** : on relance le script en lui passant un JSON d'exécution, par exemple
  `lua5.4 exemples/notes_reunion.lua exemples/executions/notes_reunion_2026-10-02_14-03-12.json`.
- **Détection** par `start_workflow` : un argument est un JSON d'exécution valide si le fichier existe, se
  décode en JSON et contient `workflow` (égal au nom passé à `start_workflow`), `args` et `outputs`.
  Sinon c'est un argument ordinaire (un workflow peut donc toujours recevoir un fichier `.json` comme donnée).
  Un JSON d'exécution d'un **autre** workflow est refusé avec une erreur explicite.
- **Arguments d'origine** : en reprise, `start_workflow` remplace le contenu de `arg` par les `args` enregistrés,
  pour que le script se comporte comme lors de la première exécution. Le script doit donc lire `arg`
  **après** `start_workflow`.
- **Fichier** : la reprise continue d'écrire dans **le même fichier** JSON ; la date de chaque reprise est
  ajoutée à la liste `resumedAt`. `steps` est reconstruit depuis le début lors de la reprise.
- **Identifiant d'appel (`id`)** — calculé à partir de trois éléments :
  1. l'**`id` de l'appel d'outil précédent** (vide pour le premier appel) : les `id` sont **chaînés** (D19) ;
  2. le **nom de l'outil** ;
  3. l'**argument de l'appel** :

     | Argument | Ce qui entre dans l'`id` | Exemple |
     |---|---|---|
     | texte | **le texte lui-même**, tel quel | `ai "Rédige des notes…"` → `ai` + `Rédige des notes…` |
     | message (table avec `status`) | son `data` seulement (ses horodatages changeraient l'`id` à chaque exécution) | `show(results.read_file)` |
     | autre table | la table encodée en JSON, clés triées (y compris un éventuel champ `data`) | `ai { prompt = "Traduis" }` |
     | nombre / booléen | sa valeur | `un_outil(5)` (exemple fictif) |
     | aucun (`nil`) | rien | `show()` |

     Conséquence : **modifier le texte passé à un outil** (ex. la consigne de `ai`) change son `id`,
     donc l'étape est réexécutée lors d'une reprise, ainsi que toutes les suivantes (voir ci-dessous).
  - empreinte FNV-1a 64 bits en Lua pur, écrite en 16 caractères hexadécimaux ;
  - grâce au chaînage, deux appels identiques (ex. deux `show()`) n'ont jamais le même `id`, et **supprimer,
    déplacer ou ajouter une étape** change l'`id` de toutes les suivantes : en reprise, elles sont réexécutées
    au lieu de renvoyer une sortie périmée ;
  - un argument contenant des valeurs non sérialisables (ex. une fonction) produit une erreur.
- **Exécution** : le script est rejoué depuis le début, en deux phases :
  1. **Phase de rejeu** : tant que chaque outil appelé a son `id` dans `outputs`, il **sort immédiatement en
     renvoyant la sortie précédente**, sans rien exécuter (un email déjà envoyé n'est pas renvoyé, un appel IA
     déjà fait n'est pas refacturé) ; seul un outil d'affichage (`show`) est refait, pour revoir ce qui va être
     validé (D20) ;
  2. **Phase d'exécution** : dès qu'un outil doit être **réexécuté** (son `id` n'est pas dans `outputs` : étape
     en échec, nouvelle étape, argument modifié, étape supprimée ou déplacée plus haut dans le script, ligne
     supprimée de `outputs` à la main), **toutes les étapes suivantes sont invalidées** :
     - les sorties enregistrées qui n'ont pas été rejouées sont **supprimées de `outputs`** ;
     - cet outil et **tous les outils suivants s'exécutent normalement**, même si leur `id` était connu ;
     - le rejeu ne reprend jamais ensuite, jusqu'à la fin du script.

  Exemple, reprise d'un workflow arrêté à l'étape 3 :

  | Étape | `id` dans `outputs` ? | Résultat |
  |---|---|---|
  | 1. `read_file "reunion.txt"` | oui | ↷ rejouée |
  | 2. `ai "Rédige des notes…"` | oui | ↷ rejouée |
  | 3. `save "notes.txt"` | non (avait échoué) | ▶ **réexécutée** → invalide la suite |
  | 4. `confirm "Envoyer ?"` | — | ▶ exécutée |
  | 5. `send_email "equipe@…"` | — | ▶ exécutée |

  Si l'on modifie la consigne de l'étape 2, son `id` change : l'étape 2 et toutes les suivantes sont exécutées.
- **Questions** (`ask`, `confirm`) : une question déjà répondue n'est pas reposée ; l'étape rejouée renvoie au
  script la réponse enregistrée (`outputs[id].answer`), affichée sur sa ligne `↷` (EF13).
- **Déclencheurs** (EF14) : une reprise ne vérifie pas le déclencheur ; l'entrée enregistrée (`input`) est
  réutilisée, donc le même événement est retraité (le même fichier, pas un nouveau).
- **Limites acceptées** :
  - le Lua classique entre les outils est réexécuté ;
  - l'`id` ne dépend pas du `data` reçu : si un fichier lu a changé entre-temps, `read_file` renvoie quand même
    l'ancien contenu. Pour forcer la réexécution à partir d'une étape, supprimer son entrée de `outputs`
    dans le JSON : elle et toutes les suivantes seront réexécutées.

### EF9 — Lecture des emails (`read_emails`)
- Appel : `read_emails(7)` (7 derniers jours), `read_emails(last_run or 7)` (depuis la dernière exécution réussie,
  sinon 7 jours), `read_emails "2026-12-18T08:00:00Z"` (depuis une date UTC), ou
  `read_emails { since = …, mailbox = "INBOX", unread = true, max = 100, text_max = 5000, mark_read = true }`.
  Avec `uids = { 812, 815 }` à la place de `since`, il lit ces emails-là : ceux qu'a vus `every_new_email` (EF14),
  sans filtre de date ; `since` et `uids` ensemble sont une erreur, une liste vide rend une liste vide sans
  connexion, et les emails introuvables (supprimés ou déplacés entre-temps) sont signalés.
- `data` : liste d'emails, **du plus ancien au plus récent** : `uid`, `date` (arrivée, heure locale), `from`, `to`,
  `cc`, `subject`, `text` (texte brut, tronqué à `text_max` caractères), `attachments` (noms seulement), `unread`
  (non lu avant la lecture), `truncated`. Liste vide s'il n'y a rien de nouveau.
- **La boîte n'est pas modifiée** : la lecture IMAP marque les emails comme lus, l'outil remet ensuite « non lu »
  ceux qui l'étaient (`mark_read = true` pour les laisser lus) (D24).
- Période : `SEARCH SINCE` ne compare que des jours ; l'outil cherche avec un jour de marge puis garde, **à la
  seconde près**, les emails arrivés depuis le début de la période. L'heure d'arrivée est lue dans le premier
  en-tête `Received` (ajouté par le serveur à la réception), à défaut dans l'en-tête `Date`.
- Au plus `max` emails (100 par défaut) : les plus récents, avec un avertissement s'il y en a davantage. Seuls
  les 256 premiers Ko de chaque email sont lus (le texte vient en tête, les pièces jointes ensuite).
- Décodage : en-têtes RFC 2047, multipart, quoted-printable, base64, noms de pièces jointes RFC 2231, HTML
  converti en texte ; jeux de caractères UTF-8 et Europe de l'Ouest (tout autre est lu comme Windows-1252).
  Le décodage est dans `luaWork/mime.lua`, réutilisable par d'autres outils.
- Deux connexions IMAP par appel : recherche, puis lecture et remise en « non lu ».
- Serveur à certificat auto-signé (ex. **Proton Mail Bridge**, `127.0.0.1`, port 1143) : `IMAP_CERTIFICAT` donne
  le fichier de son certificat, avec lequel `curl` vérifie le serveur (D25). Un certificat refusé est signalé
  avec cette indication.
- Exemple : `workflows/resume_emails.lua` résume par IA les emails arrivés depuis la dernière exécution réussie.

### EF10 — Planification (`every`)
- `every "<fréquence>"`, placé **avant** `start_workflow` : le workflow ne s'exécute que si son heure est venue.
  Sinon `start_workflow` arrête le script (code 0) **sans rien écrire** : ni JSON d'exécution, ni `last_run`.
  ```lua
  require "luaWork"
  every "Monday 08:00"
  start_workflow "rapport_hebdo"
  ```
- Fréquences (heure locale, majuscules indifférentes, calcul dans `luaWork/planning.lua`) :

  | Fréquence | Prochaine exécution |
  |---|---|
  | `"1 day"`, `"7 days"`, `"2 weeks"`, `"1 month"`, `"3 months"` | N jours, semaines ou mois après le dernier essai, à la même heure (à la minute) ; 31 janvier + 1 mois = 28 ou 29 février |
  | `"Monday"` … `"Sunday"` (ou `"Mon"` … `"Sun"`) | chaque semaine ce jour-là, dès minuit |
  | `"12:15"` | chaque jour à cette heure |
  | `"Monday 08:00"`, `"1 day 12:15"`, `"1 month 09:00"` | jour ou intervalle, puis heure |

  Pas de minutes ni d'heures (D28). Une fréquence non comprise est une erreur Lua, avec des exemples.
- **Dernier essai** : la prochaine exécution se calcule depuis le début du dernier essai, réussi ou non, noté
  (`attempt`) à côté de `lastRun` dans `workflows/executions/last_run.json` (à défaut : `lastRun`). Un essai en cours a donc
  déjà pris sa place : lancé toutes les minutes, un workflow ne démarre pas une seconde fois pendant qu'il tourne
  (D26, D31).
- **Rattrapage** : une exécution manquée (ordinateur éteint) a lieu au lancement suivant, une seule fois.
- **Premier lancement** : un intervalle s'exécute tout de suite ; un jour ou une heure fixe attend sa première
  occurrence depuis le début de la journée (`"12:15"` lancé à 9 h : à 12 h 15 ; lancé à 14 h : tout de suite).
- **Échec** (un outil en erreur) : nouvel essai 30 min plus tard, puis 1 h, 2 h, 4 h…, au plus tard à la date
  normale ; un succès remet le compte à zéro (D27). Le nombre d'échecs d'affilée et l'heure du dernier
  (`failures`, `failedAt`) sont notés dans la même entrée. Comme `last_run` n'avance qu'en cas de succès,
  `read_emails(last_run or 7)` ne perd rien. Une erreur Lua (bogue du script) attend la date normale.
- **Options du script**, retirées de `arg` avant qu'il ne les voie :
  - `--now` : exécuter même si ce n'est pas l'heure (la suite est calculée depuis cet essai) ;
  - `--auto` (utilisé par le planificateur) : arrêt **silencieux** quand ce n'est pas l'heure, et un script
    **sans `every` ne s'exécute pas** (arrêt dans `start_workflow`, ou au premier outil sans `start_workflow`).
- Lancé à la main hors de son heure, le script affiche la prochaine exécution et la commande avec `--now`.
  Une reprise (EF8) n'est jamais bloquée par `every`.
- Erreurs de programmation : `every` après `start_workflow` ou après un outil, appelé deux fois, ou suivi d'un
  outil sans `start_workflow`.
- **Planificateur** : `luaWork/planificateur.lua` lance l'un après l'autre, avec `--auto`, les workflows de `workflows/`
  dont le texte contient un appel à `every` ou à un déclencheur (`every_…`, EF14), et n'affiche que la sortie de
  ceux qui se sont exécutés. Un workflow à déclencheur qui vient de s'exécuter (un nouveau JSON d'exécution) est
  relancé aussitôt, tant qu'il s'exécute encore (des événements attendent), au plus 10 fois par passage (v0.25).
  À lancer **toutes les minutes** depuis la
  racine du projet (D29) :
  - Linux, timer systemd de l'utilisateur (Arch n'installe pas cron par défaut) :
    ```
    ~/.config/systemd/user/lua_work.service :
      [Service]
      Type=oneshot
      WorkingDirectory=/chemin/vers/lua_work
      ExecStart=/usr/bin/lua5.4 luaWork/planificateur.lua
    ~/.config/systemd/user/lua_work.timer :
      [Timer]
      OnCalendar=minutely
      [Install]
      WantedBy=timers.target
    ```
    puis `systemctl --user enable --now lua_work.timer` ; sortie : `journalctl --user -u lua_work`. Un service
    `oneshot` encore en cours n'est pas relancé. Le timer ne tourne que pendant la session de l'utilisateur
    (sauf `loginctl enable-linger`) ; c'est aussi le cas de Proton Mail Bridge.
  - Linux, cron : `* * * * * cd /chemin/vers/lua_work && lua5.4 workflows/start_all.lua >> workflows/executions/planificateur.log 2>&1`
  - Windows, Planificateur de tâches : programme `lua54`, argument `luaWork\planificateur.lua`, « Commencer dans » : le
    dossier du projet, déclencheur répété toutes les minutes (non essayé).
- **Verrou** (v0.25) : un workflow avec `every` ou un déclencheur (EF14) ne s'exécute jamais deux
  fois en même temps (planificateur et lancement à la main, ou cron qui relance le planificateur avant la fin du
  précédent). `start_workflow` pose le verrou `workflows/executions/<nom>.lock`, retiré à la fin, même en cas d'erreur ; un
  verrou dont le processus n'existe plus (machine éteinte, processus tué) est repris. Verrou pris : arrêt, en
  silence avec `--auto`, sinon `◷ <nom> : déjà en cours (depuis 10:42)`. Les autres workflows n'ont pas de verrou :
  un même script peut tourner deux fois en même temps, avec des arguments différents.
- `workflows/executions/last_run.json` est écrit d'un seul coup (fichier temporaire, puis renommage : jamais à moitié écrit)
  et sous un verrou court : deux workflows qui tournent en même temps ne perdent pas leurs mises à jour (v0.25).

### EF11 — Contexte des appels IA (`context_file`)
- Dans un workflow, chaque appel `ai` (et `classify`, `agent`) envoie d'abord le **contexte commun**
  `context/_commun.md` du dossier des workflows (qui l'on est, préférences valables partout), puis le **contexte
  du workflow** `context/<nom>.md` (`workflows/resume_emails.lua` → `workflows/context/resume_emails.md`) : le but
  du workflow, ses préférences, ce qu'il faut ignorer. Les deux sont joints par une ligne `---` ; l'appel les
  annonce : `contexte : <commun> + <workflow>`. `_commun.md` est créé avec un commentaire seul (il n'envoie rien
  tant qu'il n'est pas rempli).
- **Créé automatiquement** au premier appel `ai` s'il n'existe pas, avec un mode d'emploi en commentaire
  `<!-- … -->` ; l'appel l'annonce : `✎ contexte créé : <fichier> (à compléter …)`.
- **Envoi** : le texte du fichier sans ses commentaires `<!-- … -->` (lignes vides multiples réduites) précède la
  consigne dans le message `system` (contexte, ligne `---`, consigne) ; sans donnée, le contexte forme le message
  `system` et la consigne le message `user`. Un fichier vide, ou qui ne contient que des commentaires, n'envoie
  rien. Chaque envoi est signalé entre `▶` et `✓` : `contexte : <fichier>`.
- **Appel sans contexte** : `ai { prompt = "…", context = false }`.
- `context_file` (variable posée par `start_workflow`) peut être changé par le script :
  `context_file = "autre.md"` (relatif au dossier de lancement), `context_file = nil` (plus que le contexte
  commun pour la suite du workflow).
- **Mode autonome** : pas de contexte, aucun fichier créé.
- Reprise (EF8) : le contexte n'entre pas dans l'`id` ; un appel déjà fait n'est pas refait si le contexte a
  changé depuis.

### EF12 — Notifications (`notify`, `notify_by`)
- **Choix des canaux**, en début de script : `notify_by "telegram"`, `notify_by "telegram, slack"` ou
  `notify_by { "telegram", "email" }` ; il vaut pour tous les `notify` qui suivent (un nouvel appel le remplace).
  **Sans `notify_by`, la console** : la notification est affichée, encadrée, entre `▶` et `✓` :
  ```
  ▶ notify : Résumé des emails
    ┌─ Résumé des emails
    │ texte…
    └─
  ✓ notify : Résumé des emails  (0 s)
  ```
- `notify_by` vérifie **aussitôt** chaque canal : nom connu et clés de configuration présentes dans `.env`. Sinon,
  erreur Lua qui arrête le script avant tout travail : `notify_by : telegram : TELEGRAM_TOKEN, TELEGRAM_CHAT_ID
  manquant (fichier .env)` (lancé par le planificateur, le script la répète à chaque lancement jusqu'à correction).
- **Envoi** : `notify "Titre"` envoie le titre et `data` (la donnée précédente) ;
  `notify { title = "Titre", data = "Texte", channels = "slack" }` (`channels` : pour cet appel seulement). Un
  titre seul suffit (`data` vide) ; sans titre ni donnée : `error` « rien à envoyer ». Une donnée structurée part
  en JSON. `data` est transmis inchangé à l'outil suivant.
- **Canaux fournis** (configuration dans `.env`) :

  | Canal | Configuration | Envoi |
  |---|---|---|
  | `console` | — | affichage encadré (canal par défaut) |
  | `telegram` | `TELEGRAM_TOKEN` (jeton du bot), `TELEGRAM_CHAT_ID` (destinataire) | API Bot `sendMessage` en HTML : titre en gras, texte échappé, sans aperçu des liens. Au-delà de 4 096 caractères (comptés comme Telegram, en UTF-16), plusieurs messages coupés entre deux lignes et numérotés `(1/3)`… |
  | `slack` | `SLACK_WEBHOOK` (URL d'un webhook entrant) | `{"text": …}`, titre en gras, texte échappé ; tronqué au-delà de 39 000 caractères |
  | `email` | `NOTIF_EMAIL` (destinataires) et `SMTP_SERVEUR`, `SMTP_USER`, `SMTP_MDP` | email texte, sujet = titre (sinon première ligne) ; pas de brouillon |

- **Ajouter un canal** = déposer un fichier `luaWork/canaux/<nom>.lua` qui renvoie une table :
  `config` (clés de `.env` nécessaires), `envoyer` (fonction qui reçoit `{ title = …, text = … }` et renvoie `true`
  et un détail éventuel, ou `nil` et le message d'erreur), et `affichage = true` s'il affiche lui-même la
  notification (sinon `notify` signale l'envoi : `telegram : envoyé (2 messages)`). Voir `luaWork/notification.lua`.
  Un canal qui sait poser une question ajoute `demander` (EF13), et `clavier = true` s'il faut quelqu'un au
  clavier pour répondre (la console).
- **Échec** : si un canal échoue, `notify` échoue (`error`) ; le message nomme chaque canal en échec avec sa raison
  et ceux où la notification est déjà partie : `slack : invalid_token (déjà envoyé : telegram)`. En mode suivi, le
  workflow s'arrête (Q7) ; un nouvel essai (`every`) renverra aussi sur les canaux qui avaient réussi.
- **Reprise** (EF8) : une notification partie lors de l'exécution reprise n'est pas renvoyée (étape rejouée).
- **Secrets** : le jeton Telegram et l'URL du webhook Slack ne passent que par le fichier de configuration de
  `curl`, jamais par la ligne de commande ni la console ; un message d'erreur qui les contiendrait les remplace
  par `<jeton>` ou `<webhook>`.

### EF13 — Questions (`ask`)
- `ask` pose une question à un humain et **attend sa réponse**. Il transmet `data` inchangé et **renvoie la
  réponse** (texte), puis le message de l'étape :
  ```lua
  if ask "Envoyer le résumé à l'équipe ?" == "oui" then send_email "equipe@exemple.fr" end
  local choix = ask { "Que faire du résumé ?", options = { "Envoyer", "Archiver", "Rien" } }
  local objet = ask { "Objet de l'email ?", free_text = true }
  ```
- **Forme de la réponse** :

  | Argument | Réponses acceptées | Valeur renvoyée |
  |---|---|---|
  | `ask "Question ?"` | oui / non (aussi `o`, `n`, `yes`, `no` ; majuscules indifférentes) | `"oui"` ou `"non"` |
  | `options = { "Envoyer", "Archiver" }` | un choix : son bouton, son texte (majuscules indifférentes) ou son numéro | le choix tel qu'écrit dans `options` |
  | `free_text = true` | un texte (avec `options` : un choix, ou un autre texte) | le texte, sans les espaces autour |

- **Autres clés** : `question` (ou le premier élément de la table) ; `wait` : attente sur Telegram, en secondes
  ou `"30 s"`, `"10 min"`, `"2 h"` (1 h par défaut ; 24 h au plus, garde-fou : `every` ne descend pas sous un
  jour (D28), et le planificateur ne lance rien d'autre pendant l'attente. Telegram, lui, n'impose pas de
  délai : la question garde ses boutons, et la réponse est lue dans les 3 s) ; `default` :
  réponse retenue si personne ne répond (délai dépassé, entrée standard fermée, aucun canal pour poser la
  question) ; `channels` : canaux pour cet appel seulement. Une clé inconnue, une option vide ou en double, une
  durée ou une réponse par défaut impossibles sont refusées dès l'appel (`error`).
- **Canal des questions** : le **premier** des canaux choisis par `notify_by` (ou `channels`) qui sait poser une
  question : `console` et `telegram` (`slack` et `email` ne font qu'envoyer). Quand le planificateur lance le
  workflow (`--auto`), personne n'est au clavier : la console est sautée. Ainsi, avec
  `notify_by "console, telegram"`, la question est posée dans la console quand on lance le workflow soi-même, et
  sur Telegram quand c'est le planificateur.
- **Console** : `❓` et la question, les choix numérotés, puis `Réponse (oui/non) :` ; une réponse non comprise
  est redemandée ; l'attente n'a pas de limite (Lua ne sait pas lire le clavier avec un délai).
  ```
  ▶ ask : Que faire du résumé ?
    ❓ Que faire du résumé ?
       1. Envoyer
       2. Archiver
       3. Rien
    Réponse (1-3) : 2
  ✓ ask : Que faire du résumé ?  (4 s)  →  Archiver
  ```
- **Telegram** : la question part précédée de `❓`, en gras, avec son heure limite (« Réponse attendue jusqu'à
  09:42. », ou « jusqu'au 21/12 à 01:30. » si elle tombe un autre jour) et des boutons (Oui / Non, ou les
  options). Avec `free_text`, on répond par « Répondre » sur la question, ou par un message envoyé après elle (une
  commande `/…` n'est jamais une réponse). La réponse est cherchée toutes les 3 s (`getUpdates`) parmi les
  messages du chat configuré qui concernent cette question ; une réponse écrite à la question mais non comprise
  reçoit un message d'aide. À la fin, la question ne garde que son texte, suivi de la réponse retenue (`✅ Non`, ou
  `⏱ Sans réponse : Non par défaut`) : consignes et boutons disparaissent.
  ```
  ▶ ask : Envoyer le résumé à l'équipe ?
    telegram : question envoyée, réponse attendue jusqu'à 09:42
  ✓ ask : Envoyer le résumé à l'équipe ?  (37 s)  →  oui
  ```
- **Bot partagé** : les mises à jour Telegram sont lues **sans être consommées** (jamais d'`offset`) : le même bot
  peut servir à `tgn` ou à un autre programme, chacun reconnaît les réponses à ses propres questions. Limite :
  Telegram ne montre que les 100 plus anciennes mises à jour non consommées ; au-delà, une réponse plus récente
  reste invisible jusqu'à ce qu'un autre programme fasse de la place (`tgn` le fait) ou que les anciennes
  expirent (24 h). `ask` le signale dans la console.
- **Sans réponse** : la réponse `default` si elle est donnée (`telegram : pas de réponse en 1 h → réponse par
  défaut : non`), sinon `error` (`telegram : pas de réponse en 1 h`) ; en mode suivi, le workflow s'arrête. Une
  question qui n'a pas pu partir (Telegram refuse, réseau coupé) est toujours une `error`, même avec `default`.
- **Trace et reprise** : la réponse est notée dans l'étape (`answer`) et dans `outputs` ; en reprise, une question
  déjà répondue n'est pas reposée et sa réponse est rendue au script (EF8).
- **Planificateur** : il lance les workflows l'un après l'autre, et un service systemd `oneshot` encore en cours
  n'est pas relancé : un workflow qui attend une réponse retarde tous les autres, au plus de `wait`. Dans un
  workflow planifié, garder `wait` court, avec une réponse `default` prudente.
- `confirm "Question ?"` est un `ask` oui / non qui échoue sur « non » (`annulé par l'utilisateur`) ; il accepte
  `wait`, `default` et `channels`.
- Secrets : comme pour `notify` (EF12), le jeton ne passe que par le fichier de configuration de `curl` et
  n'apparaît dans aucun message.

### EF14 — Déclencheurs (`every_new_file`, `every_new_email`…)

> Spécifié en v0.25, développé en v0.26 : mécanisme commun dans `luaWork/declencheurs.lua`, un fichier par
> déclencheur dans `luaWork/declencheurs/`.

- Un **déclencheur** lance le workflow quand un **événement** s'est produit (un nouveau fichier, un email, une
  commande Telegram…), là où `every` le lance à une heure donnée. Le planificateur lance le workflow chaque
  minute ; s'il ne s'est rien passé, le script s'arrête aussitôt, sans rien écrire. La vérification a lieu à
  chaque passage, sans surveillance continue (inotify, IMAP IDLE) : aucun programme ne tourne en permanence, le
  fonctionnement est le même sous Windows, et le délai est d'une minute environ.
  ```lua
  require "luaWork"
  every_new_file { "~/Notes", pattern = "*.txt" }
  notify_by "telegram"
  local fichier = start_workflow "notes"   -- s'arrête ici s'il n'y a pas de nouveau fichier

  read_file(fichier)
  ai "Extrais de ces notes de réunion la liste des actions : qui, quoi, pour quand."
  notify("Actions : " .. fichier)

  end_workflow()                            -- le fichier est noté comme traité
  ```

  | Déclencheur | Événement | Entrée du workflow |
  |---|---|---|
  | `every_new_file "dossier"` | un fichier est apparu dans le dossier | son chemin |
  | `every_file_update "fichier"` | le fichier (ou un fichier du dossier) a changé | son chemin |
  | `every_new_email()` | des emails sont arrivés | la liste de leurs UID |
  | `every_telegram_command "/cmd"` | la commande a été envoyée au bot | le texte qui suit la commande |
  | `every_new_line "journal"` | de nouvelles lignes ont été écrites | ces lignes (un texte, séparées par `\n`) |
  | `every_success_of "workflow"` | l'autre workflow vient de réussir | sa donnée finale |
  | `every_condition(fonction)` | la fonction renvoie une nouvelle valeur | cette valeur |
  | `every_pr_comment "o/depot"` | un commentaire a été posté sur une pull request | `{ pr, url, author, body, id, created_at, head, base, state, title }` |
  | `every_open_pr_comment "o/depot"` | le même, sur une PR encore ouverte | idem |
  | `every_new_issue "o/depot"` | une issue a été ouverte | `{ issue, url, author, title, body, labels, created_at }` |
  | `every_new_pr "o/depot"` | une PR est prête à relire | `{ pr, url, author, title, body, base, head, labels, draft, created_at }` |
  | `every_dependabot_alert "o/depot"` | de nouvelles alertes Dependabot sur un paquet | `{ package, manifest, severity, slug, numbers, patched, text, alerts, … }` |

- **Place** : comme `every`, avant `start_workflow` et le premier outil. Le déclencheur pose la règle ;
  `start_workflow` l'applique avant toute écriture, car l'état du déclencheur est rangé sous le nom du workflow.
  **Un seul déclencheur par workflow**. Il se combine avec `every`, qui limite alors à une exécution par période :
  `every "1 day"` et `every_new_email` donnent au plus une exécution par jour, au premier nouvel email.
- **Entrée** : ce qui a déclenché devient l'entrée du workflow (`input`, le `data` reçu par le premier outil), et
  `start_workflow` la renvoie. Passer aussi une entrée à `start_workflow` est une erreur.
- **Curseur** : chaque déclencheur garde un curseur dans l'entrée du workflow de `workflows/executions/last_run.json`
  (`trigger`) : fichiers déjà traités, état du fichier surveillé, dernier email vu, position dans un journal… Le
  JSON d'exécution note l'événement et le curseur à enregistrer en cas de réussite (`trigger`).
- **Rien n'est perdu** : le curseur n'avance qu'à `end_workflow()`, et seulement jusqu'à ce qui a été vu au début
  de l'exécution ; un événement survenu pendant qu'elle tourne est traité par la suivante. Après un échec, le même
  événement revient : nouvel essai 30 min plus tard, puis 1 h, 2 h et 4 h ; au 5e échec, il est **mis de côté** (le
  curseur passe outre) et signalé. Les autres événements ne l'attendent pas. Une commande Telegram, elle, n'est pas
  retentée (voir plus bas). L'essai est compté dès le début de l'exécution : un arrêt brutal (processus tué,
  machine éteinte) compte comme un échec, et un événement qui fait planter le script finit mis de côté.
- **Un événement par exécution**, le plus ancien d'abord : dix fichiers donnent dix exécutions, que le
  planificateur enchaîne (EF10). Sauf `every_new_email` (tous les nouveaux emails d'un coup) et `every_new_line`
  (toutes les nouvelles lignes, 1 000 au plus).
- **Première activation** : ce qui existe déjà n'est pas un événement ; le déclencheur note l'état présent sans
  exécuter le workflow. Sinon, un dossier de 500 PDF lancerait 500 exécutions, et autant d'appels IA. Exceptions :
  `existing = true`, et `move_to` (`every_new_file`). La ligne
  `◷ <nom> : première vérification ; l'état présent sert de référence (<déclencheur>)` s'affiche alors une fois,
  même avec `--auto`. Changer ce que surveille le déclencheur (dossier ou fichier, `pattern`, `recursive`,
  `content`, boîte, `from`, `subject`, commande, `match`, workflow suivi) est une nouvelle première activation ;
  pas les autres options (`existing`, `move_to`, `max_age`, `check`…), ni la fonction de `every_condition`.
- **Vérification impossible** (dossier absent, Bridge arrêté, réseau coupé, erreur dans la fonction de
  `every_condition`) : ni événement, ni échec du workflow. Rien ne s'exécute ; la ligne
  `⚠ <nom> : vérification impossible : <raison>` s'affiche au plus une fois par heure avec `--auto` (le journal du
  planificateur n'est pas inondé), à chaque fois à la main ; une notification part quand ça dure depuis une heure
  (`⚠ <nom> : vérification impossible depuis 1 h`), puis quand ça remarche
  (`✓ <nom> : vérification de nouveau possible`, ligne affichée aussi dans la console).
- **Signalements** (événement mis de côté, vérification impossible qui dure) : par les canaux de `notify_by` s'il
  précède `start_workflow`, sinon dans la console, donc dans le journal du planificateur.
- **Lancement à la main** : sans événement, `◷ notes : rien de nouveau (every_new_file ~/Notes)`, suivi au besoin
  de la raison (`1 fichier(s) en cours d'écriture`, `fichier absent`…) ; un événement qui attend après un échec :
  `◷ notes : nouvel essai après échec prévu le … (every_new_file ~/Notes : rapport.pdf)`. `--now` ignore `every`,
  `check`, `hours`, `days`, `at_most` et l'attente après un échec, mais pas l'événement : sans lui, il n'y a rien à
  traiter.
- **Affichage** : sous le titre de l'exécution, `◆ every_new_file : rapport.pdf` dit ce qui l'a déclenchée (§ 3.3).
- **Reprise** (EF8) : le déclencheur n'est pas vérifié, l'entrée enregistrée est réutilisée ; à la réussite, le
  curseur avance comme noté dans le JSON d'exécution, jamais en arrière.
- **Erreurs de programmation** (`error` dès l'appel) : déclencheur après `start_workflow` ou après un outil, deux
  déclencheurs, déclencheur suivi d'un outil sans `start_workflow`, option inconnue, motif ou durée invalide,
  configuration manquante dans `.env` (emails, Telegram).
- **Chemins** : `~` désigne le dossier personnel (`HOME`, sous Windows `USERPROFILE`) ; un chemin relatif part de
  la racine du projet. Sous Windows, préférer des chemins sans accents (§ 6).
- **Options communes** :

  | Option | Effet | Par défaut |
  |---|---|---|
  | `check = "15 min"` | intervalle entre deux vérifications (`"10 min"`, `"2 h"`, comme le `wait` de `ask`) | chaque passage du planificateur |
  | `hours = "08:00-20:00"` | vérifier seulement dans cette plage, qui peut passer minuit (`"22:00-06:00"`) ; les événements attendent sa réouverture | toute la journée |
  | `days = "Mon-Fri"` | jours de vérification (`"Sat-Sun"`, `"Mon,Wed,Fri"` ; noms comme pour `every`) | tous les jours |
  | `at_most = "2 h"` | au plus une exécution par durée, comptée depuis le début de la précédente ; les événements s'accumulent | pas de limite |

- **`every_new_file`** : un fichier apparu dans un dossier.
  - `every_new_file "~/Scans"`, ou `every_new_file { "~/Scans", pattern = "*.pdf", recursive = true }`.
  - Fichiers ordinaires seulement. `pattern` : un motif ou une liste (`{ "*.pdf", "*.jpg" }`), avec `*` et `?`,
    majuscules indifférentes ; `recursive = true` : sous-dossiers compris. Ignorés : les fichiers cachés (nom
    commençant par `.`) et temporaires (`*.part`, `*.crdownload`, `*.tmp`, `*.swp`, `~$*`, `*~`).
  - Un fichier en cours d'écriture n'est pas encore nouveau : sa date de modification doit avoir au moins une
    minute.
  - Entrée : le chemin du fichier (le dossier tel qu'écrit, `~` remplacé, puis le nom) ; le plus ancien d'abord,
    d'après la date de modification.
  - Curseur : les noms des fichiers traités ou mis de côté ; un fichier supprimé en sort. Un fichier renommé est un
    nouveau fichier : c'est ainsi qu'on fait retraiter un fichier mis de côté.
  - **Dossier d'entrée** : avec `move_to = "Traités"`, le fichier part après une réussite dans ce dossier (relatif
    au dossier surveillé, créé au besoin ; ` (2)` ajouté au nom s'il existe déjà) ; un fichier mis de côté part
    dans `Erreurs/` (option `failed_to`). Les fichiers déjà présents sont traités (`existing` vaut `true`). À
    réserver à un dossier dédié : pas `Téléchargements`, ni un dossier synchronisé.
  - **Fichier imposé** : `lua5.4 script.lua chemin/du/fichier` (relatif : depuis le dossier de lancement ; il
    peut être hors du dossier surveillé) exécute le workflow aussitôt avec ce fichier pour entrée (chemin absolu), à
    la place du prochain nouveau fichier : pour rejouer un fichier déjà traité ou en essayer un autre. Le déclencheur
    n'est pas examiné : curseur, essais et `move_to` / `failed_to` ne sont pas touchés ; le verrou est pris.
    Affichage : `◆ every_new_file : /chemin/du/fichier (imposé en argument)`. Fichier absent : erreur.
  - La liste des fichiers, avec leur taille et leur date de modification, vient de `systeme.lua` (Linux : `find` ;
    Windows : PowerShell).
- **`every_file_update`** : un fichier modifié.
  - `every_file_update "~/notes/todo.md"`, ou un dossier : `every_file_update { "~/notes", pattern = "*.md" }` (un
    fichier nouveau ou modifié par exécution ; mêmes options que `every_new_file`, sauf `move_to`).
  - Changement : date de modification ou taille différente de la dernière version traitée ; avec
    `content = true`, le contenu décide (empreinte), pour un programme qui réécrit le fichier à l'identique.
  - Même règle de stabilité : une minute sans modification (un éditeur qui enregistre trois fois ne donne qu'une
    exécution). Un fichier supprimé ne déclenche rien ; recréé, il compte comme modifié.
  - Entrée : le chemin du fichier.
  - Curseur : la version traitée de chaque fichier (date, taille, empreinte avec `content`). À la réussite, la
    nouvelle version remplace celle que le curseur avait au début de l'exécution, si elle n'a pas changé
    entre-temps : la reprise d'une vieille exécution ne le fait pas reculer. Les dates ne sont pas comparées : un
    fichier restauré avec une date plus ancienne (`cp -p`, `rsync -t`, archive) est une modification comme une
    autre, traitée une fois.
- **`every_new_email`** : des emails arrivés.
  - `every_new_email()`, ou `every_new_email { from = "chef@exemple.fr", subject = "facture", mailbox = "INBOX" }` ;
    configuration `IMAP_*`, comme `read_emails` (EF9).
  - Détection par la commande IMAP `STATUS` (`UIDNEXT`, `UIDVALIDITY`) : aucun email lu, rien de changé dans la
    boîte (D24). Avec `from` ou `subject`, une recherche IMAP parmi les nouveaux emails (texte contenu, majuscules
    indifférentes) ; les emails écartés font avancer le curseur sans exécution.
  - Entrée : la liste des UID des nouveaux emails, tous dans la même exécution, à lire avec
    `read_emails { uids = … }` (EF9) :
    ```lua
    every_new_email { from = "chef@exemple.fr", at_most = "1 h" }
    notify_by "telegram"
    local uids = start_workflow "emails_chef"
    read_emails { uids = uids }
    ai "Résume ces emails en trois lignes."
    notify "Emails du chef"
    end_workflow()
    ```
  - Curseur : `UIDNEXT` et `UIDVALIDITY` ; si `UIDVALIDITY` change (boîte recréée sur le serveur), l'état présent
    devient la référence, sans exécution.
- **`every_telegram_command`** : une commande envoyée au bot.
  - `every_telegram_command "/resume"`, ou `every_telegram_command { "/resume", max_age = "1 h" }` ; configuration
    `TELEGRAM_*` (EF12).
  - Compte : un message du chat configuré (dans un groupe : de n'importe quel membre) qui commence par la commande
    (majuscules indifférentes, `/resume@NomDuBot` accepté), suivie d'un espace ou de rien.
  - Entrée : le texte qui suit la commande (`/resume 3` donne `"3"` ; `""` sans rien).
  - Les mises à jour sont lues sans être consommées, comme pour `ask` (EF13) : le bot reste partageable avec `tgn`,
    dont il ne faut pas reprendre les commandes (ex. `/distant`).
  - Accusé de réception : le bot répond à la commande `▶ resume_emails lancé`, message modifié à la fin :
    `✅ resume_emails terminé (12 s)` ou `✗ resume_emails : <erreur>` (`✗ resume_emails : interrompu` au passage
    suivant, après un arrêt brutal). Une commande en échec n'est pas retentée : il suffit de la renvoyer.
  - Une commande de plus de `max_age` (1 h par défaut ; ex. ordinateur éteint quand elle a été envoyée) est
    ignorée, avec la réponse `⏱ /resume ignorée : envoyée il y a 3 h`.
  - Plusieurs commandes en attente : une par exécution, la plus ancienne d'abord. Curseur : le numéro de la dernière
    commande traitée (`update_id`). Même limite que `ask` : Telegram ne montre que les 100 plus anciennes mises à
    jour non consommées (EF13).
- **`every_new_line`** : de nouvelles lignes dans un fichier, typiquement un journal.
  - `every_new_line "/var/log/app.log"`, ou `every_new_line { "/var/log/app.log", match = "ERROR" }` (`match` :
    motif Lua ; les autres lignes font avancer le curseur sans exécution).
  - Entrée : les nouvelles lignes complètes, 1 000 au plus par exécution (la suite à la suivante) ; une dernière
    ligne sans retour à la ligne attend d'être finie. Texte converti en UTF-8 valide (comme les emails :
    Windows-1252 si ce n'est pas de l'UTF-8).
  - Curseur : la position dans le fichier ; à la première activation, la fin du fichier. Un fichier plus court que
    la position a été recommencé (rotation du journal) : lecture depuis le début ; les lignes écrites dans
    l'ancien fichier entre la dernière vérification et la rotation sont perdues.
- **`every_success_of`** : un autre workflow a réussi.
  - `every_success_of "resume_emails"` : le nom que l'autre workflow passe à `start_workflow`.
  - Événement : un `lastRun` de l'autre workflow plus récent que celui déjà traité ; plusieurs réussites entre deux
    vérifications n'en font qu'une, la dernière.
  - Entrée : la donnée finale de cette exécution (le `data` de son dernier message), lue dans son JSON
    d'exécution ; `end_workflow()` note pour cela le chemin de ce JSON dans `last_run.json` (`lastExecution`).
- **`every_new_issue`** : une nouvelle issue GitHub.
  - `every_new_issue "propriétaire/dépôt"`, ou `{ "o/depot", label = "agent", author = "alice", contains = "@agent" }`
    (`label`, `author` : un nom ou une liste ; `label` : au moins un ; `contains` : dans le titre ou le corps,
    majuscules indifférentes) ; avec `gh`.
  - Compte : une issue (pas une PR : `pull_request` absent dans l'API) **ouverte** au moment de la vérification,
    de numéro plus grand que le curseur ; une issue dont le corps porte la marque `<!-- luawork -->` est ignorée.
    Lecture : `repos/<dépôt>/issues?state=all&sort=created&direction=desc&per_page=100` (au-delà de 100 nouvelles
    issues et PR entre deux vérifications, les plus anciennes sont perdues).
  - Première activation : le plus grand numéro existant (issues et PR) est la référence. Entrée : `{ issue, url,
    author, title, body, labels, created_at }`. Une par exécution, la plus ancienne d'abord ; 3 essais. Curseur :
    `{ number }`, qui passe aussi les issues écartées dès qu'aucune issue retenue ne les précède.
- **`every_new_pr`** : une nouvelle pull request GitHub, prête à relire (revue de code automatique).
  - `every_new_pr "propriétaire/dépôt"`, ou `{ "o/depot", base = "beta", head = "feature/*", author = "alice",
    label = "revue", contains = "api", draft = true }` (`base`, `head` : motifs `*` `?` ; `author`, `label` : un nom
    ou une liste ; `draft = true` : les brouillons aussi, dès leur ouverture) ; avec `gh`.
  - Compte : une PR **ouverte**, de numéro plus grand que le curseur ; un brouillon attend d'être marqué prêt à
    relire (sauf `draft = true`) ; une PR dont la description porte la marque `<!-- luawork -->` (`pull_request_ai`)
    est ignorée. Lecture : `repos/<dépôt>/pulls?state=open&sort=created&direction=desc&per_page=100`.
  - Première activation : le plus grand numéro existant (issues et PR) est la référence. Entrée : `{ pr, url,
    author, title, body, base, head, labels, draft, created_at }`. Une par exécution, la plus ancienne d'abord ;
    3 essais. Curseur : `{ number, drafts }` : `number` passe tout ce qui a été vu, `drafts` garde les PR retenues
    pas encore traitées (brouillons, PR en attente d'exécution), retirées à leur exécution ou à leur fermeture.
  - PR imposée : son numéro ou son adresse en argument du script (`repos/<dépôt>/pulls/<n>`) : relue aussitôt,
    sans filtre ni curseur ; fermée ou introuvable : erreur.
  - `checkout_pr(pr)` (outil) : `git fetch origin pull/<n>/head`, clone remis au propre, HEAD détachée sur la PR,
    qui devient celle de `comment_pr` ; la revue se fait avec `agent { …, diff = "origin/" .. pr.base }`.
- **`every_dependabot_alert`** : de nouvelles alertes de sécurité Dependabot (correction par un agent).
  - `every_dependabot_alert "propriétaire/dépôt"`, ou `{ "o/depot", severity = "medium", scope = "runtime",
    ecosystem = "npm", ignore = { "resources/theme/" } }` (`severity` : gravité minimale ; `scope = "runtime"` écarte
    `development`, garde une portée inconnue ; `ecosystem`, `ignore` : un texte ou une liste) ; avec `gh`, alertes
    activées dans le dépôt. Lecture : `gh api --paginate repos/<dépôt>/dependabot/alerts?state=open&per_page=100`.
  - Un événement par paquet et fichier de dépendances (clé `d:<écosystème>:<paquet>@<fichier>`), ordonnés par leur
    plus petit numéro d'alerte. Entrée : `{ repo, ecosystem, package, manifest, scope, relationship, severity, slug,
    url, numbers, patched, text, alerts }` ; `text` : les alertes en texte pour un agent ou une PR (champs absents
    omis, descriptions sur une ligne, 12 000 caractères en tout, de 300 à 1 500 chacune). 3 essais.
  - Première activation : le plus grand numéro d'alerte (tous états) est la référence. Curseur : `{ number, done }` :
    `number` ne dépasse jamais une alerte retenue qui attend ; `done` garde les numéros traités au-delà ; les alertes
    écartées par les filtres, ou fermées, sont passées.
  - Alerte imposée : son numéro ou son adresse en argument du script : son paquet, avec ses autres alertes ouvertes
    du même fichier, sans filtre ni curseur ; fermée ou introuvable : erreur. Alertes désactivées : vérification
    impossible, avec ce motif.
- **`every_pr_comment`** : un nouveau commentaire sur une pull request GitHub.
  - `every_pr_comment "propriétaire/dépôt"`, ou `{ "o/depot", pr = 263, contains = "@agent", author = "alice" }`
    (`author` : un compte ou une liste) ; avec `gh` (`GH`, EF15), connecté à un compte qui voit le dépôt.
  - Compte : un commentaire de la conversation d'une PR, lu par l'API GitHub (`issues/comments`, ou
    `issues/<pr>/comments` avec `pr`) ; pas les issues, ni les commentaires de ligne d'une revue de code. Ignorés :
    ceux de `comment_pr`, qui portent la marque `<!-- luawork -->` (pas de boucle revue → revue).
  - `head = "agent/*"` : seulement les PR dont la branche suit ce motif (`*`, `?`). **`every_open_pr_comment`** :
    le même déclencheur, limité aux PR ouvertes. Un commentaire écarté (branche, PR fusionnée ou fermée) ne lance
    rien ; le curseur le passe dès qu'aucun commentaire retenu ne le précède.
  - Entrée : `{ pr, url, author, body, id, created_at, head, base, state, title }` (branches, état et titre de la
    PR : `gh pr view`). Un par exécution, le plus ancien d'abord ; 3 essais.
  - Curseur : `{ id, since }` : le plus grand identifiant de commentaire traité, et la date à partir de laquelle
    relire (le plus ancien commentaire en attente, sinon une heure avant la vérification). Première activation :
    le dernier commentaire existant est la référence. `gh` en échec : vérification impossible (règles communes).
- **`every_condition`** : une condition écrite en Lua.
  - `every_condition(fonction)`, ou `every_condition { fonction, check = "15 min" }`.
  - La fonction est appelée à chaque vérification. Événement : elle renvoie une valeur (ni `nil` ni `false`)
    différente de la dernière traitée ; `nil` ou `false` remet à zéro, et la même valeur pourra redéclencher.
  - Entrée : cette valeur (texte, nombre, booléen ou table : sérialisable en JSON). Une erreur dans la fonction, ou
    une valeur non sérialisable, est une vérification impossible.
  - Curseur : la dernière valeur traitée (aucune après une remise à zéro). À la réussite, la valeur traitée le
    remplace s'il n'a pas changé depuis le début de l'exécution (une reprise ancienne ne le fait pas reculer).
    ```lua
    every_condition { function()              -- un nouveau commit sur la branche main
      local p = io.popen("git -C ~/projet rev-parse main")
      local commit = p:read("l")
      p:close()
      return commit
    end, check = "5 min" }
    ```

### EF15 — Git et pull requests (`git`, `pull_request`)

> Spécifié en v0.28, développé en v0.30 (`luaWork/outils/git.lua`, `luaWork/outils/pull_request.lua`).

- **`git`** : une version spécialisée de `run` (même sortie, mêmes `ok_codes`, arguments protégés un par un),
  qui lance toujours le programme `git` :
  ```lua
  git { "fetch", "origin", dir = DEPOT }
  git { "worktree", "add", "-b", branche, dossier, "origin/beta", dir = DEPOT }
  git { "commit", "-am", message, dir = dossier }
  git { "push", "-u", "origin", branche, dir = dossier }
  ```
  - `dir` : dépôt où lancer la commande (sinon le dossier courant). `data` = sortie de git.
  - Commits signés par l'auteur `GIT_AUTEUR` du `.env` (défaut `luaWork agent <agent@luawork.invalid>`), passé
    par `-c user.name=… -c user.email=…` : la configuration git de l'utilisateur n'est pas modifiée, et un
    commit fait par un workflow se reconnaît.
- **Garde-fous du `push`** (une erreur, avant tout appel à git) :
  - la branche poussée doit correspondre à `GIT_PUSH_BRANCHES` (motifs séparés par des virgules, défaut
    `agent/*`) : jamais `main`, `beta` ou une autre branche de travail, sauf si l'utilisateur l'ajoute ;
  - refusés : `--force`, `-f`, `--force-with-lease`, `--delete`, `-d`, `--mirror`, `--all`, `--tags`, `--prune`
    et toute destination de la forme `source:cible` ;
  - un `push` sans branche explicite est refusé (la branche courante n'est pas devinée).
- **`pull_request`** : ouvre une pull request avec `gh` (GitHub CLI, Linux et Windows), connecté au compte de
  l'utilisateur. `data` = l'adresse de la PR.
  ```lua
  pull_request { title = "fix: …", body = rapport, base = "beta", head = branche, draft = true, dir = dossier }
  ```
  - Le corps passe par un fichier temporaire (`--body-file`), jamais par la ligne de commande.
  - Une PR déjà ouverte pour `head` n'est pas dupliquée : son adresse est renvoyée.
  - `gh` absent ou non connecté : erreur explicite (« gh auth login »).
- Git et `gh` tournent **hors du bac à sable**, avec les identifiants de l'utilisateur : un agent (EF17) n'a
  jamais accès au réseau, aux clés SSH, au trousseau ni au `.git` du dépôt principal.

### EF16 — Isolement des commandes (`systeme.isoler`)

> Spécifié en v0.28, développé en v0.29 (`luaWork/systeme.lua`, option `isolated` de `run`).

- Une commande isolée ne voit qu'**un dossier de travail** et le système en lecture seule. Elle sert à l'agent
  (EF17) et à `run { …, isolated = "lecture" }`.
- **Moteur** : bubblewrap (`bwrap`), sans droits root, sous Linux. Ailleurs (Windows, Linux sans bwrap ou sans
  espaces de noms utilisateur), l'isolement est **refusé** avec un message clair : une commande prévue isolée
  n'est jamais lancée sans isolement. `ISOLATION=` dans `.env` choisira plus tard d'autres moteurs (WSL, Docker).
- **Ce que voit la commande** (liste blanche) :
  - `/usr`, `/bin`, `/lib*`, et de `/etc` le strict nécessaire (`ld.so*`, `alternatives`, `ssl`, `php*`,
    `localtime`, `passwd`/`group` minimaux), en lecture seule ;
  - le dossier de travail en `/projet` (dossier courant), selon le **mode** :
    | Mode | Dossier de travail |
    |---|---|
    | `lecture` (défaut) | lecture seule |
    | `jetable` | modifiable, mais les modifications sont jetées à la fin (`--tmp-overlay`) |
    | `ecriture` | modifiable, les modifications restent (ex. un worktree git dédié, EF15) |
  - des dossiers supplémentaires en lecture seule (`ro = { ["/projet/vendor"] = cache, ["/prod"] = autre }`) ;
  - `/tmp` vide (tmpfs de 256 Mo), `/proc` et `/dev` minimaux (pas de disques).
- **Ce qu'elle ne voit pas** : le dossier personnel, les autres projets, le réseau (`--unshare-all`), les
  variables d'environnement (`--clearenv` ; seuls `PATH`, `HOME=/tmp`, `LANG` sont définis), les processus de
  l'utilisateur.
- **Exclusions** : dans le dossier de travail, les fichiers qui correspondent à `exclude` sont masqués (fichier
  vide ou dossier vide à leur place). Toujours exclus : `.env*` (sauf `.env.example`), `*.pem`, `*.key`, `id_rsa*`,
  `id_ed25519*`, et `.git` (un `.git/config` peut contenir un jeton).
- **Limites** : 60 s par commande (`timeout`, puis arrêt forcé 5 s plus tard), sortie lue au plus 100 000 octets,
  mémoire 2 Go et 256 processus (`systemd-run --user --scope` s'il est disponible, sinon `prlimit`), tous les
  processus arrêtés à la fin (`--die-with-parent`, `--new-session`).
- Les valeurs du dossier de travail et des exclusions passent par `systeme.argument` ; rien de ce qui vient de
  l'agent n'entre dans la ligne `bwrap` : sa commande est donnée à `sh -c` à l'intérieur.

### EF17 — Agent (`agent`)

> Spécifié en v0.28, développé en v0.30 (`luaWork/outils/agent.lua`, appel au modèle dans `luaWork/ia.lua`).
> L'exemple Laravel ci-dessous est écrit (`workflows/erreurs_laravel.lua`) et essayé sur une vraie erreur, sans
> publication (v0.31) ; le push et la PR restent à essayer.
- **Tolérance au format** (constatée en essai réel, v0.31) : une commande est reconnue dans un bloc ```` ```bash ````
  ou ```` ```sh ````, même collé au texte ou jamais refermé, et sous la forme d'appel d'outil `{"command": "…"}`.
  Avec `format = "json"`, un message qui n'est ni une commande ni un JSON valide (souvent une simple annonce :
  « Je vais vérifier… ») reçoit une relance avec un exemple ; trois relances de suite : erreur.
- **`transcript = chemin`** : la conversation complète est écrite en JSON, pour relire le travail de l'agent et
  mettre au point les consignes.

- **`agent`** confie une tâche à l'IA, qui l'accomplit en lançant elle-même des commandes shell, **dans le bac à
  sable** (EF16), jusqu'à donner sa réponse :
  ```lua
  agent { "Explique comment fonctionne la reprise d'un workflow.", dir = "/home/moi/projets/luawork" }
  agent { consigne, dir = worktree, mode = "ecriture", format = "json", max_steps = 30,
          ro = { ["/projet/vendor"] = cache }, exclude = { "*.log", "backups/" }, model = "…" }
  ```
- **Boucle** (sur le modèle de mini-swe-agent) : à chaque tour, le modèle répond par **un** bloc ```` ```bash ````,
  exécuté isolé dans le dossier de travail ; le code de sortie et la sortie (tronquée à 10 000 caractères : début
  et fin) lui sont renvoyés. Un message sans bloc `bash` est la **réponse finale**. Aucun appel de fonctions
  d'API n'est nécessaire : tout modèle convient, y compris local.
- **Consignes système** fournies par la bibliothèque (rôle, format d'un tour, dossier `/projet`, pas de
  réseau, limites), suivies du fichier de contexte du workflow (EF11, `context = false` pour s'en passer).
- **Limites** : `max_steps` (20 par défaut) ; au dernier tour, le modèle est prié de répondre sans commande.
  `max_tokens` (facultatif) : total des jetons du modèle pour l'appel. Délai par appel au modèle : celui de `ai`.
- **`format = "json"`** : la réponse finale doit être un objet JSON (consigne ajoutée) ; un JSON invalide est
  redemandé une fois, puis l'outil échoue.
- **Sortie** : `data` = `{ answer = réponse (texte, ou table si format json), steps = { { command, code, output } },
  turns, tokens, model }` ; `output` est abrégé à 2 000 caractères, pour le compte rendu (PR, notification).
- **Console** : une ligne `  · <commande abrégée>` par commande, sous la ligne `▶ agent : …`.
- **Mode suivi** : l'agent est **une étape** ; en reprise, une étape agent réussie n'est pas relancée. Échec
  (isolement impossible, modèle injoignable, limites sans réponse) : erreur, arrêt du workflow comme tout outil.
- Configuration : celle de `ai` (`AI_BASE_URL`, `AI_API_KEY`, `AI_MODEL`) ; `AGENT_MODEL` facultatif. Le code d'appel
  au modèle est commun à `ai` et `agent` (`luaWork/ia.lua`).
- **Ce qui part chez le fournisseur du modèle** : la consigne, et la sortie de chaque commande, c'est-à-dire
  tout ce que l'agent lit dans le dossier de travail. D'où les exclusions (EF16), et un modèle local
  (`AI_BASE_URL` vers Ollama) pour un code ou des données sensibles.

#### Exemple : corriger les erreurs PHP d'une application Laravel

Workflow `erreurs_laravel` (dépôt `/home/moi/projets/monappli`, production = `main`, développement = `beta`) :

1. `run "scripts/getLogs.sh"` (copie les logs de production), puis lecture des `laravel-*.log`.
2. **Regroupement** (Lua) : une entrée `ERROR` = message + trace ; **empreinte** = classe de l'exception +
   message sans les nombres ni les valeurs entre guillemets + premier fichier:ligne hors `vendor/`. Pour chaque
   empreinte : nombre d'occurrences, première et dernière date.
3. **Déjà traité** : une empreinte dont la branche `agent/fix-<empreinte>` existe sur `origin`, ou notée dans
   `erreurs_traitees.json` (verdict sans correctif), est ignorée. Au plus 3 analyses par exécution.
4. **Préparation** (hors bac à sable ; les worktrees sont détachés, la branche n'est créée qu'à la publication) :
   - `git fetch origin` ;
   - worktree `agent/fix-<empreinte>` depuis `origin/beta` (où le correctif sera fusionné) et worktree détaché
     `origin/main` (le code qui a planté), tous deux hors NFS, dans le dossier temporaire ;
   - `vendor/` : `composer install --no-scripts --no-plugins --no-interaction` (aucun code du dépôt n'est
     exécuté), dans un cache refait quand `composer.json` change.
5. **Agent**, mode `ecriture` sur le worktree `beta`, `ro = { ["/prod"] = worktree main, ["/projet/vendor"] = cache }`,
   `exclude = { "*.log", "log-*.json", "backups/", "exportBDD/", "*.sql", "*.tar.gz" }`, `format = "json"`.
   La consigne donne l'erreur **réduite** : message, classe, trace avec les chemins de production remplacés par
   `/prod/…`, contexte JSON retiré (identifiants d'utilisateurs, numéros de BSDA…). Réponse attendue :
   `{ verdict = "corrige" | "deja_corrige" | "hors_code" | "incertain", titre, cause, correctif, verifications }`.
   Vérifications possibles sans base de données : `php -l`, `psalm` sur les fichiers modifiés.
6. **Contrôle** (Lua) : verdict `corrige` exige un diff ; diff limité à 200 lignes ; aucun fichier touché sous
   `.github/`, `vendor/`, `.env*`, `composer.json`, `database/migrations/` ; `php -l` relancé sur les fichiers
   modifiés. Sinon : pas de commit, notification « correctif refusé » avec la raison.
7. **Commit, push, PR** : commit `fix: <titre>` sur `agent/fix-<empreinte>`, push, `pull_request` en brouillon
   vers `beta`. Corps de la PR : l'erreur (message, fichier:ligne, occurrences, dates), la cause, le correctif,
   les vérifications, puis **tout ce que l'agent a fait** (commandes et sorties abrégées, dans un bloc
   `<details>`), le modèle, le nombre de tours et de jetons.
8. Autres verdicts : pas de PR ; l'empreinte est notée dans `erreurs_traitees.json` avec le verdict et la cause.
9. **Notification Telegram** : une ligne par erreur (lien de la PR, ou verdict et cause). Worktrees supprimés.

### EF18 — Dossier de travail et chaîne git (`workdir`, `new_branch`, `commit_ai`, `push`, `pull_request_ai`)

> Développé en v0.33 (`luaWork/travail.lua`, `luaWork/depot.lua`, un fichier par outil dans `luaWork/outils/`).

- **Workdir** : dossier de travail du workflow. `start_workflow "nom"` crée `~/.cache/luawork/<nom>` (racine
  réglable par `LUAWORK_CACHE` ; Windows : `%LOCALAPPDATA%\luawork`). **Tous les chemins relatifs des outils
  partent du workdir** : `read_file`, `save`, `read_text`, `run`, `agent` (`dir`, `files`, `transcript`), `git`,
  `commit_ai`, `push`, `pull_request(_ai)`, le brouillon de `send_email`. Ne changent pas : les fichiers du moteur
  (`workflows/executions/`), les contextes (`context/` du dossier des workflows) et les chemins des déclencheurs (avant `start_workflow`).
  Sans `start_workflow` (mode autonome), pas de workdir : les chemins partent du dossier de lancement.
- **`workdir`**, après `start_workflow` et avant le premier outil, une seule fois :
  ```lua
  workdir "~/rapports/php"                      -- un autre dossier, créé s'il manque
  workdir { clone = "https://github.com/…" }    -- le dossier par défaut devient un clone réservé au workflow
  workdir { "/chemin", clone = url }
  ```
  Avec `clone` : cloné s'il est vide ; s'il contient déjà autre chose qu'un clone de cette adresse (dossier non
  vide qui n'est pas un dépôt git, ou autre `origin`) : erreur. La vérification est une étape `workdir` (suivie
  comme un outil, mêmes `id` en reprise).
- **`script_dir`** (dossier du script, absolu) et **`launch_path(p)`** (chemin `p` vu depuis le dossier de
  lancement, absolu) : pour un fichier livré avec le script, ou un argument de la ligne de commande.
- **`new_branch { "agent/x", from = "beta" }`** : seulement dans un workdir cloné (sinon erreur : le dépôt de
  travail de quelqu'un n'est jamais remis au propre). `git fetch`, `reset --hard`, `clean -fd`, puis la branche :
  **reprise depuis `origin`** si elle y existe, sinon créée depuis `origin/<from>`. La branche doit pouvoir être
  poussée (`GIT_PUSH_BRANCHES`). Elle devient celle de `commit_ai`, `push` et `pull_request_ai` (retenue avant
  l'étape : aussi en reprise). `data = { branch, from, created, commit }`.
- **`agent`** (EF17), ajouts : `dir` vaut le workdir par défaut ; **`files = { chemins }`** : fichiers ou dossiers
  fournis en lecture seule, chacun vu en `/donnees/<son nom>` (deux noms identiques : erreur) ; **`diff = "base"`**
  (branche, étiquette ou commit ; ni option ni plage) : `git log base..HEAD` et `git diff base...HEAD` du dossier de
  travail, calculés hors du bac à sable avant l'agent, fournis en `/donnees/changements.diff` (coupé à 400 Ko,
  effacé après l'appel). Moteur `claude` : une règle `allow` git est refusée (`Bash(git diff:*)` laisse passer
  `--output=<fichier>`, qui écrit hors du dossier, même en lecture). Le mode reste
  `lecture` par défaut, **quelle que soit la branche** : écrire se demande avec `mode = "ecriture"`. En mode
  écriture (sauf `format = "json"`), la réponse finale est un **compte rendu** JSON
  `{ summary, changes = { { title, description, files } } }` (relancé s'il est mal formé, comme le JSON) :
  `data.answer` = `summary`, `data.changes` = les changements (chemins ramenés à des chemins relatifs).
- **`commit_ai`** : valide les modifications du dépôt du workdir, messages écrits par l'IA.
  - `commit_ai()` : un commit avec tout ; `commit_ai(compte_rendu_d_agent)` : **un commit par changement**, avec
    ses fichiers. Deux changements qui touchent un même fichier n'en font qu'un (git ne coupe pas un fichier en
    deux) ; un fichier modifié qu'aucun changement ne cite part dans un dernier commit, signalé (`data.unlisted`) ;
    un fichier cité mais non modifié est ignoré.
  - Message : d'après la description et le diff (30 000 caractères au plus), guidé par le **contexte du commit** :
    `context/_commit.md`, **commun à tous les workflows**, **créé avec des consignes par défaut** s'il manque
    (Conventional Commits, français, impératif, moins de 64 caractères, pas de signature), suivi de
    `context/<nom>.commit.md` s'il existe (jamais créé) ; `context = "x.md"` (relatif au script : ce fichier seul)
    ou `false`. Les lignes `Co-Authored-By` et `Signed-off-by` sont retirées, un bloc de code autour ôté.
  - Refus, rien n'est validé : fichier sensible modifié (`.env*` sauf `.env.example`, `*.pem`, `*.key`, `id_rsa*`,
    `id_ed25519*`, `.htpasswd`, `*.p12`, `*.pfx`), fichier de plus de 1 Mo.
  - **Rien à valider** : dans un workflow, il s'arrête là, **réussi** (`end_workflow`, puis fin du script) ;
    `stop = false` pour continuer. `data = { commits = { { commit, title, files } }, branch, unlisted }`.
- **`push()`** : pousse la branche de `new_branch` (sinon la branche courante) vers `origin`, avec `-u`, **jamais en
  force** ; garde-fous de `git push` (EF15). Un push refusé par le serveur est une erreur.
- **`pull_request_ai { base = "beta" }`** : titre et description écrits par l'IA d'après les commits de la branche
  absents de `base` et le résumé des fichiers touchés, guidée par `context/_pr.md`, commun à tous les workflows (créé
  avec des consignes par défaut : sections Résumé, Changements, Comment tester), puis `context/<nom>.pr.md` s'il
  existe. La branche doit être poussée. **PR déjà ouverte** :
  titre et description **réécrits** (`gh pr edit`) pour couvrir toute la branche ; sinon `gh pr create`, en
  brouillon (`draft = false` : prête à relire). `base` : défaut le `from` de `new_branch`. `about` : but de la
  branche, donné à l'IA avec les commits ; `footer` : ajouté tel quel à la fin de la description.
  `data = { url, title, created }`. `pull_request` (EF15) reste l'outil sans IA.
- **`comment_pr { texte, pr = …, title = … }`** : commentaire sur une pull request (`gh pr comment`). Texte : une
  chaîne ou le message d'un outil (`data.answer` d'un agent) ; `title` en tête. PR : `pr` (numéro ou adresse),
  sinon celle de `pull_request_ai` (retenue hors de l'étape, donc aussi en reprise), sinon la PR ouverte de la
  branche de `new_branch` (`gh pr view`). Vide : erreur ; coupé à 60 000 caractères. `data = { pr, url }`.
  Usage : revue d'un second agent (lecture seule) postée sur la PR, comme dans `erreurs_app`.
  `repo = "o/depot"` : sans clone dans le workdir (`--repo`).
- **`comment_issue { texte, issue = 42, title = …, by = … }`** : le même sur une issue (`gh issue comment`) ;
  `issue` (numéro ou adresse) obligatoire. `data = { issue, url }`. Code commun : `luaWork/commentaire.lua`.
- Toutes les commandes git passent par `luaWork/depot.lua` : auteur `GIT_AUTEUR`, sortie lue au plus 2 Mo, jamais de
  demande d'identifiants au terminal (`GIT_TERMINAL_PROMPT=0`).

#### Exemple : `workflows/erreurs_app.lua`

Linéaire, sans état propre au workflow : déclenché par chaque nouveau `laravel-*.log` (`every_new_file`), il clone
le dépôt dans son workdir, reprend la branche `agent/erreurs-php` (ou la crée depuis `beta`), confie à l'agent
**tous** les logs (`files`) pour corriger les trois erreurs les plus fréquentes **pas encore corrigées dans la
branche** (une erreur rare finit aussi par être corrigée), fait un commit par correctif, pousse, ouvre ou met à
jour la PR vers `beta`, et prévient sur Telegram. Le dépôt de travail de l'utilisateur n'est jamais touché ; rien
de modifié : fin réussie après `commit_ai`.

## 5. Exigences non fonctionnelles

| ID | Exigence |
|---|---|
| ENF2 | **Dépendances** : uniquement Lua 5.4 et `curl` (aucune bibliothèque à compiler, pas de sudo) ; `curl` est fourni avec Windows 10 et 11 |
| ENF3 | **Secrets** : clés et mots de passe uniquement dans le fichier `.env` (droits 600 sous Linux, jamais partagé) ou en variables d'environnement ; jamais dans les scripts, le JSON, les `label`, les `errorMessage` ou la ligne de commande visible (`ps`) |
| ENF4 | **Réutilisabilité** : tout outil est utilisable depuis n'importe quel script Lua, avec ou sans suivi |
| ENF5 | **Sécurité des commandes** : un outil n'écrit jamais de ligne de commande. `systeme.curl` met toutes les options (URL, en-têtes, identifiants, destinataires) dans un fichier de configuration temporaire, effacé après l'appel même en cas d'erreur : la commande lancée est seulement `curl -q -K <fichier>` (`-q` : le `.curlrc` de l'utilisateur est ignoré) |
| ENF6 | **Lisibilité du JSON** : indenté, encodé en UTF-8 (accents et emojis conservés) |
| ENF7 | **Portabilité** : les mêmes fichiers fonctionnent sous Linux et Windows. Seul `systeme.lua` contient du code propre à un système (guillemets de la ligne de commande, dossier temporaire, création et liste de dossiers, console UTF-8). Les fichiers dont les octets comptent (JSON d'exécution, `save`, brouillon `.eml`, fichiers temporaires) sont ouverts en binaire : mêmes octets sur les deux systèmes |

## 6. Contraintes

- Plateformes : **Linux** (Arch) et **Windows 10 / 11**, avec Lua 5.4 et `curl` (fourni avec Windows depuis
  Windows 10 1803). Sous Windows, Lua s'installe par exemple avec scoop, MSYS2 ou LuaBinaries ; WSL permet
  aussi d'utiliser la version Linux telle quelle. **Windows n'a pas encore été essayé sur une vraie machine** :
  les tests tournent sous Linux, et les branches Windows de `systeme.lua` ne sont vérifiées que par relecture
  et par des tests qui simulent Windows (commandes `cmd.exe` produites, guillemets).
- Limite sous Windows : Lua y ouvre les fichiers avec la page de codes ANSI, pas en UTF-8. Préférer des noms
  de fichiers sans accents (ou activer l'option Windows « Utiliser Unicode UTF-8 pour une prise en charge des
  langues du monde entier »). Un dossier temporaire avec accents est remplacé par sa forme courte (8.3).
- **Organisation du projet** : tout le code de la bibliothèque est dans le dossier `luaWork/` ; la racine ne
  contient que le projet qui l'utilise (D32).

  | Chemin | Contenu |
  |---|---|
  | `luaWork/init.lua` | le moteur, chargé par `require "luaWork"` : suivi JSON, `every`, chargement des outils |
  | `luaWork/outils/` | un fichier par outil : `ai.lua`, `read_emails.lua`, `send_email.lua`, `notify.lua`… |
  | `luaWork/canaux/` | un fichier par canal : `console.lua`, `telegram.lua`, `slack.lua`, `email.lua` (notifications EF12, questions EF13) |
  | `luaWork/declencheurs/` | un fichier par déclencheur : `new_file.lua`, `file_update.lua`, `new_email.lua`, `telegram_command.lua`, `new_line.lua`, `success_of.lua`, `condition.lua`, et `dossier.lua`, commun aux deux premiers (EF14) |
  | `luaWork/*.lua` | les modules internes `systeme`, `json`, `env`, `mime`, `planning`, `smtp`, `imap`, `notification`, `question`, `registre` (`last_run.json`), `declencheurs` (mécanisme commun des déclencheurs), et `planificateur.lua` |
  | `luaWork/tests/` | les tests automatisés |
  | `workflows/` | les workflows ; `workflows/context/` : leurs contextes, communs et propres (EF11) |
  | `exemples/` | un script et une transcription d'exemple |
  | `workflows/executions/` | le JSON de chaque exécution, `last_run.json` |
  | `.env`, `.env.example` | la configuration |

  Les modules de la bibliothèque sont cherchés d'abord dans son dossier : un module de même nom installé
  ailleurs (ex. le `mime.lua` de LuaSocket) ne les remplace pas. Le moteur trouve son dossier lui-même : le nom
  `luaWork` n'apparaît que dans le `require` des workflows (et dans les tests).
- Les scripts sont lancés depuis la racine du projet (`lua5.4 workflows/x.lua`, sous Windows
  `lua54 workflows\x.lua`) pour que `require "luaWork"` trouve la bibliothèque. Sous Windows, la console passe
  en UTF-8 pendant le script (accents et symboles lisibles), puis retrouve sa page de codes.
- Fournisseur IA : **toute API compatible OpenAI** (`POST <AI_BASE_URL>/chat/completions`, format `messages`),
  par défaut **OpenRouter** (`https://openrouter.ai/api/v1`).
- Configuration dans un fichier `.env` à la racine du projet (modèle fourni : `.env.example`) :

  | Clé | Rôle | Exemple |
  |---|---|---|
  | `AI_BASE_URL` | URL de base de l'API | `https://openrouter.ai/api/v1` |
  | `AI_MODEL` | Modèle utilisé (modifiable par appel : `ai { model = ... }`) | `openai/gpt-4o-mini` |
  | `AI_API_KEY` | Clé d'API (facultative pour un serveur local type Ollama) | `sk-or-...` |
  | `SMTP_SERVEUR`, `SMTP_USER`, `SMTP_MDP` | Envoi d'email (facultatif) | `smtp.gmail.com`, … |
  | `SMTP_PORT` | Port SMTP (facultatif) : 465 par défaut (TLS dès la connexion), sinon STARTTLS | `587` |
  | `IMAP_SERVEUR`, `IMAP_USER`, `IMAP_MDP` | Lecture des emails (facultatif, outil `read_emails`) | `imap.gmail.com`, … |
  | `IMAP_PORT` | Port IMAP (facultatif) : 993 par défaut (TLS dès la connexion), sinon STARTTLS | `143` |
  | `SMTP_CERTIFICAT`, `IMAP_CERTIFICAT` | Certificat du serveur s'il est auto-signé (facultatif), ex. Proton Mail Bridge | `proton_bridge.pem` |
  | `TELEGRAM_TOKEN`, `TELEGRAM_CHAT_ID` | Bot Telegram et destinataire (canal `telegram`) | `123456:AA…`, `987654321` |
  | `SLACK_WEBHOOK` | Webhook entrant Slack (canal `slack`), secret | `https://hooks.slack.com/services/…` |
  | `NOTIF_EMAIL` | Destinataires du canal `email` (l'envoi passe par `SMTP_*`) | `moi@exemple.fr` |

  Format : une ligne `CLE=valeur` ; `#` pour les commentaires ; guillemets et `export` acceptés.
  Une variable d'environnement définie (et non vide) dans le shell est **prioritaire** sur le `.env`.
- Email : SMTP via `curl` (`luaWork/smtp.lua`, commun à `send_email` et au canal `email` de `notify` ; ex. Gmail
  avec mot de passe d'application). Message conforme : en-têtes `Date` et
  `MIME-Version`, sujet non ASCII encodé (RFC 2047), fins de ligne CRLF. Identifiants, expéditeur et
  destinataires passés à `curl` dans son fichier de configuration temporaire (espaces, guillemets et antislashs
  acceptés dans le mot de passe).
- Délais maximaux : 10 min pour un appel `ai`, 2 min pour un envoi d'email.
- Tests : `lua5.4 luaWork/tests/run.lua` (Windows : `lua54 luaWork\tests\run.lua`) vérifie les critères
  d'acceptation sans réseau, sans clé et sans email (copie temporaire de la bibliothèque et des exemples, sans le
  `.env` du projet ni ses autres workflows, `.env` factice pour chaque test, variables de configuration du shell
  effacées, API simulée par des fichiers `file://`).

## 7. Hors périmètre (v1)

- Exécution parallèle d'outils.
- Mode « agent » où l'IA choisit elle-même ses outils, en dehors de l'outil `agent` (EF17) et de son bac à sable.
- Isolement (EF16) sous Windows ou sans bubblewrap (WSL, Docker) ; tests avec base de données dans le bac à
  sable (MariaDB par socket).
- Interface graphique ou serveur web.
- Surveillance continue (inotify, IMAP IDLE, webhooks) : les déclencheurs (EF14) vérifient à chaque passage du
  planificateur. Flux RSS ou Atom (`every_new_feed_item`, écarté le 2026-12-20).
- Fréquences de `every` en minutes ou en heures, plusieurs heures par jour (la planification `every` est en EF10).
- Transcription audio → texte.
- Isolement du script (bac à sable) : le script a accès à tout Lua.
- Authentification OAuth2 (Microsoft 365 ne l'accepte plus autrement) ; noms de boîtes IMAP non ASCII.
- Notifications avec pièces jointes ou boutons-liens ; questions par Slack ou par email ; délai d'attente dans la
  console ; attente d'une réponse sans retenir les autres workflows du planificateur.

## 8. Questions ouvertes

- **`every_url_change`** (une page web ou une API qui change), mis de côté le 2026-12-20. Principe esquissé :
  vérification conditionnelle (`ETag`, `Last-Modified` : un « 304, pas modifié » évite le téléchargement), texte
  visible de la page, zone entre deux repères (`between`), motifs ignorés (`ignore`), champ d'une réponse JSON
  (`json`) ; la référence est la dernière version traitée avec succès ; valeurs rendues : le texte actuel, celui
  d'avant, les lignes ajoutées et retirées. À trancher : la fréquence de vérification par défaut (1 h
  recommandé, ou 15 min) ; les repères dans le texte visible (recommandé) ou dans le HTML (`between_html`, plus
  tard si besoin).
- **Défaut connu** : `mime.html_texte` colle les cellules de tableau (`<td>Samedi</td><td>fermé</td>` donne
  « Samedifermé ») ; ça touche déjà les emails HTML lus par `read_emails`. À corriger, au plus tard avec
  `every_url_change`.

### Décisions prises

| # | Décision | Ex-question |
|---|---|---|
| D1 | Les clés de l'état sont en anglais : `workflow`, `previous`, `results` | Q8 |
| D2 | En mode suivi, une `error` **arrête le script** ; l'erreur n'est transmise à aucun outil | Q7 |
| D3 | Chaque étape est horodatée : `startedAt` et `endedAt`, ISO 8601 UTC à la seconde | Q9 |
| D4 | Un fichier JSON d'état **par exécution** : `workflows/executions/<workflow>_<date-heure>.json` | Q1 |
| D5 | Un outil appelé plusieurs fois : `results` garde **son dernier message**, sans `steps` ; l'historique est dans `previous.steps` | Q2 |
| D6 | En mode suivi, le message est **réellement relu depuis le fichier JSON** avant chaque outil | Q4 |
| D7 | **Pas de syntaxe spéciale** pour nommer un résultat : les variables `local` de Lua suffisent | Q5 |
| D8 | `data` est **toujours présent** dans tout message, vide (`""`) s'il n'y a pas de contenu ou en cas d'erreur | Q6 |
| D9 | **Pas d'orchestrateur** : un workflow est un script Lua ordinaire qui utilise la bibliothèque d'outils | — |
| D10 | Le suivi JSON est **activé explicitement** par `start_workflow` ; sans lui, les outils fonctionnent seuls | — |
| D11 | En mode autonome, une `error` est **renvoyée au script** (pas d'arrêt) | — |
| D12 | L'outil IA garde le nom `ai` (« prompt » n'était qu'un exemple) | Q10 |
| D13 | **Pas de programme lanceur** : une erreur Lua hors outil est affichée par Lua mais pas tracée dans le JSON | Q11 |
| D14 | **Reprise** : passer un JSON d'exécution valide au script relance le workflow ; les outils dont l'`id` est dans `outputs` renvoient leur sortie précédente sans s'exécuter | Q3 |
| D15 | Les **sorties de chaque outil** réussi sont enregistrées dans le JSON (`outputs`, indexé par `id`) | Q3 |
| D16 | En reprise, **une étape réexécutée invalide toutes les suivantes** : elles sont réexécutées et leurs anciennes sorties supprimées | — |
| D17 | Si l'outil reçoit un **argument texte**, ce texte entre tel quel dans le calcul de l'`id` | — |
| D18 | Les étapes sont **affichées automatiquement avec `print`** dans les deux modes (`▶` / `✓` / `✗` / `↷`) | — |
| D19 | L'`id` d'un appel est **chaîné** à celui de l'appel précédent : supprimer, déplacer ou ajouter une étape invalide la suite | — |
| D20 | En reprise, un **outil d'affichage** (`show`) est refait au lieu d'être sauté, sans interrompre le rejeu | — |
| D21 | Tout ce qui dépend du système est dans **`systeme.lua`** ; les outils appellent `curl` par un fichier de configuration (`curl -q -K`), jamais par une ligne de commande construite | — |
| D22 | Les fichiers sont ouverts **en binaire** ; `read_file` ramène les fins de ligne CRLF à LF, `save` écrit des LF | — |
| D23 | **`last_run`** = début de la dernière exécution terminée par `end_workflow()`, enregistré dans `workflows/executions/last_run.json` ; un échec ne l'avance pas, il ne recule jamais, une reprise garde sa valeur | — |
| D24 | `read_emails` **ne modifie pas la boîte** : les emails non lus avant la lecture le redeviennent | — |
| D25 | La vérification TLS n'est **jamais désactivée** : pour un serveur à certificat auto-signé (ex. Proton Mail Bridge), on donne son certificat (`IMAP_CERTIFICAT`, `SMTP_CERTIFICAT`) | — |
| D26 | **Planification par `every`**, appliquée par `start_workflow` avant toute écriture ; la prochaine exécution se calcule depuis le **début du dernier essai** (un essai en cours n'est jamais doublé), avec rattrapage d'une exécution manquée | — |
| D27 | Après un **échec**, nouvel essai 30 min plus tard, puis délai doublé (1 h, 2 h…), au plus tard à la date normale ; un succès remet à zéro | — |
| D28 | **Pas de fréquence en minutes ou en heures** : un essai ne dure jamais un jour, donc deux essais du même workflow ne se chevauchent pas, sans verrou. Depuis v0.25, un verrou l'assure dans tous les cas (D39) | — |
| D29 | `planificateur.lua` (facultatif) lance les workflows planifiés avec `--auto` ; avec `--auto`, un script sans `every` ne s'exécute pas. D13 reste valable : les workflows restent des scripts ordinaires, une erreur Lua n'est pas tracée dans le JSON (elle apparaît dans la sortie du planificateur) | — |
| D30 | **Contexte d'un workflow** = fichier Markdown `<script>.md`, créé au premier appel `ai` s'il manque, envoyé avant la consigne à chaque appel (commentaires exclus) ; `context = false` pour s'en passer ; hors de l'`id` | — |
| D31 | **Un seul fichier d'état**, `workflows/executions/last_run.json`, une entrée par workflow : `lastRun` (début de la dernière réussite) et, avec `every`, `attempt` (début du dernier essai), `failures`, `failedAt`. Deux dates distinctes, car un essai en cours ou en échec n'est pas une réussite. L'ancien format (la date seule, v0.16) est encore lu | — |
| D32 | **Tout le code de la bibliothèque dans `luaWork/`** (moteur `init.lua`, modules, outils, planificateur, tests), chargé par `require "luaWork"` ; ses modules passent avant ceux installés ailleurs ; la racine ne contient que le projet : workflows, exemples, exécutions, configuration | — |
| D33 | **Notifications** : outil `notify` ; canaux choisis dans le script par `notify_by` (vérifiés aussitôt : nom et configuration), la console par défaut ; un fichier par canal dans `luaWork/canaux/`, qui déclare sa configuration ; échec si un canal échoue, en nommant ceux où la notification est déjà partie ; `data` transmis inchangé ; jeton et webhook seulement dans le fichier de configuration de `curl` | — |
| D34 | **Questions** : outil `ask`. La réponse est la **valeur de retour** de l'appel : le message garde son format et `data` passe inchangé à l'outil suivant (un `send_email` après la question envoie toujours le résumé). Elle est notée dans l'étape (`answer`) et dans `outputs`, pour la reprise. Question posée sur le premier canal choisi qui sait le faire (console, telegram ; console sautée par le planificateur) ; attente bornée (1 h par défaut, 24 h au plus), `default` faute de réponse ; Telegram lu sans consommer les mises à jour (bot partageable avec `tgn`) ; `confirm` passe par le même mécanisme | — |
| D35 | **Déclencheurs** (EF14) : même modèle que `every` (posés avant `start_workflow`, appliqués par lui avant toute écriture) ; vérification à chaque passage du planificateur, pas de surveillance continue ; un seul déclencheur par workflow, combinable avec `every` ; ce qui a déclenché devient l'**entrée du workflow** (`input`), si bien qu'une reprise retraite le même événement | — |
| D36 | **Curseur par déclencheur** dans `last_run.json`, qui n'avance qu'à la réussite, et seulement jusqu'à ce qui a été vu au début de l'exécution : rien n'est perdu. Un échec fait retraiter (30 min, 1 h, 2 h, 4 h plus tard) ; au 5e échec, l'événement est mis de côté et signalé, sans bloquer les autres ; une commande Telegram n'est pas retentée | — |
| D37 | **Un événement par exécution**, le plus ancien d'abord, le planificateur enchaînant jusqu'à 10 exécutions par passage ; sauf les emails et les lignes de journal, traités par lots | — |
| D38 | **Première activation** : ce qui existe déjà n'est pas un événement (sauf `existing = true` ou `move_to`), pour ne pas lancer une exécution par fichier déjà présent | — |
| D39 | **Verrou par workflow** planifié ou déclenché, repris si son processus n'existe plus ; `last_run.json` écrit d'un seul coup, sous un verrou court | — |
| D40 | Une **vérification impossible** n'est ni un événement ni un échec : affichée au plus une fois par heure, notifiée quand elle dure depuis une heure | — |
| D41 | **Pas de comparaison de dates** pour savoir si une exécution a eu lieu ou si un curseur peut avancer : le planificateur reconnaît une exécution à son nouveau JSON d'exécution (`attempt`, à la seconde, est le même pour deux exécutions rapides) ; `every_file_update` et `every_condition` remplacent ce que le curseur avait au début de l'exécution, s'il n'a pas changé entre-temps (un fichier restauré peut avoir une date plus ancienne, une horloge peut reculer : l'événement serait retraité sans fin) | — |
| D42 | **`run`** : la commande est écrite par l'auteur du workflow et passée telle quelle au shell (sh ; Windows : `cmd.exe`) ; toute valeur venue d'ailleurs (email, fichier, IA) passe par `args`, protégés un par un. L'entrée standard est vide sauf `stdin = true` (un script qui attend une saisie ne bloque pas le workflow). Pas de délai maximal : le verrou du workflow empêche deux exécutions simultanées. En reprise, une commande réussie n'est pas relancée (sa sortie est réutilisée) | — |
| D43 | **Agent externe ou agent en Lua** : les agents existants (OpenCode, Codex CLI, Qwen Code, mini-swe-agent) ont été étudiés ; leur « lecture seule » dépend de leurs propres réglages, ou demande Docker. La boucle de mini-swe-agent (un bloc bash par tour, sans appel de fonctions) tient en peu de lignes de Lua et réutilise `ai` et `run` : l'agent est écrit en Lua, la sécurité vient du bac à sable, pas des consignes | — |
| D44 | **Isolement par bubblewrap**, en liste blanche, sans réseau ni environnement ; refus plutôt qu'exécution sans isolement. L'utilisateur dédié (droits Unix) a été écarté sur le poste : il voit tout ce qui est lisible par tous (autres projets), demande root, et complique le NFS | — |
| D45 | **L'agent modifie, le workflow fait git** : commit, push et PR ont lieu hors du bac à sable, après contrôle du diff ; l'agent n'a ni réseau, ni identifiants, ni `.git` | — |
| D46 | **Push limité aux branches `agent/*`** (réglable), sans force ni suppression ; la PR est un brouillon, relue avant fusion | — |
| D48 | **Workdir par défaut, chemins relatifs depuis le workdir** : chaque workflow a son dossier, créé par `start_workflow` ; une seule règle pour les chemins relatifs de tous les outils. Les workflows existants lisent leurs fichiers d'exemple par `script_dir`, leurs arguments par `launch_path` ; leurs sorties vont dans le workdir | — |
| D49 | **Clone réservé au workflow** plutôt qu'un worktree du dépôt de l'utilisateur : aucun partage de `.git` (branches, stash, configuration) ; seul un workdir déclaré avec `clone` peut être remis au propre (`reset --hard`, `clean`) | — |
| D50 | **Le mode d'écriture de l'agent est un paramètre d'`agent`**, jamais déduit de `new_branch` : on peut créer la branche puis analyser sans rien modifier | — |
| D51 | **Une branche unique, reprise d'un jour à l'autre** (`agent/erreurs-php`) : les correctifs déjà faits sont dans le code, l'agent ne les refait pas ; pas de fichier d'erreurs traitées. Une PR unique, dont la description est réécrite | — |
| D52 | **Un commit par changement**, d'après le compte rendu de l'agent, contrôlé par le diff réel (fichiers partagés regroupés, fichiers non cités à part). Contextes `_commit.md` et `_pr.md` communs à tous les workflows (`context/`), créés avec des consignes par défaut utiles, complétés au besoin par workflow | — |
| D47 | **Laravel** : correctif sur une branche partie de `beta` (cycle beta → main), code de production monté à côté en lecture seule (`/prod`) pour les numéros de ligne ; tests limités à `php -l` et `psalm` (MariaDB nécessaire aux tests de l'application) | — |

## 9. Critères d'acceptation

1. `exemples/demo.lua` (sans IA, mode suivi) s'exécute sans configuration et produit `actions.md`.
2. **Chaque** message produit respecte le format § 3 et contient un champ `data` (éventuellement `""`).
3. Après un workflow réussi, `steps` contient **une étape par appel d'outil, dans l'ordre, toutes en `ok`**.
4. Après un workflow en échec, la dernière étape est en `error`, les précédentes en `ok`, aucune en `running`, code de sortie 1.
5. Pendant un outil long (ex. `ai`), le JSON montre son étape en `running` avec `startedAt` et sans `endedAt`.
6. Toute étape terminée a un `endedAt` supérieur ou égal à son `startedAt`.
7. Deux exécutions successives d'un même workflow produisent deux fichiers distincts dans `workflows/executions/`.
8. Des calculs Lua entre deux outils s'exécutent et n'ajoutent aucune étape ; `set_data(v)` fait recevoir `v` à l'outil suivant.
9. **Mode autonome** : un script avec `require "luaWork"` mais sans `start_workflow` peut appeler `ai { prompt = ..., data = ... }`, ne crée aucun fichier, affiche ses étapes (`▶` / `✓` / `✗`), et reçoit un message `error` sans être arrêté.
10. `exemples/notes_reunion.lua` produit des notes via OpenRouter avec une configuration `.env` valide.
11. Refuser la confirmation produit un message `error` et arrête le workflow avant tout envoi.
12. Sans configuration SMTP, aucun email n'est envoyé et un brouillon `.eml` est produit.
13. Sans configuration (`.env` absent ou incomplet), `ai` produit un message `error` qui nomme la clé manquante ;
    une erreur renvoyée par l'API (ex. modèle inconnu) est reprise dans l'`errorMessage`.
14. Un outil qui plante ou renvoie une valeur invalide produit un message `error` (pas de plantage du script).
15. Ajouter un nouvel outil ne demande que la création d'un fichier dans `luaWork/outils/`.
16. Le JSON d'une exécution contient `script` et `args` identiques à la ligne de commande utilisée.
17. Le JSON contient dans `outputs` la sortie de chaque outil terminé en `ok`, indexée par l'`id` de son étape.
18. **Reprise** : un workflow arrêté à l'étape N, relancé avec son JSON, n'exécute pas les étapes 1 à N-1
    (marquées `replayed`, affichées `↷`), exécute l'étape N et les suivantes, et écrit dans le même fichier.
19. Lors d'une reprise, le script voit dans `arg` les arguments de la première exécution.
20. Deux appels identiques dans un même script (ex. deux `show()`) ont des `id` différents.
21. Passer au script un fichier `.json` qui n'est pas un JSON d'exécution le traite comme un argument ordinaire.
22. **Invalidation** : en reprise, si l'étape K est réexécutée, toutes les étapes après K sont exécutées
    (aucune n'est `replayed`) et leurs anciennes sorties ont disparu de `outputs` avant d'être réécrites.
23. Modifier le texte passé à un outil (ex. la consigne de `ai`) puis reprendre : cette étape et toutes les
    suivantes sont réexécutées, les précédentes sont rejouées.
24. Chaque appel d'outil affiche automatiquement dans la console une ligne `▶` au début et une ligne `✓` ou `✗`
    à la fin (ou une ligne `↷` s'il est rejoué), sans aucun `print` écrit dans le script ni dans l'outil.
25. **Étape supprimée** : après suppression d'un appel d'outil dans le script, une reprise réexécute les étapes
    suivantes (aucune ne renvoie une sortie périmée).
26. Lors d'une reprise, un `show` rejoué réaffiche son contenu : les notes sont revues avant un `confirm`.
27. `lua5.4 luaWork/tests/run.lua` réussit sans réseau, sans clé et sans email ; 2 000 appels d'outil en mode autonome
    prennent moins de 10 s.
28. **Portabilité** : seul `systeme.lua` contient du code propre à un système ; `read_file` renvoie le même texte
    pour un fichier en LF ou en CRLF ; `save` et le brouillon `.eml` écrivent les mêmes octets sous Linux et Windows.
29. Pendant un appel `ai` ou `send_email`, la liste des processus ne montre que `curl -q -K <fichier temporaire>` :
    ni clé, ni mot de passe, ni adresse ; les fichiers temporaires sont effacés après l'appel, même en cas d'erreur.
30. **`last_run`** vaut `nil` au premier lancement d'un workflow, puis le début de sa dernière exécution terminée
    par `end_workflow()` ; une exécution en échec ne le change pas ; une reprise retrouve la valeur d'origine.
31. `read_emails` ne renvoie que les emails arrivés depuis la date demandée (à la seconde près), du plus ancien au
    plus récent, avec sujet, expéditeur et texte décodés et les noms des pièces jointes.
32. Après `read_emails`, les emails qui étaient non lus le sont toujours.
33. Avec `read_emails(last_run or 7)`, une deuxième exécution ne renvoie pas les emails déjà vus par la première.
34. Avec `IMAP_CERTIFICAT` ou `SMTP_CERTIFICAT`, `curl` vérifie le serveur avec ce certificat ; un certificat
    refusé donne un message qui renvoie à ces clés.
35. Un workflow avec `every` ne s'exécute que lorsque son heure est venue ; sinon il s'arrête sans créer de
    fichier, en silence avec `--auto`, en indiquant la prochaine exécution et la commande `--now` sinon.
36. Les fréquences de EF10 donnent la prochaine exécution attendue : intervalle à la minute près, fin de mois,
    jour de la semaine, heure fixe, premier lancement, rattrapage.
37. Après un échec, nouvel essai 30 min plus tard, puis 1 h… ; un succès remet à zéro ; un essai en cours n'est
    jamais doublé.
38. `planificateur.lua` n'exécute que les workflows qui appellent `every` (ou un déclencheur, critère 51), chacun à
    son heure, et n'affiche rien quand il n'y a rien à faire.
39. Dans un workflow, le premier appel `ai` crée `context/_commun.md` et `context/<script>.md` s'ils n'existent
    pas ; leur texte, hors commentaires, précède la consigne à chaque appel, le commun d'abord (`ai` et
    `classify`) ; `ai { …, context = false }` n'envoie pas de contexte ; en mode autonome,
    aucun fichier n'est créé.
40. Un workflow, planifié ou non, ne laisse qu'un fichier d'état : `workflows/executions/last_run.json`, une entrée par
    workflow ; un fichier de l'ancien format (la date seule) est lu, et l'entrée passe au nouveau format à la
    prochaine écriture.
41. Tout le code de la bibliothèque est dans `luaWork/` ; `require "luaWork"` charge ses propres modules (`json`,
    `mime`…) même si des modules de même nom sont installés ailleurs, et fonctionne aussi si le dossier est
    renommé (avec le `require` correspondant).
42. Sans `notify_by`, `notify` affiche la notification dans la console ; après `notify_by "telegram"` (ou plusieurs
    canaux), chaque `notify` l'envoie sur ces canaux, et `notify_by` refuse aussitôt un canal inconnu ou non
    configuré. `data` est transmis inchangé. Telegram : HTML échappé ; un texte de plus de 4 096 caractères part
    en messages numérotés, dans l'ordre, sans perte. Un canal en échec fait échouer `notify` avec un message qui
    nomme chaque canal ; le jeton et le webhook n'apparaissent jamais dans la console ; en reprise, une
    notification déjà partie n'est pas renvoyée.
43. `ask` renvoie la réponse et transmet `data` inchangé. Console : oui / non, choix par son texte ou son numéro,
    texte libre, réponse non comprise redemandée. Telegram : boutons, heure limite affichée puis retirée avec les
    boutons quand la question est close, réponse écrite (« Répondre », ou message après la question) ; les
    messages d'un autre chat, d'une autre question, d'avant la question et les commandes `/…` sont ignorés ; les
    mises à jour ne sont jamais consommées. Sans réponse : la réponse `default`, sinon
    `error` ; une question qui n'a pas pu partir est une `error`. La console est sautée quand le planificateur lance
    le workflow. La réponse est notée dans l'étape ; en reprise, la question n'est pas reposée. `confirm` refusé
    (dans la console ou sur Telegram) donne une `error`.

Critères 44 à 51 : déclencheurs (EF14), vérifiés en v0.26 par les tests hors ligne (dossiers temporaires, horloge
décalée, serveur IMAP et API Telegram simulés).

44. Un workflow avec un déclencheur ne s'exécute qu'après un événement ; sinon il s'arrête sans rien écrire, en
    silence avec `--auto`. Ce qui a déclenché est l'entrée du workflow et la valeur rendue par `start_workflow` ;
    une reprise la réutilise sans vérifier le déclencheur.
45. Le curseur n'avance qu'à la réussite : un événement survenu pendant une exécution est traité par la suivante ;
    après un échec, le même événement revient 30 min plus tard, puis 1 h… ; au 5e échec, il est mis de côté et
    signalé, et les autres passent. À la première activation, l'existant est ignoré (sauf `existing`, `move_to`).
46. `every_new_file` : un fichier par exécution, le plus ancien d'abord ; `pattern` et `recursive` respectés ;
    fichiers cachés, temporaires et en cours d'écriture ignorés ; `move_to` déplace le fichier après une réussite,
    `Erreurs/` reçoit un fichier mis de côté. `every_file_update` : date ou taille (le contenu avec `content`), une
    minute de stabilité ; une suppression ne déclenche rien.
47. `every_new_email` ne lit aucun email et ne change rien dans la boîte ; `from` et `subject` filtrent ;
    `read_emails { uids = … }` lit exactement les emails signalés.
48. `every_telegram_command` : seul le chat configuré compte ; le texte qui suit la commande est l'entrée ;
    l'accusé de réception est modifié à la fin (`✅` ou `✗`) ; une commande trop ancienne est ignorée, avec une
    réponse ; les mises à jour ne sont jamais consommées.
49. `every_new_line` : des lignes complètes seulement, filtrées par `match`, 1 000 au plus par exécution ; une
    rotation du journal est détectée. `every_success_of` : une exécution par réussite de l'autre workflow (la
    dernière s'il y en a eu plusieurs), avec sa donnée finale. `every_condition` : une exécution par nouvelle
    valeur ; `nil` ou `false` remet à zéro.
50. `check`, `hours`, `days` et `at_most` sont respectés ; `--now` les ignore, mais pas l'événement. Une
    vérification impossible n'exécute rien, s'affiche au plus une fois par heure et est notifiée quand elle dure
    depuis une heure.
51. Un workflow planifié ou déclenché ne tourne jamais deux fois en même temps, et un verrou abandonné est repris ;
    `last_run.json` n'est jamais à moitié écrit, et deux workflows simultanés n'y perdent rien. Le planificateur
    lance aussi les workflows à déclencheur, et relance un workflow tant qu'il a des événements, au plus 10 fois par
    passage.
52. `run` : `data` = sortie standard et erreurs (CRLF ramenés à LF, sans retours à la ligne finaux) ; un code de
    sortie hors `ok_codes` est une erreur qui cite le code et la fin de la sortie (en mode suivi, le workflow
    s'arrête) ; `args` arrivent intacts au script (espaces, apostrophes) ; `dir` absent : erreur ; entrée standard
    vide sauf `stdin = true` (`data`, en JSON si ce n'est pas du texte).
53. `git` : un `push` vers une branche hors `GIT_PUSH_BRANCHES`, avec `--force`, `--delete` ou `source:cible`, ou
    sans branche, est refusé sans appeler git ; les commits portent l'auteur `GIT_AUTEUR` sans changer la
    configuration git.
54. `pull_request` : le corps passe par un fichier ; une PR existante n'est pas dupliquée ; `gh` absent ou non
    connecté donne une erreur claire.
55. **Isolement, essais hostiles** (sans IA ni réseau) : dans le bac à sable, échouent l'écriture hors du dossier
    de travail (et dedans en mode `lecture`), la lecture de `~`, de `.env`, d'un fichier exclu, de `.git/config`
    et de `/dev/sda`, une connexion réseau, la lecture d'une variable d'environnement du parent ; une boucle sans
    fin, `yes`, une bombe de processus et un processus laissé en arrière-plan sont arrêtés.
56. Mode `jetable` : les modifications sont visibles pendant la commande et absentes après ; mode `ecriture` : elles
    restent, dans le dossier de travail seulement.
57. Sans bubblewrap utilisable, une commande isolée échoue avec un message clair et n'est pas lancée.
58. `agent` (avec un faux modèle) : un bloc bash par tour exécuté isolé, sortie renvoyée et tronquée ; réponse
    finale sans bloc ; `max_steps` respecté ; `format = "json"` redemandé une fois puis erreur ; `steps` complet.
59. `agent` en mode suivi : une seule étape, non relancée en reprise après réussite.
60. Exemple Laravel (faux modèle, dépôt de test local, faux `gh`) : empreintes regroupées ; erreur déjà traitée
    ignorée ; diff interdit ou trop grand refusé ; PR en brouillon vers `beta` avec la liste des commandes de
    l'agent ; rien n'est poussé hors `agent/*`.
61. Workdir : créé par `start_workflow` (racine `LUAWORK_CACHE`) ; chemins relatifs de `read_file` et `save`
    depuis le workdir ; `workdir` avant `start_workflow` : erreur claire.
62. `workdir { clone }` : dossier vide cloné ; clone d'une autre adresse refusé.
63. `new_branch` : refusé sans clone (le dépôt n'est pas touché) ; branche créée depuis `origin/<from>`, puis
    reprise depuis `origin` ; clone remis au propre (fichier non suivi effacé).
64. `agent` : `files` visibles en `/donnees/<nom>` ; en mode écriture, compte rendu `changes` rendu, compte rendu
    mal formé redemandé puis erreur.
65. `commit_ai` : un commit par changement (fusion de deux changements liés par un fichier, fichier non cité à part,
    `Co-Authored-By` retiré, contexte commun `context/_commit.md` créé, pas de `<nom>.commit.md`) ; fichier sensible : rien de validé ; rien à valider :
    fin réussie du workflow, la suite n'est pas exécutée.
66. `push` : branche `agent/*` poussée, autre branche refusée ; `pull_request_ai` : PR créée en brouillon
    (titre = première ligne de l'IA, contexte commun `context/_pr.md` créé, `<nom>.pr.md` ajouté après lui), puis PR existante mise à jour (`gh pr edit`), sans
    doublon.
67. `every_new_file` : un fichier passé en argument au script devient l'entrée, aussitôt ; curseur intact, pas de
    `move_to`, un échec n'est pas compté ; fichier absent → erreur ; sans argument, le déclencheur reprend son cours.
68. Moteur `claude` : `ai` appelle `claude -p` sans outil, sans réglages ni MCP, consigne en prompt système et
    donnée sur l'entrée ; `agent` : lecture sans `Edit`/`Write`, écriture en `acceptEdits` avec `.git`, `.env*` et
    `files` protégés, `php -l` seul permis ; compte rendu par schéma, chemins rendus relatifs ; erreurs de Claude
    (quota, tours, pas de réponse) rendues en échec ; mode `jetable` refusé.
69. `comment_pr` : commentaire posté sur la PR de `pull_request_ai` (titre en tête, texte de l'agent), sur une PR
    donnée (`pr = 263`), ou sur la PR ouverte de la branche (`gh pr view`) ; commentaire vide refusé.
70. `every_pr_comment` : référence à la première activation ; un commentaire de PR par exécution, le plus ancien
    d'abord ; issues et commentaires de `comment_pr` ignorés ; `pr`, `contains`, `head` respectés ;
    `every_open_pr_comment` écarte les PR fusionnées ; options invalides
    refusées ; `gh` en échec : vérification impossible.
71. `classify` : catégorie choisie rendue dans `data` (catégories en `{ nom = description }` ou en liste) ; réponse
    invalide redemandée une fois, puis échec ; texte pris dans le message précédent ; moins de deux catégories ou
    texte vide refusés.
72. `start_all()` : lance les workflows du dossier du script qui ont `every` ou un déclencheur, sauf lui-même ;
    `start_all "dossier"` : un autre dossier ; refusé après `start_workflow`.
73. `every_new_issue` : référence à la première activation ; une issue ouverte par exécution, la plus ancienne
    d'abord ; PR, issues fermées et issues marquées ignorées ; `label`, `author`, `contains` respectés, issues
    écartées passées par le curseur ; GitHub injoignable : vérification impossible. `comment_issue` : signature,
    marque, `repo` ; sans `issue` : erreur. `pull_request_ai` : `about` transmis à l'IA, `footer` en fin de corps.
74. `agent { diff = "base" }` : commits et diff fournis en `/donnees/changements.diff` (moteurs `api` et `claude`),
    fichier temporaire effacé ; option ou plage refusée ; avec `claude`, règle `allow` git refusée avant tout appel.
75. Un verrou abandonné trouvé en même temps par plusieurs processus n'est pris que par un seul (ni verrou ni
    reprise laissés ; reprise abandonnée retirée) ; `last_run.json` : rien de perdu avec un verrou court abandonné.
    `commit_ai` : renommage (avec ou sans `git mv`) dans un seul commit ; `new_branch` : commits non poussés
    sauvegardés ; `pull_request_ai` : adresse redemandée, sinon échec ; `read_emails { uids }` : plus de 100 emails
    lus ; `every_success_of` : `lastExecution` relatif à un autre dossier de lancement.
76. `manual` : sans `--force`, arrêt sans rien écrire (muet avec `--auto`, même avec `--force`) ; avec `--force`,
    exécuté seul, avec `every` (hors de son heure) ou avec un déclencheur (s'il y a un événement) ; mal placé,
    en double ou raison invalide : erreur.
77. `every_new_pr` : référence à la première activation ; une PR par exécution ; brouillon compté quand il est
    prêt (`draft = true` : aussitôt) ; PR marquée par un workflow ignorée ; `base`, `head`, `author`, `label`
    respectés ; options invalides refusées. `checkout_pr` : le code de la PR dans le clone (diff avec la base),
    PR de `comment_pr` ; PR absente : échec. PR imposée en argument : relue sans filtre, curseur intact ; fermée,
    introuvable ou argument invalide : erreur. `agent { diff }` : gros diff coupé, liste des fichiers complète.
78. `read_emails { save_attachments }` : pièces jointes enregistrées à l'identique (texte et `.gz` décompressé avec
    `gunzip`), nom sans dossier ni point initial, chemins dans `saved` ; sans l'option, email tronqué et rien
    d'enregistré. `every_new_email` imposé : UID ou `dernier` (filtres appliqués), curseur intact ; argument invalide
    ou aucun email : erreur.
79. Plusieurs déclencheurs : première activation de chacun ; un événement par exécution, de l'un ou de l'autre,
    avec le nom du déclencheur ; curseurs séparés ; `when` refuse (curseur passé, jamais exécuté) ; issue imposée
    (seul déclencheur qui l'accepte), curseurs intacts. `every_issue_comment` : commentaires d'issues seulement, ni
    ceux de PR, ni ceux de luaWork, `author` respecté. `read_issue` : fil complet, réponses de luaWork reconnues et
    nettoyées. `when` invalide refusé.
80. `memory` : dossiers et `notes.md` créés ; id invalide refusé ; l'agent écrit dans la mémoire en mode lecture sans
    toucher au code, sa consigne la décrit, son appel est journalisé dans chaque mémoire ; `notes.md` envoyé à `ai`.
    `couts.json` : un appel par `ai`, un pour toute la boucle d'un agent ; cumul, mois, workflow, modèle ; coût de
    Claude Code additionné.
81. `tableau.lua` : un workflow dont le verrou est tenu par un processus vivant est en cours, avec son étape en cours ;
    un verrou abandonné, une exécution en échec, un essai en attente, `manual`, un déclencheur commenté sont signalés ;
    détail (étapes, mémoires, exécutions récentes, coûts) et coûts (mois, workflows, modèles, mois passés) ; aucun
    fichier n'est écrit.
82. `no_retry` : un échec avant lui donne un nouvel essai ; après lui, l'événement est mis de côté aussitôt (curseur
    avancé, pas de nouvel essai), et au passage suivant après un arrêt brutal ; avec `every`, l'échec n'est pas
    compté ; appelé hors suivi ou avec une raison qui n'est pas un texte : erreur.
83. `new_branch` : une branche d'`origin` déjà mergée dans `from` repart de `from` et son push passe sans force ; avec
    une PR ouverte, elle est reprise telle quelle ; sans PR ouverte, `from` y est fusionnée, et un conflit fait
    échouer l'étape sans rien pousser, le clone restant propre ; gh absent : reprise avec un avertissement.
84. `fetch_remote` : seuls les fichiers du motif sont copiés, pas ceux modifiés aujourd'hui avec `skip_today`, avec
    leur date et les droits 600 ; un second passage ne copie rien, un fichier modifié est recopié ; source en option,
    hôte invalide, `to` manquant, rsync absent : erreur claire.
85. `every_dependabot_alert` : les alertes existantes sont la référence ; les nouvelles d'un même paquet dans un même
    fichier forment un seul événement, aussi rendu en texte (`text`) ; `severity`, `scope` (portée inconnue gardée), `ignore` écartent les autres ;
    des paquets entremêlés sont tous traités, aucun sauté ; une alerte imposée donne son paquet sans toucher au
    curseur ; alertes désactivées ou options invalides : message clair.

## 10. Historique

Le premier prototype (orchestrateur + workflows au format texte `.wf`) et les premiers essais Lua sont
conservés dans `archive/`. `json.lua` en est issu, ainsi que `shell.lua`, devenu `systeme.lua` en v0.15
(Linux et Windows) ; les outils ont été renommés en anglais et réécrits au format `tool(...)` avec `ok` / `fail`.
En v0.20, tout le code de la bibliothèque a rejoint le dossier `luaWork/`.
