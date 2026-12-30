-- Tableau de bord des workflows (lecture seule) : ce qui tourne, où en est chaque workflow, ses essais en
-- attente, ses dernières exécutions, les coûts des appels IA. Lancé par tableau.lua, à la racine du projet :
--   lua5.4 tableau.lua                 menu (r : rafraîchir, n° : détail, c : coûts, l : planificateur.log)
--   lua5.4 tableau.lua status          la liste, une fois (aussi sans terminal, ex. dans un script)
--   lua5.4 tableau.lua detail <nom|n°> le détail d'un workflow
--   lua5.4 tableau.lua couts           les coûts du mois, par workflow et par modèle, et les mois passés
--   lua5.4 tableau.lua journal [n]     les n dernières lignes de planificateur.log (défaut : 40)
--   --dir <dossier>                    dossier des workflows (défaut : workflows)
-- Sources : les scripts (déclencheurs, manual, memory), executions/<workflow>.lock (en cours : le processus qui
-- le tient vit encore), executions/<workflow>_<date>.json (étapes, la dernière en cours comprise),
-- executions/last_run.json (essais en attente, échecs), executions/couts.json. Rien n'est jamais écrit.
local json = require("json")
local systeme = require("systeme")
local planning = require("planning")

local M = {}

local function lire(chemin, limite)
  local f = io.open(chemin, "rb")
  if not f then return nil end
  local contenu = f:read(limite or "a")
  f:close()
  return contenu
end

local function lire_json(chemin)
  local texte = lire(chemin)
  if not texte then return nil end
  local bon, v = pcall(json.decode, texte)
  return bon and type(v) == "table" and v or nil
end

-- Texte d'au plus n caractères (UTF-8), complété d'espaces jusqu'à n avec complet
local function couper(s, n, complet)
  s = tostring(s or ""):gsub("[\r\n\t]+", " ")
  local longueur = utf8.len(s)
  if not longueur then s = s:gsub("[\128-\255]", "?") longueur = #s end   -- UTF-8 invalide
  if longueur > n then
    s = s:sub(1, utf8.offset(s, n) - 1) .. "…"
    longueur = n
  end
  return complet and (s .. (" "):rep(n - longueur)) or s
end

local function heure(iso)
  local t = planning.epoch(iso)
  return t and planning.heure(t) or "?"
end

local function depuis(iso, maintenant)
  local t = planning.epoch(iso)
  return t and planning.environ((maintenant or os.time()) - t) or "?"
end

local function duree(debut, fin)
  local a, b = planning.epoch(debut), planning.epoch(fin)
  return a and b and planning.duree_texte(math.max(0, b - a)) or ""
end

local function dollars(v)
  return (("%.2f $"):format(tonumber(v) or 0)):gsub("%.", ",")
end

-- Script sans ses commentaires (-- … et --[[ … ]]), pour ne pas compter un déclencheur commenté
local function sans_commentaires(source)
  source = source:gsub("%-%-%[(=*)%[.-%]%1%]", "")
  return (source:gsub("%-%-[^\n]*", ""))
end

local MOTIF_DECLENCHEUR = "%f[%w_](every_[%w_]+)%s*[%(\"'%[{]"

-- Ce que dit le script : déclencheurs, every, manual, memory, start_all
local function analyser(source)
  local code = sans_commentaires(source)
  local a = { declencheurs = {}, commentes = {}, memoires = {} }
  local vus = {}
  for nom in code:gmatch(MOTIF_DECLENCHEUR) do
    if not vus[nom] then vus[nom] = true a.declencheurs[#a.declencheurs + 1] = nom end
  end
  for nom in source:gmatch(MOTIF_DECLENCHEUR) do
    if not vus[nom] then vus[nom] = true a.commentes[#a.commentes + 1] = nom end
  end
  a.every = code:find("%f[%w_]every%s*[%(\"'%[]") ~= nil
  a.manual = code:match("%f[%w_]manual%s*%(?%s*[\"'%[]=*%[?([^\"'%]]*)")
  a.start_all = code:find("%f[%w_]start_all%s*%(") ~= nil
  local mvus = {}
  for brut, suite in code:gmatch("%f[%w_]memory%s*%(?%s*[\"']([^\"']+)[\"']%s*(%.?%.?)") do
    local id = suite == ".." and (brut .. "…") or brut
    if not mvus[id] then mvus[id] = true a.memoires[#a.memoires + 1] = id end
  end
  return a
end

-- Exécutions enregistrées, par workflow, des plus anciennes aux plus récentes
local function executions(dossier_exec)
  local par = {}
  for _, f in ipairs(systeme.lister(dossier_exec)) do
    local nom, date, n = f:match("^(.+)_(%d%d%d%d%-%d%d%-%d%d_%d%d%-%d%d%-%d%d)_?(%d*)%.json$")
    if nom then
      par[nom] = par[nom] or {}
      table.insert(par[nom], { fichier = dossier_exec .. "/" .. f, nom = f, cle = date .. ("%06d"):format(tonumber(n) or 0) })
    end
  end
  for _, liste in pairs(par) do table.sort(liste, function(x, y) return x.cle < y.cle end) end
  return par
end

-- Résumé d'un JSON d'exécution : début, fin, étapes (label, statut, durée), événement, erreur
local function resume_execution(fichier)
  local j = lire_json(fichier)
  if not j then return nil end
  local p = type(j.previous) == "table" and j.previous or {}
  local r = { fichier = fichier, debut = j.startedAt, fin = j.finishedAt, etapes = {},
              erreur = p.status == "error" and p.errorMessage or nil,
              evenement = type(j.trigger) == "table" and j.trigger.event or nil,
              type = type(j.trigger) == "table" and j.trigger.type or nil,
              manuel = type(j.trigger) == "table" and j.trigger.manual or nil,
              no_retry = type(j.noRetry) == "table" and j.noRetry or nil }
  for _, s in ipairs(type(p.steps) == "table" and p.steps or {}) do
    r.etapes[#r.etapes + 1] = { label = s.label or s.id or "?", statut = s.status, debut = s.startedAt, fin = s.endedAt }
    if s.status == "running" then r.en_cours = r.etapes[#r.etapes] end
    if s.status == "error" then r.etape_ko = r.etapes[#r.etapes] end
  end
  return r
end

-- Verrou du workflow : nil (aucun), ou { actif, pid, depuis }
local function verrou(chemin)
  local contenu = lire(chemin)
  if not contenu then return nil end
  if systeme.windows then return { actif = true, depuis = contenu:match("%S+") } end
  local identite, t = contenu:match("^([^\n]*)\n(.*)$")
  if not identite then return { actif = false } end
  return { actif = systeme.processus_actif(identite), pid = identite:match("^%d+"), depuis = t:match("%S+") }
end

-- État de chaque workflow du dossier
function M.etats(dossier)
  dossier = (dossier or "workflows"):gsub("[/\\]+$", "")
  local exec = dossier .. "/executions"
  local registre = lire_json(exec .. "/last_run.json") or {}
  local par = executions(exec)
  local liste = {}
  for _, f in ipairs(systeme.lister(dossier)) do
    local nom = f:match("^(.+)%.lua$")
    local source = nom and lire(dossier .. "/" .. f)
    if source then
      local e = analyser(source)
      e.nom, e.script = nom, dossier .. "/" .. f
      e.registre = type(registre[nom]) == "table" and registre[nom] or {}
      e.verrou = verrou(exec .. "/" .. nom .. ".lock")
      e.executions = par[nom] or {}
      local derniere = e.executions[#e.executions]
      e.derniere = derniere and resume_execution(derniere.fichier)
      if e.derniere and not e.derniere.fin then
        local tourne = e.verrou and e.verrou.actif
        e.derniere.etat = tourne and "en cours" or "échec"
      elseif e.derniere then
        e.derniere.etat = "réussie"
      end
      local t = e.registre.trigger
      e.essais = {}
      for cle, tv in pairs(type(t) == "table" and type(t.attempts) == "table" and t.attempts or {}) do
        local bon, date = pcall(require("declencheurs").reessai, tv)
        e.essais[#e.essais + 1] = { cle = cle, nombre = tv.count, evenement = tv.event, erreur = tv.error,
                                    a = tv.at, prochain = bon and date or nil }
      end
      table.sort(e.essais, function(x, y) return tostring(x.a) < tostring(y.a) end)
      if e.start_all then e.genre = "planificateur"
      elseif e.manual then e.genre = "manual"
      elseif #e.declencheurs > 0 or e.every then e.genre = "planifié"
      elseif #e.commentes > 0 then e.genre = "commenté"
      else e.genre = "à la main" end
      liste[#liste + 1] = e
    end
  end
  return liste
end

local function icone(e)
  if e.verrou and e.verrou.actif then return "●" end
  if e.derniere and e.derniere.etat == "échec" or #e.essais > 0 then return "✗" end
  if e.genre == "manual" then return "◇" end
  if e.genre == "commenté" then return "‖" end
  if e.genre == "à la main" or e.genre == "planificateur" then return "·" end
  return "○"
end

local function declencheurs_texte(e)
  local t = {}
  for _, d in ipairs(e.declencheurs) do t[#t + 1] = d end
  if e.every then t[#t + 1] = "every" end
  return table.concat(t, " + ")
end

-- Première ligne et lignes suivantes d'un workflow dans la liste
local function lignes_liste(i, e, maintenant)
  local l = {}
  local tete = ("%2d %s %s "):format(i, icone(e), couper(e.nom, 26, true))
  local d = e.derniere
  if e.verrou and e.verrou.actif then
    local x = d and d.etat == "en cours" and d
    if x then
      l[#l + 1] = tete .. ("en cours depuis %s%s"):format(depuis(x.debut, maintenant),
        e.verrou.pid and (" (pid " .. e.verrou.pid .. ")") or "")
      if x.en_cours then
        l[#l + 1] = ("%31s étape : %s (depuis %s)"):format("", couper(x.en_cours.label, 50), depuis(x.en_cours.debut, maintenant))
      end
      if x.evenement then l[#l + 1] = ("%31s %s"):format("", couper(x.evenement, 70)) end
    else
      l[#l + 1] = tete .. "vérification du déclencheur en cours"
    end
  else
    local etat
    if d then
      etat = ("dernière exécution %s %s"):format(heure(d.debut), d.etat == "réussie" and "✓" or "✗ échec")
    elseif e.genre == "planificateur" then
      etat = "lance les autres (start_all)"
    else
      etat = "jamais exécuté"
    end
    if e.genre == "manual" then etat = etat .. "   manual : " .. couper(e.manual ~= "" and e.manual or "oui", 30)
    elseif e.genre == "commenté" then etat = etat .. "   déclencheur commenté"
    elseif e.genre == "à la main" then etat = etat .. "   lancé à la main" end
    l[#l + 1] = tete .. etat
    if e.verrou and not e.verrou.actif then l[#l + 1] = ("%31s ⚠ verrou abandonné"):format("") end
  end
  if e.genre == "planifié" or e.genre == "manual" then
    local dt = declencheurs_texte(e)
    if dt ~= "" then l[#l + 1] = ("%31s %s"):format("", couper(dt, 70)) end
  end
  for _, s in ipairs(e.essais) do
    local en_cours = e.verrou and e.verrou.actif and d and d.etat == "en cours" and d.evenement == s.evenement
    if not en_cours then
      l[#l + 1] = ("%31s ↻ essai %d en échec%s : %s"):format("", s.nombre or 0,
        s.prochain and (", nouvel essai " .. planning.heure(math.floor(s.prochain))) or "", couper(s.evenement, 40))
    end
  end
  if (e.registre.failures or 0) > 0 then
    l[#l + 1] = ("%31s ↻ %d échec(s) d'affilée (dernier %s)"):format("", e.registre.failures, heure(e.registre.failedAt))
  end
  return l
end

local function couts_mois(dossier)
  local c = lire_json(dossier .. "/executions/couts.json") or {}
  local mois = type(c.mois) == "table" and c.mois[os.date("%Y-%m")] or nil
  return c, type(mois) == "table" and mois or nil
end

local function texte_cout(t)
  if type(t) ~= "table" then return "aucun appel" end
  local s = ("%d appel(s), %s"):format(t.appels or 0, dollars(t.cout_usd))
  if (t.sans_cout or 0) > 0 then s = s .. (" (%d au coût inconnu)"):format(t.sans_cout) end
  return s
end

function M.liste(dossier, etats, maintenant)
  maintenant = maintenant or os.time()
  local l = { ("luaWork — %s   %s"):format(dossier, os.date("%d/%m/%Y %H:%M:%S", maintenant)), ("─"):rep(78) }
  local en_cours = 0
  for i, e in ipairs(etats) do
    if e.verrou and e.verrou.actif then en_cours = en_cours + 1 end
    for _, x in ipairs(lignes_liste(i, e, maintenant)) do l[#l + 1] = x end
  end
  l[#l + 1] = ("─"):rep(78)
  local _, mois = couts_mois(dossier)
  l[#l + 1] = ("%d en cours   Coûts %s : %s"):format(en_cours, os.date("%m/%Y", maintenant),
    texte_cout(mois and mois.total))
  return table.concat(l, "\n")
end

function M.detail(dossier, e, maintenant)
  maintenant = maintenant or os.time()
  local l = { ("── %s  (%s)"):format(e.nom, e.script) }
  local dt = declencheurs_texte(e)
  l[#l + 1] = "Déclenchement : " .. (dt ~= "" and dt or e.genre)
  if #e.commentes > 0 then l[#l + 1] = "Commentés : " .. table.concat(e.commentes, ", ") end
  if e.manual then l[#l + 1] = "manual : " .. (e.manual ~= "" and e.manual or "oui") .. " (seulement avec --force)" end
  if type(e.registre.trigger) == "table" and e.registre.trigger.source then
    l[#l + 1] = "Source : " .. couper(e.registre.trigger.source, 140)
  end
  if #e.memoires > 0 then l[#l + 1] = "Mémoires : " .. table.concat(e.memoires, ", ") end
  if e.verrou then
    l[#l + 1] = e.verrou.actif and ("En cours depuis %s%s"):format(depuis(e.verrou.depuis, maintenant),
      e.verrou.pid and (" (pid " .. e.verrou.pid .. ")") or "") or "⚠ verrou abandonné (le processus ne tourne plus)"
  end
  if e.registre.lastRun then l[#l + 1] = "Dernière réussite : " .. heure(e.registre.lastRun) end
  local d = e.derniere
  if d then
    l[#l + 1] = ""
    l[#l + 1] = ("Dernière exécution : %s, %s%s"):format(heure(d.debut), d.etat,
      d.fin and (" en " .. duree(d.debut, d.fin)) or "")
    l[#l + 1] = "  " .. d.fichier
    if d.evenement then
      l[#l + 1] = ("  Événement%s : %s"):format(d.manuel and " (imposé)" or "", couper(d.evenement, 110))
    end
    for _, s in ipairs(d.etapes) do
      local marque = ({ ok = "✓", error = "✗", running = "▶" })[s.statut] or "?"
      local temps = s.statut == "running" and ("depuis " .. depuis(s.debut, maintenant)) or duree(s.debut, s.fin)
      l[#l + 1] = ("  %s %s %s"):format(marque, couper(s.label, 62, true), temps)
    end
    if d.no_retry then
      l[#l + 1] = ("  ⊘ no_retry après l'étape %s%s : pas de nouvel essai en cas d'échec"):format(
        tostring(d.no_retry.afterStep or "?"), d.no_retry.reason and (" (" .. d.no_retry.reason .. ")") or "")
    end
    if d.erreur then l[#l + 1] = "  Erreur : " .. couper(d.erreur, 200) end
  end
  if #e.essais > 0 then
    l[#l + 1] = ""
    l[#l + 1] = "Essais en attente (last_run.json) :"
    for _, s in ipairs(e.essais) do
      l[#l + 1] = ("  essai %d, %s : %s"):format(s.nombre or 0, heure(s.a), couper(s.evenement, 80))
      if s.erreur then l[#l + 1] = "    erreur : " .. couper(s.erreur, 150) end
      if s.prochain and not (e.verrou and e.verrou.actif) then
        l[#l + 1] = "    nouvel essai " .. planning.quand(math.floor(s.prochain))
      end
    end
  end
  if #e.executions > 1 then
    l[#l + 1] = ""
    l[#l + 1] = "Exécutions récentes :"
    for k = #e.executions, math.max(1, #e.executions - 7), -1 do
      local r = k == #e.executions and d or resume_execution(e.executions[k].fichier)
      if r then
        local etat = r.fin and "✓" or (k == #e.executions and r.etat == "en cours" and "▶" or "✗")
        l[#l + 1] = ("  %s %-18s %-12s %s"):format(etat, heure(r.debut), r.fin and duree(r.debut, r.fin) or "",
          couper(r.evenement or (r.etape_ko and ("échec : " .. r.etape_ko.label)) or "", 60))
      end
    end
  end
  local _, mois = couts_mois(dossier)
  local t = mois and type(mois.workflows) == "table" and mois.workflows[e.nom]
  l[#l + 1] = ""
  l[#l + 1] = ("Coûts %s : %s"):format(os.date("%m/%Y", maintenant), texte_cout(t))
  return table.concat(l, "\n")
end

local function trier_couts(t)
  local cles = {}
  for k, v in pairs(type(t) == "table" and t or {}) do
    if type(v) == "table" then cles[#cles + 1] = k end
  end
  table.sort(cles, function(a, b) return (t[a].cout_usd or 0) > (t[b].cout_usd or 0) end)
  return cles
end

function M.couts(dossier)
  local c, mois = couts_mois(dossier)
  local l = { "Coûts des appels IA (" .. dossier .. "/executions/couts.json)", "" }
  if not mois then
    l[#l + 1] = "Aucun appel ce mois-ci."
  else
    l[#l + 1] = os.date("%m/%Y") .. " : " .. texte_cout(mois.total)
    for _, titre in ipairs({ "workflows", "modeles" }) do
      l[#l + 1] = ""
      l[#l + 1] = titre == "workflows" and "  Par workflow :" or "  Par modèle :"
      for _, k in ipairs(trier_couts(mois[titre])) do
        local t = mois[titre][k]
        l[#l + 1] = ("    %s %4d appel(s)  %10s  %s jetons"):format(couper(k, 30, true), t.appels or 0,
          dollars(t.cout_usd), tostring(t.jetons or 0))
      end
    end
  end
  local passes = {}
  for m in pairs(type(c.mois) == "table" and c.mois or {}) do
    if m ~= os.date("%Y-%m") then passes[#passes + 1] = m end
  end
  table.sort(passes, function(a, b) return a > b end)
  if #passes > 0 then
    l[#l + 1] = ""
    l[#l + 1] = "  Mois passés :"
    for _, m in ipairs(passes) do
      l[#l + 1] = ("    %s  %s"):format(m, texte_cout(c.mois[m].total))
    end
  end
  if type(c.total) == "table" then
    l[#l + 1] = ""
    l[#l + 1] = "Depuis le début : " .. texte_cout(c.total)
  end
  l[#l + 1] = ""
  l[#l + 1] = "(Claude Code avec un abonnement : équivalent au tarif de l'API, pas une facture.)"
  return table.concat(l, "\n")
end

-- n dernières lignes de planificateur.log (lu par la fin : le journal grossit sans limite)
function M.journal(dossier, n)
  n = n or 40
  local chemin = dossier .. "/executions/planificateur.log"
  local f = io.open(chemin, "rb")
  if not f then return "(pas de " .. chemin .. ")" end
  local taille = f:seek("end")
  local debut = math.max(0, taille - 256 * 1024)
  f:seek("set", debut)
  local texte = f:read("a")
  f:close()
  local lignes = {}
  for ligne in texte:gmatch("[^\n]*") do lignes[#lignes + 1] = ligne end
  while #lignes > 0 and lignes[#lignes] == "" do lignes[#lignes] = nil end
  if debut > 0 then table.remove(lignes, 1) end           -- première ligne sans doute coupée
  local l = { ("── %s (%d dernières lignes)"):format(chemin, n) }
  for k = math.max(1, #lignes - n + 1), #lignes do l[#l + 1] = couper(lignes[k], 200) end
  return table.concat(l, "\n")
end

-- Workflow désigné par son numéro dans la liste ou son nom
function M.trouver(etats, quoi)
  local n = tonumber(quoi)
  if n then return etats[n] end
  for _, e in ipairs(etats) do
    if e.nom == quoi or e.nom .. ".lua" == quoi then return e end
  end
end

local function effacer()
  if systeme.windows then os.execute("cls") else io.write("\27[H\27[2J\27[3J") end
end

local function demander(invite)
  io.write(invite)
  io.flush()
  local r = io.read("l")
  return r and r:match("^%s*(.-)%s*$"):lower()
end

-- Menu interactif : rafraîchi à chaque touche (r ou Entrée)
function M.menu(dossier)
  local vue, choisi = "liste", nil
  while true do
    local etats = M.etats(dossier)
    effacer()
    if vue == "liste" then
      print(M.liste(dossier, etats))
      print("[n°] détail  [r] rafraîchir  [c] coûts  [l] planificateur.log  [q] quitter")
    elseif vue == "detail" then
      local e = M.trouver(etats, choisi)
      print(e and M.detail(dossier, e) or ("workflow introuvable : " .. tostring(choisi)))
      print("\n[Entrée] retour  [r] rafraîchir  [q] quitter")
    elseif vue == "couts" then
      print(M.couts(dossier))
      print("\n[Entrée] retour  [q] quitter")
    elseif vue == "journal" then
      print(M.journal(dossier, 40))
      print("\n[Entrée] retour  [r] rafraîchir  [q] quitter")
    end
    local r = demander("> ")
    if r == nil or r == "q" then return end
    if r == "r" then                                  -- même vue, rafraîchie
    elseif vue == "liste" and r == "c" then vue = "couts"
    elseif vue == "liste" and r == "l" then vue = "journal"
    elseif vue == "liste" and M.trouver(etats, r) then vue, choisi = "detail", M.trouver(etats, r).nom
    elseif vue ~= "liste" and r == "" then vue = "liste"
    end
  end
end

local AIDE = [[
Usage : lua5.4 tableau.lua [commande] [--dir dossier]
  (sans commande)    menu interactif (n° : détail, r : rafraîchir, c : coûts, l : journal, q : quitter)
  status             la liste des workflows, une fois
  detail <nom|n°>    le détail d'un workflow
  couts              les coûts des appels IA
  journal [n]        les n dernières lignes de planificateur.log (défaut : 40)
  --dir dossier      dossier des workflows (défaut : workflows/, à côté de tableau.lua)]]

-- Point d'entrée : arguments de la ligne de commande ; renvoie le code de sortie
function M.principal(args, defaut)
  local dossier, reste = defaut or "workflows", {}
  local i = 1
  while args[i] do
    local a = args[i]
    if a == "--dir" then dossier = args[i + 1] or dossier i = i + 1
    elseif a:match("^%-%-dir=") then dossier = a:match("^%-%-dir=(.*)$")
    else reste[#reste + 1] = a end
    i = i + 1
  end
  dossier = dossier:gsub("[/\\]+$", "")
  local commande = reste[1]
  if commande == "-h" or commande == "--help" or commande == "aide" then print(AIDE) return 0 end
  if #systeme.lister(dossier) == 0 then
    io.stderr:write(("dossier de workflows vide ou absent : %s\n"):format(dossier))
    return 1
  end
  if commande == nil then
    local terminal = systeme.windows or os.execute("[ -t 0 ] && [ -t 1 ]") == true
    if terminal then M.menu(dossier) return 0 end
    commande = "status"
  end
  if commande == "status" then print(M.liste(dossier, M.etats(dossier))) return 0 end
  if commande == "couts" then print(M.couts(dossier)) return 0 end
  if commande == "journal" then print(M.journal(dossier, tonumber(reste[2]) or 40)) return 0 end
  if commande == "detail" then
    local etats = M.etats(dossier)
    local e = reste[2] and M.trouver(etats, reste[2])
    if not e then io.stderr:write("workflow introuvable : " .. tostring(reste[2]) .. "\n") return 1 end
    print(M.detail(dossier, e))
    return 0
  end
  io.stderr:write("commande inconnue : " .. tostring(commande) .. "\n" .. AIDE .. "\n")
  return 1
end

return M
