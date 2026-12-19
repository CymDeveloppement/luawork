-- Renvoie la liste des lignes de data qui contiennent le mot "action"
local json = require("json")

return tool("extract_actions", function(input)
  if type(input.data) ~= "string" or input.data == "" then return fail("aucune donnée en entrée") end
  local actions = json.array()
  for ligne in input.data:gmatch("[^\n]+") do
    if ligne:lower():find("action") then
      actions[#actions + 1] = ligne:match("^%s*(.-)%s*$")
    end
  end
  return ok(actions)
end)
