-- Valide les modifications du workdir (dépôt git) avec des messages de commit écrits par l'IA (cdc EF18) :
--   commit_ai()                         un commit avec toutes les modifications
--   commit_ai(correctifs)               un commit par changement du compte rendu d'un agent en mode écriture
--   commit_ai { correctifs, context = "commits.md", model = "…", dir = "…", stop = false }
-- Compte rendu : correctifs.data.changes = { { title, description, files } } (outil agent). Chaque changement est
-- validé avec ses fichiers ; deux changements qui touchent un même fichier n'en font qu'un (git ne coupe pas un
-- fichier en deux) ; un fichier modifié qu'aucun changement ne cite part dans un dernier commit, signalé.
-- Message : écrit par l'IA d'après la description et le diff, guidée par context/_commit.md (commun à tous les
-- workflows, créé par défaut s'il manque) puis context/<workflow>.commit.md s'il existe (context = "x.md" : un
-- autre fichier à la place ; false : aucun).
-- Refus (rien n'est validé) : fichier sensible modifié (.env, clé…) ou fichier de plus de 1 Mo.
-- Rien à valider : dans un workflow, le workflow s'arrête là, réussi (stop = false : il continue).
-- data : { commits = { { commit, title, files } }, branch, unlisted = fichiers qu'aucun changement ne citait }.
local systeme = require("systeme")
local json = require("json")
local ia = require("ia")
local depot = require("depot")
local travail = require("travail")

local MAX_FICHIER = 1024 * 1024    -- octets : au-delà, un fichier n'est pas validé (binaire, export, log…)
local MAX_DIFF = 30000             -- caractères du diff envoyés à l'IA (début et fin)
local SENSIBLES = { "^%.env", "%.pem$", "%.key$", "^id_rsa", "^id_ed25519", "^%.htpasswd$", "%.p12$", "%.pfx$" }

local DEFAUT = [[
<!--
Consignes des messages de commit écrits par commit_ai pour tous les workflows du dossier
(context/<workflow>.commit.md, s'il existe, les complète) : modifiez-les à votre goût.
Les commentaires comme celui-ci ne sont pas envoyés ; context = false : aucune consigne.
-->
- Format Conventional Commits : `type(portée): description` (types : fix, feat, refactor, docs, test, chore…).
- En français, à l'impératif présent ; première ligne de moins de 64 caractères.
- Une ligne vide, puis un corps court : le problème, sa cause, ce que change la modification.
- Pas de signature ni de mention d'outil (pas de Co-Authored-By).
]]

local function couper(texte, max)
  if #texte <= max then return texte end
  local moitie = max // 2
  return texte:sub(1, moitie) .. ("\n[… %d caractères coupés …]\n"):format(#texte - max) .. texte:sub(-moitie)
end

-- Message de l'IA : sans bloc de code autour, sans signature ; nil s'il est vide
local function nettoyer(texte)
  texte = texte:gsub("\r\n", "\n"):match("^%s*(.-)%s*$")
  texte = texte:match("^```[%w]*\n(.-)\n```$") or texte
  local lignes = {}
  for l in (texte .. "\n"):gmatch("(.-)\n") do
    if not l:find("^%s*[Cc]o%-[Aa]uthored%-[Bb]y:") and not l:find("^%s*[Ss]igned%-off%-by:") then
      lignes[#lignes + 1] = l
    end
  end
  texte = table.concat(lignes, "\n"):match("^%s*(.-)%s*$")
  return texte ~= "" and texte or nil
end

-- Groupes de fichiers à valider : un par changement (fusionnés s'ils partagent un fichier), puis le reste
-- Un fichier renommé (renommes : nouveau nom → ancien) va avec son ancien nom : un seul commit déplace le fichier.
local function grouper(changes, modifies, renommes)
  local modifie, lie = {}, {}
  for _, f in ipairs(modifies) do modifie[f] = true end
  for nouveau, ancien in pairs(renommes or {}) do lie[nouveau], lie[ancien] = ancien, nouveau end
  local groupes, proprietaire = {}, {}
  for _, c in ipairs(changes or {}) do
    local fichiers, vus = {}, {}
    for _, f in ipairs(type(c.files) == "table" and c.files or {}) do
      f = tostring(f):gsub("^/projet/", ""):gsub("^%./", "")
      for _, g in ipairs({ f, lie[f] }) do
        if modifie[g] and not vus[g] then fichiers[#fichiers + 1], vus[g] = g, true end
      end
    end
    if #fichiers > 0 then
      local cible
      for _, f in ipairs(fichiers) do
        local g = proprietaire[f]
        if g and g ~= cible then
          if not cible then cible = g
          else                                       -- deux groupes liés par ce changement : fusion dans cible
            for _, c2 in ipairs(g.changes) do cible.changes[#cible.changes + 1] = c2 end
            for _, f2 in ipairs(g.files) do cible.files[#cible.files + 1], proprietaire[f2] = f2, cible end
            g.fusionne = true
          end
        end
      end
      if not cible then
        cible = { changes = {}, files = {} }
        groupes[#groupes + 1] = cible
      end
      cible.changes[#cible.changes + 1] = c
      for _, f in ipairs(fichiers) do
        if proprietaire[f] ~= cible then cible.files[#cible.files + 1], proprietaire[f] = f, cible end
      end
    end
  end
  local resultat = {}
  for _, g in ipairs(groupes) do if not g.fusionne then resultat[#resultat + 1] = g end end
  local reste = {}
  for _, f in ipairs(modifies) do if not proprietaire[f] then reste[#reste + 1] = f end end
  if #reste > 0 then resultat[#resultat + 1] = { changes = {}, files = reste, reste = changes ~= nil } end
  return resultat, changes ~= nil and reste or {}
end

local etape = tool("commit_ai", function(input, o)
  o = type(o) == "table" and o or {}
  local dir = travail.chemin(o.dir) or travail.dossier
  if type(dir) ~= "string" then return fail("dossier du dépôt (dir) manquant") end
  if not depot.ok({ "rev-parse", "--show-toplevel" }, dir) then return fail("pas un dépôt git : " .. dir) end
  local _, modifies, err, renommes
  -- Tout indexé le temps de lire l'état : git reconnaît alors les fichiers renommés (même sans git mv), validés
  -- sous leurs deux noms dans un même commit ; puis l'index est vidé (rien n'est validé avant les groupes)
  _, err = depot.ok({ "add", "-A" }, dir)
  if not err then modifies, err, renommes = depot.modifies(dir) end
  depot.git({ "reset", "--quiet" }, dir)
  if not modifies then return fail(err) end
  if #modifies == 0 then return ok({ commits = json.array(), branch = depot.branche(dir) }) end

  local racine = depot.ok({ "rev-parse", "--show-toplevel" }, dir)
  for _, f in ipairs(modifies) do
    local nom = f:match("([^/]+)$")
    for _, m in ipairs(SENSIBLES) do
      if nom:find(m) and nom ~= ".env.example" then
        return fail("fichier sensible modifié, jamais validé : " .. f .. " (rien n'a été validé)")
      end
    end
    local info = systeme.info(racine .. "/" .. f)
    if info and info.type == "fichier" and info.taille > MAX_FICHIER then
      return fail(("fichier trop gros pour être validé (%d octets) : %s (rien n'a été validé)"):format(info.taille, f))
    end
  end

  local modele, erreur = ia.verifier(o.model)
  if not modele then return fail(erreur) end
  local ctx, chemin_ctx = ia.contexte_outil(o.context, "commit", DEFAUT)
  if chemin_ctx and ctx then print("  contexte : " .. chemin_ctx) end
  local groupes, non_cites = grouper(o.changes, modifies, renommes)

  depot.git({ "reset", "--quiet" }, racine)   -- index vidé : chaque commit ne contient que ses fichiers
  local commits = json.array()
  for _i, g in ipairs(groupes) do
    local args = { "add", "-A", "--" }
    for _, f in ipairs(g.files) do args[#args + 1] = f end
    _, err = depot.ok(args, racine)
    if err then return fail(err) end
    local diff = depot.git({ "diff", "--cached", "--no-color", "--no-ext-diff" }, racine, { max_sortie = 4 * MAX_DIFF })

    local description = {}
    for _, c in ipairs(g.changes) do
      description[#description + 1] = "- " .. tostring(c.title)
        .. ((type(c.description) == "string" and c.description ~= "") and (" : " .. c.description) or "")
    end
    if #description == 0 then
      description[1] = g.reste and "(modifications qu'aucun changement décrit ne cite)"
        or (type(o.summary) == "string" and o.summary ~= "" and o.summary) or "(pas de description)"
    end
    local consigne = "Tu écris le message d'un commit git, d'après la description des changements et le diff. "
      .. "Réponds uniquement par le message, sans bloc de code ni commentaire."
    if ctx then consigne = consigne .. "\n\n" .. ctx end
    local texte, usage = ia.appeler({
      { role = "system", content = consigne },
      { role = "user", content = "Changements :\n" .. table.concat(description, "\n") .. "\n\nFichiers : "
        .. table.concat(g.files, ", ") .. "\n\nDiff :\n```diff\n" .. couper(diff, MAX_DIFF) .. "\n```" },
    }, modele)
    if not texte then
      depot.git({ "reset", "--quiet" }, racine)
      return fail(usage)
    end
    local message = nettoyer(texte) or (g.changes[1] and g.changes[1].title) or "Modifications"
    local fichier = systeme.fichier_temp(message .. "\n")
    _, err = depot.ok({ "commit", "--quiet", "-F", fichier }, racine)
    os.remove(fichier)
    if err then
      depot.git({ "reset", "--quiet" }, racine)
      return fail(err)
    end
    local titre = message:match("^[^\n]*")
    commits[#commits + 1] = { commit = depot.ok({ "rev-parse", "--short", "HEAD" }, racine), title = titre,
                              files = table.move(g.files, 1, #g.files, 1, json.array()) }
    print(("  ✓ %s  %s (%d fichier%s)"):format(commits[#commits].commit, titre, #g.files, #g.files > 1 and "s" or ""))
  end
  if #non_cites > 0 then
    print("  ⚠ fichiers modifiés qu'aucun changement ne cite (commit à part) : " .. table.concat(non_cites, ", "))
  end
  return ok({ commits = commits, branch = depot.branche(racine),
              unlisted = table.move(non_cites, 1, #non_cites, 1, json.array()) })
end)

-- commit_ai(message d'agent) ou commit_ai { message, context = … } : le compte rendu (data.changes, data.answer)
-- devient changes et summary (l'argument d'un outil doit pouvoir s'écrire en JSON). Rien à valider dans un
-- workflow : il s'arrête là, réussi (sauf stop = false).
return function(argument)
  local o = {}
  if type(argument) == "table" then
    local rapport = argument.status and argument or argument[1]
    for k, v in pairs(argument) do
      if type(k) == "string" and k ~= "status" and k ~= "data" and k ~= "steps" and k ~= "errorMessage" then o[k] = v end
    end
    if type(rapport) == "table" and type(rapport.data) == "table" then
      if type(rapport.data.changes) == "table" then o.changes = rapport.data.changes end
      if type(rapport.data.answer) == "string" then o.summary = rapport.data.answer end
    end
  end
  local resultat, reponse = etape(o)
  if resultat.status == "ok" and type(resultat.data) == "table" and #(resultat.data.commits or {}) == 0
     and o.stop ~= false and travail.dossier then
    print("  rien à valider : fin du workflow")
    end_workflow()
    os.exit(0, true)
  end
  return resultat, reponse
end
