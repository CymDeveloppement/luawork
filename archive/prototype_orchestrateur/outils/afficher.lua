-- Affiche l'entrée, ou le résultat d'un outil précédent si un nom est donné en argument.
-- Renvoie l'entrée inchangée
local json = require("json")

return function(entree, nom, etat)
  local valeur = entree
  if nom then valeur = etat.resultats[nom] end
  print(type(valeur) == "string" and valeur or json.encode(valeur))
  return entree
end
