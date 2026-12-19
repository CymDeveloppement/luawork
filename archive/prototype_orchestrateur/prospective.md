# Prospective : mini-orchestrateur IA en Lua

> Objectif : un orchestrateur **extrêmement simple** qui enchaîne des étapes (IA + outils).
> Cas d'usage n°1 : **transformer la transcription d'une réunion en notes structurées, puis les envoyer par email.**

---

## 1. Principe

Un **workflow** est une liste d'**étapes**. Chaque étape est une fonction Lua qui lit un
**contexte** partagé (une table) et y ajoute son résultat. L'orchestrateur exécute les étapes
dans l'ordre. Il n'y a pas d'agent autonome, pas de graphe et pas de serveur.

```
transcription.txt ──► [lire] ──► [IA : résumer] ──► [validation humaine] ──► [envoyer email]
                         │              │                    │                     │
                         └──────────────┴──── contexte ──────┴─────────────────────┘
```

## 2. Choix techniques

| Besoin | Choix | Pourquoi |
|---|---|---|
| Langage | Lua 5.4 (`lua5.4`) | Déjà installé |
| Appels HTTP (API IA) | `curl` via `io.popen` | Déjà installé, aucune bibliothèque Lua à compiler |
| JSON | `json.lua` maison (encode / decode) | Lua pur, aucune installation |
| Modèle IA | API Mistral (`mistral-small-latest`) | Simple, compatible format "chat completions" |
| Email | `curl` en SMTP (`smtps://`) | Pas de serveur mail local à configurer |
| Secrets | Variables d'environnement | Jamais de clé dans le code |

**Dépendances totales : `lua5.4` + `curl` + un fichier `json.lua`.**

## 3. Arborescence (implémentée)

```
lua_work/
├── orchestrateur.lua        -- le moteur : lit le .wf, exécute ligne par ligne, état en JSON
├── json.lua                 -- encode / decode JSON (Lua pur, maison)
├── shell.lua                -- aides pour appeler curl sans injection
├── outils/                  -- un fichier = un outil
│   ├── lire_fichier.lua  extraire_actions.lua  formater_liste.lua
│   ├── sauvegarder.lua   afficher.lua          confirmer.lua
│   ├── ia.lua               -- appel à l'API Mistral
│   └── envoyer_email.lua    -- envoi via curl SMTP (ou brouillon.eml si non configuré)
├── workflows/
│   ├── demo.wf              -- sans IA, fonctionne tout de suite
│   └── notes_reunion.wf     -- IA + email
└── exemples/reunion.txt     -- transcription d'exemple
```

## 4. Esquisses de code

### 4.1 Le moteur — `orchestrateur.lua`

```lua
local M = {}

function M.executer(workflow, ctx)
  ctx = ctx or {}
  for i, etape in ipairs(workflow.etapes) do
    print(("[%d/%d] %s"):format(i, #workflow.etapes, etape.nom))
    local ok, resultat = pcall(etape.action, ctx)
    if not ok then
      return nil, "échec à l'étape '" .. etape.nom .. "' : " .. tostring(resultat)
    end
    ctx[etape.nom] = resultat
  end
  return ctx
end

return M
```

### 4.2 Outil IA — `outils/llm.lua`

```lua
local json = require("json")
local M = {}

function M.demander(consigne, texte)
  local corps = json.encode({
    model = "mistral-small-latest",
    messages = {
      { role = "system", content = consigne },
      { role = "user",   content = texte },
    },
  })
  -- Le corps passe par un fichier temporaire : évite les problèmes d'échappement shell
  local tmp = os.tmpname()
  local f = assert(io.open(tmp, "w")); f:write(corps); f:close()

  local cmd = ('curl -s https://api.mistral.ai/v1/chat/completions '
    .. '-H "Authorization: Bearer %s" -H "Content-Type: application/json" -d @%s')
    :format(os.getenv("MISTRAL_API_KEY"), tmp)
  local p = io.popen(cmd); local reponse = p:read("a"); p:close()
  os.remove(tmp)

  local data = json.decode(reponse)
  assert(data and data.choices, "réponse API invalide : " .. reponse)
  return data.choices[1].message.content
end

return M
```

### 4.3 Outil email — `outils/email.lua`

Principe : écrire le mail (en-têtes + corps) dans un fichier temporaire, puis :

```sh
curl --ssl-reqd --url "smtps://$SMTP_SERVEUR:465" \
     --user "$SMTP_USER:$SMTP_MDP" \
     --mail-from "$SMTP_USER" --mail-rcpt "destinataire@exemple.fr" \
     --upload-file /tmp/mail.txt
```

> Gmail : utiliser un **mot de passe d'application** (pas le mot de passe du compte).

### 4.4 Le workflow — `workflows/notes_reunion.wf` ✅ implémenté

Une étape par ligne : `outil argument libre`. Le résultat de chaque étape est enregistré
dans `etat_<workflow>.json` et passé automatiquement à l'étape suivante.

```
# Notes de réunion par IA, puis envoi par email après confirmation
lire_fichier
ia Tu reçois la transcription d'une réunion. Rédige des notes concises...
sauvegarder notes.txt
afficher
confirmer Envoyer ces notes par email ?
envoyer_email equipe@exemple.fr
```

Un outil = un fichier `outils/<nom>.lua` qui retourne `function(entree, argument, etat)`.

### 4.5 Utilisation

```sh
export MISTRAL_API_KEY="..."
export SMTP_SERVEUR="smtp.gmail.com" SMTP_USER="moi@gmail.com" SMTP_MDP="..."
lua5.4 orchestrateur.lua workflows/notes_reunion.wf reunion_2026-10-02.txt
```

## 5. Feuille de route

| Version | Contenu | Effort |
|---|---|---|
| **v0** | Moteur + `llm` + workflow notes → affichage console | ~1 h |
| **v1** | Envoi email + validation humaine avant envoi | ~1 h |
| **v2** | Notes sauvegardées en `.md` datés (historique) | ~30 min |
| **v3** | Autres workflows : résumé d'emails, compte rendu hebdo, traduction | à la demande |
| **v4** | Entrée audio : transcription automatique (ex. Whisper / API Mistral audio) | ~1/2 j |
| **v5** | Mode "agent" : l'IA choisit elle-même l'outil (function calling) | plus complexe, à évaluer |

**Règle d'or : rester linéaire tant que possible.** Chaque nouveau besoin = un nouveau
fichier dans `workflows/` ou `outils/`, jamais de complexité dans le moteur.

## 6. Points d'attention

- **Confidentialité** : la transcription part chez le fournisseur IA. Vérifier ce qui est acceptable selon les réunions.
- **Validation humaine obligatoire** avant tout envoi d'email : l'IA peut se tromper ou inventer.
- **Secrets** : uniquement en variables d'environnement (ou fichier `.env` non versionné).
  Limite connue : via `io.popen`, la clé API apparaît brièvement dans la liste des processus (`ps`). Acceptable en usage perso, à revoir sinon.
- **Taille des transcriptions** : une réunion très longue peut dépasser la limite du modèle → découper puis résumer par morceaux (v3+).
- **Coût** : `mistral-small` suffit largement pour des notes ; surveiller la consommation sur la console Mistral.

## 7. Prochaine étape

Implémenter la **v0** : `orchestrateur.lua`, `outils/llm.lua`, `workflows/notes_reunion.lua` (sans email),
et tester avec une transcription d'exemple.
