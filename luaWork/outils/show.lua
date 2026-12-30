-- Affiche data, ou la valeur passée en argument (ex. show(results.read_file)). Transmet data inchangé.
-- Outil d'affichage : lors d'une reprise, il est refait, pour revoir ce qui va être validé.
local json = require("json")

return tool("show", function(input, valeur)
  if type(valeur) == "table" and valeur.status then valeur = valeur.data end  -- un message : on affiche son data
  if valeur == nil then valeur = input.data end
  print(type(valeur) == "string" and valeur or json.encode(valeur))
  return ok(input.data)
end, { affichage = true })
