-- Bibliothèque d'outils avec suivi JSON facultatif (voir cdc.md)
--
--   require "outils"          -> chaque fichier outils/<nom>.lua devient une fonction globale <nom>
--   start_workflow "nom"      -> active le suivi JSON : executions/<nom>_<date>.json
--   end_workflow()            -> facultatif : clôture et résumé
--
-- Un outil s'écrit :  return tool("nom", function(input, argument) ... return ok(data) / fail(texte) end)
-- Un outil qui ne fait qu'afficher ajoute { affichage = true } : il est refait lors d'une reprise.

local json = require("json")

local suivi            -- { fichier = chemin } quand le mode suivi est actif
local rejeu            -- sorties de l'exécution reprise, tant que dure la phase de rejeu
local rejoues = {}     -- ids rejoués pendant cette exécution
local dernier_id = ""  -- id du dernier appel d'outil : l'id suivant en dépend (chaînage)
local nb_appels = 0
local debut
local memoire = { status = "ok", data = "", steps = json.array() }  -- dernier message (mode autonome)
local resultats = {}                                                -- results (mode autonome)
local produits = setmetatable({}, { __mode = "k" })                 -- messages créés par ok() / fail()

local function copie(v) return json.decode(json.encode(v)) end
local function horodatage() return os.date("!%Y-%m-%dT%H:%M:%SZ") end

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
  local f = assert(io.open(suivi.fichier))
  local etat = json.decode(f:read("a"))
  f:close()
  return etat
end

local function ecrire_etat(etat)
  local f = assert(io.open(suivi.fichier, "w"))
  f:write(json.encode(etat), "\n")
  f:close()
end

-- Empreinte FNV-1a 64 bits, en 16 caractères hexadécimaux
local function empreinte(s)
  local h = 0xcbf29ce484222325
  for i = 1, #s do
    h = (h ~ s:byte(i)) * 0x100000001b3
  end
  return ("%016x"):format(h)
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

-- "read_file" + "exemples/reunion.txt" -> "read file : exemples/reunion.txt" (détail tronqué à 60 caractères)
local function libelle(nom, argument)
  local texte = nom:gsub("_", " ")
  local detail = argument
  if type(argument) == "table" then
    detail = argument.prompt or argument.path or argument.to or argument.title or argument.question
  end
  if detail == nil or type(detail) == "table" then return texte end
  detail = tostring(detail):gsub("%s+", " ")
  if (utf8.len(detail) or #detail) > 60 then
    detail = detail:sub(1, (utf8.len(detail) and utf8.offset(detail, 60) or 60) - 1) .. "…"
  end
  return texte .. " : " .. detail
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
function tool(nom, travail, options)
  return function(argument)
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
    local t0, msg = os.time()

    local bon, id = pcall(identifiant, nom, argument)
    if not bon then
      print("▶ " .. etape.label)
      msg = fail(nom .. " : argument invalide (" .. tostring(id) .. ")")
    elseif rejeu and rejeu[id] then
      -- Reprise : l'outil a déjà réussi, on renvoie sa sortie précédente sans l'exécuter
      etape.id, etape.replayed, rejoues[id] = id, true, true
      msg = { status = "ok", data = rejeu[id].data }
      print("↷ " .. etape.label .. "  (déjà fait, sortie précédente réutilisée)")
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

      local reussi, res = pcall(travail, entree, argument)
      if not reussi then msg = fail(nom .. " : " .. tostring(res))
      elseif not produits[res] then msg = fail(nom .. " : réponse invalide")
      elseif res.status == "ok" and not pcall(json.encode, res.data) then
        msg = fail(nom .. " : données non sérialisables en JSON")
      else msg = res end
    end

    etape.status, etape.endedAt = msg.status, horodatage()
    msg = { status = msg.status, data = msg.data, errorMessage = msg.errorMessage, steps = steps }
    if not etape.replayed then
      local duree = os.difftime(os.time(), t0)
      if msg.status == "ok" then print(("✓ %s  (%d s)"):format(etape.label, duree))
      else print(("✗ %s  (%d s)  →  %s"):format(etape.label, duree, msg.errorMessage)) end
    end

    -- results garde le dernier message de chaque outil, sans steps : l'historique est dans previous.steps
    local resultat = { status = msg.status, data = msg.data, errorMessage = msg.errorMessage }
    if etat then
      etat.previous, etat.results[nom] = msg, resultat
      if msg.status == "ok" and etape.id then etat.outputs[etape.id] = { status = "ok", data = msg.data } end
      ecrire_etat(etat)
    else
      memoire, resultats[nom] = msg, resultat
    end
    results = {}
    for k, v in pairs(etat and etat.results or resultats) do results[k] = copie_message(v) end
    previous = copie_message(msg, true)
    if msg.status == "error" and suivi then os.exit(1) end   -- mode suivi : arrêt sur erreur
    return copie_message(msg, true)
  end
end

-- Active le suivi JSON ; reprend une exécution si un argument du script est un JSON d'exécution de ce workflow
function start_workflow(nom, entree)
  if suivi then error("start_workflow ne peut être appelé qu'une fois", 2) end
  if nb_appels > 0 then error("start_workflow doit être appelé avant le premier outil", 2) end
  local args = arg or {}

  local ancien, chemin
  for i = 1, #args do
    local f = io.open(args[i])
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
    os.execute("mkdir -p executions")
    local base = "executions/" .. nom .. "_" .. os.date("%Y-%m-%d_%H-%M-%S")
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
             previous = { status = "ok", data = entree, steps = json.array() },
             results = {}, outputs = {} }
    suivi = { fichier = fichier }
  end

  debut = os.time()
  ecrire_etat(etat)
  previous, results = copie_message(etat.previous, true), {}
  print(("=== Workflow %s — %s ===%s"):format(nom, suivi.fichier, ancien and " (reprise)" or ""))
end

function end_workflow()
  if not suivi then return end
  local etat = lire_etat()
  etat.finishedAt = horodatage()
  ecrire_etat(etat)
  print(("=== Terminé : %d étapes, %d s — %s ==="):format(
    #etat.previous.steps, os.difftime(os.time(), debut), suivi.fichier))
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
