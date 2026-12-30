-- Surveillance d'un dossier, commune à every_new_file et every_file_update : options (le dossier, pattern,
-- recursive, existing), liste filtrée des fichiers, déplacement d'un fichier traité. Ce n'est pas un déclencheur.
-- Ignorés : les fichiers cachés (nom commençant par ., ou dans un dossier caché) et temporaires (*.part,
-- *.crdownload, *.tmp, *.swp, ~$*, *~).
local systeme = require("systeme")

local M = {}

local TEMPORAIRES = { "%.part$", "%.crdownload$", "%.tmp$", "%.swp$", "^~%$", "~$" }   -- noms en minuscules

-- Motif de nom de fichier ("*.pdf" : * et ?, majuscules indifférentes) → motif Lua
local function motif(glob)
  local p = glob:lower():gsub("[%^%$%(%)%%%.%[%]%+%-]", "%%%0"):gsub("%*", ".*"):gsub("%?", ".")
  return "^" .. p .. "$"
end

-- Options communes : o[1] le dossier (ou le fichier), pattern, recursive, existing
function M.lire(o, nom)
  if type(o[1]) ~= "string" or not o[1]:find("%S") then error(('dossier manquant : %s "~/dossier"'):format(nom), 0) end
  local r = { chemin = systeme.developper(o[1]) }
  if o.pattern ~= nil then
    local liste = type(o.pattern) == "table" and o.pattern or { o.pattern }
    if #liste == 0 then error('pattern : un motif ou une liste de motifs, ex. "*.pdf"', 0) end
    r.motifs, r.patterns = {}, {}
    for i, p in ipairs(liste) do
      if type(p) ~= "string" or not p:find("%S") then error('pattern : un motif est un texte, ex. "*.pdf"', 0) end
      r.motifs[i], r.patterns[i] = motif(p), p:lower()
    end
  end
  for _, cle in ipairs({ "recursive", "existing" }) do
    if o[cle] ~= nil and type(o[cle]) ~= "boolean" then error(cle .. " : true ou false", 0) end
  end
  r.recursive, r.existing = o.recursive == true, o.existing
  return r
end

-- Ce qui identifie la surveillance (si elle change, c'est une nouvelle première activation)
function M.source(r, nom)
  local s = nom .. " " .. r.chemin
  if r.patterns then
    local p = table.move(r.patterns, 1, #r.patterns, 1, {})
    table.sort(p)
    s = s .. " pattern=" .. table.concat(p, ",")
  end
  return s .. (r.recursive and " recursive" or "")
end

function M.joindre(dossier, nom)
  return dossier:find("[/\\]$") and (dossier .. nom) or (dossier .. "/" .. nom)
end

-- Vrai si le fichier (chemin relatif au dossier surveillé) est à prendre en compte
function M.retenu(r, nom)
  if ("/" .. nom):find("/%.") then return false end
  local base = nom:match("[^/]*$"):lower()
  for _, t in ipairs(TEMPORAIRES) do
    if base:find(t) then return false end
  end
  for _, d in ipairs(r.exclus or {}) do
    if nom:sub(1, #d + 1) == d .. "/" then return false end
  end
  if not r.motifs then return true end
  for _, m in ipairs(r.motifs) do
    if base:find(m) then return true end
  end
  return false
end

-- Fichiers retenus du dossier surveillé (voir systeme.fichiers ; chemin ajouté), et vrai si la liste est complète ;
-- error(raison, 0) si le dossier est absent
function M.lister(r)
  local liste, complet = systeme.fichiers(r.chemin, r.recursive)
  if not liste then error(complet, 0) end
  local retenus = {}
  for _, f in ipairs(liste) do
    if M.retenu(r, f.nom) then
      f.chemin = M.joindre(r.chemin, f.nom)
      retenus[#retenus + 1] = f
    end
  end
  return retenus, complet
end

-- Événements du plus ancien au plus récent : date de modification, puis nom
function M.trier(evenements)
  table.sort(evenements, function(a, b)
    if a.date ~= b.date then return a.date < b.date end
    return a.libelle < b.libelle
  end)
end

-- Dossier de destination : relatif au dossier surveillé, sauf chemin absolu ou commençant par ~
function M.destination(r, vers)
  if vers:find("^[/\\~]") or vers:find("^%a:") then return systeme.developper(vers) end
  return M.joindre(r.chemin, vers)
end

-- Destination à l'intérieur du dossier surveillé : son chemin relatif (à ne pas surveiller) ; nil sinon
function M.interieur(vers)
  if vers:find("^[/\\~]") or vers:find("^%a:") then return nil end
  return (vers:gsub("\\", "/"):gsub("^%./", ""):gsub("/+$", ""))
end

local function existe(chemin)
  local f = io.open(chemin, "rb")
  if f then f:close() end
  return f ~= nil
end

-- Déplace un fichier du dossier surveillé (nom : chemin relatif) dans le dossier vers, sous-dossiers compris ;
-- " (2)" est ajouté au nom s'il y existe déjà. Renvoie le nouveau chemin, ou nil et l'erreur.
function M.deplacer(r, nom, vers)
  local dossier = M.destination(r, vers)
  local sous = nom:match("^(.*)/[^/]*$")
  if sous then dossier = M.joindre(dossier, sous) end
  systeme.creer_dossier(dossier)
  local fichier = nom:match("[^/]*$")
  local radical, extension = fichier:match("^(.+)(%.[^.]*)$")
  if not radical then radical, extension = fichier, "" end
  local cible, n = M.joindre(dossier, fichier), 1
  while existe(cible) do
    n = n + 1
    if n > 999 then return nil, "trop de fichiers de ce nom dans " .. dossier end
    cible = M.joindre(dossier, ("%s (%d)%s"):format(radical, n, extension))
  end
  local ok, erreur = os.rename(M.joindre(r.chemin, nom), cible)
  if not ok then return nil, tostring(erreur) end
  return cible
end

return M
