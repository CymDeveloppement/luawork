-- Envoie data par email via SMTP (curl).
--   send_email "a@x.fr, b@y.fr"   ou   send_email { to = "a@x.fr", subject = "Notes" }
-- Sujet par défaut : première ligne de data (sans les "#").
-- Configuration dans .env : SMTP_SERVEUR, SMTP_USER, SMTP_MDP.
-- Si elles sont absentes, le mail est seulement enregistré dans brouillon.eml.
local shell = require("shell")
local env = require("env")

return tool("send_email", function(input, argument)
  local destinataires, sujet = argument, nil
  if type(argument) == "table" then destinataires, sujet = argument.to, argument.subject end
  if type(destinataires) ~= "string" then return fail("destinataire manquant") end
  if type(input.data) ~= "string" or input.data == "" then return fail("aucune donnée en entrée") end
  sujet = sujet or input.data:match("^[^\n]*"):gsub("^#+%s*", "")
  if sujet == "" then sujet = "Notes de réunion" end

  local serveur, user, mdp = env.get("SMTP_SERVEUR"), env.get("SMTP_USER"), env.get("SMTP_MDP")
  local mail = table.concat({
    "From: " .. (user or "moi@exemple.fr"),
    "To: " .. destinataires,
    "Subject: " .. sujet,
    "Content-Type: text/plain; charset=UTF-8",
    "",
    input.data,
  }, "\r\n")

  if not (serveur and user and mdp) then
    local f = assert(io.open("brouillon.eml", "w"))
    f:write(mail)
    f:close()
    return ok("SMTP non configuré : email NON envoyé, enregistré dans brouillon.eml")
  end

  local fichier_mail = shell.fichier_temp(mail)
  -- Identifiants passés via un fichier netrc : ils n'apparaissent pas dans la liste des processus
  local netrc = shell.fichier_temp(("machine %s login %s password %s\n"):format(serveur, user, mdp))
  local rcpt = {}
  for adresse in destinataires:gmatch("[^,%s]+") do
    rcpt[#rcpt + 1] = "--mail-rcpt " .. shell.quote(adresse)
  end
  local cmd = ("curl -sS --ssl-reqd --url %s --netrc-file %s --mail-from %s %s --upload-file %s 2>&1")
    :format(shell.quote("smtps://" .. serveur .. ":465"), netrc, shell.quote(user),
            table.concat(rcpt, " "), fichier_mail)
  local sortie, reussi = shell.executer(cmd)
  os.remove(fichier_mail)
  os.remove(netrc)
  if not reussi then return fail("échec de l'envoi : " .. sortie) end
  return ok("email envoyé à " .. destinataires)
end)
