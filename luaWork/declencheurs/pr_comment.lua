-- every_pr_comment : un nouveau commentaire sur une pull request GitHub (cdc.md EF14) ; every_open_pr_comment
-- (open_pr_comment.lua) : le même, sur une PR encore ouverte seulement.
--   every_pr_comment "proprietaire/depot"                      toutes les PR du dépôt
--   every_pr_comment { "proprietaire/depot", pr = 263 }        une PR
--   every_pr_comment { "o/depot", author = "alice", contains = "@agent" } filtres (author : un nom ou une liste)
--   every_open_pr_comment { "o/depot", head = "agent/*" }                 PR ouvertes dont la branche suit le motif
-- Compte : un commentaire de la conversation d'une PR (pas les commentaires de ligne d'une revue de code), sauf ceux
-- postés par comment_pr (marque <!-- luawork -->) : une revue postée par le workflow ne le relance pas.
-- contains : texte cherché dans le commentaire, majuscules indifférentes ; head : motif de la branche de la PR
-- (* et ?). Un commentaire écarté par head ou par l'état de la PR ne lance rien et n'est pas relu.
-- Entrée du workflow : { pr = numéro, url, author, body, id, created_at, head, base, state, title } : head et base,
-- les branches de la PR ; state : OPEN, CLOSED ou MERGED ; title : son titre (gh pr view, au moment de la
-- vérification).
-- Un par exécution, le plus ancien d'abord. Première activation : les commentaires existants sont la référence.
-- Curseur : { id = plus grand identifiant de commentaire traité ou écarté, since = date à partir de laquelle relire }.
-- Avec gh (GitHub CLI, GH dans .env), connecté à un compte qui voit le dépôt.
-- every_issue_comment (issue_comment.lua) : le même, sur les issues (fabrique(nom, false, true)).
local json = require("json")
local depot = require("depot")

local MARQUE = require("commentaire").MARQUE
local MAX_SORTIE = 20 * 1024 * 1024

local function horodatage(t) return os.date("!%Y-%m-%dT%H:%M:%SZ", t) end

-- Motif de branche ("agent/*" : * et ?) → motif Lua
local function motif(glob)
  return "^" .. glob:gsub("[%^%$%(%)%%%.%[%]%+%-]", "%%%0"):gsub("%*", ".*"):gsub("%?", ".") .. "$"
end

-- Commentaires lus par l'API GitHub (une ligne JSON chacun) ; error(raison, 0) si gh échoue
local function lire_commentaires(chemin)
  local sortie, err = depot.gh({ "api", "--paginate", chemin, "--jq",
    ".[] | {id, author: .user.login, body, url: .html_url, created_at}" }, nil, MAX_SORTIE)
  if not sortie then error("GitHub injoignable : " .. tostring(err), 0) end
  local liste = {}
  for ligne in sortie:gmatch("[^\n]+") do
    local bon, c = pcall(json.decode, ligne)
    if bon and type(c) == "table" and math.tointeger(c.id) then
      c.id = math.tointeger(c.id)
      liste[#liste + 1] = c
    end
  end
  return liste
end

-- Le déclencheur nom ; ouvertes : seulement les PR ouvertes ; issues : commentaires d'issues (et non de PR)
local function fabrique(nom, ouvertes, issues)
  local cle_num = issues and "issue" or "pr"
  local M = { options = { "depot", author = true, contains = true }, essais = 3,
              conseil = "Pour le faire traiter de nouveau : poster un nouveau commentaire." }
  M.options[cle_num] = true
  if issues then M.options.label = true else M.options.head = true end

  function M.lire(o)
    local depot_nom = type(o[1]) == "string" and o[1]:match("^%s*([%w._-]+/[%w._-]+)%s*$")
    if not depot_nom then error(('dépôt invalide : %s "propriétaire/dépôt"'):format(nom), 0) end
    local r = { depot = depot_nom, ouvertes = ouvertes }
    if o[cle_num] ~= nil then
      r.pr = math.tointeger(tonumber(o[cle_num]))
      if not r.pr or r.pr < 1 then
        error(issues and "issue : un numéro d'issue est attendu, ex. 42"
          or "pr : un numéro de pull request est attendu, ex. 263", 0)
      end
    end
    if o.label ~= nil then
      local liste = type(o.label) == "table" and o.label or { o.label }
      r.labels = {}
      for _, l in ipairs(liste) do
        if type(l) ~= "string" or not l:find("%S") then error('label : un nom de label, ex. "agent"', 0) end
        r.labels[l:lower()] = true
      end
      if next(r.labels) == nil then error('label : un nom de label, ex. "agent"', 0) end
    end
    if o.author ~= nil then
      local liste = type(o.author) == "table" and o.author or { o.author }
      r.auteurs = {}
      for _, a in ipairs(liste) do
        if type(a) ~= "string" or not a:find("%S") then error('author : un nom de compte GitHub, ex. "alice"', 0) end
        r.auteurs[a:lower()] = true
      end
      if next(r.auteurs) == nil then error('author : un nom de compte GitHub, ex. "alice"', 0) end
    end
    if o.contains ~= nil then
      if type(o.contains) ~= "string" or not o.contains:find("%S") then error('contains : un texte, ex. "@agent"', 0) end
      r.contient = o.contains:lower()
    end
    if o.head ~= nil then
      if type(o.head) ~= "string" or not o.head:find("%S") then error('head : un motif de branche, ex. "agent/*"', 0) end
      r.head, r.motif_head = o.head, motif(o.head)
    end
    local labels = {}
    for l in pairs(r.labels or {}) do labels[#labels + 1] = l end
    table.sort(labels)
    r.texte = nom .. " " .. depot_nom .. (r.pr and (" #" .. r.pr) or "") .. (r.head and (" " .. r.head) or "")
      .. (#labels > 0 and (" label=" .. table.concat(labels, ",")) or "")
    local auteurs = {}
    for a in pairs(r.auteurs or {}) do auteurs[#auteurs + 1] = a end
    table.sort(auteurs)
    r.source = r.texte .. (#auteurs > 0 and (" author=" .. table.concat(auteurs, ",")) or "")
      .. (r.contient and (" contains=" .. r.contient) or "")
    return r
  end

  function M.verifier(r, c)
    local maintenant = os.time()
    if c == nil then
      -- première activation : le dernier commentaire existant sert de référence
      local plus_grand = 0
      if r.pr then
        for _, x in ipairs(lire_commentaires(("repos/%s/issues/%d/comments?per_page=100"):format(r.depot, r.pr))) do
          plus_grand = math.max(plus_grand, x.id)
        end
      else
        local sortie, err = depot.gh({ "api", ("repos/%s/issues/comments?per_page=1&sort=created&direction=desc")
          :format(r.depot), "--jq", ".[0].id // 0" })
        if not sortie then error("GitHub injoignable : " .. tostring(err), 0) end
        plus_grand = math.tointeger(tonumber(sortie:match("%d+"))) or 0
      end
      return { evenements = {}, curseur = { id = plus_grand, since = horodatage(maintenant - 3600) } }
    end

    -- depuis since (une heure de marge pour les horloges) ; seuls comptent les identifiants plus grands que le curseur
    local since = c.since or horodatage(maintenant - 86400)
    local chemin = r.pr and ("repos/%s/issues/%d/comments?per_page=100&since=%s"):format(r.depot, r.pr, since)
      or ("repos/%s/issues/comments?per_page=100&sort=created&direction=asc&since=%s"):format(r.depot, since)
    local candidats = {}
    for _, x in ipairs(lire_commentaires(chemin)) do
      local pr = tonumber(tostring(x.url or ""):match(issues and "/issues/(%d+)#" or "/pull/(%d+)#"))
      local corps = type(x.body) == "string" and x.body or ""
      if x.id > (c.id or 0) and pr and (not r.pr or pr == r.pr)
          and not corps:find(MARQUE, 1, true)
          and (not r.auteurs or r.auteurs[tostring(x.author):lower()])
          and (not r.contient or corps:lower():find(r.contient, 1, true)) then
        local court = corps:gsub("%s+", " "):sub(1, 60)
        candidats[#candidats + 1] = { cle = "c:" .. x.id, avance = x.id,
          libelle = ("#%d @%s : %s"):format(pr, tostring(x.author), court),
          entree = { [cle_num] = pr, url = x.url, author = x.author, body = corps, id = x.id, created_at = x.created_at } }
      end
    end
    table.sort(candidats, function(a, b) return a.avance < b.avance end)

    -- la PR (ou l'issue) de chaque commentaire : état, titre, branches ou labels (une lecture par PR ou issue) ;
    -- filtres head, label et PR ouvertes
    local prs, evenements, ecarte, plus_ancien = {}, {}, c.id or 0, nil
    for _, ev in ipairs(candidats) do
      local n = ev.entree[cle_num]
      if not prs[n] then
        local sortie, err = depot.gh(issues and { "issue", "view", tostring(n), "--repo", r.depot, "--json",
                                                  "state,title,labels,author" }
          or { "pr", "view", tostring(n), "--repo", r.depot, "--json", "headRefName,baseRefName,state,title" })
        if not sortie then error("GitHub injoignable : " .. tostring(err), 0) end
        local bon, v = pcall(json.decode, sortie)
        if not (bon and type(v) == "table" and type(v.state) == "string") then
          error(("%s #%d : réponse illisible de gh %s view : %s"):format(issues and "issue" or "PR", n,
            issues and "issue" or "pr", sortie:sub(1, 200)), 0)
        end
        prs[n] = v
      end
      local p = prs[n]
      ev.entree.state, ev.entree.title = p.state, p.title
      local garde
      if issues then
        local noms = json.array()
        for _, l in ipairs(type(p.labels) == "table" and p.labels or {}) do
          if type(l) == "table" and type(l.name) == "string" then noms[#noms + 1] = l.name end
        end
        ev.entree.labels = noms
        ev.entree.issue_author = type(p.author) == "table" and p.author.login or nil
        garde = not r.labels
        for _, l in ipairs(noms) do if r.labels and r.labels[l:lower()] then garde = true end end
      else
        ev.entree.head, ev.entree.base = p.headRefName, p.baseRefName
        garde = (not r.ouvertes or p.state == "OPEN")
          and (not r.motif_head or tostring(p.headRefName or ""):find(r.motif_head) ~= nil)
      end
      if garde then
        evenements[#evenements + 1] = ev
        if not plus_ancien or tostring(ev.entree.created_at) < plus_ancien then
          plus_ancien = tostring(ev.entree.created_at)
        end
      elseif #evenements == 0 then
        ecarte = math.max(ecarte, ev.avance)   -- écarté avant tout commentaire retenu : le curseur le passe
      end
    end
    -- prochaine lecture : depuis le plus ancien commentaire en attente, sinon depuis maintenant (moins la marge)
    local prochain = plus_ancien or horodatage(maintenant - 3600)
    if prochain > since or plus_ancien then since = prochain end
    return { evenements = evenements, curseur = { id = ecarte, since = since } }
  end

  function M.avancer(c, id)
    return { id = math.max(c and c.id or 0, id), since = c and c.since }
  end

  return M
end

local M = fabrique("every_pr_comment", false)
M.fabrique = fabrique
return M
