-- Dossier de travail du workflow (workdir, cdc EF18) : les chemins relatifs des outils (read_file, save, run, agent,
-- git, commit_ai…) partent de lui. start_workflow le crée (~/.cache/luawork/<nom>) ; workdir le remplace.
-- Sans start_workflow (mode autonome), aucun : les chemins relatifs partent du dossier de lancement.
local systeme = require("systeme")

local M = {}

M.dossier = nil   -- chemin absolu du workdir, ou nil
M.clone = nil     -- adresse du dépôt quand le workdir est un clone réservé au workflow (workdir { clone = … })
M.branche = nil   -- branche posée par new_branch : celle de commit_ai, push, pull_request_ai
M.base = nil      -- branche de départ de new_branch (from) : la cible par défaut de pull_request_ai
M.pr = nil        -- adresse de la PR ouverte ou mise à jour par pull_request_ai : celle de comment_pr
M.workflow = nil  -- nom du workflow (start_workflow) : cité dans la signature de ce qui est publié sur GitHub

-- Vrai si le chemin est absolu (/x, ~, C:\x, \\serveur\x)
function M.absolu(chemin)
  return chemin:find("^[/\\]") ~= nil or chemin:find("^~") ~= nil or chemin:find("^%a:[/\\]") ~= nil
end

-- Dossier où le script a été lancé, en chemin absolu (calculé une fois)
local lancement
function M.lancement()
  if not lancement then
    lancement = systeme.executer(systeme.windows and "cd" or "pwd"):gsub("[\r\n]+$", "")
  end
  return lancement
end

-- Chemin absolu : ~ développé, un chemin relatif complété par base (défaut : le dossier de lancement)
function M.complet(chemin, base)
  chemin = systeme.developper(chemin)
  if M.absolu(chemin) then return chemin end
  chemin = chemin:gsub("^%./", "")
  return (base or M.lancement()):gsub("[/\\]$", "") .. "/" .. chemin
end

-- Chemin d'un outil : relatif au workdir s'il y en a un, sinon inchangé (~ développé)
function M.chemin(chemin)
  if type(chemin) ~= "string" then return chemin end
  if M.dossier then return M.complet(chemin, M.dossier) end
  return systeme.developper(chemin)
end

-- Chemin réel (liens symboliques résolus) d'un chemin existant ; Windows : inchangé
function M.reel(chemin)
  if systeme.windows then return chemin end
  local r = systeme.executer("realpath -e -- " .. systeme.argument(chemin)):gsub("[\r\n]+$", "")
  return r ~= "" and not r:find("^realpath:") and r or chemin
end

-- Racine des workdirs par défaut : LUAWORK_CACHE (.env ou environnement), sinon ~/.cache/luawork
-- (Windows : %LOCALAPPDATA%\luawork)
function M.racine()
  local env = require("env").get("LUAWORK_CACHE")
  if env then return M.complet(env) end
  if systeme.windows and os.getenv("LOCALAPPDATA") then return os.getenv("LOCALAPPDATA") .. "/luawork" end
  local maison = os.getenv("HOME")
  if maison and maison ~= "" then return maison .. "/.cache/luawork" end
  return systeme.dossier_temp() .. "/luawork"
end

return M
