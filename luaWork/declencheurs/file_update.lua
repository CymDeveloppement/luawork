-- every_file_update : un fichier modifié (cdc.md EF14).
--   every_file_update "~/notes/todo.md"
--   every_file_update { "~/notes", pattern = "*.md" }       un dossier : un fichier nouveau ou modifié par exécution
--   every_file_update { "~/export.csv", content = true }    le contenu décide (fichier réécrit à l'identique)
-- Mêmes options que every_new_file (pattern, recursive, existing), sauf move_to.
-- Changement : date de modification ou taille différente de la dernière version traitée ; avec content, empreinte du
-- contenu différente. Il compte une fois le fichier stable depuis une minute (un éditeur qui enregistre trois fois ne
-- donne qu'une exécution). Un fichier supprimé ne déclenche rien ; recréé, il compte comme modifié.
-- Entrée du workflow : le chemin du fichier. Première activation : les versions présentes sont la référence.
-- Curseur : { files = { [nom] = version traitée } } ; version : "date/taille", suivie de "|empreinte" avec content.
local systeme = require("systeme")
local dossier = require("declencheurs.dossier")

local M = { options = { "fichier", pattern = true, recursive = true, existing = true, content = true }, essais = 5 }

local STABLE = 60

function M.lire(o)
  if type(o[1]) ~= "string" or not o[1]:find("%S") then
    error('fichier manquant : every_file_update "~/fichier" (ou un dossier)', 0)
  end
  local r = dossier.lire(o, "every_file_update")
  if o.content ~= nil and type(o.content) ~= "boolean" then error("content : true ou false", 0) end
  r.content = o.content == true
  r.texte = "every_file_update " .. o[1]
  r.source = dossier.source(r, "every_file_update") .. (r.content and " content" or "")
  return r
end

-- Empreinte FNV-1a 64 bits du contenu d'un fichier ("" s'il est illisible)
local function empreinte(chemin)
  local f = io.open(chemin, "rb")
  if not f then return "" end
  local h = 0xcbf29ce484222325
  while true do
    local bloc = f:read(65536)
    if not bloc then break end
    for i = 1, #bloc do h = (h ~ bloc:byte(i)) * 0x100000001b3 end
  end
  f:close()
  return ("%016x"):format(h)
end

local function marque(version) return (version:match("^[^|]*")) end

-- Fichiers suivis : { nom, chemin, date, marque = "date/taille" }, la liste est-elle complète, un seul fichier
-- surveillé, et une remarque ; error(raison, 0) si la vérification est impossible
local function suivis(r)
  local i = systeme.info(r.chemin)
  if i and i.type == "dossier" then
    local liste, complet = dossier.lister(r)
    for _, f in ipairs(liste) do f.marque = f.marque .. "/" .. f.taille end
    return liste, complet, false
  end
  local nom = r.chemin:match("([^/\\]+)[/\\]*$") or r.chemin
  if i and i.type == "fichier" then
    return { { nom = nom, chemin = r.chemin, date = i.date, marque = i.marque .. "/" .. i.taille } }, true, true
  end
  local parent = r.chemin:match("^(.*)[/\\][^/\\]+[/\\]*$")
  if parent and parent ~= "" then
    local p = systeme.info(parent)
    if not p or p.type ~= "dossier" then error("dossier absent : " .. parent, 0) end
  end
  return {}, true, true, "fichier absent"
end

function M.verifier(r, c)
  local liste, complet, seul, remarque = suivis(r)
  local anciens = c and c.files or {}
  local gardes = {}
  if seul or not complet then                       -- un fichier seul garde sa version, même supprimé
    for nom, v in pairs(anciens) do gardes[nom] = v end
  end
  local reference = c == nil and not r.existing      -- première activation : les versions présentes
  local evenements, en_cours, limite = {}, 0, os.time() - STABLE
  for _, f in ipairs(liste) do
    local ancienne = anciens[f.nom]
    gardes[f.nom] = ancienne
    if reference then
      gardes[f.nom] = r.content and (f.marque .. "|" .. empreinte(f.chemin)) or f.marque
    elseif ancienne and marque(ancienne) == f.marque then
      -- inchangé
    elseif f.date > limite then
      en_cours = en_cours + 1
    else
      local version = r.content and (f.marque .. "|" .. empreinte(f.chemin)) or f.marque
      if ancienne and r.content and ancienne:match("|(.*)$") == version:match("|(.*)$") then
        gardes[f.nom] = version                      -- réécrit à l'identique : rien de nouveau
      else
        evenements[#evenements + 1] = { cle = f.nom .. "@" .. version, libelle = f.nom, entree = f.chemin,
                                        avance = { name = f.nom, version = version, previous = ancienne },
                                        date = f.date }
      end
    end
  end
  dossier.trier(evenements)
  return { evenements = evenements, curseur = { files = gardes },
           remarque = remarque or (en_cours > 0 and (en_cours .. " fichier(s) en cours de modification")) or nil }
end

-- La version traitée remplace celle que le curseur avait à la vérification ; s'il en a une autre depuis (reprise d'une
-- exécution ancienne, alors qu'une version plus récente a été traitée ou mise de côté), il la garde. Pas de
-- comparaison de dates : un fichier restauré (cp -p, rsync -t, archive) peut revenir à une date plus ancienne.
function M.avancer(c, a)
  local files = {}
  for nom, v in pairs(c and c.files or {}) do files[nom] = v end
  if files[a.name] == a.previous then files[a.name] = a.version end
  return { files = files }
end

return M
