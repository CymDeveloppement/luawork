-- Commentaire GitHub signé et marqué, commun à comment_pr (outils/comment_pr.lua) et comment_issue
-- (outils/comment_issue.lua) : fabrique("pr") ou fabrique("issue") rend la fonction de l'outil.
-- Chaque commentaire commence par la signature (icône et nom de .env, workflow, by) et porte une marque invisible
-- (<!-- luawork -->) : les déclencheurs every_pr_comment et every_new_issue ne comptent pas ce qu'il a posté.
local systeme = require("systeme")
local json = require("json")
local depot = require("depot")
local travail = require("travail")

local M = {}
M.MAX = 60000   -- GitHub refuse un commentaire de plus de 65 536 caractères
M.MARQUE = "<!-- luawork -->"

-- Le texte d'un argument : une chaîne, ou le message d'un outil (ex. agent : data.answer)
local function texte(v)
  if type(v) == "string" then return v end
  if type(v) == "table" and v.status then
    local d = v.data
    if type(d) == "table" then d = d.answer or d.summary end
    return type(d) == "string" and d or (d ~= nil and json.encode(d) or nil)
  end
end

-- Signature, titre, texte coupé, marque : le corps posté
function M.corps(texte_, titre, by)
  local corps = texte_
  if titre then corps = titre .. "\n\n" .. corps end
  corps = depot.signature(by) .. "\n\n" .. corps
  if #corps > M.MAX then corps = corps:sub(1, M.MAX) .. "\n\n[… commentaire coupé …]" end
  return corps .. "\n\n" .. M.MARQUE .. "\n"
end

-- genre : "pr" (gh pr comment) ou "issue" (gh issue comment)
function M.fabrique(genre)
  local nom = "comment_" .. genre
  local quoi = genre == "pr" and "PR" or "issue"
  local etape = tool(nom, function(input, o)
    if type(o.body) ~= "string" or not o.body:find("%S") then return fail("commentaire vide") end
    local dir = travail.chemin(o.dir) or travail.dossier
    if type(dir) ~= "string" and not o.repo then return fail("dossier du dépôt (dir) ou repo manquant") end
    local cible = o[genre]
    if cible == nil and genre == "pr" and type(o.branch) == "string" then
      local sortie, err = depot.gh({ "pr", "view", o.branch, "--json", "url" }, dir)
      if not sortie then return fail("aucune PR trouvée pour la branche " .. o.branch .. " : " .. err) end
      local bon, v = pcall(json.decode, sortie)
      cible = bon and type(v) == "table" and v.url or nil
    end
    if cible == nil then
      return fail(genre == "pr" and "PR inconnue : pr = numéro ou adresse, ou pull_request_ai avant"
        or "issue inconnue : issue = numéro ou adresse")
    end
    local fichier = systeme.fichier_temp(M.corps(o.body, o.title, o.by))
    local args = { genre, "comment", tostring(cible), "--body-file", fichier }
    if o.repo then args[#args + 1] = "--repo" args[#args + 1] = o.repo end
    local sortie, err = depot.gh(args, type(dir) == "string" and dir or nil)
    os.remove(fichier)
    if not sortie then return fail(err) end
    local adresse = sortie:match("https://%S+")
    print("  commentaire : " .. tostring(adresse or cible))
    local data = { url = adresse }
    data[genre] = cible
    return ok(data)
  end)
  -- Le texte et la cible sont fixés avant l'étape : argument écrit en JSON, mêmes id en reprise
  return function(argument)
    local o = {}
    if type(argument) == "table" and not argument.status then
      for k, v in pairs(argument) do if k ~= 1 then o[k] = v end end
      o.body = texte(argument[1] ~= nil and argument[1] or argument.body)
    else
      o.body = texte(argument ~= nil and argument or previous)
    end
    if genre == "pr" then
      if o.pr == nil then o.pr = travail.pr end
      if o.pr == nil then o.branch = travail.branche end
    end
    return etape(o)
  end, quoi
end

return M
