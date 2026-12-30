-- Canal slack de notify : message posté par un webhook entrant de Slack (Incoming Webhook).
-- Configuration dans .env : SLACK_WEBHOOK, l'URL donnée par Slack (https://hooks.slack.com/services/…). Elle
-- suffit pour poster dans le canal Slack choisi à sa création : à garder secrète, comme un mot de passe.
local json = require("json")
local systeme = require("systeme")
local env = require("env")

local MAX = 39000          -- Slack coupe un texte de plus de 40 000 caractères

local function echapper(s) return (s:gsub("[&<>]", { ["&"] = "&amp;", ["<"] = "&lt;", [">"] = "&gt;" })) end

local function envoyer(notification)
  local url = env.get("SLACK_WEBHOOK")
  local texte = (notification.text or ""):gsub("%s+$", "")
  if (utf8.len(texte) or #texte) > MAX then
    texte = texte:sub(1, (utf8.len(texte) and utf8.offset(texte, MAX) or MAX + 1) - 1) .. "\n… (texte tronqué)"
  end
  texte = echapper(texte)
  if notification.title then
    texte = "*" .. echapper(notification.title) .. "*" .. (texte ~= "" and ("\n" .. texte) or "")
  end
  -- L'URL (secrète) est dans le fichier de configuration de curl, jamais sur la ligne de commande
  local sortie, reussi = systeme.curl {
    url = url,
    header = "Content-Type: application/json",
    data_binary = systeme.contenu(json.encode({ text = texte })),
    connect_timeout = 30,
    max_time = 60,
  }
  sortie = sortie:gsub("%s+$", "")
  if reussi and sortie == "ok" then return true end
  if sortie == "" then sortie = "réponse vide de Slack" end
  return nil, (sortie:gsub(url:gsub("%p", "%%%0"), "<webhook>"))   -- Slack répond ex. invalid_token, no_service
end

return { config = { "SLACK_WEBHOOK" }, envoyer = envoyer }
