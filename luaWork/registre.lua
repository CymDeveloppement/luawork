-- Registre des workflows : workflows/executions/last_run.json, une entrée par workflow (cdc.md D31), par exemple
--   { "resume_emails": { "lastRun": "…", "lastExecution": "executions/resume_emails_….json", "attempt": "…",
--                        "failures": 1, "failedAt": "…", "trigger": { … } } }
-- lastRun : début de la dernière exécution réussie (variable last_run) ; lastExecution : son JSON d'exécution (lu par
-- every_success_of). Avec every ou un déclencheur : attempt, début du dernier essai, réussi ou non. Avec every :
-- failures et failedAt, nombre d'échecs d'affilée et heure du dernier. Avec un déclencheur : trigger, son état
-- (declencheurs.lua).
-- Le fichier est écrit d'un seul coup (fichier temporaire, puis renommage : jamais à moitié écrit) et sous un verrou
-- court (last_run.json.lock) : deux workflows qui tournent en même temps ne perdent pas leurs mises à jour.
local json = require("json")
local systeme = require("systeme")

local M = {}

-- Dossier des exécutions : <dossier du script>/executions (ex. workflows/executions), posé par init.lua (placer)
M.DOSSIER = "executions"
M.CHEMIN = M.DOSSIER .. "/last_run.json"
local VERROU = M.CHEMIN .. ".lock"

function M.placer(dossier)
  M.DOSSIER = dossier
  M.CHEMIN = dossier .. "/last_run.json"
  VERROU = M.CHEMIN .. ".lock"
end
local ABANDON = 10       -- secondes : un verrou court plus ancien a été abandonné (processus arrêté en pleine écriture)

-- Toutes les entrées ; {} si le fichier n'existe pas. Avec strict, un fichier illisible est une erreur (sinon : {})
function M.lire(strict)
  local f = io.open(M.CHEMIN, "rb")
  if not f then return {} end
  local bon, v = pcall(json.decode, f:read("a"))
  f:close()
  if bon and type(v) == "table" then return v end
  if strict then error(M.CHEMIN .. " illisible (JSON invalide) : le corriger ou le supprimer", 0) end
  return {}
end

-- Entrée d'un workflow ({} s'il n'en a pas) ; l'ancien format, la date seule, est accepté
function M.entree(nom, tous)
  local e = (tous or M.lire())[nom]
  if type(e) == "string" then e = { lastRun = e } end
  return type(e) == "table" and e or {}
end

-- Verrou court : un seul processus à la fois relit, modifie et réécrit le fichier
local function verrouiller(verrou)
  verrou = verrou or VERROU
  for _ = 1, 15 do
    if systeme.creer_seul(verrou, tostring(os.time())) then return true end
    local f = io.open(verrou, "rb")
    if f then                                        -- (sinon, retiré entre-temps : nouvel essai aussitôt)
      local present = f:read("a")
      f:close()
      local t = tonumber(present)
      if t and math.abs(os.time() - t) <= ABANDON then systeme.attendre(1)
      elseif systeme.windows then os.remove(verrou)
      elseif systeme.reprendre(verrou, present, tostring(os.time())) then return true end
    end
  end
  return false                                       -- tant pis : écrire quand même plutôt que bloquer
end

-- Modifie par f l'entrée d'un workflow : le fichier est relu sous le verrou, les autres entrées restent intactes
function M.noter(nom, f)
  local present = io.open(M.CHEMIN, "rb")
  if present then present:close() else systeme.creer_dossier(M.CHEMIN:match("^(.*)/")) end
  local pris = verrouiller()
  local bon, erreur = pcall(function()
    local tous = M.lire(true)
    local e = M.entree(nom, tous)
    f(e)
    tous[nom] = e
    systeme.ecrire_atomique(M.CHEMIN, json.encode(tous) .. "\n")
  end)
  if pris then os.remove(VERROU) end
  if not bon then error(erreur, 0) end
end

-- Modifie par f(contenu) un autre fichier JSON du dossier des exécutions (ex. couts.json), sous le même genre de
-- verrou court (<fichier>.lock) ; un fichier absent ou illisible repart de {}
function M.modifier(nom_fichier, f)
  local chemin = M.DOSSIER .. "/" .. nom_fichier
  systeme.creer_dossier(M.DOSSIER)
  local verrou = chemin .. ".lock"
  local pris = verrouiller(verrou)
  local bon, erreur = pcall(function()
    local contenu = {}
    local h = io.open(chemin, "rb")
    if h then
      local ok_, v = pcall(json.decode, h:read("a"))
      h:close()
      if ok_ and type(v) == "table" then contenu = v end
    end
    f(contenu)
    systeme.ecrire_atomique(chemin, json.encode(contenu) .. "\n")
  end)
  if pris then os.remove(verrou) end
  if not bon then error(erreur, 0) end
end

return M
