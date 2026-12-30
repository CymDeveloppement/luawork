-- Fréquences de every (voir init.lua) : quand un workflow planifié doit-il s'exécuter de nouveau ?
--   "1 day", "7 days", "2 weeks", "1 month", "3 months"   intervalle depuis le dernier essai, même heure
--   "Monday" … "Sunday" (ou "Mon" … "Sun")                 chaque semaine ce jour-là, dès minuit
--   "12:15"                                                 chaque jour à cette heure
--   "Monday 08:00", "1 day 12:15", "1 month 09:00"          jour ou intervalle, puis heure
-- Heures locales. Une exécution manquée (ordinateur éteint) a lieu au lancement suivant.
-- Pas de minutes ni d'heures : un essai ne dure jamais un jour, donc deux essais ne se chevauchent jamais.
local mime = require("mime")

local M = {}

local JOURS = {}
for n, nom in ipairs({ "sunday", "monday", "tuesday", "wednesday", "thursday", "friday", "saturday" }) do
  JOURS[nom], JOURS[nom:sub(1, 3)] = n, n       -- numéro de os.date("*t").wday : 1 = dimanche
end
local UNITES = { day = "day", days = "day", week = "week", weeks = "week", month = "month", months = "month" }
local EXEMPLES = '"1 day", "7 days", "2 weeks", "1 month", "3 months", "Monday", "Monday 08:00", "12:15"'

-- "Monday 08:00" -> { jour = 2, heure = 8, minute = 0 } ; "3 months" -> { n = 3, unite = "month" }
-- nil et un message si la fréquence n'est pas comprise
function M.lire(texte)
  local erreur = ("fréquence non comprise : %q (exemples : %s)"):format(tostring(texte), EXEMPLES)
  if type(texte) ~= "string" then return nil, erreur end
  local s = texte:lower():gsub("%s+", " "):match("^ ?(.-) ?$")
  local regle = {}
  local reste, h, mi = s:match("^(.-) ?(%d%d?):(%d%d)$")
  if reste then
    regle.heure, regle.minute, s = tonumber(h), tonumber(mi), reste
    if regle.heure > 23 or regle.minute > 59 then return nil, erreur end
  end
  if JOURS[s] then
    regle.jour = JOURS[s]
  elseif s ~= "" then
    local n, unite = s:match("^(%d*) ?(%a+)$")
    n = n and (n == "" and 1 or tonumber(n))
    if not (n and UNITES[unite] and n >= 1 and n <= 1000) then return nil, erreur end
    regle.n, regle.unite = n, UNITES[unite]
  elseif not regle.heure then
    return nil, erreur
  end
  return regle
end

-- Début (heure locale) de la journée de t
local function minuit(t)
  local d = os.date("*t", t)
  return os.time({ year = d.year, month = d.month, day = d.day, hour = 0 })
end

-- Moment (secondes depuis 1970) à partir duquel le workflow doit s'exécuter de nouveau, d'après le début de
-- son dernier essai `dernier` (nil s'il n'a jamais été lancé). os.time corrige les débordements : 32 décembre
-- = 1er janvier, jour 0 = dernier jour du mois précédent.
function M.prochaine(regle, dernier, maintenant)
  maintenant = maintenant or os.time()
  local h, mi = regle.heure, regle.minute
  if regle.unite then
    if not dernier then                       -- jamais lancé : tout de suite (dès aujourd'hui à l'heure dite)
      if not h then return maintenant end
      local d = os.date("*t", maintenant)
      return os.time({ year = d.year, month = d.month, day = d.day, hour = h, min = mi })
    end
    local d = os.date("*t", dernier)
    local an, mois, jour = d.year, d.month, d.day
    if regle.unite == "month" then            -- 31 janvier + 1 mois = 28 (ou 29) février
      mois = mois + regle.n
      jour = math.min(jour, os.date("*t", os.time({ year = an, month = mois + 1, day = 0, hour = 12 })).day)
    else
      jour = jour + regle.n * (regle.unite == "week" and 7 or 1)
    end
    return os.time({ year = an, month = mois, day = jour, hour = h or d.hour, min = mi or d.min })  -- à la minute
  end
  -- Jour de la semaine et/ou heure fixe : première occurrence après le dernier essai. Jamais lancé : la première
  -- depuis le début de la journée (une occurrence déjà passée aujourd'hui est due tout de suite).
  local apres = dernier or minuit(maintenant) - 1
  local d = os.date("*t", apres)
  for k = 0, 8 do
    local t = os.time({ year = d.year, month = d.month, day = d.day + k, hour = h or 0, min = mi or 0 })
    if t > apres and (not regle.jour or os.date("*t", t).wday == regle.jour) then return t end
  end
end

-- Jours de la semaine (option days des déclencheurs) : "Mon-Fri", "Sat-Sun", "Mon,Wed,Fri", noms comme pour every ;
-- une plage peut passer dimanche ("Fri-Mon"). Renvoie l'ensemble des numéros de jour (wday, 1 = dimanche), ou nil
-- et un message.
function M.jours(texte)
  local erreur = ('jours non compris : %s (exemples : "Mon-Fri", "Sat-Sun", "Mon,Wed,Fri")'):format(
    type(texte) == "string" and ("%q"):format(texte) or tostring(texte))
  if type(texte) ~= "string" or not texte:find("%a") then return nil, erreur end
  local ensemble = {}
  for morceau in texte:lower():gmatch("[^,]+") do
    local a, b = morceau:match("^%s*(%a+)%s*%-%s*(%a+)%s*$")
    a, b = JOURS[a or morceau:match("^%s*(%a+)%s*$") or ""], JOURS[b or a or morceau:match("^%s*(%a+)%s*$") or ""]
    if not (a and b) then return nil, erreur end
    while true do
      ensemble[a] = true
      if a == b then break end
      a = a % 7 + 1
    end
  end
  return ensemble
end

-- Plage horaire (option hours des déclencheurs) : "08:00-20:00", ou qui passe minuit, "22:00-06:00" ; 24:00 pour
-- finir à minuit. Renvoie { debut, fin } en minutes depuis minuit, ou nil et un message.
function M.plage(texte)
  local h1, m1, h2, m2 = tostring(texte):match("^%s*(%d%d?):(%d%d)%s*%-%s*(%d%d?):(%d%d)%s*$")
  local debut, fin = h1 and tonumber(h1) * 60 + tonumber(m1), h2 and tonumber(h2) * 60 + tonumber(m2)
  if not (debut and tonumber(h1) <= 23 and tonumber(m1) <= 59 and tonumber(m2) <= 59 and fin <= 24 * 60
      and debut ~= fin) then
    return nil, ('heures non comprises : %s (exemples : "08:00-20:00", "22:00-06:00")'):format(
      type(texte) == "string" and ("%q"):format(texte) or tostring(texte))
  end
  return { debut = debut, fin = fin }
end

-- Vrai si l'heure locale de t est dans la plage (M.plage)
function M.dans_plage(plage, t)
  local d = os.date("*t", t)
  local m = d.hour * 60 + d.min
  if plage.debut < plage.fin then return m >= plage.debut and m < plage.fin end
  return m >= plage.debut or m < plage.fin
end

-- Date lisible : "le 20/12/2026 à 10:42"
function M.quand(t) return os.date("le %d/%m/%Y à %H:%M", t) end

-- Heure lisible, avec le jour si ce n'est pas aujourd'hui : "10:42", ou "le 19/12 à 10:42"
function M.heure(t)
  if os.date("%Y%m%d", t) == os.date("%Y%m%d", os.time()) then return os.date("%H:%M", t) end
  return os.date("le %d/%m à %H:%M", t)
end

-- Durée arrondie, pour un message : "45 s", "12 min", "3 h", "2 jours"
function M.environ(s)
  if s >= 2 * 86400 then return s // 86400 .. " jours" end
  if s >= 3600 then return s // 3600 .. " h" end
  if s >= 60 then return s // 60 .. " min" end
  return math.max(0, s) .. " s"
end

-- Durées (ex. l'attente d'une réponse, outil ask) : un nombre de secondes, ou "30 s", "10 min", "2 h", "1 day"
-- (aussi sec, second(s), minute(s), hour(s), days). Renvoie des secondes, ou nil et un message.
local DUREES = { s = 1, sec = 1, second = 1, seconds = 1, min = 60, minute = 60, minutes = 60,
                 h = 3600, hour = 3600, hours = 3600, day = 86400, days = 86400 }

function M.duree(v)
  if math.type(v) == "integer" then return v end
  if math.type(v) == "float" and v == math.floor(v) and v > -2 ^ 53 and v < 2 ^ 53 then return math.tointeger(v) end
  local n, unite = tostring(v):lower():match("^%s*(%d+)%s*(%a+)%s*$")
  if type(v) == "string" and n and DUREES[unite] and #n <= 9 then return tonumber(n) * DUREES[unite] end
  return nil, ('durée non comprise : %s (exemples : 90, "30 s", "10 min", "2 h")'):format(
    type(v) == "string" and ("%q"):format(v) or tostring(v))
end

-- 5400 -> "1 h 30 min" ; 45 -> "45 s"
function M.duree_texte(s)
  local h, mi, sec = s // 3600, s % 3600 // 60, s % 60
  local parties = {}
  if h > 0 then parties[#parties + 1] = h .. " h" end
  if mi > 0 then parties[#parties + 1] = mi .. " min" end
  if sec > 0 or #parties == 0 then parties[#parties + 1] = sec .. " s" end
  return table.concat(parties, " ")
end

-- "2026-12-19T07:40:12Z" (UTC, comme startedAt) -> secondes depuis 1970 ; nil si absent ou illisible
function M.epoch(iso)
  local a, mo, j, h, mi, s = tostring(iso or ""):match("^(%d%d%d%d)%-(%d%d)%-(%d%d)T(%d%d):(%d%d):(%d%d)Z$")
  return a and mime.epoch(tonumber(a), tonumber(mo), tonumber(j), tonumber(h), tonumber(mi), tonumber(s)) or nil
end

return M
