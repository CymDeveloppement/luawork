-- Envoie data par email via SMTP (curl).
--   send_email "a@x.fr, b@y.fr"   ou   send_email { to = "a@x.fr", subject = "Notes" }
-- Sujet par défaut : première ligne de data (sans les "#").
-- Configuration dans .env : SMTP_SERVEUR, SMTP_USER, SMTP_MDP, et SMTP_PORT (facultatif) :
-- 465 par défaut (TLS dès la connexion), sinon STARTTLS (ex. 587).
-- Sans serveur, utilisateur et mot de passe, le mail est seulement enregistré dans brouillon.eml.
local shell = require("shell")
local env = require("env")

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

return tool("send_email", function(input, argument)
  local destinataires, sujet = argument, nil
  if type(argument) == "table" then destinataires, sujet = argument.to, argument.subject end
  if type(destinataires) ~= "string" then return fail("destinataire manquant") end
  if type(input.data) ~= "string" or input.data == "" then return fail("aucune donnée en entrée") end
  if type(sujet) ~= "string" then sujet = input.data:match("^[^\r\n]*"):gsub("^#+%s*", "") end
  sujet = sujet:gsub("[\r\n]+", " ")
  if sujet == "" then sujet = "Notes de réunion" end

  local serveur, user, mdp = env.get("SMTP_SERVEUR"), env.get("SMTP_USER"), env.get("SMTP_MDP")
  local mail = table.concat({
    "From: " .. (user or "moi@exemple.fr"),
    "To: " .. destinataires,
    "Subject: " .. encoder_sujet(sujet),
    "Date: " .. date_email(),
    "MIME-Version: 1.0",
    "Content-Type: text/plain; charset=UTF-8",
    "Content-Transfer-Encoding: 8bit",
    "",
    (input.data:gsub("\r?\n", "\r\n")),     -- SMTP attend des fins de ligne CRLF
  }, "\r\n")

  if not (serveur and user and mdp) then
    local f = assert(io.open("brouillon.eml", "w"))
    f:write(mail)
    f:close()
    return ok("SMTP non configuré : email NON envoyé, enregistré dans brouillon.eml")
  end

  local port = env.get("SMTP_PORT") or "465"
  local url = (port == "465" and "smtps://" or "smtp://") .. serveur .. ":" .. port  -- smtp:// + --ssl-reqd = STARTTLS
  local fichier_mail = shell.fichier_temp(mail)
  -- Identifiants passés via un fichier netrc : ils n'apparaissent pas dans la liste des processus
  local netrc = shell.fichier_temp(shell.netrc(serveur, user, mdp))
  local rcpt = {}
  for adresse in destinataires:gmatch("[^,%s]+") do
    rcpt[#rcpt + 1] = "--mail-rcpt " .. shell.quote(adresse)
  end
  local cmd = ("curl -sS --ssl-reqd --connect-timeout 30 --max-time 120 --url %s --netrc-file %s"
    .. " --mail-from %s %s --upload-file %s 2>&1")
    :format(shell.quote(url), netrc, shell.quote(user), table.concat(rcpt, " "), fichier_mail)
  local sortie, reussi = shell.executer(cmd)
  os.remove(fichier_mail)
  os.remove(netrc)
  if not reussi then return fail("échec de l'envoi : " .. sortie) end
  return ok("email envoyé à " .. destinataires)
end)
