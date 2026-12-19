-- Envoie l'entrée par email via SMTP (curl). Argument : destinataire(s), séparés par des virgules.
-- Le sujet est la première ligne de l'entrée (sans les "#").
-- Variables d'environnement : SMTP_SERVEUR, SMTP_USER, SMTP_MDP.
-- Si elles sont absentes, le mail est seulement enregistré dans brouillon.eml.
local shell = require("shell")

return function(texte, destinataires)
  if not destinataires then error("destinataire manquant", 0) end
  local serveur, user, mdp = os.getenv("SMTP_SERVEUR"), os.getenv("SMTP_USER"), os.getenv("SMTP_MDP")
  local sujet = (texte:match("^[^\n]*"):gsub("^#+%s*", ""))
  if sujet == "" then sujet = "Notes de réunion" end

  local mail = table.concat({
    "From: " .. (user or "moi@exemple.fr"),
    "To: " .. destinataires,
    "Subject: " .. sujet,
    "Content-Type: text/plain; charset=UTF-8",
    "",
    texte,
  }, "\r\n")

  if not (serveur and user and mdp) then
    local f = assert(io.open("brouillon.eml", "w"))
    f:write(mail)
    f:close()
    return "SMTP non configuré : email NON envoyé, enregistré dans brouillon.eml"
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
  local sortie, ok = shell.executer(cmd)
  os.remove(fichier_mail)
  os.remove(netrc)
  if not ok then error("échec de l'envoi : " .. sortie, 0) end
  return "email envoyé à " .. destinataires
end
