-- Ouvre ou met à jour la pull request de la branche courante, titre et description écrits par l'IA (cdc EF18) :
--   pull_request_ai { base = "beta" }
--   pull_request_ai { base = "beta", head = "agent/x", draft = false, context = "pr.md", model = "…", dir = "…" }
-- base : branche cible (défaut : le from de new_branch) ; head : branche à fusionner (défaut : celle de new_branch,
-- sinon la branche courante). L'IA lit les commits de head absents de base, et le résumé des fichiers touchés.
-- Contexte : context/_pr.md (commun à tous les workflows, créé avec des consignes par défaut s'il manque), suivi de
-- context/<workflow>.pr.md s'il existe (context = "x.md" : un autre fichier à la place ; false : aucun). Une PR déjà ouverte pour head est réutilisée : titre et description réécrits pour couvrir
-- toute la branche. Nouvelle PR : en brouillon (draft = false : prête à relire). Avec gh (GitHub CLI, GH dans .env).
-- about = "texte" : le but de la branche (ex. l'issue traitée), donné à l'IA avec les commits ; footer = "Issue #42" :
-- ajouté tel quel à la fin de la description.
-- data : { url, title, created = vrai si la PR vient d'être ouverte }.
local systeme = require("systeme")
local json = require("json")
local env = require("env")
local ia = require("ia")
local depot = require("depot")
local travail = require("travail")

local MAX_COMMITS = 30000   -- caractères de la liste des commits envoyés à l'IA

local DEFAUT = [[
<!--
Consignes du titre et de la description des pull requests écrits par pull_request_ai pour tous les workflows
du dossier (context/<workflow>.pr.md, s'il existe, les complète) : modifiez-les à votre goût. Les commentaires comme celui-ci ne sont pas envoyés ; context = false : aucune consigne.
-->
- Titre : court (moins de 70 caractères), en français, qui résume l'ensemble des changements.
- Description en Markdown, en français, avec ces sections :
  - `## Résumé` : le but de la branche en deux ou trois phrases ;
  - `## Changements` : un point par commit, ce qu'il corrige ou ajoute, et pourquoi ;
  - `## Comment tester` : les vérifications à faire avant de fusionner.
- Factuel : rien qui ne soit dans les commits. Pas de signature ni de mention d'outil.
]]

local gh = depot.gh

local function couper(texte, max)
  if #texte <= max then return texte end
  return texte:sub(1, max) .. ("\n[… %d caractères coupés …]"):format(#texte - max)
end

-- Réponse de l'IA : première ligne = titre, le reste = description
local function lire(texte)
  texte = texte:gsub("\r\n", "\n"):match("^%s*(.-)%s*$")
  texte = texte:match("^```[%w]*\n(.-)\n```$") or texte
  local titre, reste = texte:match("^([^\n]*)\n?(.*)$")
  titre = titre:gsub("^#+%s*", ""):gsub("^%*%*(.-)%*%*$", "%1"):gsub("^[Tt]itre%s*:%s*", ""):match("^%s*(.-)%s*$")
  reste = reste:gsub("^%s*[Dd]escription%s*:%s*\n", ""):match("^%s*(.-)%s*$")
  return titre, reste
end

local etape = tool("pull_request_ai", function(input, o)
  o = type(o) == "table" and o or {}
  local dir = travail.chemin(o.dir) or travail.dossier
  if type(dir) ~= "string" then return fail("dossier du dépôt (dir) manquant") end
  if not depot.ok({ "rev-parse", "--show-toplevel" }, dir) then return fail("pas un dépôt git : " .. dir) end
  local base = o.base or travail.base
  local tete = o.head or travail.branche or depot.branche(dir)
  if type(base) ~= "string" or base == "" then return fail("branche cible (base) manquante") end
  if type(tete) ~= "string" or tete == "" then return fail("branche à fusionner (head) manquante") end
  local modele, err = ia.verifier(o.model)
  if not modele then return fail(err) end

  local _
  _, err = depot.ok({ "fetch", "--quiet", "origin", base }, dir)
  if err then return fail(err) end
  local plage = "origin/" .. base .. "..origin/" .. tete
  if not depot.ok({ "rev-parse", "--verify", "--quiet", "refs/remotes/origin/" .. tete }, dir) then
    return fail("branche " .. tete .. " absente d'origin : la pousser d'abord (push)")
  end
  local commits = depot.ok({ "log", "--no-color", "--format=- %h %s%n%w(0,2,2)%b", plage }, dir,
    { max_sortie = 4 * MAX_COMMITS })
  if not commits or commits:match("^%s*$") then
    return fail(("aucun commit de %s absent de %s : rien à proposer"):format(tete, base))
  end
  local stat = depot.ok({ "diff", "--no-color", "--stat", "origin/" .. base .. "...origin/" .. tete }, dir) or ""

  local ctx, chemin_ctx = ia.contexte_outil(o.context, "pr", DEFAUT)
  if chemin_ctx and ctx then print("  contexte : " .. chemin_ctx) end
  local consigne = "Tu écris le titre et la description d'une pull request GitHub, d'après ses commits. Réponds "
    .. "uniquement ainsi : le titre sur la première ligne, une ligne vide, puis la description ; sans bloc de code "
    .. "ni commentaire."
  if ctx then consigne = consigne .. "\n\n" .. ctx end
  local texte, usage = ia.appeler({
    { role = "system", content = consigne },
    { role = "user", content = ("Branche %s, à fusionner dans %s.\n\nCommits :\n%s\n\nFichiers touchés :\n%s")
      :format(tete, base, couper(commits, MAX_COMMITS), couper(stat, 5000))
      .. (type(o.about) == "string" and ("\n\nBut de la branche :\n" .. couper(o.about, 5000)) or "") },
  }, modele)
  if not texte then return fail(usage) end
  local titre, corps = lire(texte)
  if titre == "" then return fail("réponse de l'IA sans titre :\n" .. texte:sub(1, 300)) end

  local liste
  liste, err = gh({ "pr", "list", "--head", tete, "--base", base, "--state", "open", "--json", "number,url",
                    "--limit", "1" }, dir)
  if not liste then return fail(err) end
  local bon, existantes = pcall(json.decode, liste)
  local existante = bon and type(existantes) == "table" and existantes[1] or nil

  if type(o.footer) == "string" and o.footer:find("%S") then corps = corps .. "\n\n" .. o.footer end
  -- marque invisible : every_new_pr ne compte pas les PR des workflows (pas de revue automatique en boucle)
  local fichier = systeme.fichier_temp(depot.signature() .. "\n\n" .. corps .. "\n\n" .. require("commentaire").MARQUE .. "\n")
  local sortie
  if existante then
    sortie, err = gh({ "pr", "edit", tostring(existante.number), "--title", titre, "--body-file", fichier }, dir)
  else
    local args = { "pr", "create", "--title", titre, "--body-file", fichier, "--base", base, "--head", tete }
    if o.draft ~= false then args[#args + 1] = "--draft" end
    sortie, err = gh(args, dir)
  end
  os.remove(fichier)
  if not sortie then return fail(err) end
  local adresse = existante and existante.url
  if not adresse then for url in sortie:gmatch("https://%S+/pull/%d+") do adresse = url end end
  if not adresse then                -- gh n'a pas affiché l'adresse : la PR ouverte de la branche
    local l = gh({ "pr", "list", "--head", tete, "--base", base, "--state", "open", "--json", "url", "--limit", "1" }, dir)
    local b, v = pcall(json.decode, l or "")
    adresse = b and type(v) == "table" and type(v[1]) == "table" and v[1].url or nil
  end
  if type(adresse) ~= "string" or adresse == "" then   -- jamais url = nil : le workflow s'en sert pour ses messages
    return fail("PR " .. (existante and "mise à jour" or "ouverte") .. " (" .. tete .. " → " .. base
      .. "), mais gh ne donne pas son adresse ; relancer le workflow la retrouve")
  end
  print(("  %s : %s"):format(existante and "PR mise à jour" or "PR ouverte", tostring(adresse)))
  return ok({ url = adresse, title = titre, created = not existante })
end)

-- La branche cible et la branche à fusionner sont fixées avant l'étape (argument écrit en JSON, mêmes id en reprise)
return function(argument)
  local o = {}
  if type(argument) == "table" then for k, v in pairs(argument) do o[k] = v end end
  o.base = o.base or travail.base
  o.head = o.head or travail.branche
  local m = etape(o)
  if m.status == "ok" then travail.pr = m.data.url end   -- la PR de comment_pr, aussi en reprise
  return m
end
