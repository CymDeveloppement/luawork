-- every_new_line : de nouvelles lignes dans un fichier, typiquement un journal (cdc.md EF14).
--   every_new_line "/var/log/app.log"
--   every_new_line { "/var/log/app.log", match = "ERROR" }   match : motif Lua ; les autres lignes sont passées
-- Entrée du workflow : le texte des nouvelles lignes complètes (séparées par \n), 1 000 au plus par exécution (la
-- suite à la suivante) ; une dernière ligne sans retour à la ligne attend d'être finie. Texte converti en UTF-8
-- valide (Windows-1252 si ce n'est pas de l'UTF-8), comme les emails.
-- Curseur : { position (en octets), generation } ; à la première activation, la fin du fichier. Un fichier plus court
-- que la position a été recommencé (rotation du journal) : lecture depuis le début, nouvelle génération (une
-- exécution d'une génération précédente, reprise plus tard, ne déplace plus le curseur). Les lignes écrites dans
-- l'ancien fichier entre la dernière vérification et la rotation sont perdues. Fichier absent : rien de nouveau ;
-- recréé, il est lu depuis le début.
local mime = require("mime")
local systeme = require("systeme")

local M = { options = { "fichier", match = true }, essais = 5 }

local MAX = 1000       -- lignes par exécution
local BLOC = 65536

function M.lire(o)
  if type(o[1]) ~= "string" or not o[1]:find("%S") then
    error('fichier manquant : every_new_line "/var/log/app.log"', 0)
  end
  local r = { chemin = systeme.developper(o[1]) }
  if o.match ~= nil then
    if type(o.match) ~= "string" or o.match == "" then error('match : un motif Lua est attendu, ex. "ERROR"', 0) end
    local bon, erreur = pcall(string.find, "", o.match)
    if not bon then error("match : motif invalide (" .. tostring(erreur):gsub("^.-:%d+: ", "") .. ")", 0) end
    r.match = o.match
  end
  r.texte = "every_new_line " .. o[1]
  r.source = "every_new_line " .. r.chemin .. (r.match and (" match=" .. r.match) or "")
  return r
end

function M.verifier(r, c)
  local f = io.open(r.chemin, "rb")
  if f then
    local _, erreur = f:read(0)                       -- échoue sur un dossier (Linux l'ouvre quand même)
    if erreur then
      f:close()
      error(("lecture impossible : %s (%s)"):format(r.chemin, erreur), 0)
    end
  else
    local parent = r.chemin:match("^(.*)[/\\][^/\\]+$")
    if parent and parent ~= "" then
      local p = systeme.info(parent)
      if not p or p.type ~= "dossier" then error("dossier absent : " .. parent, 0) end
    end
    local generation = c and c.generation or 0
    if c and c.position > 0 then generation = generation + 1 end
    return { evenements = {}, curseur = { position = 0, generation = generation }, remarque = "fichier absent" }
  end
  local taille = f:seek("end")
  if c == nil then                                    -- première activation : la fin du fichier
    f:close()
    return { evenements = {}, curseur = { position = taille, generation = 0 } }
  end
  local position, generation = c.position, c.generation or 0
  if taille < position then position, generation = 0, generation + 1 end   -- journal recommencé
  local curseur = { position = position, generation = generation }
  if taille == position then
    f:close()
    return { evenements = {}, curseur = curseur }
  end

  -- Lecture par blocs, ligne par ligne ; les lignes écartées par match font aussi avancer la position
  f:seek("set", position)
  local lignes, fin, reste = {}, position, ""
  while #lignes < MAX do
    local bloc = f:read(BLOC)
    if not bloc then break end
    reste = reste .. bloc
    local debut = 1
    while #lignes < MAX do
      local saut = reste:find("\n", debut, true)
      if not saut then break end
      local ligne = mime.utf8((reste:sub(debut, saut - 1):gsub("\r$", "")))
      fin, debut = fin + saut - debut + 1, saut + 1
      if not r.match or ligne:find(r.match) then lignes[#lignes + 1] = ligne end
    end
    reste = reste:sub(debut)
  end
  f:close()
  if #lignes == 0 then                                -- seulement des lignes écartées (ou pas encore finies)
    curseur.position = fin
    return { evenements = {}, curseur = curseur }
  end
  return {
    evenements = { { cle = ("pos:%d:%d"):format(generation, position), entree = table.concat(lignes, "\n"),
                     libelle = #lignes == 1 and "1 ligne" or (#lignes .. " lignes"),
                     avance = { position = fin, generation = generation } } },
    curseur = curseur,
  }
end

function M.avancer(c, a)
  if c and (c.generation or 0) == a.generation and a.position > c.position then
    return { position = a.position, generation = a.generation }
  end
  return c
end

return M
