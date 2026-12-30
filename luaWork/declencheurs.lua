-- Déclencheurs (cdc.md EF14) : le workflow ne s'exécute qu'après un événement (un nouveau fichier, un email, une
-- commande Telegram…), là où every le lance à une heure donnée. Le planificateur le lance chaque minute ; s'il ne
-- s'est rien passé, start_workflow arrête le script aussitôt.
-- Ce module est le mécanisme commun, appelé par init.lua : options communes, curseur, essais et événements mis de
-- côté, vérification impossible, signalements. Chaque déclencheur est un fichier de declencheurs/ (new_file.lua
-- pour every_new_file…), qui renvoie une table :
--   options = { "dossier", pattern = true, … }   ses options, en plus de check, hours, days et at_most ; options[1] :
--                                                nom de l'argument principal, s'il en a un
--   lire(o) -> r       vérifie les options (sinon error(message, 0)) et renvoie la règle, avec r.texte pour les
--                      messages ("every_new_file ~/Notes") et r.source, ce qui identifie ce qui est surveillé : si
--                      elle change (autre dossier, autre motif…), c'est une nouvelle première activation
--   verifier(r, curseur, nom) -> res
--                      ce qui est arrivé depuis le curseur (nil : première activation, l'état présent devient la
--                      référence) ; error(raison, 0) si la vérification est impossible. res.evenements : du plus
--                      ancien au plus récent, { cle, libelle, entree, avance } ; res.curseur : à garder même sans
--                      exécution ; res.remarque : précision pour « rien de nouveau » ; res.annonce : à afficher
--   avancer(curseur, avance) -> curseur   après une réussite, ou un événement mis de côté ; jamais en arrière
--   essais = 5         essais d'un même événement avant de le mettre de côté ; 1 : jamais retenté, rien à signaler
--   facultatifs :
--   conseil                              ajouté au signalement d'un événement mis de côté
--   controler(r, nom)                    vérifie la règle avec le nom du workflow (error(message, 0) sinon)
--   lancement(r, ev, nom) -> info        au début de l'exécution (accusé de réception) ; info est gardée
--   reussite(r, note, nom, duree) -> avance   après une réussite, avant d'avancer le curseur (move_to)
--   de_cote(r, note, nom, erreur)        l'événement est mis de côté (erreur : la dernière, si elle est connue)
-- note : ce que le JSON d'exécution garde de l'événement (trigger) : { type, source, event, key, advance, info }.
--
-- État d'un déclencheur, dans l'entrée du workflow de last_run.json (trigger) :
--   source       la règle qui a produit cet état ; cursor  le curseur ;
--   attempts     événements en essai ou en échec : { [cle] = { count, at, event, error, info } } ; un essai est
--                compté dès son début, si bien qu'un arrêt brutal (processus tué, erreur Lua) compte comme un échec
--   checked      dernière vérification (avec check) ;
--   unavailable  vérification impossible : { since, reason, shown, notified }
local json = require("json")
local planning = require("planning")
local registre = require("registre")
local notification = require("notification")

local M = {}

M.TYPES = { "new_file", "file_update", "new_email", "telegram_command", "new_line", "success_of", "condition",
            "pr_comment", "open_pr_comment", "new_issue", "new_pr", "issue_comment",
            "dependabot_alert" }

local COMMUNES = { check = true, hours = true, days = true, at_most = true, when = true }
local REESSAI = 30 * 60      -- après un échec : nouvel essai 30 min plus tard, puis 1 h, 2 h, 4 h
local HEURE = 3600

local function horodatage(t) return os.date("!%Y-%m-%dT%H:%M:%SZ", t or os.time()) end
local function copie(v) return v ~= nil and json.decode(json.encode(v)) or nil end

-- Texte sur une ligne, coupé à max caractères (avec …)
local function abreger(texte, max)
  texte = tostring(texte):gsub("%s+", " ")
  if (utf8.len(texte) or #texte) > max then
    texte = texte:sub(1, (utf8.len(texte) and utf8.offset(texte, max) or max) - 1) .. "…"
  end
  return texte
end
M.abreger = abreger

-- Durée d'une option (check, at_most, max_age…) : "15 min", "2 h", ou des secondes
function M.duree(v, nom)
  local s, erreur = planning.duree(v)
  if not s or s < 1 then error(nom .. " : " .. (erreur or "durée non comprise"), 0) end
  return s
end

-- Règle d'un déclencheur, d'après l'argument de every_<genre> ; error(message, 0) si elle est invalide
function M.declarer(genre, argument)
  local def = require("declencheurs." .. genre)
  local o = argument
  if o == nil then o = {} elseif type(o) ~= "table" then o = { o } end
  local possibles = {}
  for k in pairs(def.options) do if type(k) == "string" then possibles[#possibles + 1] = k end end
  for k in pairs(COMMUNES) do possibles[#possibles + 1] = k end
  table.sort(possibles)
  for k in pairs(o) do
    if k == 1 then
      if not def.options[1] then
        error("pas d'argument principal (options possibles : " .. table.concat(possibles, ", ") .. ")", 0)
      end
    elseif not (COMMUNES[k] or (type(k) == "string" and def.options[k])) then
      error(("option inconnue : %s (possibles : %s)"):format(tostring(k), table.concat(possibles, ", ")), 0)
    end
  end
  local when = o.when
  if when ~= nil and type(when) ~= "function" then
    error("when : une fonction est attendue, ex. when = function(e) return e.state == \"OPEN\" end", 0)
  end
  o.when = nil
  local r = def.lire(o)
  r.nom, r.def, r.when = "every_" .. genre, def, when
  if o.check ~= nil then r.check, r.check_texte = M.duree(o.check, "check"), tostring(o.check) end
  if o.at_most ~= nil then r.at_most, r.at_most_texte = M.duree(o.at_most, "at_most"), tostring(o.at_most) end
  if o.hours ~= nil then
    local plage, erreur = planning.plage(o.hours)
    if not plage then error("hours : " .. erreur, 0) end
    r.hours, r.hours_texte = plage, o.hours
  end
  if o.days ~= nil then
    local jours, erreur = planning.jours(o.days)
    if not jours then error("days : " .. erreur, 0) end
    r.days, r.days_texte = jours, o.days
  end
  return r
end

-- Plusieurs déclencheurs dans un même workflow (OR) : une règle composée, traitée comme une seule par le reste
-- du mécanisme. Chaque déclencheur garde son curseur (curseur composé : { t1 = …, t2 = … }) et ses options
-- days, hours et check ; at_most vaut pour le workflow (le plus court). Les événements viennent dans l'ordre des
-- déclarations ; chacun porte le nom de son déclencheur (note.type), rendu par start_workflow. Ajouter, retirer ou
-- modifier un déclencheur change la source : nouvelle première activation pour tous.
function M.combiner(regles)
  local R = { regles = regles, nom = regles[1].nom }
  local textes, sources, essais = {}, {}, 1
  for i, r in ipairs(regles) do
    textes[i], sources[i] = r.texte, r.source
    essais = math.max(essais, r.def.essais or 5)
    if r.at_most and (not R.at_most or r.at_most < R.at_most) then R.at_most, R.at_most_texte = r.at_most, r.at_most_texte end
  end
  R.texte, R.source = table.concat(textes, " ou "), table.concat(sources, " | ")
  local function cle(i) return "t" .. i end
  local function sous_ev(ev) return { cle = ev.cle, libelle = ev.libelle, entree = ev.entree, avance = ev.avance and ev.avance.a } end
  local function sous_note(n)
    local c = copie(n)
    c.advance = n.advance and n.advance.a
    return c
  end
  local def = { essais = essais }
  -- Entrée imposée : celle du seul déclencheur qui en accepte une
  local avec_manuel
  for _, r in ipairs(regles) do
    if r.def.manuel then
      if avec_manuel then avec_manuel = false break end
      avec_manuel = r
    end
  end
  if avec_manuel then
    def.manuel = function(_, argument) return avec_manuel.def.manuel(avec_manuel, argument) end
    R.nom_manuel = avec_manuel.nom
  end
  function def.controler(_, nom)
    for _, r in ipairs(regles) do M.controler(r, nom) end
  end
  function def.verifier(_, c, nom)
    local maintenant = os.time()
    local nc, evenements, annonces, remarques = {}, {}, {}, {}
    for k, v in pairs(c or {}) do nc[k] = v end
    nc.checked = copie(nc.checked) or {}
    for i, r in ipairs(regles) do
      local k = cle(i)
      local derniere = r.check and planning.epoch(nc.checked[k])
      local hors = (r.days and not r.days[os.date("*t", maintenant).wday])
        or (r.hours and not planning.dans_plage(r.hours, maintenant))
        or (derniere and maintenant < derniere + r.check)
      if not hors then
        if r.check then nc.checked[k] = horodatage(maintenant) end
        local bon, res = pcall(r.def.verifier, r, nc[k], nom)
        if not bon then error(r.nom .. " : " .. tostring(res), 0) end
        if c ~= nil and nc[k] == nil and #res.evenements == 0 then
          annonces[#annonces + 1] = ("première vérification ; l'état présent sert de référence (%s)"):format(r.texte)
        end
        if res.annonce then annonces[#annonces + 1] = res.annonce end
        if res.remarque then remarques[#remarques + 1] = res.remarque end
        nc[k] = res.curseur
        for _, ev in ipairs(res.evenements) do
          evenements[#evenements + 1] = { cle = k .. ":" .. ev.cle, libelle = ev.libelle, entree = ev.entree,
            avance = { i = i, a = ev.avance }, type = r.nom, regle = r }
        end
      end
    end
    if next(nc.checked) == nil then nc.checked = nil end
    return { evenements = evenements, curseur = nc,
             annonce = #annonces > 0 and table.concat(annonces, " ; ") or nil,
             remarque = #remarques > 0 and table.concat(remarques, " ; ") or nil }
  end
  function def.avancer(c, a)
    local r = regles[a.i]
    local nc = {}
    for k, v in pairs(c or {}) do nc[k] = v end
    nc[cle(a.i)] = r.def.avancer(nc[cle(a.i)], a.a)
    return nc
  end
  function def.lancement(_, ev, nom)
    local r = regles[ev.avance.i]
    if r.def.lancement then return r.def.lancement(r, sous_ev(ev), nom) end
  end
  function def.reussite(_, n, nom, duree)
    local r = regles[n.advance.i]
    if not r.def.reussite then return n.advance end
    local avance = r.def.reussite(r, sous_note(n), nom, duree)
    return avance ~= nil and { i = n.advance.i, a = avance } or nil
  end
  function def.de_cote(_, n, nom, erreur)
    local r = n.advance and regles[n.advance.i]
    if r and r.def.de_cote then r.def.de_cote(r, sous_note(n), nom, erreur) end
  end
  R.def = def
  return R
end

-- Vérifie la règle avec le nom du workflow (ex. every_success_of de lui-même) ; error(message, 0) sinon
function M.controler(r, nom)
  if r.def.controler then r.def.controler(r, nom) end
end

-- Avant de vérifier (sauf --now) : jours, heures, check, at_most. Renvoie nil si la vérification peut avoir lieu,
-- sinon la raison (affichée lors d'un lancement à la main). e : l'entrée du workflow dans last_run.json
function M.attente(r, e, maintenant)
  if (r.days and not r.days[os.date("*t", maintenant).wday]) or (r.hours and not planning.dans_plage(r.hours, maintenant)) then
    local quand = {}
    if r.days then quand[#quand + 1] = ("days %q"):format(r.days_texte) end
    if r.hours then quand[#quand + 1] = ("hours %q"):format(r.hours_texte) end
    return "hors des moments de vérification (" .. table.concat(quand, ", ") .. ")"
  end
  local t = e.trigger
  local derniere = r.check and type(t) == "table" and t.source == r.source and planning.epoch(t.checked)
  if derniere and maintenant < derniere + r.check then
    return ("prochaine vérification %s (check %q)"):format(planning.quand(derniere + r.check), r.check_texte)
  end
  local essai = r.at_most and planning.epoch(e.attempt)
  if essai and maintenant < essai + r.at_most then
    return ("prochaine exécution possible %s (at_most %q)"):format(planning.quand(essai + r.at_most), r.at_most_texte)
  end
end

-- Signalement (événement mis de côté, vérification impossible qui dure, puis rétablie) : sa ligne est déjà dans la
-- console ; il part aussi sur les canaux de notify_by, s'il a été appelé avant start_workflow
local function signaler(titre, texte)
  local noms = notification.choisis()
  if #noms == 1 and noms[1] == "console" then return end
  for _, nom in ipairs(noms) do
    local canal, erreur = notification.canal(nom)
    local reussi = false
    if canal then
      local bon, r, detail = pcall(canal.envoyer, { title = titre, text = texte })
      reussi, erreur = bon and r, bon and detail or r
    end
    if not reussi then print(("  %s : signalement non envoyé : %s"):format(nom, tostring(erreur))) end
  end
end

-- Prochain essai d'un événement en échec : 30 min après le début du dernier essai, puis 1 h, 2 h, 4 h
local function reessai(tentative)
  return (planning.epoch(tentative.at) or 0) + REESSAI * 2 ^ (math.max(1, tentative.count or 1) - 1)
end
M.reessai = reessai   -- (tableau.lua : date du prochain essai affichée)

local function note(r, ev, info)
  return { type = ev.type or r.nom, source = r.source, event = ev.libelle, key = ev.cle, advance = ev.avance,
           info = info }
end

-- Événement mis de côté (le curseur l'a déjà passé) : action du déclencheur, signalement
local function de_cote(r, nom, n, erreur, sans_reessai)
  if r.def.de_cote then
    local bon, e = pcall(r.def.de_cote, r, n, nom, erreur)
    if not bon then print("  ⚠ " .. tostring(e)) end
  end
  local essais = r.def.essais or 5
  if essais > 1 or sans_reessai then
    local titre = sans_reessai
      and ("⚠ %s : %s mis de côté sans nouvel essai (no_retry%s)"):format(nom, n.event,
        type(sans_reessai) == "string" and (" : " .. sans_reessai) or "")
      or ("⚠ %s : %s mis de côté après %d échecs"):format(nom, n.event, essais)
    print(titre)
    local lignes = { r.texte }
    if erreur then lignes[#lignes + 1] = "Dernière erreur : " .. erreur end
    if r.def.conseil then lignes[#lignes + 1] = r.def.conseil end
    signaler(titre, table.concat(lignes, "\n"))
  end
end

-- Vérification impossible : ni événement ni échec. La ligne s'affiche à chaque lancement à la main, au plus une
-- fois par heure avec --auto ; un signalement part quand ça dure depuis une heure.
local function impossible(r, nom, t, raison, ctx, maintenant)
  local u = t.unavailable or { since = horodatage(maintenant) }
  u.reason = raison
  local montre = planning.epoch(u.shown)
  if not ctx.auto or not montre or maintenant - montre >= HEURE then
    print(("⚠ %s : vérification impossible : %s"):format(nom, raison))
    if ctx.auto then u.shown = horodatage(maintenant) end
  end
  local duree = maintenant - (planning.epoch(u.since) or maintenant)
  if not u.notified and duree >= HEURE then
    signaler(("⚠ %s : vérification impossible depuis %s"):format(nom, planning.environ(duree)),
      raison .. "\n(" .. r.texte .. ")")
    u.notified = true
  end
  t.unavailable = u
end

-- La vérification remarche : annoncé si l'échec avait été affiché ; signalé s'il l'avait été
local function retablie(nom, u, ctx, maintenant)
  if ctx.auto and not (u.shown or u.notified) then return end
  local titre = ("✓ %s : vérification de nouveau possible"):format(nom)
  print(titre)
  if u.notified then
    signaler(titre, ("Impossible pendant %s : %s"):format(
      planning.environ(maintenant - (planning.epoch(u.since) or maintenant)), tostring(u.reason)))
  end
end

-- Écrit l'état du déclencheur s'il a changé, et le début de l'essai s'il y en a un
local function enregistrer(nom, avant, t, essai)
  if not essai and avant ~= nil and json.encode(avant) == json.encode(t) then return end
  registre.noter(nom, function(e)
    e.trigger = t
    if essai then e.attempt = horodatage(essai) end
  end)
end

-- Vérifie le déclencheur du workflow nom. Renvoie l'événement à traiter (ev.entree, ev.note), déjà noté comme
-- essai en cours, ou nil s'il n'y a rien à faire.
-- ctx : { auto = lancé par le planificateur (messages réduits), now = --now (pas d'attente après un échec),
--         bavard = --verbose : « rien de nouveau » affiché même avec auto }
function M.examiner(r, nom, ctx)
  local maintenant = os.time()
  local avant = registre.entree(nom).trigger
  if type(avant) ~= "table" then avant = nil end
  local meme = avant and avant.source == r.source
  local t = meme and copie(avant) or { source = r.source }
  local premiere = t.cursor == nil
  if r.check then t.checked = horodatage(maintenant) end

  local bon, res = pcall(r.def.verifier, r, t.cursor, nom)
  if not bon then
    impossible(r, nom, t, tostring(res), ctx, maintenant)
    enregistrer(nom, avant, t)
    return nil
  end
  if t.unavailable then
    retablie(nom, t.unavailable, ctx, maintenant)
    t.unavailable = nil
  end
  t.cursor = res.curseur
  local annonce = res.annonce
  if premiere and #res.evenements == 0 then
    annonce = annonce or ("première vérification ; l'état présent sert de référence (%s)"):format(r.texte)
  end
  if annonce then print(("◷ %s : %s"):format(nom, annonce)) end

  -- Essais en cours ou en échec : seulement pour les événements encore présents
  local presents, tentatives = {}, {}
  for _, ev in ipairs(res.evenements) do presents[ev.cle] = true end
  for cle, tv in pairs(t.attempts or {}) do
    if presents[cle] then tentatives[cle] = tv end
  end

  local essais = r.def.essais or 5
  local choisi, attente, mis_de_cote = nil, nil, {}
  local bloque = false        -- un événement plus ancien reste à traiter : un refus de when n'avance pas le curseur
  for _, ev in ipairs(res.evenements) do
    local tv = tentatives[ev.cle]
    local filtre, refuse = (ev.regle or r).when, false
    if filtre then
      local bon, garde = pcall(filtre, copie(ev.entree))
      if not bon then
        print(("  ⚠ %s : when en erreur (%s) : %s"):format(nom, ev.libelle, tostring(garde)))
        refuse = nil
      else
        refuse = not garde
      end
    end
    if refuse == nil then                  -- when en erreur : ni traité ni passé (reviendra)
      bloque = true
    elseif refuse then                     -- refusé par when : passé par le curseur, sans exécution
      if not bloque then t.cursor = r.def.avancer(t.cursor, ev.avance) end
      tentatives[ev.cle] = nil
    elseif tv and (tv.count >= essais or tv.noRetry) then   -- dernier essai terminé sans réussite (échec, ou
      t.cursor = r.def.avancer(t.cursor, ev.avance)            -- arrêt brutal), ou arrêté après no_retry
      tentatives[ev.cle] = nil
      mis_de_cote[#mis_de_cote + 1] = { note = note(r, ev, tv.info), erreur = tv.error or (tv.noRetry and "arrêt brutal" or nil),
                                        sans_reessai = tv.noRetry }
    elseif tv and not ctx.now and maintenant < reessai(tv) then
      bloque = true
      if not attente or reessai(tv) < attente.t then attente = { t = reessai(tv), ev = ev } end
    else
      choisi = ev
      break
    end
  end
  if choisi then
    local precedent = tentatives[choisi.cle] or { count = 0 }
    local tv = { count = precedent.count + 1, at = horodatage(maintenant), event = choisi.libelle,
                 error = precedent.error }
    tentatives[choisi.cle] = tv
    choisi.note = note(r, choisi)
    if r.def.lancement then
      local reussi, info = pcall(r.def.lancement, r, choisi, nom)
      if reussi then tv.info, choisi.note.info = info, info else print("  ⚠ " .. tostring(info)) end
    end
  end
  t.attempts = next(tentatives) and tentatives or nil
  enregistrer(nom, avant, t, choisi and maintenant)
  for _, m in ipairs(mis_de_cote) do de_cote(r, nom, m.note, m.erreur, m.sans_reessai) end

  if not choisi and (not ctx.auto or ctx.bavard) and not annonce then
    if attente then
      print(("◷ %s : nouvel essai après échec prévu %s (%s : %s)"):format(nom, planning.quand(attente.t), r.texte,
        attente.ev.libelle))
    else
      print(("◷ %s : rien de nouveau (%s%s)"):format(nom, r.texte, res.remarque and (" : " .. res.remarque) or ""))
    end
  end
  return choisi
end

-- Échec de l'exécution (un outil en erreur) : l'événement reviendra (30 min, 1 h, 2 h, 4 h plus tard) ; au dernier
-- essai, il est mis de côté. plus_tot : date avant laquelle every n'autorise pas de nouvel essai (ou nil)
function M.echec(r, nom, n, erreur, plus_tot, sans_reessai)
  local tentative, dernier
  registre.noter(nom, function(e)
    local t = e.trigger
    tentative = type(t) == "table" and t.source == n.source and t.attempts and t.attempts[n.key]
    if not tentative then return end
    tentative.error = abreger(erreur, 500)
    if sans_reessai or tentative.noRetry or tentative.count >= (r.def.essais or 5) then
      sans_reessai = sans_reessai and (sans_reessai.reason or true) or tentative.noRetry
      dernier = true
      t.cursor = r.def.avancer(t.cursor, n.advance)
      t.attempts[n.key] = nil
      if next(t.attempts) == nil then t.attempts = nil end
    end
  end)
  if dernier then
    de_cote(r, nom, n, abreger(erreur, 500), sans_reessai)
  elseif tentative then
    local date = reessai(tentative)
    if plus_tot and plus_tot > date then date = plus_tot end
    print(("↻ nouvel essai %s (%s : %s)"):format(planning.quand(date), r.texte, n.event))
  end
end

-- Réussite : action du déclencheur (déplacer le fichier, accusé de réception) ; renvoie de quoi avancer le curseur
function M.avant_reussite(r, nom, n, duree)
  if not r.def.reussite then return n.advance end
  local bon, avance = pcall(r.def.reussite, r, n, nom, duree)
  if bon then return avance end
  print("  ⚠ " .. tostring(avance))
  return n.advance
end

-- Réussite, dans l'entrée du workflow (appelé dans registre.noter) : le curseur avance, jamais en arrière ;
-- l'événement n'est plus en essai
function M.noter_reussite(r, e, n, avance)
  local t = e.trigger
  if type(t) ~= "table" or t.source ~= n.source then return end   -- déclencheur modifié depuis : rien à faire
  if avance ~= nil and t.cursor ~= nil then t.cursor = r.def.avancer(t.cursor, avance) end
  if t.attempts then
    t.attempts[n.key] = nil
    if next(t.attempts) == nil then t.attempts = nil end
  end
end

return M
