-- Notifications : les canaux (un fichier par canal dans canaux/) et ceux choisis par notify_by, pour les outils
-- notify, ask et confirm. Un canal est un fichier canaux/<nom>.lua qui renvoie une table :
--   {
--     config = { "CLE", … },              clés du .env nécessaires, vérifiées par notify_by et par notify
--     affichage = true,                   facultatif : le canal affiche lui-même la notification (console)
--     envoyer = function(notification)    reçoit { title = …, text = … } (title peut manquer) ; renvoie vrai
--                                         (et un détail à afficher), ou nil et le message d'erreur
--     demander = function(question)       facultatif : pose une question (ask, confirm ; voir question.lua) et
--                                         attend ; renvoie la réponse, ou nil, l'erreur et vrai si personne n'a
--                                         répondu (la réponse par défaut s'applique alors)
--     clavier = true,                     facultatif : il faut quelqu'un au clavier pour répondre (console) ;
--   }                                     le canal ne pose pas de question quand le planificateur lance le script
-- Ajouter un canal, c'est déposer un tel fichier dans canaux/.
local env = require("env")
local systeme = require("systeme")

local M = {}

-- Dossier des canaux : canaux/, à côté de ce fichier
local CANAUX = (debug.getinfo(1, "S").source:gsub("^@", ""):match("^(.*)[/\\]") or ".") .. "/canaux"

local choisis = { "console" }      -- canaux des appels notify : la console tant que notify_by n'a rien choisi

M.auto = false                     -- vrai quand le planificateur a lancé le script (--auto, posé par init.lua)

-- Noms des canaux disponibles, séparés par des virgules
function M.disponibles()
  local noms = {}
  for _, fichier in ipairs(systeme.lister(CANAUX)) do noms[#noms + 1] = fichier:match("^([%w_]+)%.lua$") end
  return table.concat(noms, ", ")
end

-- Noms de canaux en minuscules, depuis "telegram, slack" ou { "telegram", "slack" }
function M.liste(canaux)
  local noms = {}
  if type(canaux) == "string" then
    for nom in canaux:gmatch("[^,%s]+") do noms[#noms + 1] = nom:lower() end
  elseif type(canaux) == "table" then
    for _, nom in ipairs(canaux) do noms[#noms + 1] = tostring(nom):lower() end
  end
  return noms
end

-- Canal prêt à servir (chargé, et sa configuration présente dans .env) ; sinon nil et l'erreur
function M.canal(nom)
  if not nom:match("^[%w_]+$") then return nil, "nom de canal invalide" end
  if not package.searchpath("canaux." .. nom, package.path) then
    return nil, "canal inconnu (canaux disponibles : " .. M.disponibles() .. ")"
  end
  local charge, canal = pcall(require, "canaux." .. nom)
  if not charge then return nil, "canal illisible : " .. tostring(canal) end
  if type(canal) ~= "table" or type(canal.envoyer) ~= "function" then
    return nil, "canaux/" .. nom .. ".lua doit renvoyer une table avec une fonction envoyer"
  end
  local manque = {}
  for _, cle in ipairs(canal.config or {}) do
    if not env.get(cle) then manque[#manque + 1] = cle end
  end
  if #manque > 0 then return nil, table.concat(manque, ", ") .. " manquant (fichier .env)" end
  return canal
end

-- notify_by : vérifie les canaux puis les retient ; erreur si l'un est inconnu ou non configuré
function M.choisir(canaux)
  local noms = M.liste(canaux)
  if #noms == 0 then error("aucun canal", 0) end
  local erreurs = {}
  for _, nom in ipairs(noms) do
    local canal, erreur = M.canal(nom)
    if not canal then erreurs[#erreurs + 1] = nom .. " : " .. erreur end
  end
  if #erreurs > 0 then error(table.concat(erreurs, " ; "), 0) end
  choisis = noms
end

-- Canaux choisis par notify_by (par défaut : la console)
function M.choisis() return choisis end

return M
