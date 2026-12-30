-- Bibliothèque d'outils avec suivi JSON facultatif (voir cdc.md) : le moteur. Tout le code de la bibliothèque
-- est dans ce dossier : ce fichier, les modules (systeme, json, env, mime, planning), un fichier par outil dans
-- outils/, planificateur.lua et les tests.
--
--   require "luaWork"         -> chaque fichier outils/<nom>.lua devient une fonction globale <nom>
--   start_workflow "nom"      -> active le suivi JSON : <dossier du script>/executions/<nom>_<date>.json
--   last_run                  -> début (UTC) de la dernière exécution réussie de ce workflow, ou nil
--   context_file              -> contexte envoyé par ai à chaque appel : le .md à côté du script (ex.
--                                workflows/resume_emails.md), créé au premier appel ; modifiable, nil en mode autonome
--   end_workflow()            -> clôture et résumé ; enregistre l'exécution comme réussie (last_run)
--   workdir "chemin"          -> après start_workflow : dossier de travail du workflow, d'où partent les chemins
--                                relatifs des outils ; par défaut ~/.cache/luawork/<nom>, créé par start_workflow.
--                                workdir { clone = url } : ce dossier est un clone réservé au workflow (new_branch)
--   script_dir, launch_path(p) -> dossier du script (absolu) ; chemin p vu depuis le dossier de lancement
--   every "1 day"             -> avant start_workflow : le workflow ne s'exécute que si son heure est venue,
--                                sinon le script s'arrête là ("7 days", "1 month", "Monday", "12:15"… : planning.lua).
--                                Options du script : --now (exécuter quand même), --auto (planificateur.lua)
--   manual "en test"          -> avant start_workflow : le workflow ne s'exécute qu'avec --force (lancement à la
--                                main) ; seul ou avec every / un déclencheur ; le planificateur le passe en silence
--   notify_by "telegram"      -> canaux des notifications qui suivent (outil notify) et des questions (ask,
--                                confirm) ; par défaut, la console
--   every_new_file "~/Notes"  -> déclencheur, avant start_workflow : le workflow ne s'exécute qu'après un événement
--                                (aussi every_file_update, every_new_email, every_telegram_command, every_new_line,
--                                every_success_of, every_condition : declencheurs.lua) ; start_workflow renvoie ce qui
--                                l'a déclenché (le chemin du fichier…)
--
-- Un outil s'écrit :  return tool("nom", function(input, argument) ... return ok(data) / fail(texte) end)
-- Un outil qui obtient la réponse d'un humain (ask, confirm) la renvoie en second : return ok(input.data), reponse.
-- Elle est notée dans son étape (answer) et dans outputs (une reprise la réutilise), et rendue au script.
-- Un outil qui ne fait qu'afficher ajoute { affichage = true } : il est refait lors d'une reprise.
-- Tout ce qui dépend du système (Linux, Windows) est dans systeme.lua.

-- Les modules de la bibliothèque sont cherchés d'abord dans ce dossier, quel que soit son nom : un module de même
-- nom installé ailleurs (ex. le mime.lua de LuaSocket) ne les remplace pas
local DOSSIER = debug.getinfo(1, "S").source:gsub("^@", ""):match("^(.*)[/\\]") or "."
package.path = DOSSIER .. package.config:sub(1, 1) .. "?.lua;" .. package.path

local json = require("json")
local systeme = require("systeme")
local planning = require("planning")
local registre = require("registre")
local declencheurs = require("declencheurs")
local travail = require("travail")

systeme.console_utf8()  -- Windows : accents et symboles lisibles dans la console

local suivi            -- { fichier = chemin } quand le mode suivi est actif
local rejeu            -- sorties de l'exécution reprise, tant que dure la phase de rejeu
local rejoues = {}     -- ids rejoués pendant cette exécution
local dernier_id = ""  -- id du dernier appel d'outil : l'id suivant en dépend (chaînage)
local nb_appels = 0
local debut
local memoire = { status = "ok", data = "", steps = json.array() }  -- dernier message (mode autonome)
local resultats = {}                                                -- results (mode autonome)
local produits = setmetatable({}, { __mode = "k" })                 -- messages créés par ok() / fail()
-- L'état de chaque workflow (dernière réussite, essais, déclencheur) est dans <dossier du script>/executions/last_run.json :
-- registre.lua
local REESSAI = 30 * 60                        -- après un échec : nouvel essai 30 min plus tard, puis 1 h, 2 h…
local regle_every                              -- { texte, regle } : posée par every, appliquée par start_workflow
local declencheur                              -- règle posée par every_new_file… (declencheurs.lua), appliquée par
                                               -- start_workflow ; plusieurs déclencheurs : combinés (OR) par lui
local regles_declencheurs = {}                 -- les règles déclarées, dans l'ordre
local garde_verrou                             -- retire le verrou du workflow quand Lua se ferme (voir verrouiller)
local reserve                                  -- { raison } : posée par manual, appliquée par start_workflow

-- Options de lancement, retirées de arg (le script ne les voit pas) :
--   --now   exécuter maintenant, même si every dit que ce n'est pas l'heure (avec un déclencheur : sans attendre
--           check, hours, days, at_most ni la fin d'un délai après échec ; mais pas sans événement)
--   --auto  lancé par le planificateur : rien n'est affiché quand ce n'est pas l'heure ou qu'il n'y a rien de
--           nouveau, et un script sans every ni déclencheur ne s'exécute pas
--   --force exécuter un workflow réservé aux lancements à la main (manual) ; vaut aussi --now
--   --verbose avec --auto (start_all dans un terminal) : la raison d'un arrêt est affichée quand même (◷ …)
local lancement = {}
for i = #(arg or {}), 1, -1 do
  if arg[i] == "--now" or arg[i] == "--auto" or arg[i] == "--force" or arg[i] == "--verbose" then
    lancement[arg[i]:sub(3)] = true
    table.remove(arg, i)
  end
end
if lancement.force then lancement.now = true end
if lancement.auto then lancement.force = nil end         -- le planificateur ne force jamais rien
local bavard = not lancement.auto or lancement.verbose   -- afficher pourquoi le workflow ne s'exécute pas
-- Conseil « pour l'exécuter : … » : seulement à la main (le planificateur n'en a que faire)
local function conseil(texte) if not lancement.auto then print(texte) end end
require("notification").auto = lancement.auto == true   -- planificateur : personne au clavier pour répondre

local function copie(v) return json.decode(json.encode(v)) end
local function horodatage() return os.date("!%Y-%m-%dT%H:%M:%SZ", os.time()) end

-- Copie d'un message remis au script ou à un outil : la modifier n'a aucun effet.
-- data n'est recopié que si c'est une table (une chaîne ne se modifie pas) ; steps, si demandé, est
-- recopié en surface : les étapes terminées ne changent plus, inutile de tout réencoder en JSON.
local function copie_message(m, avec_steps)
  local c = { status = m.status, errorMessage = m.errorMessage,
              data = type(m.data) == "table" and copie(m.data) or m.data }
  if avec_steps then c.steps = table.move(m.steps, 1, #m.steps, 1, json.array()) end
  return c
end

local function lire_etat()
  local f = assert(io.open(suivi.fichier, "rb"))
  local etat = json.decode(f:read("a"))
  f:close()
  return etat
end

local function ecrire_etat(etat)
  local f = assert(io.open(suivi.fichier, "wb"))
  f:write(json.encode(etat), "\n")
  f:close()
end

local lire_derniers, noter = registre.entree, registre.noter   -- entrée d'un workflow dans last_run.json

-- Prochaine exécution d'un workflow planifié, d'après le début de son dernier essai, réussi ou non (à défaut :
-- son last_run) : un essai en cours a déjà pris sa place. Après un échec, nouvel essai 30 min plus tard, puis
-- 1 h, 2 h… (au plus tard à la date normale). Renvoie la date, et vrai s'il s'agit d'un nouvel essai.
local function prochaine_execution(nom)
  local e = lire_derniers(nom)
  local essai, reussite = planning.epoch(e.attempt), planning.epoch(e.lastRun)
  local base = essai
  if reussite and (not base or reussite > base) then base = reussite end
  local date = planning.prochaine(regle_every.regle, base)
  local echec = planning.epoch(e.failedAt)
  if (e.failures or 0) > 0 and echec and (not essai or echec >= essai) then   -- le dernier essai a échoué
    local nouvel_essai = math.floor(echec + REESSAI * 2 ^ math.min(e.failures - 1, 10))
    if nouvel_essai < date then return nouvel_essai, true end
  end
  return date, false
end

local quand = planning.quand   -- "le 20/12/2026 à 10:42"

-- Interpréteur qui a lancé le script (arg[-1], ou avant s'il a reçu des options)
local function interpreteur()
  local i = -1
  while arg and arg[i - 1] do i = i - 1 end
  return arg and arg[i] or "lua5.4"
end

-- Empreinte FNV-1a 64 bits, en 16 caractères hexadécimaux
local function empreinte(s)
  local h = 0xcbf29ce484222325
  for i = 1, #s do
    h = (h ~ s:byte(i)) * 0x100000001b3
  end
  return ("%016x"):format(h)
end

-- Fonction standard : empreinte d'un texte (FNV-1a 64 bits), 16 caractères hexadécimaux. Le même texte donne
-- toujours la même empreinte ; elle identifie, elle ne protège pas (pas une fonction cryptographique).
function hash(texte)
  return empreinte(tostring(texte))
end

-- id = empreinte de l'id précédent + nom de l'outil + argument (le texte tel quel, sinon sa forme JSON).
-- Chaîné à l'appel précédent : deux appels identiques n'ont jamais le même id, et supprimer, déplacer
-- ou ajouter une étape change l'id de toutes les suivantes (elles seront réexécutées en reprise).
local function identifiant(nom, argument)
  if type(argument) == "table" and argument.status then argument = argument.data end -- un message : seul data compte
  local texte = type(argument) == "string" and argument or (argument == nil and "" or json.encode(argument))
  dernier_id = empreinte(dernier_id .. "\0" .. nom .. "\0" .. texte)
  return dernier_id
end

-- Texte sur une ligne, tronqué à 60 caractères (avec …)
local function abreger(texte)
  texte = tostring(texte):gsub("%s+", " ")
  if (utf8.len(texte) or #texte) > 60 then
    texte = texte:sub(1, (utf8.len(texte) and utf8.offset(texte, 60) or 60) - 1) .. "…"
  end
  return texte
end

-- "read_file" + "exemples/reunion.txt" -> "read file : exemples/reunion.txt" (détail tronqué à 60 caractères)
local function libelle(nom, argument)
  local texte = nom:gsub("_", " ")
  local detail = argument
  if type(argument) == "table" then
    detail = argument.prompt or argument.path or argument.to or argument.title or argument.question or argument.since
      or argument.command or (type(argument.args) == "table" and table.concat(argument.args, " "))
      or argument.name or argument.base or nil
  end
  if detail == nil or type(detail) == "table" then return texte end
  return texte .. " : " .. abreger(detail)
end

-- Fonction standard (pas un outil : ni étape, ni suivi) : contenu d'un fichier, ou nil s'il n'existe pas.
-- Lu en binaire : les octets exacts, sous Linux comme sous Windows. Chemin relatif : depuis le workdir.
function read_text(chemin)
  local f = io.open(travail.chemin(chemin), "rb")
  if not f then return nil end
  local texte = f:read("a")
  f:close()
  return texte
end

-- Dossier du script, en chemin absolu (ex. pour lire un fichier livré avec lui : script_dir .. "/modele.txt")
script_dir = arg and arg[0] and travail.complet(arg[0]):match("^(.*)[/\\]") or travail.lancement()

-- Dossier des exécutions (JSON de chaque exécution, last_run.json, verrous) : executions/ dans le dossier du script
-- (workflows/executions), écrit relatif au dossier de lancement quand il est dessous
local EXECUTIONS = (function()
  local base = travail.lancement():gsub("[/\\]$", "")
  if script_dir == base then return "executions" end
  if script_dir:sub(1, #base + 1) == base .. "/" then return script_dir:sub(#base + 2) .. "/executions" end
  return script_dir .. "/executions"
end)()
registre.placer(EXECUTIONS)

-- Fonction standard : chemin vu depuis le dossier où le script a été lancé (ex. un argument de la ligne de commande),
-- en chemin absolu ; les outils le lisent alors là, et non dans le workdir
function launch_path(chemin)
  return travail.complet(tostring(chemin))
end

function ok(data)
  local m = { status = "ok", data = data == nil and "" or data }
  produits[m] = true
  return m
end

function fail(texte)
  texte = tostring(texte or "")
  local m = { status = "error", data = "", errorMessage = texte ~= "" and texte or "erreur inconnue" }
  produits[m] = true
  return m
end

-- Partie standard commune à tous les outils.
-- options.affichage = true : l'outil ne fait qu'afficher (ex. show). Lors d'une reprise, il est refait au
-- lieu d'être sauté, pour revoir ce qui va être validé ; sa sortie enregistrée reste utilisée.
-- L'appel renvoie le message, puis la réponse d'un humain s'il y en a une (ask, confirm).
function tool(nom, travail, options)
  return function(argument)
    if not suivi then
      if regle_every or declencheur or reserve then
        error((declencheur and declencheur.nom or regle_every and "every" or "manual")
          .. " doit être suivi de start_workflow, avant le premier outil", 2)
      end
      if lancement.auto then                                 -- planificateur : sans every, rien ne s'exécute
        if bavard then print(("◷ %s : ni start_workflow ni every, à lancer à la main"):format(
          tostring(arg and arg[0] or "?"):match("([^/\\]+)%.lua$") or "script")) end
        os.exit(0, true)
      end
    end
    nb_appels = nb_appels + 1
    local etat = suivi and lire_etat()                      -- mode suivi : relu depuis le JSON
    local dernier = etat and etat.previous or memoire       -- dernier message
    local entree = copie_message(dernier)
    if type(argument) == "table" and argument.data ~= nil and argument.status == nil then
      entree.data = argument.data                           -- donnée fournie pour cet appel
    end
    local steps = dernier.steps                             -- le journal, complété à chaque appel
    entree.steps = steps
    local etape = { label = libelle(nom, argument), startedAt = horodatage() }
    steps[#steps + 1] = etape
    local t0, msg, reponse = os.time()   -- reponse : celle d'un humain (ask, confirm), ou nil

    local bon, id = pcall(identifiant, nom, argument)
    if not bon then
      print("▶ " .. etape.label)
      msg = fail(nom .. " : argument invalide (" .. tostring(id) .. ")")
    elseif rejeu and rejeu[id] then
      -- Reprise : l'outil a déjà réussi, on renvoie sa sortie précédente sans l'exécuter
      etape.id, etape.replayed, rejoues[id] = id, true, true
      msg, reponse = { status = "ok", data = rejeu[id].data }, rejeu[id].answer
      etape.answer = reponse
      print("↷ " .. etape.label .. "  (déjà fait, sortie précédente réutilisée)"
        .. (reponse ~= nil and ("  →  " .. abreger(reponse)) or ""))
      if options and options.affichage then pcall(travail, entree, argument) end  -- un affichage est refait
    else
      etape.id = id
      if rejeu then
        -- Première étape réexécutée : toutes les suivantes sont invalidées
        rejeu = nil
        for k in pairs(etat.outputs) do
          if not rejoues[k] then etat.outputs[k] = nil end
        end
      end
      etape.status = "running"
      print("▶ " .. etape.label)
      if etat then ecrire_etat(etat) end                    -- l'étape apparaît en running dans le JSON

      local reussi, res, obtenue = pcall(travail, entree, argument)
      if not reussi then msg = fail(nom .. " : " .. tostring(res))
      elseif not produits[res] then msg = fail(nom .. " : réponse invalide")
      elseif res.status == "ok" and not pcall(json.encode, res.data) then
        msg = fail(nom .. " : données non sérialisables en JSON")
      else
        msg = res
        if obtenue ~= nil then reponse = tostring(obtenue) end
      end
      etape.answer = reponse
    end

    etape.status, etape.endedAt = msg.status, horodatage()
    msg = { status = msg.status, data = msg.data, errorMessage = msg.errorMessage, steps = steps }
    if not etape.replayed then
      local duree = os.difftime(os.time(), t0)
      if msg.status == "ok" then
        print(("✓ %s  (%d s)%s"):format(etape.label, duree, reponse ~= nil and ("  →  " .. abreger(reponse)) or ""))
      else print(("✗ %s  (%d s)  →  %s"):format(etape.label, duree, msg.errorMessage)) end
    end

    -- results garde le dernier message de chaque outil, sans steps : l'historique est dans previous.steps
    local resultat = { status = msg.status, data = msg.data, errorMessage = msg.errorMessage }
    if etat then
      etat.previous, etat.results[nom] = msg, resultat
      if msg.status == "ok" and etape.id then
        etat.outputs[etape.id] = { status = "ok", data = msg.data, answer = reponse }
      end
      ecrire_etat(etat)
    else
      memoire, resultats[nom] = msg, resultat
    end
    results = {}
    for k, v in pairs(etat and etat.results or resultats) do results[k] = copie_message(v) end
    previous = copie_message(msg, true)
    if msg.status == "error" and suivi then                -- mode suivi : arrêt sur erreur
      local plus_tot
      local sans_reessai = etat.noRetry ~= nil and not etat.resumedAt   -- no_retry : pas de nouvel essai
      if regle_every and not sans_reessai then
        noter(etat.workflow, function(e) e.failures, e.failedAt = (e.failures or 0) + 1, horodatage() end)
        plus_tot = prochaine_execution(etat.workflow)
      end
      local note = etat.trigger
      if declencheur and note and note.source == declencheur.source and not etat.resumedAt then
        -- l'événement reviendra plus tard ; au dernier essai (ou après no_retry), il est mis de côté
        declencheurs.echec(declencheur, etat.workflow, note, msg.errorMessage, plus_tot, sans_reessai and etat.noRetry)
      elseif sans_reessai and regle_every then
        print(("✗ pas de nouvel essai (no_retry%s) ; prochaine exécution %s (every %q)"):format(
          etat.noRetry.reason and (" : " .. etat.noRetry.reason) or "", quand((prochaine_execution(etat.workflow))),
          regle_every.texte))
      elseif plus_tot then
        print(("↻ nouvel essai %s (every %q)"):format(quand(plus_tot), regle_every.texte))
      end
      os.exit(1, true)
    end
    return copie_message(msg, true), reponse
  end
end

-- Planification : every "1 day" avant start_workflow. Le workflow ne s'exécute que si son heure est venue ;
-- sinon start_workflow arrête le script, sans rien écrire (fréquences : planning.lua).
function every(frequence)
  if suivi then error("every doit être appelé avant start_workflow", 2) end
  if nb_appels > 0 then error("every doit être appelé avant le premier outil", 2) end
  if regle_every then error("every ne peut être appelé qu'une fois", 2) end
  local regle, erreur = planning.lire(frequence)
  if not regle then error("every : " .. erreur, 2) end
  regle_every = { texte = frequence, regle = regle }
end

-- manual "raison" : workflow réservé aux lancements à la main avec --force (ex. pendant ses essais), avec ou sans
-- every / déclencheur : sans --force, start_workflow arrête le script ; lancé par le planificateur, en silence.
function manual(raison)
  if suivi then error("manual doit être appelé avant start_workflow", 2) end
  if nb_appels > 0 then error("manual doit être appelé avant le premier outil", 2) end
  if reserve then error("manual ne peut être appelé qu'une fois", 2) end
  if raison ~= nil and type(raison) ~= "string" then error("manual : la raison est un texte (ou rien)", 2) end
  reserve = { raison = raison }
end

-- Déclencheurs : every_new_file "~/Notes" (etc.) avant start_workflow. Le workflow ne s'exécute qu'après un
-- événement ; sinon start_workflow arrête le script (declencheurs.lua, un fichier par déclencheur dans declencheurs/).
-- Plusieurs déclencheurs : l'un OU l'autre (un événement par exécution) ; start_workflow renvoie aussi le nom de
-- celui qui a lancé l'exécution.
for _, genre in ipairs(declencheurs.TYPES) do
  local nom = "every_" .. genre
  _G[nom] = function(argument)
    if suivi then error(nom .. " doit être appelé avant start_workflow", 2) end
    if nb_appels > 0 then error(nom .. " doit être appelé avant le premier outil", 2) end
    local bon, regle = pcall(declencheurs.declarer, genre, argument)
    if not bon then error(nom .. " : " .. tostring(regle), 2) end
    regles_declencheurs[#regles_declencheurs + 1] = regle
    declencheur = declencheur or regle
  end
end

-- start_all() : une passe du planificateur sur les autres workflows du dossier de ce script (ou de dossier) :
-- chacun s'exécute si son heure est venue (every) ou s'il s'est passé quelque chose (déclencheur), sinon rien.
-- Pour un script appelé chaque minute par la crontab, depuis le dossier du projet (.env) :
--   * * * * * cd /chemin/vers/projet && lua5.4 workflows/start_all.lua >> workflows/executions/planificateur.log 2>&1
-- Dans un terminal (ou avec --verbose) : chaque workflow examiné est affiché, avec la raison de son arrêt ; sous
-- cron (sortie vers un fichier), seuls ceux qui affichent quelque chose laissent une trace.
function start_all(dossier)
  if suivi then error("start_all s'appelle hors d'un workflow suivi (sans start_workflow)", 2) end
  local moi = arg and arg[0] and travail.complet(arg[0])
  local verbeux = lancement.verbose or (not systeme.windows and os.execute("[ -t 1 ]") == true)
  require("planificateur").passe(dossier and travail.complet(dossier) or script_dir, moi, verbeux)
end

-- memory "id" : mémoire du workflow, <dossier du script>/memoire/<id>/ (memoire.lua), gardée d'une exécution à
-- l'autre et partageable entre workflows (même id). Avant ou après start_workflow (l'id peut venir de l'entrée :
-- memory("projet/issue-" .. i.issue)), plusieurs possibles. Ses notes vont en contexte aux appels IA ; l'agent la
-- voit en /memoire/<id> et peut y écrire ; chaque appel d'agent y est résumé (journal/).
-- memory_dir(id) : son dossier (défaut : la première choisie), ex. read_emails { …, save_attachments = memory_dir() .. "/fichiers" }
local memoires_wf = require("memoire")
memoires_wf.RACINE = script_dir .. "/memoire"
function memory(id)
  local bon, raison = memoires_wf.valider(id)
  if not bon then error("memory : " .. raison, 2) end
  memoires_wf.ajouter(id)
end
function memory_dir(id)
  id = id or memoires_wf.ids[1]
  if not id then error("memory_dir : aucune mémoire choisie (memory \"id\" avant)", 2) end
  local bon, raison = memoires_wf.valider(id)
  if not bon then error("memory_dir : " .. raison, 2) end
  return memoires_wf.dossier(id)
end

-- no_retry "publié" (après start_workflow) : à partir d'ici, un échec ne donne plus de nouvel essai, l'exécution
-- ayant déjà eu des effets qu'un nouvel essai referait (push, PR, commentaire…). Avec un déclencheur, l'événement
-- est mis de côté (signalé, curseur avancé), même après un arrêt brutal ; avec every, la prochaine exécution est
-- à sa date normale. Une reprise à la main reste possible (son JSON, avec --force si besoin).
function no_retry(raison)
  if raison ~= nil and type(raison) ~= "string" then error("no_retry : la raison est un texte (ou rien)", 2) end
  if not suivi then error("no_retry doit être appelé après start_workflow", 2) end
  local etat = lire_etat()
  if etat.noRetry then return end
  etat.noRetry = { at = horodatage(), afterStep = #etat.previous.steps, reason = raison }
  ecrire_etat(etat)
  local note = etat.trigger
  if declencheur and note and note.source == declencheur.source and note.key and not etat.resumedAt then
    noter(etat.workflow, function(e)
      local t = e.trigger
      local tv = type(t) == "table" and t.source == note.source and t.attempts and t.attempts[note.key]
      if tv then tv.noRetry = raison or true end
    end)
  end
  print("  ⊘ no_retry" .. (raison and (" : " .. raison) or "") .. " — plus de nouvel essai en cas d'échec")
end

-- notify_by "telegram" (ou "telegram, slack", ou { "telegram", "email" }) : canaux des appels notify qui suivent ;
-- sans notify_by, la console. Un canal inconnu ou non configuré (.env) est une erreur, dès cet appel.
function notify_by(canaux)
  local bon, erreur = pcall(require("notification").choisir, canaux)
  if not bon then error("notify_by : " .. tostring(erreur), 2) end
end

-- Verrou du workflow (avec every ou un déclencheur) : il ne tourne jamais deux fois en même temps. Pris par
-- start_workflow, retiré quand Lua se ferme : fin du script, erreur, os.exit(…, true). Un verrou abandonné
-- (processus tué, machine éteinte) est repris (systeme.verrouiller). Déjà pris : arrêt, en silence avec --auto.
local function verrouiller(nom)
  local chemin = EXECUTIONS .. "/" .. nom .. ".lock"
  local pris, depuis = systeme.verrouiller(chemin, horodatage())
  if not pris then
    if bavard then
      local t = planning.epoch(depuis)
      print(("◷ %s : déjà en cours (depuis %s)"):format(nom, t and planning.heure(t) or "?"))
    end
    os.exit(0, true)
  end
  garde_verrou = setmetatable({}, { __gc = function() systeme.deverrouiller(chemin) end })
end

-- Active le suivi JSON ; reprend une exécution si un argument du script est un JSON d'exécution de ce workflow.
-- Renvoie l'entrée du workflow : celle passée ici, ou, avec un déclencheur, ce qui l'a déclenché.
function start_workflow(nom, entree)
  if suivi then error("start_workflow ne peut être appelé qu'une fois", 2) end
  if nb_appels > 0 then error("start_workflow doit être appelé avant le premier outil", 2) end
  if #regles_declencheurs > 1 then declencheur = declencheurs.combiner(regles_declencheurs) end
  if declencheur then
    if entree ~= nil then
      error(("avec %s, l'entrée du workflow est ce qui l'a déclenché : ne pas en passer à start_workflow")
        :format(declencheur.nom), 2)
    end
    local bon, erreur = pcall(declencheurs.controler, declencheur, nom)
    if not bon then error(declencheur.nom .. " : " .. tostring(erreur), 2) end
  end
  local planifie = regle_every ~= nil or declencheur ~= nil
  local args = arg or {}
  if reserve and not lancement.force then              -- manual : seulement à la main, avec --force (reprise comprise)
    if bavard then
      print(("◷ %s : réservé aux lancements à la main avec --force%s"):format(nom,
        reserve.raison and (" (" .. reserve.raison .. ")") or ""))
      conseil(("  pour l'exécuter : %s %s --force"):format(interpreteur(), args[0] or "<script>"))
    end
    os.exit(0, true)
  end

  local ancien, chemin
  for i = 1, #args do
    local f = io.open(args[i], "rb")
    local contenu = f and f:read("a")
    if f then f:close() end
    local bon, e = pcall(json.decode, contenu or "")
    if bon and type(e) == "table" and e.workflow and e.args and e.outputs then
      if e.workflow ~= nom then error("ce JSON appartient au workflow « " .. tostring(e.workflow) .. " »", 2) end
      ancien, chemin = e, args[i]
      break
    end
  end

  local etat
  if ancien then
    if planifie then                                    -- jamais en même temps qu'une autre exécution
      systeme.creer_dossier(EXECUTIONS)
      verrouiller(nom)
    end
    for i = #args, 1, -1 do args[i] = nil end           -- le script retrouve ses arguments d'origine
    for i, v in ipairs(ancien.args) do args[i] = v end
    etat = ancien
    etat.resumedAt = etat.resumedAt or json.array()
    etat.resumedAt[#etat.resumedAt + 1] = horodatage()
    etat.finishedAt, etat.results = nil, {}
    etat.previous = { status = "ok", data = etat.input, steps = json.array() }
    rejeu = copie(etat.outputs)
    suivi = { fichier = chemin }
  else
    if regle_every and not lancement.now then
      local date, reessai = prochaine_execution(nom)
      if os.time() < date then                          -- pas encore l'heure : arrêt, sans rien écrire
        if bavard then
          print(("◷ %s : %s %s (every %q)"):format(nom, reessai and "nouvel essai après échec prévu"
            or "pas encore l'heure, prochaine exécution", quand(date), regle_every.texte))
          conseil(("  pour l'exécuter maintenant : %s %s --now"):format(interpreteur(), args[0] or "<script>"))
        end
        os.exit(0, true)
      end
    elseif not planifie and lancement.auto then         -- planificateur : sans every ni déclencheur, rien ne s'exécute
      if bavard then print(("◷ %s : ni every ni déclencheur, à lancer à la main"):format(nom)) end
      os.exit(0, true)
    end
    -- Déclencheur qui accepte une entrée imposée (every_new_file : un fichier) et un argument au script : le workflow
    -- s'exécute aussitôt avec elle, sans examiner le déclencheur ni toucher à son curseur
    local impose = declencheur and declencheur.def.manuel and args[1] ~= nil and args[1] ~= ""
    if impose then
      local bon, valeur = pcall(declencheur.def.manuel, declencheur, args[1])
      if not bon then   -- argument faux (numéro inexistant…) : le message suffit, sans pile d'appels Lua
        io.stderr:write(("✗ %s : %s\n"):format(declencheur.nom_manuel or declencheur.nom, tostring(valeur)))
        os.exit(1, true)
      end
      entree = valeur
    end
    if declencheur and not impose and not lancement.now then   -- jours, heures, check, at_most
      local raison = declencheurs.attente(declencheur, lire_derniers(nom), os.time())
      if raison then
        if bavard then
          print(("◷ %s : %s"):format(nom, raison))
          conseil(("  pour vérifier maintenant : %s %s --now"):format(interpreteur(), args[0] or "<script>"))
        end
        os.exit(0, true)
      end
    end
    systeme.creer_dossier(EXECUTIONS)
    if planifie then verrouiller(nom) end
    local note
    if impose then                                      -- pas de source : ni curseur avancé, ni essais comptés
      -- libellé : l'entrée si c'est un texte (chemin), sinon l'argument tel quel (« dernier », « 265 »)
      note = { type = declencheur.nom_manuel or declencheur.nom, event = type(entree) == "string" and entree or tostring(args[1]), manual = true }
    elseif declencheur then
      local evenement = declencheurs.examiner(declencheur, nom, { auto = lancement.auto, now = lancement.now,
                                                                bavard = bavard })
      if not evenement then os.exit(0, true) end        -- rien de nouveau (le verrou est retiré à la fermeture)
      entree, note = evenement.entree, evenement.note
    elseif regle_every then
      noter(nom, function(e) e.attempt = horodatage() end)
    end
    local base = EXECUTIONS .. "/" .. nom .. "_" .. os.date("%Y-%m-%d_%H-%M-%S")
    local fichier, n = base .. ".json", 1
    local existe = io.open(fichier)
    while existe do                                     -- deux exécutions dans la même seconde
      existe:close()
      n = n + 1
      fichier = base .. "_" .. n .. ".json"
      existe = io.open(fichier)
    end
    local liste = json.array()
    for i = 1, #args do liste[i] = args[i] end
    if entree == nil then entree = "" end
    etat = { workflow = nom, script = args[0], args = liste, input = entree,
             startedAt = horodatage(), lastRun = lire_derniers(nom).lastRun,
             previous = { status = "ok", data = entree, steps = json.array() },
             results = {}, outputs = {}, trigger = note }
    suivi = { fichier = fichier }
  end
  last_run = etat.lastRun   -- en reprise : la valeur de la première exécution (mêmes id d'étape)
  -- Dossier de travail par défaut (cdc EF18) : ~/.cache/luawork/<nom> ; workdir peut le remplacer
  travail.workflow = nom
  travail.dossier = travail.racine() .. "/" .. nom
  systeme.creer_dossier(travail.dossier)
  -- Contexte des appels ai (outils/ai.lua) : le fichier .md à côté du script ; le script peut le changer
  -- Contexte des appels ai : context/<nom du script>.md à côté du script (avec context/_commun.md, ia.lua)
  if etat.script then
    local script = tostring(etat.script)
    local dossier, base = script:match("^(.*)[/\\]([^/\\]+)%.lua$")
    if not dossier then dossier, base = ".", script:gsub("%.lua$", "") end
    context_file = dossier .. "/context/" .. base .. ".md"
  else
    context_file = nil
  end

  debut = os.time()
  ecrire_etat(etat)
  previous, results = copie_message(etat.previous, true), {}
  print(("=== Workflow %s — %s ===%s"):format(nom, suivi.fichier, ancien and " (reprise)" or ""))
  local page = systeme.page_ansi()
  if page and page ~= "65001" then
    print(("⚠ Windows : page de codes %s, pas UTF-8 : un chemin avec des accents (ex. « Traités ») y serait mal "
      .. "écrit ; activer « Bêta : Utiliser Unicode UTF-8 » (intl.cpl, Administration), puis redémarrer"):format(page))
  end
  if etat.trigger then
    print(("◆ %s : %s%s"):format(etat.trigger.type or "déclencheur", tostring(etat.trigger.event),
      etat.trigger.manual and " (imposé en argument)" or ""))
  end
  return type(etat.input) == "table" and copie(etat.input) or etat.input, etat.trigger and etat.trigger.type
end

-- Dossier de travail (cdc EF18), après start_workflow et avant le premier outil :
--   workdir "chemin"                     un autre dossier (créé s'il manque ; relatif : depuis le dossier de lancement)
--   workdir { clone = url }              le dossier par défaut devient un clone de url, réservé au workflow :
--   workdir { "chemin", clone = url }    cloné s'il est vide ; refusé s'il contient autre chose qu'un clone de url.
--                                        Seul un tel clone peut être remis au propre par new_branch.
local workdir_pose = false
local verifier_clone = tool("workdir", function(input, argument)
  local dossier, url = argument.path, argument.clone
  local depot = require("depot")
  if #systeme.lister(dossier) == 0 then
    print("  clonage de " .. url)
    local _, err = depot.ok({ "clone", "--", url, dossier }, nil, { max_sortie = 100000 })
    if err then return fail(err) end
    return ok({ path = dossier, cloned = true })
  end
  local racine = depot.ok({ "rev-parse", "--show-toplevel" }, dossier)
  local origine = racine and depot.ok({ "remote", "get-url", "origin" }, dossier)
  local reel = travail.reel(dossier)
  if not racine or travail.reel(racine) ~= reel then
    return fail(dossier .. " n'est pas vide et n'est pas un dépôt git : clone impossible")
  end
  if origine ~= url then
    return fail(("%s est un clone de %s, pas de %s"):format(dossier, tostring(origine), url))
  end
  return ok({ path = dossier, cloned = false })
end)

function workdir(argument)
  if not suivi then error("workdir doit être appelé après start_workflow", 2) end
  if nb_appels > 0 then error("workdir doit être appelé avant le premier outil", 2) end
  if workdir_pose then error("workdir ne peut être appelé qu'une fois", 2) end
  local chemin, url
  if type(argument) == "table" then chemin, url = argument[1] or argument.path, argument.clone
  else chemin = argument end
  if chemin ~= nil and (type(chemin) ~= "string" or chemin == "") then error("workdir : chemin invalide", 2) end
  if url ~= nil and (type(url) ~= "string" or url == "") then error("workdir : clone doit être une adresse", 2) end
  workdir_pose = true
  if chemin then
    travail.dossier = travail.complet(chemin)
    systeme.creer_dossier(travail.dossier)
  end
  if not url then print("  workdir : " .. travail.dossier) end
  if url then
    travail.clone = url
    verifier_clone({ path = travail.dossier, clone = url })
  end
end

function end_workflow()
  if not suivi then return end
  local etat = lire_etat()
  etat.finishedAt = horodatage()
  ecrire_etat(etat)
  -- Déclencheur : son action (déplacer le fichier, accusé de réception), puis son curseur avance
  local note = declencheur and etat.trigger
  if note and note.source ~= declencheur.source then note = nil end   -- déclencheur modifié depuis
  local avance = note and declencheurs.avant_reussite(declencheur, etat.workflow, note, os.difftime(os.time(), debut))
  -- Exécution réussie : son début devient le last_run de ce workflow (jamais en arrière, ex. vieille reprise), et
  -- son JSON le lastExecution (every_success_of) ; avec every, les échecs précédents sont oubliés
  noter(etat.workflow, function(e)
    if etat.startedAt and (e.lastRun or "") < etat.startedAt then
      e.lastRun, e.lastExecution = etat.startedAt, suivi.fichier
    end
    if regle_every then e.failures, e.failedAt = nil, nil end
    if note then declencheurs.noter_reussite(declencheur, e, note, avance) end
  end)
  print(("=== Terminé : %d étapes, %d s — %s ==="):format(
    #etat.previous.steps, os.difftime(os.time(), debut), suivi.fichier))
  if regle_every then
    print(("◷ prochaine exécution %s (every %q)"):format(quand((prochaine_execution(etat.workflow))), regle_every.texte))
  end
end

previous, results = copie_message(memoire, true), {}

-- Chargement à la demande : lire le nom read_file charge outils/read_file.lua
setmetatable(_G, { __index = function(_, nom)
  if type(nom) == "string" and package.searchpath("outils." .. nom, package.path) then
    local outil = require("outils." .. nom)
    rawset(_G, nom, outil)
    return outil
  end
end })
