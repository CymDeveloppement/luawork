-- Envoie data à une API compatible OpenAI (OpenRouter, OpenAI, Mistral, Ollama…).
--   ai "consigne"   ou   ai { prompt = "consigne", data = "texte", model = "...", context = false }
-- Contexte : dans un workflow, context/_commun.md (commun à tous les workflows du dossier) puis context_file
-- (context/<workflow>.md, ex. workflows/context/resume_emails.md) sont envoyés avant la consigne à chaque appel ;
-- créés au premier appel s'ils n'existent pas. Leurs commentaires <!-- … --> ne sont pas envoyés.
-- context = false : appel sans contexte.
-- Configuration dans .env : AI_BASE_URL, AI_MODEL, AI_API_KEY (facultative pour un serveur local) ; appel dans ia.lua
local json = require("json")
local ia = require("ia")

return tool("ai", function(input, argument)
  local prompt, model = argument, nil
  if type(argument) == "table" then prompt, model = argument.prompt, argument.model end
  local modele, err = ia.verifier(model)
  if not modele then return fail(err) end

  local data = input.data
  if type(data) ~= "string" then data = json.encode(data) end
  if data == "" and not prompt then return fail("ni consigne ni donnée à envoyer") end

  -- Contexte du workflow (mode suivi), sauf context = false ; il précède la consigne
  local sans = type(argument) == "table" and argument.context == false
  local ctx, fichiers
  if not sans then ctx, fichiers = ia.contexte_workflow() end
  if ctx then print("  contexte : " .. fichiers) end

  local messages
  if data == "" then
    messages = { { role = "user", content = prompt } }
    if ctx then table.insert(messages, 1, { role = "system", content = ctx }) end
  else
    local consigne = prompt or "Tu es un assistant utile."
    if ctx then consigne = prompt and (ctx .. "\n\n---\n\n" .. prompt) or ctx end
    messages = { { role = "system", content = consigne }, { role = "user", content = data } }
  end

  local reponse, erreur = ia.appeler(messages, modele)
  if not reponse then return fail(erreur) end
  return ok(reponse)
end)
