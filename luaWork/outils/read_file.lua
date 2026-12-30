-- Lit un fichier texte. Argument : chemin du fichier (relatif : depuis le workdir du workflow)
-- Fins de ligne Windows (CRLF) ramenées à LF : même texte quel que soit le système qui a écrit le fichier.
return tool("read_file", function(input, path)
  if type(path) == "table" then path = path.path end
  if type(path) ~= "string" then return fail("chemin du fichier manquant") end
  local f, err = io.open(require("travail").chemin(path), "rb")
  if not f then return fail("fichier illisible : " .. err) end
  local texte = f:read("a"):gsub("\r\n", "\n")
  f:close()
  return ok(texte)
end)
