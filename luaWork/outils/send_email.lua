-- Envoie data par email via SMTP (curl, module smtp.lua).
--   send_email "a@x.fr, b@y.fr"   ou   send_email { to = "a@x.fr", subject = "Notes" }
-- Sujet par défaut : première ligne de data (sans les "#").
-- Configuration dans .env : SMTP_SERVEUR, SMTP_USER, SMTP_MDP, SMTP_PORT, SMTP_CERTIFICAT (voir smtp.lua).
-- Sans serveur, utilisateur et mot de passe, le mail est seulement enregistré dans brouillon.eml.
local smtp = require("smtp")

return tool("send_email", function(input, argument)
  local destinataires, sujet = argument, nil
  if type(argument) == "table" then destinataires, sujet = argument.to, argument.subject end
  if type(destinataires) ~= "string" then return fail("destinataire manquant") end
  local adresses = smtp.adresses(destinataires)
  if #adresses == 0 then return fail("destinataire manquant") end
  if type(input.data) ~= "string" or input.data == "" then return fail("aucune donnée en entrée") end
  if type(sujet) ~= "string" then sujet = input.data:match("^[^\r\n]*"):gsub("^#+%s*", "") end
  sujet = sujet:gsub("[\r\n]+", " ")
  if sujet == "" then sujet = "Notes de réunion" end

  local mail = smtp.message(adresses, sujet, input.data)
  if #smtp.manquant() > 0 then
    local f = assert(io.open(require("travail").chemin("brouillon.eml"), "wb"))   -- binaire : les CRLF restent tels quels
    f:write(mail)
    f:close()
    return ok("SMTP non configuré : email NON envoyé, enregistré dans brouillon.eml")
  end

  local reussi, erreur = smtp.envoyer(adresses, mail)
  if not reussi then return fail("échec de l'envoi : " .. erreur) end
  return ok("email envoyé à " .. table.concat(adresses, ", "))
end)
