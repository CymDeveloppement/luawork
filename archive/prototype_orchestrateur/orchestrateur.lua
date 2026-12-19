-- Mini-orchestrateur : exécute un workflow ligne par ligne
--
-- Usage : lua5.4 orchestrateur.lua <workflow.wf> [entrée initiale]
--
-- Format du workflow : une étape par ligne, "outil argument libre".
-- Chaque outil est un fichier outils/<outil>.lua qui retourne une fonction :
--   function(entree, argument, etat) ... return resultat end
--   entree   : résultat de l'étape précédente
--   argument : le reste de la ligne (ou nil)
--   etat     : tout le JSON (etat.resultats.<outil> pour un résultat plus ancien)
-- Après chaque étape, l'état est enregistré dans etat_<workflow>.json,
-- puis relu depuis ce fichier pour l'étape suivante.

local dossier = arg[0]:match("^(.*/)") or "./"
package.path = dossier .. "?.lua;" .. package.path
local json = require("json")

local fichier_wf, entree_initiale = arg[1], arg[2]
if not fichier_wf then
  print("Usage : lua5.4 orchestrateur.lua <workflow.wf> [entrée initiale]")
  os.exit(1)
end

local nom = fichier_wf:match("([^/]+)%.wf$") or "workflow"
local fichier_etat = "etat_" .. nom .. ".json"

local function ecrire_etat(etat)
  local f = assert(io.open(fichier_etat, "w"))
  f:write(json.encode(etat), "\n")
  f:close()
end

local function lire_etat()
  local f = assert(io.open(fichier_etat))
  local etat = json.decode(f:read("a"))
  f:close()
  return etat
end

-- Lecture du workflow (lignes vides et commentaires "#" ignorés)
local etapes = {}
for ligne in io.lines(fichier_wf) do
  ligne = ligne:match("^%s*(.-)%s*$")
  if ligne ~= "" and not ligne:find("^#") then
    local outil, argument = ligne:match("^(%S+)%s*(.*)$")
    etapes[#etapes + 1] = { outil = outil, argument = argument ~= "" and argument or nil }
  end
end

ecrire_etat({ workflow = fichier_wf, precedent = entree_initiale, resultats = {} })

for i, etape in ipairs(etapes) do
  print(("[%d/%d] %s %s"):format(i, #etapes, etape.outil, etape.argument or ""))

  local charge, outil = pcall(require, "outils." .. etape.outil)
  if not charge then
    io.stderr:write("Outil introuvable ou invalide : outils/" .. etape.outil .. ".lua\n" .. outil .. "\n")
    os.exit(1)
  end

  local etat = lire_etat()
  local ok, resultat = pcall(outil, etat.precedent, etape.argument, etat)
  if not ok then
    io.stderr:write(("Échec à l'étape %d (%s) : %s\n"):format(i, etape.outil, resultat))
    os.exit(1)
  end

  etat.precedent = resultat
  etat.resultats[etape.outil] = resultat
  ecrire_etat(etat)
end

print("Terminé. État complet dans " .. fichier_etat)
