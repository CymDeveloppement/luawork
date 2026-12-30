-- every_telegram_command : une commande envoyée au bot Telegram (cdc.md EF14).
--   every_telegram_command "/resume"
--   every_telegram_command { "/resume", max_age = "1 h" }
-- Compte : un message du chat configuré (TELEGRAM_CHAT_ID ; dans un groupe, de n'importe quel membre) qui commence
-- par la commande (majuscules indifférentes, /resume@NomDuBot accepté), suivie d'un espace ou de rien. Entrée du
-- workflow : le texte qui suit la commande ("/resume 3" → "3", "" sans rien). Les mises à jour sont lues sans être
-- consommées, comme pour ask : le bot reste partageable avec d'autres programmes (ex. tgn).
-- Accusé de réception : « ▶ <workflow> lancé », en réponse à la commande, modifié à la fin en
-- « ✅ <workflow> terminé (12 s) » ou « ✗ <workflow> : <erreur> ». Une commande en échec n'est pas retentée : il
-- suffit de la renvoyer. Une commande de plus de max_age (1 h par défaut ; ex. ordinateur éteint quand elle a été
-- envoyée) est ignorée, avec une réponse. Plusieurs commandes en attente : une par exécution, la plus ancienne
-- d'abord. Curseur : { update_id } de la dernière commande traitée ou ignorée.
local env = require("env")
local planning = require("planning")
local telegram = require("canaux.telegram")

local M = { options = { "commande", max_age = true }, essais = 1 }

local MAX_AGE = 3600

local function config() return env.get("TELEGRAM_TOKEN"), env.get("TELEGRAM_CHAT_ID") end

function M.lire(o)
  local jeton, chat = config()
  local manque = {}
  if not jeton then manque[#manque + 1] = "TELEGRAM_TOKEN" end
  if not chat then manque[#manque + 1] = "TELEGRAM_CHAT_ID" end
  if #manque > 0 then error(table.concat(manque, ", ") .. " manquant (fichier .env)", 0) end
  local commande = type(o[1]) == "string" and o[1]:match("^%s*/?([%w_]+)%s*$")
  if not commande or #commande > 32 then
    error('commande invalide : every_telegram_command "/resume" (lettres, chiffres, _)', 0)
  end
  local r = { commande = commande:lower(), max_age = MAX_AGE }
  if o.max_age ~= nil then
    local s, erreur = planning.duree(o.max_age)
    if not s or s < 1 then error("max_age : " .. (erreur or "durée non comprise"), 0) end
    r.max_age = s
  end
  r.texte = "every_telegram_command /" .. commande
  r.source = "every_telegram_command /" .. r.commande
  return r
end

local nom_bot   -- nom du bot (getMe), demandé à la première commande /x@Nom rencontrée ; false si inconnu

-- Texte qui suit la commande, ou nil si le message n'est pas cette commande
local function argument(r, texte, jeton)
  local tete, reste = texte:match("^/(%S+)(.*)$")
  if not tete then return nil end
  local commande, bot = tete:match("^([^@]+)@(.+)$")
  if (commande or tete):lower() ~= r.commande then return nil end
  if bot then
    if nom_bot == nil then
      local moi = telegram.api(jeton, "getMe", {}, 20)
      nom_bot = type(moi) == "table" and type(moi.username) == "string" and moi.username:lower() or false
    end
    if nom_bot and bot:lower() ~= nom_bot then return nil end   -- commande adressée à un autre bot
  end
  return (reste:match("^%s*(.-)%s*$"))
end

function M.verifier(r, c, nom)
  local jeton, chat = config()
  local mises_a_jour, erreur = telegram.api(jeton, "getUpdates", { limit = 100 }, 20)
  if type(mises_a_jour) ~= "table" then error("Telegram injoignable : " .. tostring(erreur), 0) end
  local plus_grand, commandes = c and c.update_id or 0, {}
  for _, u in ipairs(mises_a_jour) do
    local id = type(u) == "table" and math.tointeger(u.update_id)
    if id then
      if id > plus_grand then plus_grand = id end
      local m = u.message
      if (c == nil or id > c.update_id) and type(m) == "table" and type(m.text) == "string"
          and type(m.chat) == "table" and tostring(m.chat.id) == chat then
        local texte = argument(r, m.text, jeton)
        if texte then commandes[#commandes + 1] = { id = id, message = m, texte = texte } end
      end
    end
  end
  if c == nil then return { evenements = {}, curseur = { update_id = plus_grand } } end   -- première activation

  table.sort(commandes, function(a, b) return a.id < b.id end)
  local curseur, evenements, maintenant = { update_id = c.update_id }, {}, os.time()
  for _, cmd in ipairs(commandes) do
    local age = maintenant - (tonumber(cmd.message.date) or 0)
    if #evenements == 0 and age > r.max_age then
      -- Trop ancienne : ignorée, avec une réponse ; le curseur la passe
      local texte = ("⏱ /%s ignorée : envoyée il y a %s"):format(r.commande, planning.environ(age))
      print(("◷ %s : %s"):format(nom, texte))
      local envoye, raison = telegram.api(jeton, "sendMessage", { chat_id = chat, text = texte,
        reply_parameters = { message_id = cmd.message.message_id, allow_sending_without_reply = true } }, 20)
      if not envoye then print("  ⚠ telegram : réponse non envoyée : " .. tostring(raison)) end
      curseur.update_id = cmd.id
    else
      evenements[#evenements + 1] = { cle = "u:" .. cmd.id, entree = cmd.texte, avance = cmd.id,
        libelle = "/" .. r.commande .. (cmd.texte ~= "" and (" " .. cmd.texte) or ""), message = cmd.message.message_id }
    end
  end
  return { evenements = evenements, curseur = curseur }
end

function M.avancer(c, id)
  return { update_id = math.max(c and c.update_id or 0, id) }
end

-- Accusé de réception, en réponse à la commande
function M.lancement(r, ev, nom)
  local jeton, chat = config()
  local accuse, erreur = telegram.api(jeton, "sendMessage", { chat_id = chat, text = "▶ " .. nom .. " lancé",
    reply_parameters = { message_id = ev.message, allow_sending_without_reply = true } }, 20)
  if type(accuse) ~= "table" or not math.tointeger(accuse.message_id) then
    print("  ⚠ telegram : accusé de réception non envoyé : " .. tostring(erreur or "réponse inattendue"))
    return nil
  end
  return { ack = math.tointeger(accuse.message_id) }
end

local function modifier(note, texte)
  local ack = type(note.info) == "table" and math.tointeger(note.info.ack)
  if not ack then return end
  local jeton, chat = config()
  local modifie, erreur = telegram.api(jeton, "editMessageText", { chat_id = chat, message_id = ack, text = texte }, 20)
  if not modifie then print("  ⚠ telegram : accusé de réception non modifié : " .. tostring(erreur)) end
end

function M.reussite(r, note, nom, duree)
  modifier(note, ("✅ %s terminé (%s)"):format(nom, planning.duree_texte(math.max(0, math.floor(duree)))))
  return note.advance
end

-- Échec (une commande n'est jamais retentée), ou arrêt brutal remarqué à la vérification suivante
function M.de_cote(r, note, nom, erreur)
  local texte = erreur and tostring(erreur):gsub("%s+", " ") or "interrompu"
  if utf8.len(texte) and utf8.len(texte) > 500 then texte = texte:sub(1, utf8.offset(texte, 500) - 1) .. "…" end
  modifier(note, ("✗ %s : %s"):format(nom, texte))
end

return M
