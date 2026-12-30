-- Envoi d'emails par SMTP (curl), commun à l'outil send_email et au canal email de notif.
-- Configuration dans .env : SMTP_SERVEUR, SMTP_USER, SMTP_MDP, et SMTP_PORT (facultatif) : 465 par défaut
-- (TLS dès la connexion), sinon STARTTLS (ex. 587). SMTP_CERTIFICAT (facultatif) : fichier du certificat d'un
-- serveur auto-signé (ex. Proton Mail Bridge, 127.0.0.1:1025).
local systeme = require("systeme")
local env = require("env")

local M = {}

local B64 = "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/"

local function base64(s)
  return (s:gsub("..?.?", function(bloc)
    local a, b, c = bloc:byte(1, 3)
    local n = a << 16 | (b or 0) << 8 | (c or 0)
    local function car(k) return B64:sub(k + 1, k + 1) end
    return car(n >> 18) .. car(n >> 12 & 63) .. (b and car(n >> 6 & 63) or "=") .. (c and car(n & 63) or "=")
  end))
end

-- Sujet non ASCII : encodé en =?UTF-8?B?...?= (RFC 2047), par morceaux de caractères entiers
local function encoder_sujet(sujet)
  if not sujet:find("[\128-\255]") then return sujet end
  local mots, morceau = {}, ""
  for c in sujet:gmatch("[\0-\127\192-\255][\128-\191]*") do
    if #morceau + #c > 45 then
      mots[#mots + 1] = morceau
      morceau = ""
    end
    morceau = morceau .. c
  end
  mots[#mots + 1] = morceau
  for i, m in ipairs(mots) do mots[i] = "=?UTF-8?B?" .. base64(m) .. "?=" end
  return table.concat(mots, "\r\n ")
end

-- Date au format des emails (RFC 5322), en UTC, quelle que soit la langue du système
local function date_email()
  local t = os.date("!*t")
  local jours = { "Sun", "Mon", "Tue", "Wed", "Thu", "Fri", "Sat" }
  local mois = { "Jan", "Feb", "Mar", "Apr", "May", "Jun", "Jul", "Aug", "Sep", "Oct", "Nov", "Dec" }
  return ("%s, %02d %s %d %02d:%02d:%02d +0000"):format(jours[t.wday], t.day, mois[t.month], t.year,
    t.hour, t.min, t.sec)
end

-- Adresses d'un texte "a@x.fr, b@y.fr" (séparées par des virgules ou des espaces)
function M.adresses(texte)
  local adresses = {}
  for adresse in tostring(texte or ""):gmatch("[^,%s]+") do adresses[#adresses + 1] = adresse end
  return adresses
end

-- Clés de configuration manquantes pour envoyer (liste vide si l'envoi est configuré)
function M.manquant()
  local manque = {}
  for _, cle in ipairs({ "SMTP_SERVEUR", "SMTP_USER", "SMTP_MDP" }) do
    if not env.get(cle) then manque[#manque + 1] = cle end
  end
  return manque
end

-- Texte complet de l'email (en-têtes, puis le texte) ; l'expéditeur est SMTP_USER
function M.message(adresses, sujet, texte)
  return table.concat({
    "From: " .. (env.get("SMTP_USER") or "moi@exemple.fr"),
    "To: " .. table.concat(adresses, ", "),
    "Subject: " .. encoder_sujet(sujet),
    "Date: " .. date_email(),
    "MIME-Version: 1.0",
    "Content-Type: text/plain; charset=UTF-8",
    "Content-Transfer-Encoding: 8bit",
    "",
    (texte:gsub("\r?\n", "\r\n")),     -- SMTP attend des fins de ligne CRLF
  }, "\r\n")
end

-- Envoie un email préparé par M.message ; renvoie vrai, ou nil et le message d'erreur
function M.envoyer(adresses, mail)
  local manque = M.manquant()
  if #manque > 0 then return nil, table.concat(manque, ", ") .. " manquant (fichier .env)" end
  local serveur, user, mdp = env.get("SMTP_SERVEUR"), env.get("SMTP_USER"), env.get("SMTP_MDP")
  local port = env.get("SMTP_PORT") or "465"
  -- Identifiants dans le fichier de configuration de curl : ils n'apparaissent pas dans la liste des processus
  local sortie, reussi = systeme.curl {
    url = (port == "465" and "smtps://" or "smtp://") .. serveur .. ":" .. port,
    ssl_reqd = true,                                   -- avec smtp:// : STARTTLS obligatoire
    cacert = env.get("SMTP_CERTIFICAT"),               -- serveur auto-signé : son certificat
    user = user .. ":" .. mdp,
    mail_from = user,
    mail_rcpt = adresses,
    upload_file = systeme.contenu(mail),
    connect_timeout = 30,
    max_time = 120,
  }
  if not reussi then
    local message = sortie:gsub("%s+$", "")
    if message:find("curl: (60)", 1, true) then
      message = message .. "\ncertificat du serveur refusé : s'il est auto-signé (ex. Proton Mail Bridge), voir "
        .. "SMTP_CERTIFICAT dans .env.example"
    end
    return nil, message
  end
  return true
end

return M
