-- Script principal : importe la bibliothèque outils.lua

-- require cherche "outils.lua" dans le dossier courant (sans l'extension)
local outils = require("outils")

print("Bibliothèque outils version " .. outils.VERSION)

print(outils.saluer("alice"))
print(outils.saluer(outils.capitaliser("alice")))

print("5 au carré = " .. outils.carre(5))

local notes = { 12, 15, 9, 18 }
print("Moyenne des notes = " .. outils.moyenne(notes))

-- La fonction privée n'est pas accessible
print("verifier_nombre accessible ? ", outils.verifier_nombre ~= nil)

-- Gestion d'erreur avec pcall
local ok, err = pcall(outils.carre, "abc")
if not ok then
  print("Erreur attrapée : " .. err)
end
