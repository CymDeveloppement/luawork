-- Lit un fichier texte. Argument : chemin du fichier
return tool("read_file", function(input, path)
  if type(path) == "table" then path = path.path end
  if type(path) ~= "string" then return fail("chemin du fichier manquant") end
  local f, err = io.open(path)
  if not f then return fail("fichier illisible : " .. err) end
  local texte = f:read("a")
  f:close()
  return ok(texte)
end)
