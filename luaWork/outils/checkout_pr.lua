-- Place le workdir cloné (workdir { clone = url }, cdc EF18) sur le code d'une pull request, pour la relire :
--   checkout_pr(pr)            pr : l'entrée de every_new_pr ({ pr = numéro, base, … }), ou un numéro
--   checkout_pr(263)
-- git fetch de origin et de la PR (pull/<n>/head : marche aussi pour une PR venue d'un fork), puis remise au propre
-- du clone (reset --hard, clean -fd : il appartient au workflow) et HEAD détachée sur le dernier commit de la PR.
-- La PR devient celle de comment_pr ; pour la relire : agent { …, diff = "origin/" .. pr.base }. Rien n'est poussé :
-- pour modifier une PR, passer par new_branch (branche agent/*).
-- Refus si le workdir n'est pas un clone réservé au workflow : le dépôt de quelqu'un n'est jamais remis au propre.
-- data : { pr, commit = dernier commit de la PR, base (si connue), ref = refs/remotes/origin/pr/<n> }.
local depot = require("depot")
local travail = require("travail")

local etape = tool("checkout_pr", function(input, o)
  local n = math.tointeger(tonumber(o.pr))
  if not n or n <= 0 then return fail("numéro de PR manquant : checkout_pr(pr) ou checkout_pr(263)") end
  if not travail.dossier or not travail.clone then
    return fail("checkout_pr demande un workdir cloné, réservé au workflow : workdir { clone = url } "
      .. "(le clone est remis au propre : jamais un dépôt de travail)")
  end
  local dir = travail.dossier
  local ref = "refs/remotes/origin/pr/" .. n
  for _, commande in ipairs({
    { "fetch", "--quiet", "origin" },
    { "fetch", "--quiet", "--force", "origin", ("pull/%d/head:%s"):format(n, ref) },
    { "reset", "--hard", "--quiet" },
    { "clean", "-fd", "--quiet" },
    { "checkout", "--quiet", "--force", "--detach", ref },
  }) do
    local _, err = depot.ok(commande, dir)
    if err then return fail(commande[1] == "fetch" and commande[5] and ("PR #%d introuvable sur origin : %s"):format(n, err) or err) end
  end
  local commit = depot.ok({ "rev-parse", "--short", "HEAD" }, dir)
  print(("  PR #%d (%s)%s"):format(n, tostring(commit), o.base and (", vers " .. o.base) or ""))
  return ok({ pr = n, commit = commit, base = o.base, ref = ref })
end)

-- checkout_pr(entrée de every_new_pr) ou checkout_pr(numéro). La PR est retenue avant l'étape (comment_pr la
-- trouve aussi en reprise, l'étape déjà faite étant sautée).
return function(argument)
  local o = {}
  if type(argument) == "table" then
    o.pr, o.base = argument.pr or argument[1], argument.base
  else
    o.pr = argument
  end
  if type(o.base) ~= "string" then o.base = nil end
  if math.tointeger(tonumber(o.pr)) then
    o.pr = math.tointeger(tonumber(o.pr))
    travail.pr, o.title = o.pr, "#" .. o.pr                 -- title : le libellé de l'étape (« checkout pr : #7 »)
  end
  return etape(o)
end
