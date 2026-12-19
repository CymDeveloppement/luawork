-- Petit script de démonstration Lua

-- Variables et chaînes
local nom = "Lua"
print("Bonjour depuis " .. nom .. " (" .. _VERSION .. ")")

-- Fonction
local function carre(x)
  return x * x
end

-- Boucle
for i = 1, 5 do
  print(i .. " au carré = " .. carre(i))
end

-- Table (liste) et parcours
local fruits = { "pomme", "banane", "cerise" }
for index, fruit in ipairs(fruits) do
  print(index, fruit)
end

-- Table (dictionnaire)
local personne = { nom = "Alice", age = 30 }
print(personne.nom .. " a " .. personne.age .. " ans")
