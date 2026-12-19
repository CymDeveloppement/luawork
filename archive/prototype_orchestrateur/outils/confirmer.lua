-- Demande une confirmation (o/n). Arrête le workflow si la réponse n'est pas "o".
-- Argument : question. Renvoie l'entrée inchangée
return function(entree, question)
  io.write((question or "Continuer ?") .. " (o/n) ")
  io.flush()
  if io.read() ~= "o" then error("annulé par l'utilisateur", 0) end
  return entree
end
