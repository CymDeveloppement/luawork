-- Questions posées à un humain par les outils ask et confirm : lecture de leur argument, compréhension d'une
-- réponse écrite, choix du canal.
-- La question part sur le PREMIER des canaux choisis (notify_by, ou channels pour un appel) qui sait poser une
-- question, c'est-à-dire qui a une fonction demander (console, telegram) ; la console est sautée quand le
-- planificateur lance le workflow (--auto) : personne n'est au clavier.
-- Sans réponse (délai dépassé, entrée standard fermée, aucun canal pour poser la question), c'est la réponse par
-- défaut (default) si elle est donnée, sinon une erreur. Un canal en panne (question non partie) est une erreur.
local notification = require("notification")
local planning = require("planning")

local M = {}

local ATTENTE = 3600            -- attente d'une réponse par défaut (Telegram ; la console attend sans limite)
local ATTENTE_MAX = 86400       -- garde-fou (Telegram n'impose pas de délai) : every ne descend pas sous un jour
                                -- (D28), et le planificateur ne lance rien d'autre pendant l'attente
local QUESTION_MAX = 2000       -- caractères
local OPTIONS_MAX, OPTION_MAX = 20, 100
local CLES = { question = true, options = true, free_text = true, wait = true, default = true, channels = true,
               data = true }
local OUI = { oui = true, o = true, yes = true, y = true }
local NON = { non = true, n = true, no = true }

local function nettoyer(s) return (s:gsub("%s+", " "):match("^ ?(.-) ?$")) end
local function longueur(s) return utf8.len(s) or #s end

-- ask { "Question ?", … } -> ask { question = "Question ?", … } : le label de l'étape montre alors la question
function M.normaliser(argument)
  if type(argument) ~= "table" or argument.question ~= nil or type(argument[1]) ~= "string" then return argument end
  local copie = {}
  for k, v in pairs(argument) do copie[k] = v end
  copie.question, copie[1] = argument[1], nil
  return copie
end

-- Réponse comprise dans un texte (ligne tapée, message), ou nil : oui / non (aussi o, n, yes, no) ; sinon le texte
-- d'un choix (majuscules indifférentes), puis son numéro ; sinon, avec free_text, le texte lui-même
local function interpreter(q, texte)
  if type(texte) ~= "string" then return nil end
  local t = nettoyer(texte)
  if t == "" then return nil end
  local l = t:lower()
  if q.oui_non then return OUI[l] and "oui" or NON[l] and "non" or nil end
  for _, choix in ipairs(q.choix) do
    if choix:lower() == l then return choix end
  end
  local n = math.tointeger(tonumber(t))
  if n and q.choix[n] then return q.choix[n] end
  if q.libre then return (texte:match("^%s*(.-)%s*$")) end
  return nil
end

-- Lit l'argument de ask, ou de confirm (confirmation = vrai : oui / non seulement, "Continuer ?" par défaut).
-- Renvoie la question, ou nil et l'erreur. Une question, pour les canaux :
--   texte      la question
--   choix      réponses possibles ({ "oui", "non" }, les options, ou rien pour un texte libre) ; libelles : leur
--              affichage (« Oui », « Non ») ; oui_non : vrai pour oui / non ; libre : réponse écrite acceptée
--   possibles  ces réponses en clair, pour un message d'aide : "oui, non"
--   attente    secondes ; defaut : réponse retenue faute de réponse, ou nil ; canaux : liste, ou nil
--   interpreter(texte) -> la réponse comprise, ou nil ; libelle(reponse) -> son affichage
function M.lire(argument, confirmation)
  local a = type(argument) == "table" and argument or { question = argument }
  for k in pairs(a) do
    if not CLES[k] then
      return nil, ("clé inconnue : %s (possibles : question, %swait, default, channels)"):format(tostring(k),
        confirmation and "" or "options, free_text, ")
    end
  end
  if confirmation and (a.options ~= nil or a.free_text ~= nil) then
    return nil, "options et free_text sont réservés à ask"
  end
  local texte = a.question
  if texte == nil and confirmation then texte = "Continuer ?" end
  if type(texte) ~= "string" or not texte:find("%S") then return nil, "question manquante" end
  texte = texte:match("^%s*(.-)%s*$")
  if longueur(texte) > QUESTION_MAX then return nil, "question trop longue (2 000 caractères au plus)" end

  if a.free_text ~= nil and type(a.free_text) ~= "boolean" then return nil, "free_text : true ou false" end
  local q = { texte = texte, choix = {}, libelles = {}, libre = a.free_text == true, attente = ATTENTE }
  if a.options ~= nil then
    local n = type(a.options) == "table" and #a.options or 0
    local cles = 0
    if type(a.options) == "table" then for _ in pairs(a.options) do cles = cles + 1 end end
    if n == 0 or cles ~= n then return nil, 'options : une liste de textes, ex. { "Envoyer", "Archiver" }' end
    if n > OPTIONS_MAX then return nil, "options : 20 au plus" end
    local vus = {}
    for i, option in ipairs(a.options) do
      if type(option) ~= "string" or not option:find("%S") then
        return nil, ("options : le choix n° %d n'est pas un texte"):format(i)
      end
      option = nettoyer(option)
      if longueur(option) > OPTION_MAX then return nil, ("options : « %s… » trop long (100 caractères au plus)"):format(
        option:sub(1, utf8.offset(option, 30) or 30)) end
      if vus[option:lower()] then return nil, ("options : « %s » en double"):format(option) end
      vus[option:lower()] = true
      q.choix[i], q.libelles[i] = option, option
    end
  elseif not q.libre then
    q.oui_non, q.choix, q.libelles = true, { "oui", "non" }, { "Oui", "Non" }
  end
  q.possibles = #q.choix > 0 and (table.concat(q.choix, ", ") .. (q.libre and ", ou un autre texte" or ""))
    or "un texte"
  q.interpreter = function(t) return interpreter(q, t) end
  q.libelle = function(reponse)
    for i, choix in ipairs(q.choix) do
      if choix == reponse then return q.libelles[i] end
    end
    return reponse
  end

  if a.wait ~= nil then
    local s, erreur = planning.duree(a.wait)
    if not s then return nil, "wait : " .. erreur end
    if s < 1 or s > ATTENTE_MAX then return nil, "wait : entre 1 s et 24 h" end
    q.attente = s
  end
  if a.default ~= nil then
    q.defaut = q.interpreter(a.default)
    if not q.defaut then
      return nil, ("default : %s n'est pas une réponse possible (%s)"):format(
        type(a.default) == "string" and ("« " .. a.default .. " »") or tostring(a.default), q.possibles)
    end
  end
  if a.channels ~= nil then
    q.canaux = notification.liste(a.channels)
    if #q.canaux == 0 then return nil, "channels : aucun canal" end
  end
  return q
end

-- Pose la question sur le premier canal qui le peut ; renvoie la réponse, ou nil et l'erreur
function M.poser(q)
  local motifs = {}
  local function par_defaut(motif)
    print(("  %s → réponse par défaut : %s"):format(motif, q.defaut))
    return q.defaut
  end
  for _, nom in ipairs(q.canaux or notification.choisis()) do
    local canal, erreur = notification.canal(nom)
    if not canal then return nil, nom .. " : " .. erreur end
    if type(canal.demander) ~= "function" then
      motifs[#motifs + 1] = nom .. " : ne pose pas de questions"
    elseif canal.clavier and notification.auto then
      motifs[#motifs + 1] = nom .. " : personne au clavier (lancé par le planificateur)"
    else
      local bon, reponse, detail, sans_reponse = pcall(canal.demander, q)
      if not bon then return nil, nom .. " : " .. tostring(reponse) end
      if reponse ~= nil then return reponse end
      detail = nom .. " : " .. tostring(detail or "erreur inconnue")
      if sans_reponse and q.defaut then return par_defaut(detail) end
      return nil, detail
    end
  end
  local motif = "aucun canal pour poser la question (" .. table.concat(motifs, " ; ") .. ")"
  if q.defaut then return par_defaut(motif) end
  return nil, motif
end

return M
