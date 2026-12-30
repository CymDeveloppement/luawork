-- Tableau de bord des workflows : ce qui tourne, où en est chacun, les coûts (lecture seule : luaWork/tableau.lua).
--   lua5.4 tableau.lua            menu interactif (r : rafraîchir)
--   lua5.4 tableau.lua --help     les autres commandes
-- (Pas « luaWork.lua » : à la racine du projet, ce nom masquerait la bibliothèque pour require "luaWork".)
local dossier = debug.getinfo(1, "S").source:gsub("^@", ""):match("^(.*)[/\\]") or "."
local sep = package.config:sub(1, 1)
package.path = dossier .. sep .. "luaWork" .. sep .. "?.lua;" .. package.path
require("systeme").console_utf8()
os.exit(require("tableau").principal(arg, dossier .. sep .. "workflows"), true)   -- (depuis n'importe où)
