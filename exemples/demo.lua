-- Démo sans IA : extrait les actions d'une réunion
-- Lancement : lua5.4 exemples/demo.lua
require "luaWork"
start_workflow "demo"

-- Chemin relatif au script : les chemins relatifs des outils partent du workdir (~/.cache/luawork/demo)
read_file(script_dir .. "/reunion.txt")

-- Lua classique : aucune étape créée
local nb_mots = select(2, previous.data:gsub("%S+", ""))

extract_actions()
format_list(("Actions de la réunion (%d mots analysés)"):format(nb_mots))
save "actions.md"                -- écrit dans le workdir
show()

end_workflow()
