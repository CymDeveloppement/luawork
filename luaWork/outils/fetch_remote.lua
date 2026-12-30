-- Rapatrie des fichiers d'un serveur par rsync sur ssh (ex. les journaux de la production) :
--   fetch_remote { "prod:app/storage/logs/", pattern = "laravel-*.log", to = "~/logs/prod", skip_today = true }
-- source (le premier élément) : "hôte:dossier/" (hôte : un alias de ~/.ssh/config, ou utilisateur@serveur) ; un
--   dossier local est accepté aussi (sans « : »). Seuls les fichiers du dossier comptent (pas les sous-dossiers).
-- pattern : motif des noms (* et ?), défaut : tous ; to : dossier local (créé au besoin ; relatif : depuis le workdir).
-- skip_today = true : les fichiers modifiés aujourd'hui sont laissés (un journal du jour est encore en cours
--   d'écriture : il sera copié le lendemain, complet).
-- Authentification par clé seulement (ssh -o BatchMode=yes : jamais de mot de passe demandé) ; la clé du serveur
-- est vérifiée par ~/.ssh/known_hosts. Les dates sont gardées (rsync -t) : seuls les fichiers nouveaux ou modifiés
-- sont transférés ; chacun est écrit sous un nom caché puis renommé (jamais vu à moitié copié par every_new_file).
-- Les fichiers copiés ne sont lisibles que par leur propriétaire (journaux : données personnelles).
-- RSYNC (.env) : chemin de rsync (défaut : rsync). Linux, macOS ; Windows : rsync rarement présent.
-- data : { copied = { noms copiés }, skipped = { noms laissés (skip_today) }, listed = nombre de fichiers vus,
--          to = dossier local }.
local systeme = require("systeme")
local travail = require("travail")
local env = require("env")
local json = require("json")

local function motif(glob)
  return "^" .. glob:gsub("[%^%$%(%)%%%.%[%]%+%-]", "%%%0"):gsub("%*", ".*"):gsub("%?", ".") .. "$"
end

local function rsync(args)
  local cmd = { systeme.argument(env.get("RSYNC") or "rsync") }
  for _, a in ipairs(args) do cmd[#cmd + 1] = systeme.argument(a) end
  local sortie, code, fin = systeme.commande(table.concat(cmd, " "), { max_sortie = 2000000 })
  if code == 127 or code == 9009 then return nil, "rsync introuvable : l'installer, ou indiquer son chemin dans RSYNC (.env)" end
  if fin ~= "exit" or code ~= 0 then
    local lignes = {}
    for l in sortie:gmatch("[^\n]+") do lignes[#lignes + 1] = l end
    return nil, ("rsync : code de sortie %s :\n%s"):format(tostring(code),
      table.concat(lignes, "\n", math.max(1, #lignes - 9)))
  end
  return sortie
end

local SSH = "ssh -o BatchMode=yes -o ConnectTimeout=20"

local etape = tool("fetch_remote", function(input, o)
  if type(o) == "string" then o = { source = o } end
  if type(o) ~= "table" then return fail('fetch_remote { "hôte:dossier/", to = "dossier" } attendu') end
  local source = o.source
  if type(source) ~= "string" or not source:find("%S") then return fail("source manquante : \"hôte:dossier/\"") end
  if source:find("^%-") then return fail("source invalide : " .. source) end
  local hote = source:match("^([^/:]+):")
  if hote and not hote:find("^[%w._@-]+$") then return fail("hôte invalide : " .. hote) end
  if not hote then source = travail.chemin(source) end
  source = source:gsub("/*$", "/")                              -- le contenu du dossier, pas le dossier
  if type(o.to) ~= "string" or o.to == "" then return fail("dossier local (to) manquant") end
  local pattern = o.pattern or "*"
  if type(pattern) ~= "string" or pattern:find("/") then return fail("pattern : un motif de nom, sans /") end
  local dossier = travail.chemin(o.to)
  systeme.creer_dossier(dossier)
  local info = systeme.info(dossier)
  if not info or info.type ~= "dossier" then return fail("to : dossier impossible à créer : " .. dossier) end

  -- 1. Liste des fichiers du dossier distant (nom, date), filtrée
  local liste, err = rsync({ "--list-only", "--no-recursive", "--dirs", "-e", SSH, source })
  if not liste then return fail(err) end
  local aujourdhui = os.date("%Y/%m/%d")
  local choisis, laisses, vus = {}, {}, 0
  local filtre = motif(pattern)
  for ligne in liste:gmatch("[^\n]+") do
    local genre, jour, nom = ligne:match("^(%S)%S*%s+[%d,.]+%s+(%d%d%d%d/%d%d/%d%d)%s+%d%d:%d%d:%d%d%s+(.+)$")
    if genre == "-" and nom ~= "." and not nom:find("/") and nom:find(filtre) then
      vus = vus + 1
      if o.skip_today and jour == aujourdhui then laisses[#laisses + 1] = nom
      else choisis[#choisis + 1] = nom end
    end
  end
  table.sort(choisis)
  table.sort(laisses)

  -- 2. Copie : seuls les fichiers nouveaux ou modifiés sont transférés (taille et date)
  local copies = {}
  if #choisis > 0 then
    local liste_noms = systeme.fichier_temp(table.concat(choisis, "\n") .. "\n")
    local sortie
    sortie, err = rsync({ "-t", "--chmod=F600", "--timeout=120", "--files-from=" .. liste_noms, "--out-format=>%n",
                          "-e", SSH, source, dossier .. "/" })
    os.remove(liste_noms)
    if not sortie then return fail(err) end
    for nom in sortie:gmatch(">([^\n]+)") do
      if not nom:find("/$") then copies[#copies + 1] = nom end
    end
  end
  print(("  %d fichier(s) sur %s, %d copié(s)%s%s"):format(vus, source, #copies,
    #copies > 0 and (" : " .. table.concat(copies, ", ")) or "",
    #laisses > 0 and ("  (laissé(s), modifié(s) aujourd'hui : " .. table.concat(laisses, ", ") .. ")") or ""))
  return ok({ copied = json.array(copies), skipped = json.array(laisses), listed = vus, to = dossier })
end)

-- { "hôte:dossier/", … } devient { source = "hôte:dossier/", … } (argument écrit en JSON)
return function(argument)
  if type(argument) == "table" and argument[1] ~= nil and argument.source == nil then
    local copie = {}
    for k, v in pairs(argument) do copie[k] = v end
    copie.source, copie[1] = argument[1], nil
    argument = copie
  end
  return etape(argument)
end
