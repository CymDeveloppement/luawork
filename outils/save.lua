-- Écrit data dans un fichier. Argument : chemin. Transmet data inchangé
local json = require("json")

return tool("save", function(input, path)
  if type(path) == "table" then path = path.path end
  if type(path) ~= "string" then return fail("chemin du fichier manquant") end
  local f, err = io.open(path, "w")
  if not f then return fail("écriture impossible : " .. err) end
  f:write(type(input.data) == "string" and input.data or json.encode(input.data), "\n")
  f:close()
  return ok(input.data)
end)
