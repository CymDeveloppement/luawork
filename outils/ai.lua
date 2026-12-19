-- Envoie data à une API compatible OpenAI (OpenRouter, OpenAI, Mistral, Ollama…).
--   ai "consigne"   ou   ai { prompt = "consigne", data = "texte", model = "..." }
-- Configuration dans .env : AI_BASE_URL, AI_MODEL, AI_API_KEY (facultative pour un serveur local)
local json = require("json")
local shell = require("shell")
local env = require("env")

return tool("ai", function(input, argument)
  local prompt, model = argument, nil
  if type(argument) == "table" then prompt, model = argument.prompt, argument.model end
  local base = env.get("AI_BASE_URL")
  model = model or env.get("AI_MODEL")
  if not base then return fail("AI_BASE_URL manquant (fichier .env)") end
  if not model then return fail("AI_MODEL manquant (fichier .env)") end
  local cle = env.get("AI_API_KEY")

  -- Sans clé, une erreur de l'API vient en général de là : on le signale
  local function echec(texte)
    if not cle then texte = texte .. " (AI_API_KEY absente du fichier .env ?)" end
    return fail(texte)
  end

  local data = input.data
  if type(data) ~= "string" then data = json.encode(data) end
  local messages
  if data == "" then
    if not prompt then return fail("ni consigne ni donnée à envoyer") end
    messages = { { role = "user", content = prompt } }
  else
    messages = { { role = "system", content = prompt or "Tu es un assistant utile." },
                 { role = "user", content = data } }
  end

  local corps = shell.fichier_temp(json.encode({ model = model, messages = messages }))
  -- La clé passe par un fichier d'en-têtes : elle n'apparaît pas dans la liste des processus
  local entetes = shell.fichier_temp("Content-Type: application/json\n"
    .. (cle and ("Authorization: Bearer " .. cle .. "\n") or ""))
  local url = base:gsub("/+$", "") .. "/chat/completions"
  -- Délai maximal de 10 min : une API qui ne répond plus ne bloque pas le workflow indéfiniment
  local reponse = shell.executer("curl -sS --connect-timeout 30 --max-time 600 " .. shell.quote(url)
    .. " -H @" .. entetes .. " --data-binary @" .. corps .. " 2>&1")
  os.remove(corps)
  os.remove(entetes)

  local bon, res = pcall(json.decode, reponse)
  if not bon or type(res) ~= "table" then
    return echec("réponse illisible de l'API : " .. reponse:sub(1, 300))
  end
  if type(res.error) == "table" then
    return echec("erreur de l'API : " .. tostring(res.error.message or json.encode(res.error)))
  end
  local choix = type(res.choices) == "table" and res.choices[1]
  if not (choix and choix.message and choix.message.content) then
    return echec("réponse inattendue de l'API : " .. reponse:sub(1, 300))
  end
  return ok(choix.message.content)
end)
