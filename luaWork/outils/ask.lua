-- Pose une question à un humain et attend sa réponse, sur le canal des questions : le premier des canaux choisis par
-- notify_by qui sait en poser (la console par défaut, Telegram avec notify_by "telegram"). Transmet data inchangé ;
-- renvoie la réponse (texte), puis le message de l'étape.
--   if ask "Envoyer le résumé à l'équipe ?" == "oui" then … end          oui / non (aussi o, n, yes, no)
--   local choix = ask { "Que faire du résumé ?", options = { "Envoyer", "Archiver", "Rien" } }
--   local objet = ask { "Objet de l'email ?", free_text = true }          réponse écrite
--   ask { "Que faire ?", options = { "Envoyer", "Rien" }, free_text = true }   un choix, ou une réponse écrite
-- Autres clés : wait = "30 min" (attente sur Telegram : 1 h par défaut, 24 h au plus ; la console attend sans
-- limite), default = "non" (réponse retenue si personne ne répond), channels = "telegram" (pour cet appel).
-- Un choix est renvoyé tel qu'écrit dans options. En reprise, une question déjà répondue n'est pas reposée.
local question = require("question")

local etape = tool("ask", function(input, argument)
  local q, erreur = question.lire(argument)
  if not q then return fail(erreur) end
  local reponse, err = question.poser(q)
  if not reponse then return fail(err) end
  return ok(input.data), reponse
end)

return function(argument)
  local message, reponse = etape(question.normaliser(argument))
  return reponse, message
end
