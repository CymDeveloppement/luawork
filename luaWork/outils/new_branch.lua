-- Prépare une branche de travail dans le workdir cloné (workdir { clone = url }, cdc EF18) :
--   new_branch { "agent/erreurs-php", from = "beta" }
-- git fetch --prune (une branche supprimée sur GitHub l'est aussi ici), puis remise au propre du clone (reset --hard,
-- clean -fd : il appartient au workflow), puis la branche :
--   - absente d'origin : créée depuis origin/<from> ;
--   - sur origin, et tous ses commits déjà dans origin/<from> (ex. PR mergée, branche pas supprimée) : elle repart
--     de origin/<from> (le push sera une avance rapide) : jamais d'une vieille base, source de conflits ;
--   - sur origin avec des commits à elle et une PR ouverte (gh) : reprise là où elle en est ;
--   - sur origin avec des commits à elle et aucune PR ouverte (PR fermée, mergée en squash…) : reprise, et
--     origin/<from> y est fusionnée (merge) ; en conflit : échec, rien n'est poussé (la supprimer sur GitHub) ;
--     gh indisponible : reprise telle quelle, avec un avertissement.
-- Elle devient la branche de commit_ai, push et pull_request_ai (from : la cible par défaut de pull_request_ai).
-- La branche doit pouvoir être poussée (GIT_PUSH_BRANCHES, défaut agent/*) : vérifié dès ici.
-- Refus si le workdir n'est pas un clone réservé au workflow : le dépôt de quelqu'un n'est jamais remis au propre.
-- Des commits locaux de la branche jamais poussés ne sont pas perdus : gardés dans la branche sauvegarde/<nom>-<date>.
-- data : { branch, from, created = vrai si la branche a été créée, commit = son dernier commit,
--          restarted = vrai si elle est repartie de origin/<from>, updated = vrai si origin/<from> y a été fusionnée,
--          saved = branche de sauvegarde (s'il y avait des commits non poussés) }.
local depot = require("depot")
local json = require("json")
local travail = require("travail")

local etape = tool("new_branch", function(input, o)
  if type(o) ~= "table" or type(o.name) ~= "string" or o.name == "" then
    return fail("nom de branche manquant : new_branch { \"agent/…\", from = \"beta\" }")
  end
  if type(o.from) ~= "string" or o.from == "" then return fail("branche de départ (from) manquante") end
  if not travail.dossier or not travail.clone then
    return fail("new_branch demande un workdir cloné, réservé au workflow : workdir { clone = url } "
      .. "(le clone est remis au propre : jamais un dépôt de travail)")
  end
  local permise, refus = depot.branche_permise(o.name)
  if not permise then return fail(refus) end
  if o.name:find("[%s~^:?*%[\\]") or o.name:find("^%-") or o.name:find("%.%.") then
    return fail("nom de branche invalide : " .. o.name)
  end
  local dir = travail.dossier

  local _, err = depot.ok({ "fetch", "--quiet", "--prune", "origin" }, dir)
  if err then return fail(err) end
  if not depot.ok({ "rev-parse", "--verify", "--quiet", "refs/remotes/origin/" .. o.from }, dir) then
    return fail("branche de départ introuvable sur origin : " .. o.from)
  end
  local existe = depot.ok({ "rev-parse", "--verify", "--quiet", "refs/remotes/origin/" .. o.name }, dir) ~= nil
  local depart, repartie, fusionner = "origin/" .. o.from, false, false
  if existe then
    depart = "origin/" .. o.name
    if depot.ok({ "merge-base", "--is-ancestor", "origin/" .. o.name, "origin/" .. o.from }, dir) then
      depart, repartie = "origin/" .. o.from, true          -- rien à elle : déjà tout dans from
    else
      local liste, erreur = depot.gh({ "pr", "list", "--head", o.name, "--state", "open", "--json", "number",
                                       "--limit", "1" }, dir)
      local bon, prs = pcall(json.decode, liste or "")
      if liste and bon and type(prs) == "table" then
        fusionner = #prs == 0
      else
        print(("  ⚠ PR ouverte de %s inconnue (%s) : branche reprise telle quelle"):format(o.name,
          tostring(erreur or "réponse de gh illisible"):gsub("\n.*", "")))
      end
    end
  end
  -- Commits locaux de la branche jamais poussés (ex. un workflow qui ne publie pas) : la remise à zéro les perdrait ;
  -- ils sont gardés dans une branche sauvegarde/<nom>-<date> (jamais poussée).
  local sauvegarde
  if depot.ok({ "rev-parse", "--verify", "--quiet", "refs/heads/" .. o.name }, dir) then
    local seuls = tonumber(depot.ok({ "rev-list", "--count", "refs/heads/" .. o.name, "--not", "--remotes=origin" }, dir))
    if seuls and seuls > 0 then
      sauvegarde = "sauvegarde/" .. o.name .. "-" .. os.date("%Y%m%d-%H%M%S")
      _, err = depot.ok({ "branch", "--quiet", "--force", sauvegarde, "refs/heads/" .. o.name }, dir)
      if err then return fail("commits non poussés sur " .. o.name .. ", sauvegarde impossible : " .. err) end
      print(("  ⚠ %d commit(s) non poussé(s) sur %s : gardés dans la branche %s"):format(seuls, o.name, sauvegarde))
    end
  end
  for _i, commande in ipairs({
    { "reset", "--hard", "--quiet" },
    { "clean", "-fd", "--quiet" },
    { "checkout", "--quiet", "--force", "-B", o.name, depart },
  }) do
    _, err = depot.ok(commande, dir)
    if err then return fail(err) end
  end
  if fusionner then
    _, err = depot.ok({ "merge", "--quiet", "--no-edit", "origin/" .. o.from }, dir)
    if err then
      depot.ok({ "merge", "--abort" }, dir)
      return fail(("%s existe déjà sur origin, sans PR ouverte, avec des commits absents de %s, et en conflit avec "
        .. "origin/%s : la supprimer sur GitHub (ou y fusionner %s à la main), puis relancer\n%s"):format(
        o.name, o.from, o.from, o.from, err))
    end
  end
  local commit = depot.ok({ "rev-parse", "--short", "HEAD" }, dir)
  if repartie then
    print(("  %s : déjà entièrement dans origin/%s, repart de là (%s)"):format(o.name, o.from, commit))
  elseif fusionner then
    print(("  reprise de %s, sans PR ouverte : origin/%s y est fusionnée (%s)"):format(o.name, o.from, commit))
  else
    print(("  %s %s (%s)"):format(existe and "reprise de" or "créée depuis origin/" .. o.from .. " :", o.name, commit))
  end
  return ok({ branch = o.name, from = o.from, created = not existe, commit = commit, restarted = repartie or nil,
              updated = fusionner or nil, saved = sauvegarde })
end)

-- { "agent/x", from = … } devient { name = "agent/x", from = … } (argument écrit en JSON). La branche est retenue
-- avant l'étape : en reprise, l'étape déjà faite est sautée, mais commit_ai, push… savent toujours où travailler.
return function(argument)
  if type(argument) == "table" and argument[1] ~= nil and argument.name == nil then
    local copie = {}
    for k, v in pairs(argument) do copie[k] = v end
    copie.name, copie[1] = argument[1], nil
    argument = copie
  end
  if type(argument) == "table" and type(argument.name) == "string" then
    travail.branche, travail.base = argument.name, argument.from
  end
  return etape(argument)
end
