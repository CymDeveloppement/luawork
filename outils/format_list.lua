-- Met une liste (data) en forme Markdown. Argument : titre
return tool("format_list", function(input, titre)
  if type(titre) == "table" then titre = titre.title end
  if type(input.data) ~= "table" then return fail("une liste est attendue en entrée") end
  local lignes = { "# " .. (titre or "Liste"), "" }
  for _, element in ipairs(input.data) do
    lignes[#lignes + 1] = "- " .. tostring(element)
  end
  return ok(table.concat(lignes, "\n"))
end)
