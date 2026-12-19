-- Transforme une liste en Markdown. Argument : titre
return function(liste, titre)
  local lignes = { "# " .. (titre or "Liste"), "" }
  for _, element in ipairs(liste) do
    lignes[#lignes + 1] = "- " .. element
  end
  return table.concat(lignes, "\n")
end
