-- Ouvre une pull request GitHub avec gh (GitHub CLI, connecté au compte de l'utilisateur) ; data = son adresse.
--   pull_request { title = "fix: …", body = rapport, base = "beta", head = "agent/fix-…", draft = true, dir = depot }
-- body : texte (Markdown) ; data s'il est absent. Il passe par un fichier temporaire (--body-file), jamais par la
-- ligne de commande. Une PR déjà ouverte pour head n'est pas dupliquée : son adresse est renvoyée.
-- GH dans .env : chemin de gh s'il n'est pas dans le PATH.
local systeme = require("systeme")
local env = require("env")
local travail = require("travail")

return tool("pull_request", function(input, argument)
  if type(argument) ~= "table" then return fail("pull_request { title = …, base = …, head = … } attendu") end
  local titre, base, tete = argument.title, argument.base, argument.head
  if type(titre) ~= "string" or titre == "" then return fail("titre (title) manquant") end
  if type(base) ~= "string" or base == "" then return fail("branche cible (base) manquante") end
  if type(tete) ~= "string" or tete == "" then return fail("branche à fusionner (head) manquante") end
  local corps = argument.body
  if corps == nil then corps = input.data end
  if type(corps) ~= "string" then return fail("corps (body) manquant : texte attendu") end
  local dir = travail.chemin(argument.dir) or travail.dossier
  if dir ~= nil then
    local d = type(dir) == "string" and systeme.info(dir)
    if not d or d.type ~= "dossier" then return fail("dossier absent : " .. tostring(dir)) end
  end

  local fichier = systeme.fichier_temp(corps)
  local a = { systeme.argument(env.get("GH") or "gh"), "pr", "create" }
  for _, v in ipairs({ "--title", titre, "--body-file", fichier, "--base", base, "--head", tete }) do
    a[#a + 1] = systeme.argument(v)
  end
  if argument.draft ~= false then a[#a + 1] = "--draft" end
  local sortie, code = systeme.commande(table.concat(a, " "), { dossier = dir })
  os.remove(fichier)

  local adresse
  for url in sortie:gmatch("https://%S+/pull/%d+") do adresse = url end
  if code == 0 and adresse then return ok(adresse) end
  if adresse and sortie:find("already exists", 1, true) then return ok(adresse) end
  if code == 127 or code == 9009 then      -- commande introuvable (sh ; cmd.exe)
    return fail("gh (GitHub CLI) introuvable : l'installer, ou indiquer son chemin dans GH (.env)")
  end
  if sortie:find("gh auth login", 1, true) or sortie:find("not logged", 1, true) then
    return fail("gh n'est pas connecté : lancer « gh auth login »")
  end
  return fail("gh pr create : code de sortie " .. tostring(code) .. " :\n" .. sortie:gsub("%s+$", ""):sub(-1500))
end)
