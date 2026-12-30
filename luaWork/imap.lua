-- IMAP par curl, commun à l'outil read_emails et au déclencheur every_new_email : configuration (.env), noms de
-- boîtes, réponses SEARCH, messages d'erreur.
-- Configuration dans .env : IMAP_SERVEUR, IMAP_USER, IMAP_MDP, et IMAP_PORT (facultatif) : 993 par défaut (TLS dès
-- la connexion), sinon STARTTLS (ex. 143). IMAP_CERTIFICAT (facultatif) : fichier du certificat d'un serveur
-- auto-signé (ex. Proton Mail Bridge, 127.0.0.1:1143).
local env = require("env")

local M = {}

-- { url = "imaps://serveur:993", commun = options de curl communes à tous les transferts } ; nil et un message s'il
-- manque une clé. Les identifiants vont dans le fichier de configuration de curl ; avec imap://, STARTTLS obligatoire.
function M.config()
  local serveur, user, mdp = env.get("IMAP_SERVEUR"), env.get("IMAP_USER"), env.get("IMAP_MDP")
  local manquants = {}
  if not serveur then manquants[#manquants + 1] = "IMAP_SERVEUR" end
  if not user then manquants[#manquants + 1] = "IMAP_USER" end
  if not mdp then manquants[#manquants + 1] = "IMAP_MDP" end
  if #manquants > 0 then return nil, table.concat(manquants, ", ") .. " manquant (fichier .env)" end
  local port = env.get("IMAP_PORT") or "993"
  return {
    url = (port == "993" and "imaps://" or "imap://") .. serveur .. ":" .. port,
    commun = { user = user .. ":" .. mdp, ssl_reqd = true, cacert = env.get("IMAP_CERTIFICAT"),
               connect_timeout = 30, max_time = 300 },
  }
end

-- Nom de boîte dans une URL : "[Gmail]/Tous les messages" → "%5BGmail%5D/Tous%20les%20messages"
function M.boite(nom)
  return (nom:gsub("[^%w%-%._~/]", function(c) return ("%%%02X"):format(c:byte()) end))
end

-- Texte entre guillemets dans une commande IMAP
function M.chaine(s)
  return '"' .. s:gsub('[\\"]', "\\%0") .. '"'
end

-- UID → ensemble IMAP compact : { 3, 4, 5, 9 } → "3:5,9"
function M.ensemble(uids)
  table.sort(uids)
  local morceaux, i = {}, 1
  while i <= #uids do
    local j = i
    while j < #uids and uids[j + 1] == uids[j] + 1 do j = j + 1 end
    morceaux[#morceaux + 1] = j > i and (uids[i] .. ":" .. uids[j]) or tostring(uids[i])
    i = j + 1
  end
  return table.concat(morceaux, ",")
end

-- Réponse « * SEARCH 12 15 18 » → { 12, 15, 18 } ; nil si la réponse n'en contient pas
function M.uids_trouves(texte)
  if not texte:find("%* SEARCH") then return nil end
  local uids = {}
  for liste in texte:gmatch("%* SEARCH([^\r\n]*)") do
    for n in liste:gmatch("%d+") do uids[#uids + 1] = tonumber(n) end
  end
  return uids
end

-- Erreurs affichées par curl : une ligne par erreur distincte (chaque transfert répète la sienne)
function M.erreur(sortie)
  local lignes, vues = {}, {}
  for ligne in sortie:gmatch("[^\r\n]+") do
    if not vues[ligne] then vues[ligne], lignes[#lignes + 1] = true, ligne end
  end
  if sortie:find("curl: (60)", 1, true) then
    lignes[#lignes + 1] = "certificat du serveur refusé : s'il est auto-signé (ex. Proton Mail Bridge), voir "
      .. "IMAP_CERTIFICAT dans .env.example"
  end
  return #lignes > 0 and table.concat(lignes, "\n") or "réponse inattendue du serveur"
end

return M
