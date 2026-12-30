-- Outils utilisés seuls, sans suivi JSON
-- Lancement (depuis la racine du projet) : lua5.4 exemples/autonome.lua
require "luaWork"

local lu = read_file "exemples/reunion.txt"
print("Lignes lues : " .. select(2, lu.data:gsub("\n", "")))

local r = ai { prompt = "Traduis en anglais.", data = "Bonjour à tous" }
if r.status == "ok" then
  print(r.data)
else
  print("Échec : " .. r.errorMessage .. " (le script continue)")
end

-- Une donnée fournie directement à un outil
format_list { title = "Courses", data = { "pain", "lait" } }
show()
