-- Écrit data dans un fichier. Argument : chemin (relatif : depuis le workdir du workflow). Transmet data inchangé
-- Fichier écrit en binaire : les mêmes octets (fins de ligne LF) sous Linux et Windows.
local json = require("json")

return tool("save", function(input, path)
  if type(path) == "table" then path = path.path end
  if type(path) ~= "string" then return fail("chemin du fichier manquant") end
  local f, err = io.open(require("travail").chemin(path), "wb")
  if not f then return fail("écriture impossible : " .. err) end
  f:write(type(input.data) == "string" and input.data or json.encode(input.data), "\n")
  f:close()
  return ok(input.data)
end)
