-- every_new_file : un fichier apparu dans un dossier (cdc.md EF14).
--   every_new_file "~/Scans"
--   every_new_file { "~/Scans", pattern = "*.pdf", recursive = true }      pattern : un motif ou une liste
--   every_new_file { "~/Arrivee", move_to = "Traités" }                    dossier d'entrée (voir plus bas)
-- Entrée du workflow : le chemin d'un fichier (le dossier tel qu'écrit, ~ remplacé, puis le nom) ; un par
-- exécution, le plus ancien d'abord (date de modification). Un fichier modifié il y a moins d'une minute est en cours
-- d'écriture : il attend. Fichiers cachés et temporaires ignorés (dossier.lua).
-- Première activation : les fichiers présents sont la référence, sauf existing = true.
-- Curseur : { files = noms (chemins relatifs) des fichiers traités ou mis de côté } ; un fichier supprimé en sort,
-- si bien qu'un fichier renommé est un nouveau fichier (c'est ainsi qu'on fait retraiter un fichier mis de côté).
-- Dossier d'entrée : avec move_to, le fichier part après une réussite dans ce dossier (relatif au dossier surveillé,
-- créé au besoin, " (2)" ajouté au nom s'il existe déjà), un fichier mis de côté dans failed_to (Erreurs par
-- défaut) ; les fichiers déjà présents sont alors traités (existing vaut true).
-- Fichier imposé : lua5.4 script.lua chemin/du/fichier -> le workflow s'exécute aussitôt avec ce fichier pour entrée,
-- à la place du prochain nouveau fichier (relatif : depuis le dossier de lancement ; il peut être ailleurs que dans
-- le dossier surveillé). Le curseur n'est pas touché, move_to ne s'applique pas.
local json = require("json")
local dossier = require("declencheurs.dossier")

local M = {
  options = { "dossier", pattern = true, recursive = true, existing = true, move_to = true, failed_to = true },
  essais = 5,
  conseil = "Pour le faire traiter de nouveau : le renommer.",
}

local STABLE = 60   -- secondes sans modification avant qu'un fichier compte

function M.lire(o)
  local r = dossier.lire(o, "every_new_file")
  for _, cle in ipairs({ "move_to", "failed_to" }) do
    if o[cle] ~= nil and (type(o[cle]) ~= "string" or not o[cle]:find("%S")) then
      error(cle .. ' : un dossier est attendu, ex. "Traités"', 0)
    end
  end
  r.move_to, r.failed_to = o.move_to, o.failed_to or (o.move_to and "Erreurs") or nil
  if r.existing == nil then r.existing = r.move_to ~= nil end
  r.exclus = {}   -- dossiers de destination dans le dossier surveillé : pas surveillés (recursive)
  if r.move_to then r.exclus[#r.exclus + 1] = dossier.interieur(r.move_to) end
  if r.failed_to then r.exclus[#r.exclus + 1] = dossier.interieur(r.failed_to) end
  r.texte = "every_new_file " .. o[1]
  r.source = dossier.source(r, "every_new_file")
  return r
end

-- Fichier imposé en argument du script (voir plus haut) : son chemin absolu, ou error(message, 0)
function M.manuel(_, chemin)
  local complet = require("travail").complet(chemin)
  local info = require("systeme").info(complet)
  if not info or info.type ~= "fichier" then error("fichier introuvable : " .. complet, 0) end
  return complet
end

function M.verifier(r, c)
  local liste, complet = dossier.lister(r)
  if c == nil and not r.existing then                 -- première activation : les fichiers présents sont la référence
    local noms = json.array()
    for _, f in ipairs(liste) do noms[#noms + 1] = f.nom end
    return { evenements = {}, curseur = { files = noms } }
  end
  local presents = {}
  for _, f in ipairs(liste) do presents[f.nom] = true end
  local traites, gardes = {}, json.array()
  for _, nom in ipairs(c and c.files or {}) do
    if presents[nom] or not complet then             -- liste incomplète : on ne retire rien
      traites[nom], gardes[#gardes + 1] = true, nom
    end
  end
  local evenements, en_cours, limite = {}, 0, os.time() - STABLE
  for _, f in ipairs(liste) do
    if not traites[f.nom] then
      if f.date <= limite then
        evenements[#evenements + 1] = { cle = f.nom, libelle = f.nom, entree = f.chemin, avance = f.nom, date = f.date }
      else
        en_cours = en_cours + 1
      end
    end
  end
  dossier.trier(evenements)
  return { evenements = evenements, curseur = { files = gardes },
           remarque = en_cours > 0 and (en_cours .. " fichier(s) en cours d'écriture") or nil }
end

function M.avancer(c, nom)
  local noms = json.array()
  for _, n in ipairs(c and c.files or {}) do
    if n == nom then return c end
    noms[#noms + 1] = n
  end
  noms[#noms + 1] = nom
  table.sort(noms)
  return { files = noms }
end

-- Après une réussite, avec move_to : le fichier part (il n'a plus à être noté comme traité)
function M.reussite(r, note)
  if not r.move_to then return note.advance end
  local cible, erreur = dossier.deplacer(r, note.advance, r.move_to)
  if not cible then
    print(("  ⚠ fichier non déplacé dans %s : %s (noté comme traité)"):format(r.move_to, erreur))
    return note.advance
  end
  print("  fichier déplacé : " .. cible)
  return nil
end

-- Mis de côté, avec failed_to (ou move_to) : le fichier part dans failed_to
function M.de_cote(r, note)
  if not r.failed_to then return end
  local cible, erreur = dossier.deplacer(r, note.advance, r.failed_to)
  if cible then print("  fichier déplacé : " .. cible)
  else print(("  ⚠ fichier non déplacé dans %s : %s"):format(r.failed_to, erreur)) end
end

return M
