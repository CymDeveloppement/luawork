-- Pousse la branche courante du workdir vers origin (cdc EF18), jamais en force :
--   push()                 la branche de new_branch (sinon la branche courante du dépôt)
--   push { dir = "…", branch = "agent/x" }
-- Mêmes garde-fous que git push : la branche doit correspondre à GIT_PUSH_BRANCHES (défaut agent/*).
-- Un push refusé par le serveur (la branche distante a avancé autrement) est une erreur : rien n'est écrasé.
-- data : { branch, remote = "origin", commit }.
local depot = require("depot")
local travail = require("travail")

return tool("push", function(input, o)
  o = type(o) == "table" and o or {}
  local dir = travail.chemin(o.dir) or travail.dossier
  if type(dir) ~= "string" then return fail("dossier du dépôt (dir) manquant") end
  if not depot.ok({ "rev-parse", "--show-toplevel" }, dir) then return fail("pas un dépôt git : " .. dir) end
  local branche = o.branch or depot.branche(dir)
  if type(branche) ~= "string" or branche == "" then return fail("aucune branche courante (HEAD détachée)") end
  if travail.branche and not o.branch and branche ~= travail.branche then
    return fail(("le dépôt est sur %s, et non sur la branche de new_branch (%s)"):format(branche, travail.branche))
  end
  local args = { "push", "--quiet", "--porcelain", "-u", "origin", branche }
  local refus = depot.verifier_push(args)
  if refus then return fail(refus) end
  local _, err = depot.ok(args, dir, { max_sortie = 100000 })
  if err then return fail(err) end
  local commit = depot.ok({ "rev-parse", "--short", "HEAD" }, dir)
  print(("  %s → origin (%s)"):format(branche, commit))
  return ok({ branch = branche, remote = "origin", commit = commit })
end)
