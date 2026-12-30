-- every_new_pr : une nouvelle pull request GitHub, par exemple pour une revue de code automatique (cdc.md EF14).
--   every_new_pr "proprietaire/depot"                        toute nouvelle PR prête à relire
--   every_new_pr { "o/depot", base = "beta", author = "alice" }         vers beta, ouvertes par alice
--   every_new_pr { "o/depot", head = "feature/*", label = "revue" }     filtres (author, label : un nom ou une liste)
--   every_new_pr { "o/depot", draft = true }                            les brouillons aussi, dès leur ouverture
-- Compte : une PR ouverte, créée après la première activation. Un brouillon attend d'être marqué prêt à relire
-- (« Ready for review ») : il compte à ce moment-là (sauf draft = true : aussitôt). Les PR ouvertes par les
-- workflows (pull_request_ai : marque <!-- luawork --> dans la description) ne comptent pas : l'agent ne relit pas
-- ses propres PR en boucle. base, head : motifs de branche (* et ?) ; contains : texte cherché dans le titre ou la
-- description, majuscules indifférentes ; label : la PR porte au moins un de ces labels.
-- Entrée du workflow : { pr = numéro, url, author, title, body, base, head, labels = { noms }, draft, created_at }.
-- Une par exécution, la plus ancienne d'abord. Première activation : les PR existantes sont la référence.
-- Lit les 100 dernières PR ouvertes à chaque vérification. Curseur : { number = plus grand numéro vu,
-- drafts = { PR retenues pas encore traitées : brouillons, et PR prêtes en attente de leur exécution } }. Avec gh (GitHub CLI, GH dans .env).
-- Pour relire la PR dans un workdir cloné : checkout_pr(pr), puis agent { …, diff = "origin/" .. pr.base }.
-- Une PR précise, à la main : lua5.4 workflows/revue.lua 265 (son numéro ou son adresse en argument du script) :
-- relue aussitôt, sans filtre, sans toucher au curseur.
local json = require("json")
local depot = require("depot")

local MARQUE = require("commentaire").MARQUE
local MAX_SORTIE = 20 * 1024 * 1024

local M = { options = { "depot", author = true, contains = true, label = true, base = true, head = true, draft = true },
            essais = 3, conseil = "Pour la faire traiter de nouveau : la relancer à la main avec son numéro." }

local function noms(v, option, exemple)
  local liste = type(v) == "table" and v or { v }
  local r = {}
  for _, a in ipairs(liste) do
    if type(a) ~= "string" or not a:find("%S") then error(option .. " : " .. exemple, 0) end
    r[a:lower()] = true
  end
  if next(r) == nil then error(option .. " : " .. exemple, 0) end
  return r
end

local function liste_triee(t)
  local l = {}
  for k in pairs(t or {}) do l[#l + 1] = k end
  table.sort(l)
  return table.concat(l, ",")
end

-- Motif de branche ("feature/*" : * et ?) → motif Lua
local function motif(glob)
  return "^" .. glob:gsub("[%^%$%(%)%%%.%[%]%+%-]", "%%%0"):gsub("%*", ".*"):gsub("%?", ".") .. "$"
end

function M.lire(o)
  local depot_nom = type(o[1]) == "string" and o[1]:match("^%s*([%w._-]+/[%w._-]+)%s*$")
  if not depot_nom then error('dépôt invalide : every_new_pr "propriétaire/dépôt"', 0) end
  local r = { depot = depot_nom }
  if o.author ~= nil then r.auteurs = noms(o.author, "author", 'un nom de compte GitHub, ex. "alice"') end
  if o.label ~= nil then r.labels = noms(o.label, "label", 'un nom de label, ex. "revue"') end
  if o.contains ~= nil then
    if type(o.contains) ~= "string" or not o.contains:find("%S") then error('contains : un texte, ex. "@revue"', 0) end
    r.contient = o.contains:lower()
  end
  for _, nom in ipairs({ "base", "head" }) do
    if o[nom] ~= nil then
      if type(o[nom]) ~= "string" or not o[nom]:find("%S") then
        error(nom .. ' : un motif de branche, ex. "beta" ou "feature/*"', 0)
      end
      r[nom], r["motif_" .. nom] = o[nom], motif(o[nom])
    end
  end
  if o.draft ~= nil and type(o.draft) ~= "boolean" then error("draft : true ou false", 0) end
  r.brouillons = o.draft == true
  r.texte = "every_new_pr " .. depot_nom .. (r.base and (" base=" .. r.base) or "") .. (r.head and (" head=" .. r.head) or "")
    .. (r.labels and (" label=" .. liste_triee(r.labels)) or "")
  r.source = r.texte .. (r.auteurs and (" author=" .. liste_triee(r.auteurs)) or "")
    .. (r.contient and (" contains=" .. r.contient) or "") .. (r.brouillons and " draft" or "")
  return r
end

-- Vrai si la PR passe les filtres (hors brouillon)
local function retenue(r, x)
  local corps = type(x.body) == "string" and x.body or ""
  local titre = type(x.title) == "string" and x.title or ""
  if corps:find(MARQUE, 1, true) then return false end
  if r.auteurs and not r.auteurs[tostring(x.author):lower()] then return false end
  if r.motif_base and not tostring(x.base or ""):find(r.motif_base) then return false end
  if r.motif_head and not tostring(x.head or ""):find(r.motif_head) then return false end
  if r.contient and not (titre .. "\n" .. corps):lower():find(r.contient, 1, true) then return false end
  if r.labels then
    local a = false
    for _, l in ipairs(type(x.labels) == "table" and x.labels or {}) do
      if r.labels[tostring(l):lower()] then a = true end
    end
    if not a then return false end
  end
  return true
end

local JQ = "{number, author: .user.login, title, body, url: .html_url, draft, state, base: .base.ref, head: .head.ref, "
  .. "labels: [.labels[].name], created_at}"

local function entree(x)
  return { pr = x.number, url = x.url, author = x.author, title = type(x.title) == "string" and x.title or "",
           body = type(x.body) == "string" and x.body or "", base = x.base, head = x.head,
           labels = type(x.labels) == "table" and x.labels or json.array(), draft = x.draft == true,
           created_at = x.created_at }
end

-- PR imposée en argument du script (lua5.4 workflows/revue.lua --force 265) : relue aussitôt, sans filtre ni
-- curseur (une PR plus ancienne que la référence, ou à relire de nouveau). Son entrée, ou error(message, 0).
function M.manuel(r, argument)
  local n = math.tointeger(tonumber(tostring(argument):match("^#?(%d+)$") or tostring(argument):match("/pull/(%d+)")))
  if not n then error("PR attendue en argument : son numéro (ex. 265) ou son adresse", 0) end
  local sortie, err = depot.gh({ "api", ("repos/%s/pulls/%d"):format(r.depot, n), "--jq", JQ })
  if not sortie then error(("PR #%d introuvable : %s"):format(n, tostring(err)), 0) end
  local bon, x = pcall(json.decode, sortie)
  if not bon or type(x) ~= "table" or not math.tointeger(x.number) then error(("PR #%d illisible"):format(n), 0) end
  x.number = math.tointeger(x.number)
  if x.state ~= "open" then error(("PR #%d fermée"):format(n), 0) end
  return entree(x)
end

function M.verifier(r, c)
  if c == nil then
    -- première activation : le plus grand numéro existant (issues et PR partagent la numérotation) sert de référence
    local sortie, err = depot.gh({ "api", ("repos/%s/issues?state=all&sort=created&direction=desc&per_page=1")
      :format(r.depot), "--jq", ".[0].number // 0" })
    if not sortie then error("GitHub injoignable : " .. tostring(err), 0) end
    return { evenements = {}, curseur = { number = math.tointeger(tonumber(sortie:match("%d+"))) or 0 } }
  end
  local sortie, err = depot.gh({ "api", ("repos/%s/pulls?state=open&sort=created&direction=desc&per_page=100")
    :format(r.depot), "--jq", ".[] | " .. JQ }, nil, MAX_SORTIE)
  if not sortie then error("GitHub injoignable : " .. tostring(err), 0) end
  local attente = {}
  for _, n in ipairs(type(c.drafts) == "table" and c.drafts or {}) do attente[math.tointeger(n) or -1] = true end
  local vu = c.number or 0
  local prs = {}
  for ligne in sortie:gmatch("[^\n]+") do
    local bon, x = pcall(json.decode, ligne)
    local n = bon and type(x) == "table" and math.tointeger(x.number)
    if n and (n > vu or attente[n]) then
      x.number = n
      prs[#prs + 1] = x
    end
  end
  table.sort(prs, function(a, b) return a.number < b.number end)

  -- PR retenues : brouillons (en attente d'être prêts) et PR à traiter (événements)
  local brouillons, evenements = {}, {}
  local plus_grand = vu
  for _, x in ipairs(prs) do
    plus_grand = math.max(plus_grand, x.number)
    if retenue(r, x) then
      if x.draft == true and not r.brouillons then
        brouillons[#brouillons + 1] = x.number
      else
        local e = entree(x)
        evenements[#evenements + 1] = { cle = "p:" .. x.number, avance = x.number, entree = e,
          libelle = ("#%d @%s : %s"):format(x.number, tostring(x.author), e.title:gsub("%s+", " "):sub(1, 60)) }
      end
    end
  end
  -- Curseur : number passe tout ce qui a été vu ; drafts garde les PR retenues pas encore traitées (brouillons, et
  -- PR prêtes qui attendent leur exécution) : relues à chaque vérification, retirées à leur exécution (avancer) ou
  -- quand elles ne sont plus ouvertes. Une PR écartée par un filtre est passée pour de bon.
  local attendues = {}
  for _, n in ipairs(brouillons) do attendues[#attendues + 1] = n end
  for _, ev in ipairs(evenements) do attendues[#attendues + 1] = ev.avance end
  table.sort(attendues)
  local curseur = { number = plus_grand, drafts = #attendues > 0 and attendues or nil }
  return { evenements = evenements, curseur = curseur }
end

function M.avancer(c, n)
  local drafts = {}
  for _, d in ipairs(type(c) == "table" and type(c.drafts) == "table" and c.drafts or {}) do
    if d ~= n then drafts[#drafts + 1] = d end
  end
  return { number = math.max(c and c.number or 0, n), drafts = #drafts > 0 and drafts or nil }
end

return M
