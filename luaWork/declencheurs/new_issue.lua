-- every_new_issue : une nouvelle issue GitHub (cdc.md EF14).
--   every_new_issue "proprietaire/depot"                    toute nouvelle issue du dépôt
--   every_new_issue { "o/depot", label = "agent" }                     seulement celles qui portent ce label
--   every_new_issue { "o/depot", author = "alice", contains = "@agent" } filtres (author, label : un nom ou une liste)
-- Compte : une issue ouverte (pas une pull request), créée après la première activation ; une issue déjà fermée au
-- moment de la vérification est passée. contains : texte cherché dans le titre ou le corps, majuscules
-- indifférentes ; label : l'issue porte au moins un de ces labels.
-- Entrée du workflow : { issue = numéro, url, author, title, body, labels = { noms }, created_at }.
-- Une par exécution, la plus ancienne d'abord. Première activation : les issues existantes sont la référence.
-- Issue imposée : son numéro ou son adresse en argument du script (voir M.manuel).
-- Lit les 100 dernières issues et PR du dépôt à chaque vérification. Curseur : { number = plus grand numéro traité
-- ou écarté }. Avec gh (GitHub CLI, GH dans .env), connecté à un compte qui voit le dépôt.
local json = require("json")
local depot = require("depot")

local MARQUE = require("commentaire").MARQUE
local MAX_SORTIE = 20 * 1024 * 1024

local M = { options = { "depot", author = true, contains = true, label = true }, essais = 3,
            conseil = "Pour la faire traiter de nouveau : ouvrir une nouvelle issue." }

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

function M.lire(o)
  local depot_nom = type(o[1]) == "string" and o[1]:match("^%s*([%w._-]+/[%w._-]+)%s*$")
  if not depot_nom then error('dépôt invalide : every_new_issue "propriétaire/dépôt"', 0) end
  local r = { depot = depot_nom }
  if o.author ~= nil then r.auteurs = noms(o.author, "author", 'un nom de compte GitHub, ex. "alice"') end
  if o.label ~= nil then r.labels = noms(o.label, "label", 'un nom de label, ex. "agent"') end
  if o.contains ~= nil then
    if type(o.contains) ~= "string" or not o.contains:find("%S") then error('contains : un texte, ex. "@agent"', 0) end
    r.contient = o.contains:lower()
  end
  r.texte = "every_new_issue " .. depot_nom .. (r.labels and (" label=" .. liste_triee(r.labels)) or "")
  r.source = r.texte .. (r.auteurs and (" author=" .. liste_triee(r.auteurs)) or "")
    .. (r.contient and (" contains=" .. r.contient) or "")
  return r
end

function M.verifier(r, c)
  if c == nil then
    -- première activation : le plus grand numéro existant (issues et PR partagent la numérotation) sert de référence
    local sortie, err = depot.gh({ "api", ("repos/%s/issues?state=all&sort=created&direction=desc&per_page=1")
      :format(r.depot), "--jq", ".[0].number // 0" })
    if not sortie then error("GitHub injoignable : " .. tostring(err), 0) end
    return { evenements = {}, curseur = { number = math.tointeger(tonumber(sortie:match("%d+"))) or 0 } }
  end
  local sortie, err = depot.gh({ "api", ("repos/%s/issues?state=all&sort=created&direction=desc&per_page=100")
    :format(r.depot), "--jq", ".[] | select(.pull_request == null) | {number, author: .user.login, title, body, "
    .. "url: .html_url, state, labels: [.labels[].name], created_at}" }, nil, MAX_SORTIE)
  if not sortie then error("GitHub injoignable : " .. tostring(err), 0) end
  local issues = {}
  for ligne in sortie:gmatch("[^\n]+") do
    local bon, x = pcall(json.decode, ligne)
    if bon and type(x) == "table" and math.tointeger(x.number) and math.tointeger(x.number) > (c.number or 0) then
      x.number = math.tointeger(x.number)
      issues[#issues + 1] = x
    end
  end
  table.sort(issues, function(a, b) return a.number < b.number end)

  local evenements, ecarte = {}, c.number or 0
  for _, x in ipairs(issues) do
    local titre = type(x.title) == "string" and x.title or ""
    local corps = type(x.body) == "string" and x.body or ""
    local labels = type(x.labels) == "table" and x.labels or {}
    local a_label = not r.labels
    for _, l in ipairs(labels) do if r.labels and r.labels[tostring(l):lower()] then a_label = true end end
    local garde = x.state == "open" and a_label and not corps:find(MARQUE, 1, true)
      and (not r.auteurs or r.auteurs[tostring(x.author):lower()])
      and (not r.contient or (titre .. "\n" .. corps):lower():find(r.contient, 1, true))
    if garde then
      evenements[#evenements + 1] = { cle = "i:" .. x.number, avance = x.number,
        libelle = ("#%d @%s : %s"):format(x.number, tostring(x.author), titre:gsub("%s+", " "):sub(1, 60)),
        entree = { issue = x.number, url = x.url, author = x.author, title = titre, body = corps, labels = labels,
                   created_at = x.created_at } }
    elseif #evenements == 0 then
      ecarte = math.max(ecarte, x.number)   -- écartée avant toute issue retenue : le curseur la passe
    end
  end
  return { evenements = evenements, curseur = { number = ecarte } }
end

-- Issue imposée en argument du script (lua5.4 workflows/support.lua 42) : traitée aussitôt, sans filtre ni
-- curseur (une issue plus ancienne que la référence, ou à traiter de nouveau). Son entrée, ou error(message, 0).
function M.manuel(r, argument)
  local texte = tostring(argument)
  local n = math.tointeger(tonumber(texte:match("^#?(%d+)$") or texte:match("/issues/(%d+)")))
  if not n then error("issue attendue en argument : son numéro (ex. 42) ou son adresse", 0) end
  local sortie, err = depot.gh({ "api", ("repos/%s/issues/%d"):format(r.depot, n), "--jq", "{number, author: "
    .. ".user.login, title, body, url: .html_url, state, labels: [.labels[].name], created_at, pr: (.pull_request != null)}" })
  if not sortie then error(("issue #%d introuvable : %s"):format(n, tostring(err)), 0) end
  local bon, x = pcall(json.decode, sortie)
  if not bon or type(x) ~= "table" or not math.tointeger(x.number) then error(("issue #%d illisible"):format(n), 0) end
  if x.pr == true then error(("#%d est une pull request, pas une issue"):format(n), 0) end
  if x.state ~= "open" then error(("issue #%d fermée"):format(n), 0) end
  return { issue = n, url = x.url, author = x.author, title = type(x.title) == "string" and x.title or "",
           body = type(x.body) == "string" and x.body or "",
           labels = type(x.labels) == "table" and x.labels or json.array(), created_at = x.created_at }
end

function M.avancer(c, n)
  return { number = math.max(c and c.number or 0, n) }
end

return M
