-- every_condition : une condition écrite en Lua (cdc.md EF14).
--   every_condition(fonction)
--   every_condition { fonction, check = "15 min" }
-- La fonction est appelée à chaque vérification. Événement : elle renvoie une valeur (ni nil ni false) différente de
-- la dernière traitée ; nil ou false remet à zéro (la même valeur pourra alors redéclencher). Entrée du workflow :
-- cette valeur (texte, nombre, booléen ou table : sérialisable en JSON). Une erreur dans la fonction, ou une valeur
-- non sérialisable, rend la vérification impossible. Première activation : la valeur présente est la référence.
-- Curseur : { value = dernière valeur traitée (absente après une remise à zéro), at = date de cet état }.
local json = require("json")
local abreger = require("declencheurs").abreger

local M = { options = { "fonction" }, essais = 5 }

function M.lire(o)
  if type(o[1]) ~= "function" then error("fonction manquante : every_condition(function() … end)", 0) end
  return { fonction = o[1], texte = "every_condition", source = "every_condition" }
end

-- Empreinte FNV-1a 64 bits d'un texte
local function empreinte(s)
  local h = 0xcbf29ce484222325
  for i = 1, #s do h = (h ~ s:byte(i)) * 0x100000001b3 end
  return ("%016x"):format(h)
end

function M.verifier(r, c)
  local bon, valeur = pcall(r.fonction)
  if not bon then error("erreur dans la fonction : " .. tostring(valeur), 0) end
  local maintenant = os.date("!%Y-%m-%dT%H:%M:%SZ", os.time())
  if valeur == nil or valeur == false then           -- remise à zéro
    if c and c.value == nil then return { evenements = {}, curseur = c } end
    return { evenements = {}, curseur = { at = maintenant } }
  end
  local encodable, texte = pcall(json.encode, valeur)
  if not encodable then error("valeur non sérialisable en JSON : " .. tostring(texte), 0) end
  if c == nil then return { evenements = {}, curseur = { value = valeur, at = maintenant } } end
  if c.value ~= nil and json.encode(c.value) == texte then return { evenements = {}, curseur = c } end
  return {
    evenements = { { cle = "v:" .. empreinte(texte), entree = valeur,
                     avance = { value = valeur, at = maintenant, previous = c },
                     libelle = abreger(type(valeur) == "string" and valeur or texte, 60) } },
    curseur = c,
  }
end

-- La valeur traitée remplace le curseur s'il est resté tel qu'au début de l'exécution (valeur et date : at, à la
-- seconde près, ne suffit pas) ; sinon (reprise d'une exécution ancienne, alors qu'une valeur plus récente a été
-- traitée ou remise à zéro), il est gardé. Pas de comparaison de dates : après une horloge revenue en arrière, la
-- même valeur serait retraitée sans fin.
function M.avancer(c, a)
  if c and a.previous ~= nil and json.encode(c) ~= json.encode(a.previous) then return c end
  return { value = a.value, at = a.at }
end

return M
