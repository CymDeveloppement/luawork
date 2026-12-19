-- Envoie l'entrée à l'API Mistral. Argument : la consigne (prompt système).
-- Variables d'environnement : MISTRAL_API_KEY (obligatoire), MISTRAL_MODELE (facultatif)
local json = require("json")
local shell = require("shell")

return function(entree, consigne)
  local cle = os.getenv("MISTRAL_API_KEY")
  if not cle then error("variable d'environnement MISTRAL_API_KEY manquante", 0) end
  if type(entree) ~= "string" then entree = json.encode(entree) end

  local corps = shell.fichier_temp(json.encode({
    model = os.getenv("MISTRAL_MODELE") or "mistral-small-latest",
    messages = {
      { role = "system", content = consigne or "Tu es un assistant utile." },
      { role = "user", content = entree },
    },
  }))
  -- La clé passe par un fichier d'en-têtes : elle n'apparaît pas dans la liste des processus
  local entetes = shell.fichier_temp("Authorization: Bearer " .. cle .. "\nContent-Type: application/json\n")
  local reponse = shell.executer("curl -sS https://api.mistral.ai/v1/chat/completions -H @"
    .. entetes .. " --data-binary @" .. corps)
  os.remove(corps)
  os.remove(entetes)

  local ok, data = pcall(json.decode, reponse)
  if not ok or type(data) ~= "table" or not data.choices then
    error("réponse inattendue de l'API : " .. reponse, 0)
  end
  return data.choices[1].message.content
end
