-- Renvoie la liste des lignes du texte qui contiennent le mot "action"
return function(texte)
  local actions = {}
  for ligne in texte:gmatch("[^\n]+") do
    if ligne:lower():find("action") then
      actions[#actions + 1] = ligne:match("^%s*(.-)%s*$")
    end
  end
  return actions
end
