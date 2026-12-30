-- Demande une confirmation, oui ou non, sur le canal des questions (comme ask : la console par défaut, Telegram
-- avec notify_by "telegram"…). Transmet data inchangé si « oui » ; sinon error « annulé par l'utilisateur » (en
-- mode suivi, le workflow s'arrête avant la suite).
--   confirm "Envoyer ces notes ?"
--   confirm { "Envoyer ces notes ?", wait = "2 h", default = "non", channels = "telegram" }   (voir ask)
local question = require("question")

local etape = tool("confirm", function(input, argument)
  local q, erreur = question.lire(argument, true)
  if not q then return fail(erreur) end
  local reponse, err = question.poser(q)
  if not reponse then return fail(err) end
  if reponse ~= "oui" then return fail("annulé par l'utilisateur"), reponse end
  return ok(input.data), reponse
end)

return function(argument) return etape(question.normaliser(argument)) end
