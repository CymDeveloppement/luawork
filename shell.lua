-- Petites aides pour appeler des commandes externes (curl) sans risque d'injection

local M = {}

-- Entoure une valeur de guillemets simples pour le shell
function M.quote(s)
  return "'" .. tostring(s):gsub("'", "'\\''") .. "'"
end

-- Écrit un contenu dans un fichier temporaire (droits 600) et renvoie son chemin
function M.fichier_temp(contenu)
  local chemin = os.tmpname()
  local f = assert(io.open(chemin, "w"))
  f:write(contenu)
  f:close()
  return chemin
end

-- Ligne de fichier netrc pour curl (--netrc-file) : identifiant et mot de passe entre guillemets,
-- pour accepter espaces, guillemets et antislashs (ex. mot de passe d'application Gmail « abcd efgh … »)
function M.netrc(machine, login, mdp)
  local function guillemets(s) return '"' .. tostring(s):gsub('[\\"]', "\\%0") .. '"' end
  return ("machine %s login %s password %s\n"):format(machine, guillemets(login), guillemets(mdp))
end

-- Exécute une commande et renvoie sa sortie et son succès
function M.executer(cmd)
  local p = assert(io.popen(cmd))
  local sortie = p:read("a")
  local ok = p:close()
  return sortie, ok
end

return M
