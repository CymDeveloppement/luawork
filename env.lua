-- Configuration : lit le fichier .env (lignes CLE=valeur) du dossier courant.
-- Une variable d'environnement définie dans le shell est prioritaire sur le .env.
local M = {}
local valeurs = {}

local f = io.open(".env")
if f then
  for ligne in f:lines() do
    local cle, valeur = ligne:gsub("^%s*export%s+", ""):match("^%s*([%a_][%w_]*)%s*=%s*(.-)%s*$")
    if cle then
      local entre_guillemets = valeur:match('^"(.*)"$') or valeur:match("^'(.*)'$")
      valeurs[cle] = entre_guillemets or valeur:gsub("%s+#.*$", "")
    end
  end
  f:close()
end

-- Renvoie la valeur de la clé, ou nil si elle est absente ou vide
function M.get(cle)
  local v = os.getenv(cle)
  if v == nil or v == "" then v = valeurs[cle] end
  if v == "" then return nil end
  return v
end

return M
