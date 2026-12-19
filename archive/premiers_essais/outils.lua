-- Bibliothèque d'exemple : un module Lua est une table qu'on retourne à la fin

local M = {}

-- Constante exposée
M.VERSION = "1.0"

-- Fonction privée : non ajoutée à M, donc invisible depuis l'extérieur
local function verifier_nombre(x)
  if type(x) ~= "number" then
    error("un nombre est attendu, reçu : " .. type(x), 3)
  end
end

function M.carre(x)
  verifier_nombre(x)
  return x * x
end

function M.moyenne(liste)
  if #liste == 0 then return nil end
  local somme = 0
  for _, v in ipairs(liste) do
    verifier_nombre(v)
    somme = somme + v
  end
  return somme / #liste
end

function M.saluer(nom)
  return "Bonjour, " .. (nom or "inconnu") .. " !"
end

-- Renvoie une copie de la chaîne avec la première lettre en majuscule
function M.capitaliser(s)
  return (s:gsub("^%l", string.upper))
end

return M
