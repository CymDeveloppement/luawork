-- Démo sans IA : extrait les actions d'une réunion
-- Lancement : lua5.4 workflows/demo.lua
require "outils"
start_workflow "demo"

read_file "exemples/reunion.txt"

-- Lua classique : aucune étape créée
local nb_mots = select(2, previous.data:gsub("%S+", ""))

extract_actions()
format_list(("Actions de la réunion (%d mots analysés)"):format(nb_mots))
save "actions.md"
show()

end_workflow()
