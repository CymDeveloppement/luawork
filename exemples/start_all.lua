-- Exemple : lance, en une passe, les autres workflows du dossier de ce script qui ont every ou un déclencheur
-- (chacun décide s'il a quelque chose à faire). Fait pour être appelé chaque minute par la crontab, depuis le
-- dossier du projet (celui du .env) :
--   * * * * * cd /chemin/vers/lua_work && lua5.4 workflows/start_all.lua >> workflows/executions/planificateur.log 2>&1
-- Copier ce fichier dans workflows/ ; start_all "autre/dossier" : les workflows d'un autre dossier.
require "luaWork"
start_all()
