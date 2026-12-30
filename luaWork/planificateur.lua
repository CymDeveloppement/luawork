-- Planificateur : lance chaque workflow de workflows/ qui utilise every ou un déclencheur (every_new_file,
-- every_new_email… : declencheurs.lua) ; chacun ne s'exécute que si son heure est venue, ou s'il s'est passé quelque
-- chose (cdc.md EF10, EF14), sinon il s'arrête aussitôt sans rien afficher. Les autres workflows ne sont jamais
-- lancés. À lancer toutes les minutes, depuis la racine du projet :
--   Linux, timer systemd (Arch n'a pas cron par défaut) ou cron :
--     * * * * * cd /chemin/vers/lua_work && lua5.4 luaWork/planificateur.lua >> executions/planificateur.log 2>&1
--   Windows, Planificateur de tâches : programme lua54, argument luaWork\planificateur.lua, « Commencer dans » :
--     le dossier du projet, déclencheur répété toutes les minutes.
-- Les workflows passent l'un après l'autre ; seuls ceux qui affichent quelque chose laissent une trace dans la
-- sortie. Un workflow à déclencheur qui vient de s'exécuter est relancé aussitôt (d'autres événements peuvent
-- attendre : un fichier par exécution), tant qu'il s'exécute, au plus 10 fois par passage.
local DOSSIER = debug.getinfo(1, "S").source:gsub("^@", ""):match("^(.*)[/\\]") or "."
package.path = DOSSIER .. package.config:sub(1, 1) .. "?.lua;" .. package.path   -- modules, à côté
local systeme = require("systeme")

local EXECUTIONS = 10   -- exécutions d'un même workflow à déclencheur par passage

local i = -1
while arg[i - 1] do i = i - 1 end
local lua = arg[i]                                    -- l'interpréteur qui a lancé ce script

-- Exécutions enregistrées (executions/*.json) : un fichier de plus, le workflow vient de s'exécuter. attempt, à la
-- seconde près, ne suffit pas : deux exécutions rapides ont le même.
local function enregistrees(dossier)
  local liste = {}
  for _, f in ipairs(systeme.lister(dossier .. "/executions")) do
    if f:find("%.json$") and f ~= "last_run.json" then liste[f] = true end
  end
  return liste
end

local function nouvelle(avant, apres)
  for f in pairs(apres) do
    if not avant[f] then return true end
  end
  return false
end

local M = {}

-- Une passe sur les workflows du dossier (défaut : workflows/), sauf le fichier exclure (chemin complet : le
-- script qui appelle start_all ne se relance pas lui-même). verbeux : chaque workflow est affiché, avec la raison
-- de son arrêt (--verbose) ou son exécution, et ceux que le planificateur ne lance jamais ; sinon (cron) seuls
-- ceux qui affichent quelque chose laissent une trace.
function M.passe(dossier, exclure, verbeux)
  dossier = (dossier or "workflows"):gsub("[/\\]+$", "")
  local examines, executions = 0, 0
  for _, nom in ipairs(systeme.lister(dossier)) do
    local chemin = dossier .. "/" .. nom
    local f = nom:find("%.lua$") and chemin ~= exclure and io.open(chemin, "rb")
    local source = f and f:read("a") or ""
    if f then f:close() end
    -- appelle every, ou un déclencheur every_… : workflow planifié
    local declenche = source:find("%f[%w_]every_[%w_]+%s*[%(\"'%[{]")
    if declenche or source:find("%f[%w_]every%s*[%(\"'%[]") then
      examines = examines + 1
      for passage = 1, declenche and EXECUTIONS or 1 do
        local avant = enregistrees(dossier)
        local sortie = systeme.executer(systeme.argument(lua) .. " " .. systeme.argument(chemin) .. " --auto"
          .. (verbeux and " --verbose" or ""))
        local parti = nouvelle(avant, enregistrees(dossier))
        if parti then executions = executions + 1 end
        if verbeux then
          if passage == 1 then io.write(("── %s\n"):format(nom)) end
          io.write(sortie ~= "" and sortie or "  (rien à faire)\n")
          if parti then io.write("  → exécuté\n") end
        elseif sortie ~= "" then
          io.write(("--- %s  %s\n"):format(os.date("%Y-%m-%d %H:%M"), chemin), sortie)
        end
        io.flush()
        if not (declenche and parti) then break end
      end
    elseif verbeux and f then
      io.write(("·  %s : ni every ni déclencheur, jamais lancé par start_all\n"):format(nom))
    end
  end
  if verbeux then
    io.write(("%d workflow(s) examiné(s), %d exécution(s)\n"):format(examines, executions))
    io.flush()
  end
end

-- Lancé directement (lua5.4 luaWork/planificateur.lua) : une passe sur workflows/ ; chargé par require (start_all) :
-- le module seulement
if ... ~= "planificateur" then
  local verbeux = (arg[1] == "--verbose") or (not systeme.windows and os.execute("[ -t 1 ]") == true)
  M.passe("workflows", nil, verbeux)
end
return M
