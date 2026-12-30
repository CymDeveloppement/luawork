-- Appels à l'IA, communs aux outils ai, agent, commit_ai, pull_request_ai : une API compatible OpenAI
-- (OpenRouter, OpenAI, Mistral, Ollama…), ou Claude Code avec l'abonnement Claude (AI_ENGINE=claude, claude.lua).
-- Configuration dans .env : AI_ENGINE, AI_BASE_URL, AI_MODEL, AI_API_KEY (facultative pour un serveur local).
local json = require("json")
local systeme = require("systeme")
local env = require("env")

local M = {}

local MODELE = [[
<!--
Contexte du workflow « %s » : ce fichier est envoyé à l'IA avant la consigne, à chaque appel ai de ce
workflow. Écrivez en Markdown, sous ce commentaire, ce qu'elle doit savoir, par exemple :
  - qui vous êtes, votre activité, vos interlocuteurs ;
  - le but de ce workflow et le résultat attendu ;
  - vos préférences : langue, ton, longueur, format ;
  - ce qu'il faut ignorer ou mettre en avant.
Les commentaires comme celui-ci ne sont pas envoyés : tant que le fichier ne contient rien d'autre, aucun
contexte n'est envoyé. Appel sans contexte : ai { prompt = "…", context = false }
-->
]]

-- Texte sans ses commentaires <!-- … --> ni lignes vides en trop ; nil s'il ne reste rien
local function nettoyer(texte)
  texte = texte:gsub("\r\n", "\n"):gsub("<!%-%-.-%-%->", ""):gsub("\n\n\n+", "\n\n"):match("^%s*(.-)%s*$")
  return texte ~= "" and texte or nil
end

-- Texte du contexte, sans ses commentaires (nil s'il est vide) ; crée le fichier s'il manque, depuis modele (un
-- contexte par défaut, alors envoyé tel quel) ou, sans modele, depuis un commentaire à compléter (rien d'envoyé)
function M.contexte(chemin, modele)
  local f = io.open(chemin, "rb")
  if not f then
    local parent = chemin:match("^(.*)[/\\][^/\\]+$")
    if parent then systeme.creer_dossier(parent) end
    f = io.open(chemin, "wb")
    if not f then
      print("  ⚠ contexte impossible à créer : " .. chemin)
      return modele and nettoyer(modele)
    end
    f:write(modele or MODELE:format(chemin:match("([^/\\]+)%.md$") or chemin))
    f:close()
    if modele then
      print("  ✎ contexte créé : " .. chemin .. " (consignes par défaut, modifiables)")
      return nettoyer(modele)
    end
    print("  ✎ contexte créé : " .. chemin .. " (à compléter : il sera envoyé à chaque appel ai)")
    return nil
  end
  local texte = f:read("a") or ""
  f:close()
  return nettoyer(texte)
end

local COMMUN = [[
<!--
Contexte commun à tous les workflows de ce dossier : envoyé à l'IA avant le contexte propre au workflow
(context/<workflow>.md), à chaque appel ai, agent et classify. Écrivez en Markdown, sous ce commentaire, ce qui
vaut partout : qui vous êtes, vos projets, vos préférences (langue, ton, format).
Les commentaires comme celui-ci ne sont pas envoyés : tant que le fichier ne contient rien d'autre, rien n'est envoyé.
-->
]]

-- Dossier des contextes (context/ à côté du script) et nom du workflow, d'après context_file
local function contextes()
  if not context_file then return nil end
  local dossier, nom = context_file:match("^(.*)[/\\]([^/\\]+)%.md$")
  return dossier, nom or context_file:gsub("%.md$", "")
end

-- Assemble les textes non vides de plusieurs contextes (le commun d'abord)
local function assembler(parties)
  local textes, chemins = {}, {}
  for _, p in ipairs(parties) do
    if p.texte then textes[#textes + 1] = p.texte chemins[#chemins + 1] = p.chemin end
  end
  if #textes == 0 then return nil end
  return table.concat(textes, "\n\n---\n\n"), table.concat(chemins, " + ")
end

-- Contexte des appels ai, agent et classify : context/_commun.md (commun à tous les workflows du dossier), puis
-- context_file (context/<workflow>.md) ; chacun créé à la première fois avec un commentaire à compléter. Sans
-- workflow (mode autonome) : rien. Renvoie le texte (nil si tout est vide) et les fichiers envoyés.
-- Puis les notes des mémoires du workflow (memory, memoire.lua).
local function avec_memoire(parties)
  for _, p in ipairs(require("memoire").notes()) do parties[#parties + 1] = p end
  return parties
end

function M.contexte_workflow()
  local parties = {}
  if context_file then
    local dossier = contextes()
    local commun = dossier and (dossier .. "/_commun.md")
    if commun and commun ~= context_file then
      parties[#parties + 1] = { chemin = commun, texte = M.contexte(commun, COMMUN) }
    end
    parties[#parties + 1] = { chemin = context_file, texte = M.contexte(context_file) }
  end
  return assembler(avec_memoire(parties))
end

-- Contexte d'un outil IA qui a le sien (commit_ai, pull_request_ai) : option context = false (aucun), un chemin
-- (relatif : depuis le dossier du script), sinon context/_<suffixe>.md, commun à tous les workflows du dossier
-- (créé depuis defaut s'il manque), puis context/<workflow>.<suffixe>.md s'il existe (jamais créé). Sans workflow
-- (mode autonome) : defaut, sans fichier. Renvoie le texte et les fichiers utilisés.
function M.contexte_outil(option, suffixe, defaut)
  if option == false then return nil end
  if type(option) == "string" then
    local chemin = require("travail").complet(option, script_dir)
    return M.contexte(chemin, defaut), chemin
  end
  local dossier, nom = contextes()
  if not dossier then return assembler(avec_memoire({ { texte = nettoyer(defaut) } })) end
  local commun = dossier .. "/_" .. suffixe .. ".md"
  local propre = dossier .. "/" .. nom .. "." .. suffixe .. ".md"
  local parties = { { chemin = commun, texte = M.contexte(commun, defaut) } }
  local f = io.open(propre, "rb")
  if f then
    f:close()
    parties[2] = { chemin = propre, texte = M.contexte(propre) }
  end
  return assembler(avec_memoire(parties))
end

-- Moteur des appels : "claude" (Claude Code, claude.lua) ou "api" (API compatible OpenAI, défaut).
-- moteur : celui demandé (option engine), sinon AI_ENGINE (.env).
function M.moteur(moteur)
  moteur = moteur or env.get("AI_ENGINE") or "api"
  if moteur ~= "api" and moteur ~= "claude" then return nil, "moteur inconnu : " .. tostring(moteur) .. " (api ou claude)" end
  return moteur
end

-- Configuration : renvoie le modèle retenu (claude : sonnet par défaut), ou nil et le message d'erreur
function M.verifier(model, moteur)
  local m, err = M.moteur(moteur)
  if not m then return nil, err end
  if m == "claude" then return model or env.get("AI_MODEL") or "sonnet" end
  if not env.get("AI_BASE_URL") then return nil, "AI_BASE_URL manquant (fichier .env)" end
  model = model or env.get("AI_MODEL")
  if not model then return nil, "AI_MODEL manquant (fichier .env)" end
  return model
end

-- Envoie les messages ; renvoie le texte de la réponse et l'usage ({ total_tokens, … } s'il est fourni), ou nil
-- et le message d'erreur. La clé est dans le fichier de configuration de curl (invisible dans la liste des
-- processus). Délai maximal de 10 min : une API qui ne répond plus ne bloque pas le workflow indéfiniment.
-- sans_cout : ne pas noter l'appel dans couts.json (agent : il note toute sa boucle en une fois)
function M.appeler(messages, model, moteur, sans_cout)
  local modele, err = M.verifier(model, moteur)
  if not modele then return nil, err end
  if M.moteur(moteur) == "claude" then return require("claude").appeler(messages, modele) end
  local base, cle = env.get("AI_BASE_URL"), env.get("AI_API_KEY")
  local function echec(texte)   -- sans clé, une erreur de l'API vient en général de là : on le signale
    if not cle then texte = texte .. " (AI_API_KEY absente du fichier .env ?)" end
    return nil, texte
  end

  local reponse = systeme.curl {
    url = base:gsub("/+$", "") .. "/chat/completions",
    header = { "Content-Type: application/json", cle and ("Authorization: Bearer " .. cle) },
    data_binary = systeme.contenu(json.encode({ model = modele, messages = messages })),
    connect_timeout = 30,
    max_time = 600,
  }

  local bon, res = pcall(json.decode, reponse)
  if not bon or type(res) ~= "table" then
    return echec("réponse illisible de l'API : " .. reponse:sub(1, 300):gsub("%s+$", ""))
  end
  if type(res.error) == "table" then
    return echec("erreur de l'API : " .. tostring(res.error.message or json.encode(res.error)))
  end
  local choix = type(res.choices) == "table" and res.choices[1]
  if not (choix and choix.message and choix.message.content) then
    return echec("réponse inattendue de l'API : " .. reponse:sub(1, 300):gsub("%s+$", ""))
  end
  local usage = type(res.usage) == "table" and res.usage or {}
  if not sans_cout then require("couts").noter("api", modele, usage.total_tokens, usage.cost) end
  return choix.message.content, usage
end

return M
