-- Canal telegram : messages et questions par un bot Telegram (API Bot).
-- Configuration dans .env : TELEGRAM_TOKEN, le jeton du bot (donné par @BotFather), et TELEGRAM_CHAT_ID, le
-- destinataire (écrire au bot, puis lire "chat":{"id":…} dans https://api.telegram.org/bot<jeton>/getUpdates).
-- Notification (notify) : titre en gras ; un texte trop long part en plusieurs messages, coupés entre deux lignes,
-- numérotés (1/3)…
-- Question (ask, confirm) : ❓ et la question en gras, l'heure limite de la réponse, des boutons dessous (Oui /
-- Non, ou les options) ; avec free_text, une réponse écrite : « Répondre » à la question, ou un message envoyé
-- après elle. La réponse est cherchée toutes les 3 s (getUpdates) jusqu'à l'heure limite ; la question ne garde
-- alors que son texte et la réponse retenue (consignes et boutons disparaissent). Les mises à jour sont lues sans
-- être consommées : le bot peut servir en même temps à d'autres programmes (ex. tgn) ; chacun reconnaît les
-- réponses à ses propres questions (même message, même chat).
local json = require("json")
local systeme = require("systeme")
local env = require("env")
local planning = require("planning")

local LIMITE = 4096       -- caractères par message (après lecture du HTML), comptés en UTF-16 comme Telegram
local TITRE_MAX = 256     -- un titre plus long est coupé
local INTERVALLE = 3      -- secondes entre deux lectures des réponses
local BOUTON = "luawork:" -- début des données des boutons : luawork:1, luawork:2…

-- Taille d'un caractère pour Telegram : 2 hors du plan de base (ex. la plupart des émojis), sinon 1
local function taille(code) return code >= 0x10000 and 2 or 1 end

local function longueur(s)
  if not utf8.len(s) then return #s end                 -- texte non UTF-8 : compté en octets
  local n = 0
  for _, code in utf8.codes(s) do n = n + taille(code) end
  return n
end

-- Coupe une ligne trop longue en morceaux d'au plus max caractères, entre deux caractères
local function couper(ligne, max)
  local morceaux = {}
  if not utf8.len(ligne) then
    for i = 1, #ligne, max do morceaux[#morceaux + 1] = ligne:sub(i, i + max - 1) end
    return morceaux
  end
  local debut, n = 1, 0
  for pos, code in utf8.codes(ligne) do
    if n + taille(code) > max then
      morceaux[#morceaux + 1] = ligne:sub(debut, pos - 1)
      debut, n = pos, 0
    end
    n = n + taille(code)
  end
  morceaux[#morceaux + 1] = ligne:sub(debut)
  return morceaux
end

-- Découpe un texte en messages d'au plus max caractères, de préférence entre deux lignes
local function decouper(texte, max)
  local messages, courant, n = {}, nil, 0
  for ligne in (texte .. "\n"):gmatch("(.-)\r?\n") do
    for _, morceau in ipairs(longueur(ligne) > max and couper(ligne, max) or { ligne }) do
      local l = longueur(morceau)
      if courant and n + 1 + l <= max then
        courant, n = courant .. "\n" .. morceau, n + 1 + l
      else
        messages[#messages + 1] = courant
        courant, n = morceau, l
      end
    end
  end
  messages[#messages + 1] = courant
  return messages
end

-- Texte sur une ligne, coupé à max caractères (avec …)
local function abreger(s, max)
  s = s:gsub("%s+", " "):match("^ ?(.-) ?$")
  if longueur(s) > max then s = couper(s, max - 1)[1] .. "…" end
  return s
end

local function echapper(s) return (s:gsub("[&<>]", { ["&"] = "&amp;", ["<"] = "&lt;", [">"] = "&gt;" })) end

-- Retire un secret d'un message d'erreur
local function cacher(texte, secret) return (texte:gsub(secret:gsub("%p", "%%%0"), "<jeton>")) end

-- Appel d'une méthode de l'API Bot, corps en JSON. Le jeton fait partie de l'URL : elle est dans le fichier de
-- configuration de curl, jamais sur la ligne de commande. Renvoie le résultat (result), ou nil et l'erreur, sans
-- le jeton.
local function api(jeton, methode, corps, delai)
  local sortie, reussi = systeme.curl {
    url = "https://api.telegram.org/bot" .. jeton .. "/" .. methode,
    header = "Content-Type: application/json",
    data_binary = systeme.contenu(json.encode(corps)),
    connect_timeout = math.min(30, delai),
    max_time = delai,
  }
  local bon, reponse = pcall(json.decode, sortie)
  if not (bon and type(reponse) == "table") then
    sortie = sortie:gsub("%s+$", "")
    if reussi then sortie = "réponse illisible de Telegram : " .. sortie:sub(1, 200) end
    return nil, cacher(sortie, jeton)
  end
  if reponse.ok ~= true then
    local erreur = tostring(reponse.description or "refusé par Telegram")
    if reponse.error_code then erreur = erreur .. " (" .. tostring(reponse.error_code) .. ")" end
    return nil, cacher(erreur, jeton)
  end
  if reponse.result == nil then return true end
  return reponse.result
end

local function envoyer(notification)
  local jeton, chat = env.get("TELEGRAM_TOKEN"), env.get("TELEGRAM_CHAT_ID")
  local titre = notification.title
  if titre and longueur(titre) > TITRE_MAX then titre = couper(titre, TITRE_MAX - 1)[1] .. "…" end
  local texte = (notification.text or ""):gsub("%s+$", "")
  -- Place réservée en tête de chaque message : le titre, « (12/34) », la ligne vide qui suit
  local messages = decouper(texte, LIMITE - (titre and longueur(titre) or 0) - 16)

  for i, morceau in ipairs(messages) do
    local entete = titre and ("<b>" .. echapper(titre) .. "</b>") or ""
    if #messages > 1 then entete = entete .. (titre and " " or "") .. ("(%d/%d)"):format(i, #messages) end
    local corps = echapper(morceau)
    local message = (entete ~= "" and corps ~= "") and (entete .. "\n\n" .. corps) or (entete .. corps)
    local reussi, erreur = api(jeton, "sendMessage", { chat_id = chat, text = message, parse_mode = "HTML",
      link_preview_options = { is_disabled = true } }, 60)
    if not reussi then
      return nil, (#messages > 1 and ("message %d/%d : "):format(i, #messages) or "") .. erreur
    end
  end
  return true, #messages > 1 and (#messages .. " messages") or nil
end

-- Fin d'attente, lisible : "jusqu'à 09:42", ou "jusqu'au 21/12 à 09:42" si ce n'est pas aujourd'hui
local function jusqua(t)
  if os.date("%Y%m%d", t) == os.date("%Y%m%d", os.time()) then return "jusqu'à " .. os.date("%H:%M", t) end
  return "jusqu'au " .. os.date("%d/%m", t) .. " à " .. os.date("%H:%M", t)
end

-- Pose une question (voir question.lua) et attend la réponse
local function demander(q)
  local jeton, chat = env.get("TELEGRAM_TOKEN"), env.get("TELEGRAM_CHAT_ID")
  local fin = os.time() + q.attente
  -- La question, puis ses consignes (comment répondre à un texte libre, jusqu'à quand), retirées à la fin
  local texte = "❓ <b>" .. echapper(q.texte) .. "</b>"
  local consignes = "\n<i>Réponse attendue " .. jusqua(fin) .. ".</i>"
  if q.libre then
    consignes = "\n<i>" .. (#q.choix > 0 and "Toucher un bouton, ou répondre à ce message."
      or "Répondre à ce message.") .. "</i>" .. consignes
  end
  -- Boutons : sur une ligne s'ils sont peu nombreux et courts (Oui / Non), sinon un par ligne. Sans boutons, le
  -- téléphone ouvre directement la réponse à la question (force_reply).
  local clavier = { force_reply = true, input_field_placeholder = "Réponse" }
  if #q.choix > 0 then
    local boutons, court, lignes = {}, #q.choix <= 3, {}
    for i, libelle in ipairs(q.libelles) do
      boutons[i] = { text = libelle, callback_data = BOUTON .. i }
      if longueur(libelle) > 12 then court = false end
    end
    if court then lignes[1] = boutons else for i, bouton in ipairs(boutons) do lignes[i] = { bouton } end end
    clavier = { inline_keyboard = lignes }
  end
  local question, erreur = api(jeton, "sendMessage", { chat_id = chat, text = texte .. consignes,
    parse_mode = "HTML", link_preview_options = { is_disabled = true }, reply_markup = clavier }, 60)
  if not question then return nil, erreur end
  local qid, qdate = type(question) == "table" and question.message_id, type(question) == "table" and question.date or 0
  if not qid then return nil, "réponse inattendue de Telegram : message sans numéro" end
  print("  telegram : question envoyée, réponse attendue " .. jusqua(fin))

  -- Fin de l'attente : la question ne garde que son texte, suivi de la réponse retenue (ou de son absence) ;
  -- consignes et boutons disparaissent
  local function clore(ligne)
    api(jeton, "editMessageText", { chat_id = chat, message_id = qid, text = texte .. "\n\n" .. ligne,
      parse_mode = "HTML", link_preview_options = { is_disabled = true } }, 20)
  end

  local signales = {}   -- réponses écrites non comprises, déjà signalées
  -- Réponse contenue dans une mise à jour, et son affichage ; rien si elle ne concerne pas cette question
  local function examiner(u)
    local cb = type(u) == "table" and u.callback_query
    if type(cb) == "table" and type(cb.message) == "table" and cb.message.message_id == qid
        and type(cb.message.chat) == "table" and tostring(cb.message.chat.id) == chat then
      local n = tostring(cb.data):match("^" .. BOUTON .. "(%d+)$")
      local i = n and math.tointeger(tonumber(n))
      if i and q.choix[i] then
        api(jeton, "answerCallbackQuery", { callback_query_id = cb.id, text = "Réponse reçue : " .. q.libelles[i] }, 20)
        return q.choix[i], q.libelles[i]
      end
    end
    local m = type(u) == "table" and u.message
    if type(m) ~= "table" or type(m.text) ~= "string" or type(m.chat) ~= "table" or tostring(m.chat.id) ~= chat then
      return nil
    end
    -- « Répondre » à la question, ou message envoyé après elle (hors commandes /…)
    local repond = type(m.reply_to_message) == "table" and m.reply_to_message.message_id == qid
    local apres = m.reply_to_message == nil and (tonumber(m.message_id) or 0) > qid
      and (tonumber(m.date) or 0) >= qdate and not m.text:find("^/")
    if not (repond or apres) then return nil end
    local reponse = q.interpreter(m.text)
    if reponse then return reponse, q.libelle(reponse) end
    if repond and not signales[m.message_id] then   -- seule une réponse explicite à la question est signalée
      signales[m.message_id] = true
      print("  telegram : réponse non comprise, ignorée : « " .. abreger(m.text, 60) .. " »")
      api(jeton, "sendMessage", { chat_id = chat, text = "Réponse non comprise. Réponses possibles : "
        .. q.possibles .. ".", reply_parameters = { message_id = m.message_id } }, 20)
    end
    return nil
  end

  local lue, derniere_erreur, pleine = false, nil, false
  while true do
    local mises_a_jour, err = api(jeton, "getUpdates", { limit = 100 }, 20)
    if type(mises_a_jour) == "table" then
      lue = true
      for _, u in ipairs(mises_a_jour) do
        local reponse, libelle = examiner(u)
        if reponse then
          clore("✅ " .. echapper(abreger(libelle, 200)))
          return reponse
        end
      end
      if #mises_a_jour >= 100 and not pleine then
        pleine = true
        print("  telegram : 100 mises à jour en attente chez Telegram ; les plus récentes, dont la réponse, restent "
          .. "invisibles tant que les anciennes ne sont pas confirmées (24 h au plus)")
      end
    else
      derniere_erreur = err
    end
    local reste = fin - os.time()
    if reste <= 0 then break end
    systeme.attendre(math.min(INTERVALLE, reste))
  end
  clore("⏱ Sans réponse" .. (q.defaut and (" : " .. echapper(abreger(q.libelle(q.defaut), 200)) .. " par défaut") or ""))
  if not lue then return nil, "Telegram injoignable pendant l'attente : " .. tostring(derniere_erreur), true end
  return nil, "pas de réponse en " .. planning.duree_texte(q.attente), true
end

-- api et echapper servent aussi au déclencheur every_telegram_command (declencheurs/telegram_command.lua)
return { config = { "TELEGRAM_TOKEN", "TELEGRAM_CHAT_ID" }, envoyer = envoyer, demander = demander,
         api = api, echapper = echapper }
