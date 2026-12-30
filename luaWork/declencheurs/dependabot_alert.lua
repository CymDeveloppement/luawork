-- every_dependabot_alert : une nouvelle alerte de sécurité Dependabot (cdc.md EF14).
--   every_dependabot_alert "o/depot"                                   toute nouvelle alerte ouverte du dépôt
--   every_dependabot_alert { "o/depot", severity = "high" }            gravité minimale : low, medium, high, critical
--   every_dependabot_alert { "o/depot", scope = "runtime", ecosystem = "npm", ignore = { "resources/theme/" } }
-- scope : "runtime" (écarte les outils de développement ; une portée inconnue est gardée) ou "development" ;
-- ecosystem : npm, composer, pip… (un nom ou une liste) ; ignore : début du chemin des fichiers de dépendances à
-- écarter (un texte ou une liste).
-- Un événement par paquet et par fichier : les nouvelles alertes ouvertes d'un même paquet dans un même fichier
-- (souvent plusieurs, qu'une seule montée de version ferme) arrivent ensemble. Les alertes sont à activer dans le
-- dépôt (Settings → Code security → Dependabot alerts) ; gh doit pouvoir les lire (droit repo, ou security_events).
-- Entrée du workflow : { repo, ecosystem, package, manifest, scope, relationship, severity (la plus grave),
--   slug (pour un nom de branche, ex. "node-forge"), url, numbers = { numéros }, patched = { versions corrigées },
--   text (les alertes en texte, pour la consigne d'un agent ou une PR),
--   alerts = { { number, url, severity, ghsa, cve, summary, description, cvss, cwes, references,
--                vulnerable_range, patched, created_at } } }.
-- Une par exécution, la plus ancienne d'abord. Première activation : les alertes existantes sont la référence.
-- Alerte imposée : son numéro ou son adresse en argument du script (son paquet, avec ses autres alertes ouvertes).
-- Curseur : { number = plus grand numéro au-delà duquel tout reste à voir, done = { numéros traités au-delà } } ;
-- un paquet traité ne fait pas attendre les autres, et ceux qui attendent ne sont jamais sautés.
-- Toutes les alertes ouvertes sont lues à chaque vérification (une requête par centaine) : check = "1 h" suffit.
local json = require("json")
local depot = require("depot")

local MAX_SORTIE = 50 * 1024 * 1024
local GRAVITES = { low = 1, medium = 2, moderate = 2, high = 3, critical = 4 }
local NOMS_GRAVITE = { "low", "medium", "high", "critical" }

local M = { options = { "depot", severity = true, scope = true, ecosystem = true, ignore = true }, essais = 3,
            conseil = "Pour le faire traiter de nouveau : lancer le workflow avec le numéro d'une de ses alertes." }

local JQ = "{number, state, url: .html_url, created_at, ecosystem: .dependency.package.ecosystem, "
  .. "package: .dependency.package.name, manifest: .dependency.manifest_path, scope: .dependency.scope, "
  .. "relationship: .dependency.relationship, severity: .security_advisory.severity, "
  .. "ghsa: .security_advisory.ghsa_id, cve: .security_advisory.cve_id, summary: .security_advisory.summary, "
  .. "description: .security_advisory.description, cvss: .security_advisory.cvss.score, "
  .. "cwes: [.security_advisory.cwes[]?.cwe_id], references: [.security_advisory.references[]?.url], "
  .. "vulnerable_range: .security_vulnerability.vulnerable_version_range, "
  .. "patched: .security_vulnerability.first_patched_version.identifier}"

local function textes(v, option, exemple)
  local liste = type(v) == "table" and v or { v }
  local r = {}
  for _, a in ipairs(liste) do
    if type(a) ~= "string" or not a:find("%S") then error(option .. " : " .. exemple, 0) end
    r[#r + 1] = a
  end
  if #r == 0 then error(option .. " : " .. exemple, 0) end
  table.sort(r)
  return r
end

function M.lire(o)
  local depot_nom = type(o[1]) == "string" and o[1]:match("^%s*([%w._-]+/[%w._-]+)%s*$")
  if not depot_nom then error('dépôt invalide : every_dependabot_alert "propriétaire/dépôt"', 0) end
  local r = { depot = depot_nom, gravite = 1 }
  local extra = {}
  if o.severity ~= nil then
    r.gravite = GRAVITES[type(o.severity) == "string" and o.severity:lower() or ""]
    if not r.gravite then error('severity : low, medium, high ou critical', 0) end
    extra[#extra + 1] = "severity=" .. NOMS_GRAVITE[r.gravite]
  end
  if o.scope ~= nil then
    r.portee = type(o.scope) == "string" and o.scope:lower() or nil
    if r.portee ~= "runtime" and r.portee ~= "development" then error('scope : "runtime" ou "development"', 0) end
    extra[#extra + 1] = "scope=" .. r.portee
  end
  if o.ecosystem ~= nil then
    local l = textes(o.ecosystem, "ecosystem", 'un écosystème, ex. "npm" ou "composer"')
    r.ecosystemes = {}
    for i, e in ipairs(l) do l[i] = e:lower(); r.ecosystemes[l[i]] = true end
    extra[#extra + 1] = "ecosystem=" .. table.concat(l, ",")
  end
  if o.ignore ~= nil then
    r.ignores = textes(o.ignore, "ignore", 'un début de chemin, ex. "resources/theme/"')
    extra[#extra + 1] = "ignore=" .. table.concat(r.ignores, ",")
  end
  r.texte = "every_dependabot_alert " .. depot_nom
  r.source = r.texte .. (#extra > 0 and (" " .. table.concat(extra, " ")) or "")
  return r
end

-- Toutes les alertes ouvertes : { [numéro] = alerte }, ou error(message, 0)
local function ouvertes(r)
  local sortie, err = depot.gh({ "api", "--paginate", ("repos/%s/dependabot/alerts?state=open&per_page=100")
    :format(r.depot), "--jq", ".[] | " .. JQ }, nil, MAX_SORTIE)
  if not sortie then
    if tostring(err):find("disabled", 1, true) then
      error("alertes Dependabot désactivées sur " .. r.depot .. " (Settings → Code security)", 0)
    end
    error("GitHub injoignable : " .. tostring(err), 0)
  end
  local alertes = {}
  for ligne in sortie:gmatch("[^\n]+") do
    local bon, x = pcall(json.decode, ligne)
    if bon and type(x) == "table" and math.tointeger(x.number) and x.state == "open" then
      x.number = math.tointeger(x.number)
      alertes[x.number] = x
    end
  end
  return alertes
end

local function retenue(r, x)
  if (GRAVITES[tostring(x.severity):lower()] or 0) < r.gravite then return false end
  local portee = type(x.scope) == "string" and x.scope:lower() or nil
  if r.portee == "runtime" and portee == "development" then return false end
  if r.portee == "development" and portee ~= "development" then return false end
  if r.ecosystemes and not r.ecosystemes[tostring(x.ecosystem):lower()] then return false end
  for _, debut in ipairs(r.ignores or {}) do
    if tostring(x.manifest):sub(1, #debut) == debut then return false end
  end
  return true
end

local function slug(x)
  local nom = tostring(x.package):gsub("^@", ""):gsub("[^%w.]+", "-")
  local dossier = tostring(x.manifest):match("^(.*)/[^/]+$")
  if dossier then nom = nom .. "-" .. (dossier:match("([^/]+)$") or dossier):gsub("[^%w.]+", "-") end
  return (nom:lower():gsub("%-+", "-"):gsub("^%-", ""):gsub("%-$", ""))
end

local function liste(v) return json.array(type(v) == "table" and v or {}) end

local function champ(v, defaut)
  if type(v) == "string" and v:find("%S") then return v end
  if type(v) == "number" then return tostring(v) end
  return defaut
end

-- Les alertes en texte, pour la consigne d'un agent ou la description d'une PR (champs absents : omis). Les
-- descriptions se partagent 12 000 caractères (de 300 à 1 500 chacune) : un paquet à 50 alertes reste lisible.
local function texte(e)
  local n = #e.alerts
  local max = math.max(300, math.min(1500, 12000 // math.max(n, 1)))
  local precisions = {}
  for _, p in ipairs({ champ(e.relationship), champ(e.scope) }) do
    if p ~= "unknown" then precisions[#precisions + 1] = p end
  end
  local l = { ("Paquet %s %s, dans %s%s : %d alerte%s Dependabot, gravité maximale %s."):format(
    champ(e.ecosystem, "?"), champ(e.package, "?"), champ(e.manifest, "?"),
    #precisions > 0 and (" (dépendance " .. table.concat(precisions, ", ") .. ")") or "",
    n, n > 1 and "s" or "", champ(e.severity, "inconnue")) }
  for _, x in ipairs(e.alerts) do
    local ids = {}
    for _, v in ipairs({ champ(x.ghsa), champ(x.cve), (tonumber(x.cvss) or 0) > 0 and ("CVSS " .. champ(x.cvss)) or nil }) do ids[#ids + 1] = v end
    if #x.cwes > 0 then ids[#ids + 1] = table.concat(x.cwes, ", ") end
    l[#l + 1] = ""
    l[#l + 1] = ("- #%d %s%s : %s"):format(x.number, champ(x.severity, "?"),
      #ids > 0 and (" (" .. table.concat(ids, " ; ") .. ")") or "", champ(x.summary, "sans résumé"))
    l[#l + 1] = ("  versions touchées : %s ; corrigée en : %s"):format(champ(x.vulnerable_range, "?"),
      champ(x.patched, "aucune version corrigée"))
    local d = champ(x.description)
    if d then
      d = d:gsub("%s+", " ")
      if (utf8.len(d) or #d) > max then
        d = d:sub(1, (utf8.len(d) and utf8.offset(d, max) or max) - 1) .. "…"
      end
      l[#l + 1] = "  " .. d
    end
    if champ(x.url) then l[#l + 1] = "  " .. x.url end
  end
  return table.concat(l, "\n")
end

-- Entrée d'un groupe d'alertes (même paquet, même fichier), triées par numéro
local function entree(r, groupe)
  table.sort(groupe, function(a, b) return a.number < b.number end)
  local x1, pire, numeros, corrigees, vues, alertes = groupe[1], 0, {}, {}, {}, {}
  for _, x in ipairs(groupe) do
    pire = math.max(pire, GRAVITES[tostring(x.severity):lower()] or 0)
    numeros[#numeros + 1] = x.number
    if type(x.patched) == "string" and not vues[x.patched] then vues[x.patched] = true; corrigees[#corrigees + 1] = x.patched end
    alertes[#alertes + 1] = { number = x.number, url = x.url, severity = x.severity, ghsa = x.ghsa, cve = x.cve,
      summary = x.summary, description = x.description, cvss = x.cvss, cwes = liste(x.cwes),
      references = liste(x.references), vulnerable_range = x.vulnerable_range, patched = x.patched,
      created_at = x.created_at }
  end
  local e = { repo = r.depot, ecosystem = x1.ecosystem, package = x1.package, manifest = x1.manifest, scope = x1.scope,
              relationship = x1.relationship, severity = NOMS_GRAVITE[pire] or x1.severity, slug = slug(x1),
              url = x1.url, numbers = json.array(numeros), patched = json.array(corrigees), alerts = json.array(alertes) }
  e.text = texte(e)
  return e
end

local function cle(x) return ("d:%s:%s@%s"):format(tostring(x.ecosystem), tostring(x.package), tostring(x.manifest)) end

function M.verifier(r, c)
  if c == nil then
    -- première activation : le plus grand numéro d'alerte (tous états) sert de référence
    local sortie, err = depot.gh({ "api", ("repos/%s/dependabot/alerts?sort=created&direction=desc&per_page=1")
      :format(r.depot), "--jq", ".[0].number // 0" })
    if not sortie then
      if tostring(err):find("disabled", 1, true) then
        error("alertes Dependabot désactivées sur " .. r.depot .. " (Settings → Code security)", 0)
      end
      error("GitHub injoignable : " .. tostring(err), 0)
    end
    return { evenements = {}, curseur = { number = math.tointeger(tonumber(sortie:match("%d+"))) or 0 } }
  end
  local base, faits = c.number or 0, {}
  for _, n in ipairs(c.done or {}) do faits[n] = true end
  local alertes = ouvertes(r)

  -- Nouvelles alertes retenues, pas encore traitées, regroupées par paquet et fichier
  local groupes, ordre, plus_haut = {}, {}, base
  for n, x in pairs(alertes) do
    plus_haut = math.max(plus_haut, n)
    if n > base and not faits[n] and retenue(r, x) then
      local k = cle(x)
      if not groupes[k] then groupes[k] = {}; ordre[#ordre + 1] = k end
      table.insert(groupes[k], x)
    end
  end
  local premier = {}
  for _, k in ipairs(ordre) do
    local m = math.huge
    for _, x in ipairs(groupes[k]) do m = math.min(m, x.number) end
    premier[k] = m
  end
  table.sort(ordre, function(a, b) return premier[a] < premier[b] end)

  local evenements = {}
  for _, k in ipairs(ordre) do
    local e = entree(r, groupes[k])
    local n = #e.numbers
    evenements[#evenements + 1] = { cle = k, avance = e.numbers,
      libelle = ("%s %s (%s) : %d alerte%s, %s%s"):format(tostring(e.ecosystem), tostring(e.package),
        tostring(e.manifest), n, n > 1 and "s" or "", tostring(e.severity),
        #e.patched == 1 and (" → " .. e.patched[1]) or ""),
      entree = e }
  end

  -- Curseur compacté : jusqu'à la première alerte qui reste à traiter (les écartées et les fermées sont passées)
  local nouvelle_base = plus_haut
  if #ordre > 0 then nouvelle_base = premier[ordre[1]] - 1 end
  nouvelle_base = math.max(base, nouvelle_base)
  local done = {}
  for n in pairs(faits) do if n > nouvelle_base then done[#done + 1] = n end end
  table.sort(done)
  return { evenements = evenements, curseur = { number = nouvelle_base, done = #done > 0 and json.array(done) or nil } }
end

-- Alerte imposée en argument du script (lua5.4 workflows/dependabot.lua 249) : son paquet est traité aussitôt,
-- avec toutes ses alertes ouvertes du même fichier, sans filtre ni curseur (le stock d'avant la référence).
function M.manuel(r, argument)
  local texte = tostring(argument)
  local n = math.tointeger(tonumber(texte:match("^#?(%d+)$") or texte:match("/dependabot/(%d+)")))
  if not n then error("alerte attendue en argument : son numéro (ex. 249) ou son adresse", 0) end
  local alertes = ouvertes(r)
  local x = alertes[n]
  if not x then error(("alerte Dependabot #%d introuvable ou plus ouverte"):format(n), 0) end
  local k, groupe = cle(x), {}
  for _, y in pairs(alertes) do if cle(y) == k then groupe[#groupe + 1] = y end end
  return entree(r, groupe)
end

function M.avancer(c, numeros)
  local r = { number = c and c.number or 0 }
  local vus, done = {}, {}
  for _, n in ipairs(c and c.done or {}) do if n > r.number and not vus[n] then vus[n] = true; done[#done + 1] = n end end
  if type(numeros) == "table" then
    for _, n in ipairs(numeros) do
      n = math.tointeger(n)
      if n and n > r.number and not vus[n] then vus[n] = true; done[#done + 1] = n end
    end
  end
  table.sort(done)
  if #done > 0 then r.done = json.array(done) end
  return r
end

return M
