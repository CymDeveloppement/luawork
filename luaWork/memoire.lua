-- Mémoire des workflows (memory "id") : un dossier <dossier du script>/memoire/<id>/ qui reste d'une exécution à
-- l'autre, partageable entre workflows (même id), lisible et modifiable à la main :
--   notes.md     ce qu'il faut savoir durablement (conventions, décisions, préférences, pièges) : envoyé en contexte
--                aux appels ai, classify, commit_ai et pull_request_ai ; l'agent le lit et le complète
--   journal/     un fichier par appel d'agent (date, workflow, consigne, réponse, changements), écrit par luaWork
--   fichiers/    documents déposés : emails, journaux d'erreurs… (à la main, ou save_attachments = memory_dir()…)
-- L'agent voit chaque mémoire en /memoire/<id>, en écriture même quand le code est en lecture seule.
-- id : un ou plusieurs noms séparés par / ("app", "app/issue-266") ; plusieurs mémoires par workflow possibles.
local systeme = require("systeme")
local json = require("json")

local M = {}

M.RACINE = "memoire"            -- posé par init.lua : <dossier du script>/memoire
M.ids = {}                       -- ids choisis, dans l'ordre des appels
local MAX_NOTES = 20000          -- caractères de notes.md envoyés en contexte, par mémoire
local MAX_CONSIGNE = 3000        -- caractères de la consigne gardés dans le journal

local NOTES = [[
<!--
Mémoire « %s » : notes durables lues par l'IA (appels ai, classify, commit_ai, pull_request_ai, et l'agent, qui
peut aussi les compléter). Écrivez en Markdown, sous ce commentaire : conventions, décisions, préférences, pièges.
Les commentaires comme celui-ci ne sont pas envoyés. Dossiers voisins : journal/ (un résumé de chaque appel d'agent)
et fichiers/ (documents déposés).
-->
]]

-- id valide : des noms ([%w._-], sans commencer par un point) séparés par /, 5 niveaux au plus ; sinon nil, raison
function M.valider(id)
  if type(id) ~= "string" or id == "" then return nil, 'un id est attendu, ex. memory "projet" ou memory("projet/issue-12")' end
  local n = 0
  for partie in (id .. "/"):gmatch("([^/]*)/") do
    n = n + 1
    if partie == "" or partie:find("^%.") or partie:find("[^%w._-]") then
      return nil, ("id invalide : %q (lettres, chiffres, . _ -, séparés par /)"):format(id)
    end
  end
  if n > 5 then return nil, ("id invalide : %q (5 niveaux au plus)"):format(id) end
  return id
end

function M.dossier(id) return M.RACINE .. "/" .. id end

-- Ajoute une mémoire (créée si elle n'existe pas) ; un id déjà choisi n'est pas ajouté deux fois
function M.ajouter(id)
  for _, i in ipairs(M.ids) do if i == id then return end end
  local d = M.dossier(id)
  systeme.creer_dossier(d .. "/journal")
  systeme.creer_dossier(d .. "/fichiers")
  local notes = d .. "/notes.md"
  local f = io.open(notes, "rb")
  if f then f:close() else
    f = io.open(notes, "wb")
    if f then f:write(NOTES:format(id)) f:close() end
  end
  M.ids[#M.ids + 1] = id
end

-- Notes de chaque mémoire, pour le contexte des appels IA : liste de { chemin, texte } (texte nil si vide)
function M.notes()
  local ia = require("ia")
  local parties = {}
  for _, id in ipairs(M.ids) do
    local chemin = M.dossier(id) .. "/notes.md"
    local texte = ia.contexte(chemin)
    if texte and #texte > MAX_NOTES then texte = texte:sub(1, MAX_NOTES) .. "\n[… notes coupées …]" end
    parties[#parties + 1] = { chemin = chemin, texte = texte and ("# Mémoire « %s » (notes)\n\n%s"):format(id, texte) }
  end
  return parties
end

-- Paragraphe de la consigne de l'agent ; chemin(id) : le chemin qu'il voit (/memoire/<id>, ou le vrai chemin)
function M.consigne(chemin)
  if #M.ids == 0 then return nil end
  local lignes = { "Mémoire : des dossiers qui restent d'une exécution à l'autre, partagés avec d'autres tâches :" }
  for _, id in ipairs(M.ids) do lignes[#lignes + 1] = ("- %s (mémoire « %s »)"):format(chemin(id), id) end
  lignes[#lignes + 1] = "Commence par lire leur notes.md. journal/ résume les appels d'agent passés (cherches-y ce "
    .. "qui a déjà été fait ou répondu) ; fichiers/ contient des documents déposés (emails, journaux…). Tu peux écrire "
    .. "dans ces dossiers, même si le reste est en lecture seule : complète notes.md avec ce qui servira plus tard "
    .. "(faits durables, décisions, préférences, pièges ; pas ce que le code dit déjà), et enregistre dans fichiers/ "
    .. "ce qui mérite d'être gardé. Jamais de secret (mot de passe, clé, jeton)."
  return table.concat(lignes, "\n")
end

-- Journal : un fichier par appel d'agent réussi, dans chaque mémoire
function M.journaliser(o, data)
  if #M.ids == 0 or type(data) ~= "table" then return end
  local consigne = tostring(o.prompt or "")
  if #consigne > MAX_CONSIGNE then consigne = consigne:sub(1, MAX_CONSIGNE) .. "\n[… consigne coupée …]" end
  local reponse = data.answer
  if type(reponse) ~= "string" then reponse = json.encode(reponse) end
  local lignes = {
    ("# Agent — %s — %s"):format(os.date("%Y-%m-%d %H:%M"), require("travail").workflow or "(sans workflow)"),
    ("Mode : %s ; modèle : %s ; tours : %s"):format(o.mode or "lecture", tostring(data.model), tostring(data.turns)),
    "", "## Consigne", "", consigne, "", "## Réponse", "", tostring(reponse) }
  if type(data.changes) == "table" and #data.changes > 0 then
    lignes[#lignes + 1] = ""
    lignes[#lignes + 1] = "## Changements"
    for _, c in ipairs(data.changes) do
      lignes[#lignes + 1] = ("- %s (%s) : %s"):format(tostring(c.title), table.concat(c.files or {}, ", "),
        tostring(c.description))
    end
  end
  local texte = table.concat(lignes, "\n") .. "\n"
  local nom = os.date("%Y-%m-%d_%H-%M-%S") .. "_" .. (require("travail").workflow or "agent")
  for _, id in ipairs(M.ids) do
    local base = M.dossier(id) .. "/journal/" .. nom
    local chemin, n = base .. ".md", 1
    while systeme.info(chemin) do n = n + 1 chemin = base .. "_" .. n .. ".md" end
    local bon, err = pcall(systeme.ecrire_atomique, chemin, texte)
    if not bon then print("  ⚠ journal de la mémoire non écrit : " .. tostring(err)) end
  end
end

return M
