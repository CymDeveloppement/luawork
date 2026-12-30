-- Canal email de notify : envoi par SMTP, avec la configuration de send_email (SMTP_*, voir smtp.lua).
-- Configuration dans .env : NOTIF_EMAIL, le ou les destinataires des notifications, séparés par des virgules.
-- Sujet : le titre de la notification, sinon la première ligne du texte. Pas de brouillon : sans SMTP, échec.
local smtp = require("smtp")
local env = require("env")

local function envoyer(notification)
  local adresses = smtp.adresses(env.get("NOTIF_EMAIL"))
  if #adresses == 0 then return nil, "aucune adresse dans NOTIF_EMAIL" end
  local texte = notification.text or ""
  local sujet = (notification.title or texte:match("^[^\r\n]*")):gsub("%s+", " "):match("^ ?(.-) ?$")
  if sujet == "" then sujet = "Notification" end
  if texte:match("^%s*$") then texte = sujet end
  return smtp.envoyer(adresses, smtp.message(adresses, sujet, texte))
end

return { config = { "NOTIF_EMAIL", "SMTP_SERVEUR", "SMTP_USER", "SMTP_MDP" }, envoyer = envoyer }
