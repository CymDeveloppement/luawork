-- Demande une confirmation (o/n). Argument : la question. Transmet data inchangé si "o"
return tool("confirm", function(input, question)
  if type(question) == "table" then question = question.question end
  io.write((question or "Continuer ?") .. " (o/n) ")
  io.flush()
  local reponse = io.read()
  if reponse and reponse:lower():match("^%s*o") then return ok(input.data) end
  return fail("annulé par l'utilisateur")
end)
