-- Lance une commande git et récupère sa sortie dans data (cdc EF15). Version spécialisée de run :
--   git { "fetch", "origin", dir = depot }
--   git { "worktree", "add", "-b", branche, dossier, "origin/beta", dir = depot }
--   git { "commit", "-am", message, dir = dossier }
--   git { "push", "-u", "origin", branche, dir = dossier }
--   git "status --short"                       (texte : découpé aux espaces, sans guillemets)
-- Chaque argument est protégé (espaces, guillemets…). dir : dépôt (le workdir par défaut, sinon le dossier courant) ;
-- ok_codes : comme run.
-- Commits signés GIT_AUTEUR (.env ; défaut « luaWork agent <agent@luawork.invalid> »), sans changer la configuration.
-- Garde-fous du push : branche explicite, qui correspond à GIT_PUSH_BRANCHES (motifs séparés par des virgules,
-- défaut agent/*) ; ni force, ni suppression, ni source:cible, ni --all, --mirror, --tags, --prune.
local systeme = require("systeme")
local depot = require("depot")
local travail = require("travail")

local LIGNES_ERREUR = 10

local etape = tool("git", function(input, argument)
  local opt, args = {}, {}
  if type(argument) == "string" then
    for a in argument:gmatch("%S+") do args[#args + 1] = a end
  elseif type(argument) == "table" then
    opt = argument
    for _, a in ipairs(argument.args or {}) do args[#args + 1] = tostring(a) end
  end
  if #args == 0 then return fail("commande git manquante") end
  if args[1]:find("^%-") then return fail("options globales de git non acceptées (" .. args[1] .. ") : utiliser dir") end
  if args[1] == "push" then
    local refus = depot.verifier_push(args)
    if refus then return fail(refus) end
  end
  local dir = travail.chemin(opt.dir) or travail.dossier
  if dir ~= nil then
    local d = type(dir) == "string" and systeme.info(dir)
    if not d or d.type ~= "dossier" then return fail("dossier absent : " .. tostring(dir)) end
  end

  local sortie, code, fin, coupee = depot.git(args, dir)
  if coupee then return fail("git " .. args[1] .. " : sortie trop longue (plus de " .. depot.MAX_SORTIE .. " octets)") end

  local codes = opt.ok_codes or { 0 }
  if type(codes) ~= "table" then codes = { codes } end
  if fin == "exit" then
    for _, c in ipairs(codes) do if c == code then return ok(sortie) end end
  end
  if args[1] == "commit" and (sortie:find("nothing to commit", 1, true) or sortie:find("rien à valider", 1, true)) then
    return fail("rien à valider : aucun fichier modifié")
  end
  local lignes = {}
  for l in sortie:gmatch("[^\n]+") do lignes[#lignes + 1] = l end
  return fail("git " .. args[1] .. " : code de sortie " .. tostring(code) .. " :\n"
    .. table.concat(lignes, "\n", math.max(1, #lignes - LIGNES_ERREUR + 1)))
end)

-- { "push", "origin", b, dir = … } devient { args = { "push", "origin", b }, dir = … } (argument écrit en JSON)
return function(argument)
  if type(argument) == "table" and argument[1] ~= nil then
    local copie = { args = {} }
    for k, v in pairs(argument) do
      if math.type(k) == "integer" then copie.args[k] = v else copie[k] = v end
    end
    argument = copie
  end
  return etape(argument)
end
