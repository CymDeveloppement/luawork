-- Enregistre l'entrée dans un fichier. Argument : chemin. Renvoie l'entrée inchangée
local json = require("json")

return function(entree, chemin)
  if not chemin then error("chemin du fichier manquant", 0) end
  local f = assert(io.open(chemin, "w"))
  f:write(type(entree) == "string" and entree or json.encode(entree), "\n")
  f:close()
  return entree
end
