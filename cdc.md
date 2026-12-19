# Cahier des charges — Bibliothèque d'outils IA en Lua avec suivi JSON

> Version 0.14 — 2026-12-19 — **Statut : v1 développée**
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

---

## 1. Contexte et objectif

Disposer d'un moyen **extrêmement simple** d'automatiser des tâches du quotidien qui mêlent IA et outils.

**Cas d'usage de référence** : à partir de la transcription d'une réunion, produire des notes
structurées par IA, les faire valider par un humain, puis les envoyer par email.

**Principe directeur** : écrire un workflow doit être aussi simple qu'écrire une liste de tâches,
et chaque outil doit rester utilisable seul, comme une fonction Lua ordinaire.

## 2. Principe retenu : pas d'orchestrateur, une bibliothèque d'outils

Il n'y a **pas de programme orchestrateur**. Un workflow est un **script Lua ordinaire**, lancé directement
avec `lua5.4`. Il charge la bibliothèque d'outils, puis appelle les outils les uns après les autres,
mélangés librement avec du Lua classique.

Chaque outil a un **fonctionnement standard** (§ 4, EF3) : il reçoit le message de l'outil précédent,
fait son travail, ajoute son étape au journal et produit un message pour l'outil suivant.

### 2.1 Deux modes d'utilisation

| | **Mode autonome** (par défaut) | **Mode suivi** (après `start_workflow`) |
|---|---|---|
| Déclenchement | simple `require "outils"` | `start_workflow "<nom>"` en début de script |
| Fichier JSON | aucun | `executions/<nom>_<date-heure>.json`, écrit au début et à la fin de chaque étape |
| Chaînage des messages | en mémoire | **relu depuis le fichier JSON** avant chaque outil (D6) |
| Affichage des étapes (`print`) | **oui**, automatique | **oui**, automatique |
| Outil en erreur | renvoie le message `error`, **le script continue** et décide | **arrêt du script**, code de sortie 1 (D2) |
| Usage typique | utiliser un outil ponctuellement dans un script quelconque | workflow complet, traçable |

Dans les deux modes, le **message produit est identique** (§ 3) : seul le suivi change.

### 2.2 Exemple : workflow en mode suivi

```lua
-- workflows/notes_reunion.lua      lancement : lua5.4 workflows/notes_reunion.lua
require "outils"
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
require "outils"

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
| Fin sans erreur | `✓ <label>  (<durée> s)` |
| Fin en erreur | `✗ <label>  (<durée> s)  →  <errorMessage>` |
| Étape rejouée (reprise) | `↷ <label>  (déjà fait, sortie précédente réutilisée)` |
| `start_workflow` | `=== Workflow <nom> — <chemin du JSON> ===` (+ `(reprise)` si EF8) |
| `end_workflow` | `=== Terminé : <n> étapes, <durée> s — <chemin du JSON> ===` |

- La ligne de début est affichée **avant** le travail de l'outil : on voit en direct quel outil tourne
  (utile pour `ai`, qui peut prendre plusieurs secondes).
- Les affichages propres à un outil (ex. le texte affiché par `show`, la question de `confirm`) apparaissent
  entre sa ligne `▶` et sa ligne `✓`.
- Le `label` affiché est le même que dans le JSON : tronqué, sans secret, sans `data` volumineux.

Exemple :

```
=== Workflow notes_reunion — executions/notes_reunion_2026-10-02_14-03-12.json ===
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
- `require "outils"` charge la bibliothèque (module commun `outils.lua`).
- Les outils deviennent alors **appelables directement par leur nom** (`read_file`, `ai`…), sans autre
  déclaration ; chaque outil `outils/<nom>.lua` est chargé à son premier appel.
- La bibliothèque expose aussi : `start_workflow`, `end_workflow`, `previous`, `results`, `tool`, `ok`, `fail`.
- Appeler un outil qui n'existe pas produit l'erreur Lua habituelle (`attempt to call a nil value (global 'xxx')`).

### EF2 — Mode suivi : `start_workflow` / `end_workflow`
- `start_workflow(nom [, entree])` **active le suivi JSON** pour le reste du script :
  - crée `executions/<nom>_<AAAA-MM-JJ_HH-MM-SS>.json` (un fichier par exécution, D4) ;
  - écrit l'état initial : `{ "workflow": nom, "previous": { "status": "ok", "data": entree or "", "steps": [] }, "results": {} }` ;
  - `entree` est facultative (ex. `start_workflow("notes_reunion", arg[1])` pour passer un fichier en ligne de commande).
- `start_workflow` **enregistre automatiquement les arguments du script** dans l'état, en les lisant dans la
  table `arg` que Lua remplit au lancement (rien à passer) :
  - `script` : le chemin du script (`arg[0]`) ;
  - `args` : la liste des arguments (`arg[1]`, `arg[2]`…), `[]` s'il n'y en a pas.

  Exemple : `lua5.4 workflows/notes_reunion.lua exemples/reunion.txt equipe@exemple.fr` donne
  ```json
  {
    "workflow": "notes_reunion",
    "script": "workflows/notes_reunion.lua",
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
- `end_workflow()` (facultatif) affiche un résumé (nombre d'étapes, durée totale, chemin du JSON) et ajoute
  `"finishedAt"` à l'état. Sans lui, le fichier JSON reste valide et complet.
- Clés de l'état en anglais : `workflow`, `script`, `args`, `input`, `previous`, `results`, `outputs`, `resumedAt`, `finishedAt` (D1).
- `input` conserve l'entrée initiale passée à `start_workflow` : lors d'une reprise, c'est elle qui est réutilisée
  (l'argument passé alors à `start_workflow` est ignoré, car `arg[1]` vaut encore le chemin du JSON à ce moment-là).

### EF3 — Fonctionnement standard d'un outil
- Un outil = **un fichier** `outils/<nom>.lua` qui déclare son travail avec la fonction commune `tool` :

  ```lua
  -- outils/read_file.lua
  return tool("read_file", function(input, path)
    local f = io.open(path)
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
- Les outils « transparents » (`show`, `save`, `confirm`) renvoient `ok(input.data)` : le `data` est transmis
  inchangé, mais leur étape est bien ajoutée.
- Ajouter un outil = déposer un fichier dans `outils/`, rien d'autre.
- **Outil d'affichage** : `tool(nom, fonction, { affichage = true })` (ex. `show`). Lors d'une reprise, il est
  **refait** au lieu d'être sauté : on revoit ce qui va être validé. Sa sortie enregistrée reste utilisée et la
  phase de rejeu continue (D20).
- **Noms des outils en anglais**, `snake_case`, verbe d'action ; ils ne doivent pas masquer une fonction Lua
  de base (ex. `show` plutôt que `print`).

### EF4 — Outils fournis en v1

| Outil | Rôle | `data` produit |
|---|---|---|
| `read_file` | Lit un fichier texte | contenu du fichier |
| `save` | Écrit `data` dans un fichier | inchangé |
| `show` | Affiche `data` (ou une valeur passée en argument) | inchangé |
| `confirm` | Demande o/n | inchangé si « o », `error` « annulé par l'utilisateur » sinon |
| `ai` | Envoie `data` à une API compatible OpenAI (configurée dans `.env`) avec une consigne (`ai "consigne"` ou `ai { prompt = ..., data = ..., model = ... }`) | réponse de l'IA (texte) |
| `send_email` | Envoie `data` par email (SMTP) ; brouillon `.eml` si SMTP non configuré | compte rendu d'envoi (texte) |
| `extract_actions` | Extrait les lignes contenant « action » | liste de textes |
| `format_list` | Met une liste en forme Markdown | texte |
| `set_data` | Remplace `data` par une valeur calculée en Lua (§ 2.4) | la valeur passée (`""` si `nil`) |

### EF5 — Erreurs
- **Erreur d'outil** : voir EF3 (arrêt en mode suivi, message renvoyé en mode autonome).
- **Erreur de syntaxe** dans le script : signalée par Lua avec le numéro de ligne, **avant** toute exécution
  (Lua compile tout le fichier avant de le lancer) ; aucun fichier d'exécution n'est créé.
- **Erreur Lua hors outil** (ex. calcul sur `nil`) : signalée par Lua avec le numéro de ligne, code de sortie 1.
  Elle n'apparaît **pas** dans le JSON (limite acceptée, D13).

### EF6 — Validation humaine
- Tout envoi vers l'extérieur (email, etc.) doit pouvoir être précédé d'une étape `confirm`.
- Le workflow d'exemple `notes_reunion.lua` **doit** inclure cette confirmation.

### EF8 — Reprise d'un workflow
- **Déclenchement** : on relance le script en lui passant un JSON d'exécution, par exemple
  `lua5.4 workflows/notes_reunion.lua executions/notes_reunion_2026-10-02_14-03-12.json`.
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
- **Limites acceptées** :
  - le Lua classique entre les outils est réexécuté ;
  - l'`id` ne dépend pas du `data` reçu : si un fichier lu a changé entre-temps, `read_file` renvoie quand même
    l'ancien contenu. Pour forcer la réexécution à partir d'une étape, supprimer son entrée de `outputs`
    dans le JSON : elle et toutes les suivantes seront réexécutées.

## 5. Exigences non fonctionnelles

| ID | Exigence |
|---|---|
| ENF2 | **Dépendances** : uniquement `lua5.4` et `curl` (aucune bibliothèque à compiler, pas de sudo) |
| ENF3 | **Secrets** : clés et mots de passe uniquement dans le fichier `.env` (droits 600, jamais partagé) ou en variables d'environnement ; jamais dans les scripts, le JSON, les `label`, les `errorMessage` ou la ligne de commande visible (`ps`) |
| ENF4 | **Réutilisabilité** : tout outil est utilisable depuis n'importe quel script Lua, avec ou sans suivi |
| ENF5 | **Sécurité shell** : aucun argument d'outil injecté tel quel dans une commande shell |
| ENF6 | **Lisibilité du JSON** : indenté, encodé en UTF-8 (accents et emojis conservés) |

## 6. Contraintes

- Plateforme : Linux (Arch), Lua 5.4, `curl` disponible.
- Les scripts sont lancés depuis la racine du projet (`lua5.4 workflows/x.lua`) pour que `require "outils"`
  trouve la bibliothèque.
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

  Format : une ligne `CLE=valeur` ; `#` pour les commentaires ; guillemets et `export` acceptés.
  Une variable d'environnement définie (et non vide) dans le shell est **prioritaire** sur le `.env`.
- Email : SMTP via `curl` (ex. Gmail avec mot de passe d'application). Message conforme : en-têtes `Date` et
  `MIME-Version`, sujet non ASCII encodé (RFC 2047), fins de ligne CRLF. Identifiants passés dans un fichier
  netrc temporaire, entre guillemets (espaces acceptés dans le mot de passe).
- Délais maximaux : 10 min pour un appel `ai`, 2 min pour un envoi d'email.
- Tests : `lua5.4 tests/run.lua` vérifie les critères d'acceptation sans réseau, sans clé et sans email
  (copie temporaire du code sans `.env`, API simulée par des fichiers `file://`).

## 7. Hors périmètre (v1)

- Exécution parallèle d'outils.
- Mode « agent » où l'IA choisit elle-même ses outils.
- Interface graphique ou serveur web.
- Déclenchement automatique (cron, surveillance de dossier).
- Transcription audio → texte.
- Isolement du script (bac à sable) : le script a accès à tout Lua.

## 8. Questions ouvertes

Aucune question ouverte à ce stade.

### Décisions prises

| # | Décision | Ex-question |
|---|---|---|
| D1 | Les clés de l'état sont en anglais : `workflow`, `previous`, `results` | Q8 |
| D2 | En mode suivi, une `error` **arrête le script** ; l'erreur n'est transmise à aucun outil | Q7 |
| D3 | Chaque étape est horodatée : `startedAt` et `endedAt`, ISO 8601 UTC à la seconde | Q9 |
| D4 | Un fichier JSON d'état **par exécution** : `executions/<workflow>_<date-heure>.json` | Q1 |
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

## 9. Critères d'acceptation

1. `workflows/demo.lua` (sans IA, mode suivi) s'exécute sans configuration et produit `actions.md`.
2. **Chaque** message produit respecte le format § 3 et contient un champ `data` (éventuellement `""`).
3. Après un workflow réussi, `steps` contient **une étape par appel d'outil, dans l'ordre, toutes en `ok`**.
4. Après un workflow en échec, la dernière étape est en `error`, les précédentes en `ok`, aucune en `running`, code de sortie 1.
5. Pendant un outil long (ex. `ai`), le JSON montre son étape en `running` avec `startedAt` et sans `endedAt`.
6. Toute étape terminée a un `endedAt` supérieur ou égal à son `startedAt`.
7. Deux exécutions successives d'un même workflow produisent deux fichiers distincts dans `executions/`.
8. Des calculs Lua entre deux outils s'exécutent et n'ajoutent aucune étape ; `set_data(v)` fait recevoir `v` à l'outil suivant.
9. **Mode autonome** : un script avec `require "outils"` mais sans `start_workflow` peut appeler `ai { prompt = ..., data = ... }`, ne crée aucun fichier, affiche ses étapes (`▶` / `✓` / `✗`), et reçoit un message `error` sans être arrêté.
10. `workflows/notes_reunion.lua` produit des notes via OpenRouter avec une configuration `.env` valide.
11. Refuser la confirmation produit un message `error` et arrête le workflow avant tout envoi.
12. Sans configuration SMTP, aucun email n'est envoyé et un brouillon `.eml` est produit.
13. Sans configuration (`.env` absent ou incomplet), `ai` produit un message `error` qui nomme la clé manquante ;
    une erreur renvoyée par l'API (ex. modèle inconnu) est reprise dans l'`errorMessage`.
14. Un outil qui plante ou renvoie une valeur invalide produit un message `error` (pas de plantage du script).
15. Ajouter un nouvel outil ne demande que la création d'un fichier dans `outils/`.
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
27. `lua5.4 tests/run.lua` réussit sans réseau, sans clé et sans email ; 2 000 appels d'outil en mode autonome
    prennent moins de 10 s.

## 10. Historique

Le premier prototype (orchestrateur + workflows au format texte `.wf`) et les premiers essais Lua sont
conservés dans `archive/`. `json.lua` et `shell.lua` en sont issus ; les outils ont été renommés en anglais
et réécrits au format `tool(...)` avec `ok` / `fail`.
