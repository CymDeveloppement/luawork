-- every_success_of : un autre workflow vient de réussir (cdc.md EF14).
--   every_success_of "resume_emails"      le nom que l'autre workflow passe à start_workflow
-- Événement : un lastRun de l'autre workflow (dans last_run.json) plus récent que celui déjà traité ; plusieurs
-- réussites entre deux vérifications n'en font qu'une, la dernière. Entrée du workflow : la donnée finale de cette
-- exécution (le data de son dernier message), lue dans son JSON d'exécution, que end_workflow note dans
-- last_run.json (lastExecution). Curseur : { lastRun } déjà traité ; à la première activation, la dernière réussite.
local json = require("json")
local planning = require("planning")
local registre = require("registre")

local M = { options = { "workflow" }, essais = 5 }

function M.lire(o)
  if type(o[1]) ~= "string" or not o[1]:find("%S") then
    error('workflow manquant : every_success_of "resume_emails"', 0)
  end
  return { workflow = o[1], texte = "every_success_of " .. o[1], source = "every_success_of " .. o[1] }
end

function M.controler(r, nom)
  if r.workflow == nom then error("un workflow ne peut pas suivre ses propres réussites", 0) end
end

function M.verifier(r, c)
  local autre = registre.entree(r.workflow)
  local derniere = type(autre.lastRun) == "string" and autre.lastRun or nil
  if c == nil then return { evenements = {}, curseur = { lastRun = derniere } } end
  if not derniere or (c.lastRun and derniere <= c.lastRun) then
    return { evenements = {}, curseur = c, remarque = not derniere and (r.workflow .. " n'a jamais réussi") or nil }
  end
  local chemin = autre.lastExecution
  if type(chemin) ~= "string" then error(r.workflow .. " : JSON de sa dernière exécution non noté (lastExecution)", 0) end
  -- lastExecution est noté depuis le dossier de lancement de l'autre workflow : son JSON est cherché d'abord dans
  -- le dossier des exécutions (le même : celui de last_run.json), quel que soit le dossier de lancement d'ici
  local f = io.open(registre.DOSSIER .. "/" .. chemin:match("[^/\\]+$"), "rb") or io.open(chemin, "rb")
  local bon, etat = false, nil
  if f then
    bon, etat = pcall(json.decode, f:read("a"))
    f:close()
  end
  if not (bon and type(etat) == "table" and type(etat.previous) == "table") then
    error(r.workflow .. " : JSON d'exécution illisible : " .. chemin, 0)
  end
  local t = planning.epoch(derniere)
  return {
    evenements = { { cle = "run:" .. derniere, entree = etat.previous.data, avance = derniere,
                     libelle = "réussite de " .. r.workflow .. (t and (" " .. planning.quand(t)) or "") } },
    curseur = c,
  }
end

function M.avancer(c, derniere)
  if c and c.lastRun and c.lastRun >= derniere then return c end
  return { lastRun = derniere }
end

return M
