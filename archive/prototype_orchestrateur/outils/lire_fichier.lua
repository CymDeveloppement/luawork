-- Lit un fichier texte. Argument : chemin du fichier (sinon l'entrée précédente)
return function(entree, chemin)
  chemin = chemin or entree
  if not chemin then error("aucun fichier indiqué", 0) end
  local f = assert(io.open(chemin))
  local texte = f:read("a")
  f:close()
  return texte
end
