-- every_new_email : des emails arrivés dans une boîte IMAP (cdc.md EF14).
--   every_new_email()                                                         boîte INBOX
--   every_new_email { from = "chef@exemple.fr", subject = "facture", mailbox = "INBOX" }
-- Détection par la commande IMAP STATUS (UIDNEXT, UIDVALIDITY) : aucun email n'est lu, rien ne change dans la boîte.
-- Les UID des nouveaux emails viennent d'une recherche (SEARCH), seulement quand UIDNEXT a avancé ; from et subject
-- la filtrent (texte contenu, majuscules indifférentes), et les emails écartés font avancer le curseur sans exécution.
-- Entrée du workflow : la liste des UID des nouveaux emails, tous dans la même exécution, à lire avec
-- read_emails { uids = … }. Curseur : { uidvalidity, uidnext } ; à la première activation, et si UIDVALIDITY change
-- (boîte recréée sur le serveur), l'état présent devient la référence, sans exécution.
-- Entrée imposée (argument du script, avec --force pour un workflow manual) : un UID (ex. 812), ou « dernier »
-- (le plus récent qui passe les filtres from et subject) : le workflow s'exécute avec { uid }, sans toucher au curseur.
-- Configuration : celle de read_emails (imap.lua).
local json = require("json")
local systeme = require("systeme")
local imap = require("imap")

local M = { options = { from = true, subject = true, mailbox = true }, essais = 5 }

function M.lire(o)
  local conf, manque = imap.config()
  if not conf then error(manque, 0) end
  for _, cle in ipairs({ "from", "subject", "mailbox" }) do
    if o[cle] ~= nil and (type(o[cle]) ~= "string" or not o[cle]:find("%S")) then
      error(cle .. " : un texte est attendu", 0)
    end
  end
  local r = { mailbox = o.mailbox or "INBOX", from = o.from, subject = o.subject }
  r.texte = "every_new_email " .. r.mailbox
  r.source = r.texte .. (r.from and (" from=" .. r.from:lower()) or "")
    .. (r.subject and (" subject=" .. r.subject:lower()) or "")
  return r
end

-- Une commande IMAP, dans une connexion ; renvoie la réponse, ou error(raison, 0) si elle ne contient pas attendu
local function commande(chemin, requete, attendu)
  local conf = assert(imap.config())
  local options = {}
  for k, v in pairs(conf.commun) do options[k] = v end
  options.max_time = 60
  local reponse = systeme.sortie()
  local sortie = systeme.curl(options, { { url = conf.url .. chemin, request = requete, output = reponse } })
  if not reponse.contenu:find(attendu) then error("IMAP : " .. imap.erreur(sortie), 0) end
  return reponse.contenu
end

function M.verifier(r, c)
  -- STATUS sans boîte dans l'URL : curl ne la sélectionne pas
  local statut = commande("/", "STATUS " .. imap.chaine(r.mailbox) .. " (UIDNEXT UIDVALIDITY)", "UIDNEXT")
  local suivant = math.tointeger(tonumber(statut:match("UIDNEXT (%d+)")))
  local validite = math.tointeger(tonumber(statut:match("UIDVALIDITY (%d+)")))
  if not (suivant and validite) then
    error("IMAP : réponse STATUS incomplète : " .. statut:gsub("%s+", " "):sub(1, 200), 0)
  end
  local present = { uidvalidity = validite, uidnext = suivant }
  if c == nil then return { evenements = {}, curseur = present } end
  if c.uidvalidity ~= validite then
    return { evenements = {}, curseur = present, annonce = ("boîte %s recréée sur le serveur (UIDVALIDITY) : "
      .. "l'état présent devient la référence (%s)"):format(r.mailbox, r.texte) }
  end
  if suivant <= c.uidnext then return { evenements = {}, curseur = c } end

  -- Nouveaux emails : UID de c.uidnext à suivant - 1, filtrés par from et subject
  local critere = ("UID %d:%d"):format(c.uidnext, suivant - 1)
  if r.from then critere = critere .. " FROM " .. imap.chaine(r.from) end
  if r.subject then critere = critere .. " SUBJECT " .. imap.chaine(r.subject) end
  if critere:find("[\128-\255]") then critere = "CHARSET UTF-8 " .. critere end
  local trouves = imap.uids_trouves(commande("/" .. imap.boite(r.mailbox), "UID SEARCH " .. critere, "%* SEARCH"))
  local uids = json.array()
  for _, uid in ipairs(trouves) do
    if uid >= c.uidnext and uid < suivant then uids[#uids + 1] = math.tointeger(uid) end
  end
  table.sort(uids)
  if #uids == 0 then return { evenements = {}, curseur = present } end   -- écartés par les filtres, ou déjà partis
  return {
    evenements = { { cle = "uid:" .. c.uidnext, libelle = #uids == 1 and "1 email" or (#uids .. " emails"),
                     entree = uids, avance = present } },
    curseur = c,
  }
end

-- Email imposé en argument du script : { uid }, ou error(message, 0)
function M.manuel(r, argument)
  local uid = math.tointeger(tonumber(argument))
  if uid and uid > 0 then return json.array({ uid }) end
  if argument ~= "dernier" and argument ~= "last" then
    error("email attendu en argument : son numéro (UID) ou « dernier », pas " .. tostring(argument), 0)
  end
  local critere = "ALL"
  if r.from then critere = critere .. " FROM " .. imap.chaine(r.from) end
  if r.subject then critere = critere .. " SUBJECT " .. imap.chaine(r.subject) end
  if critere:find("[\128-\255]") then critere = "CHARSET UTF-8 " .. critere end
  local trouves = imap.uids_trouves(commande("/" .. imap.boite(r.mailbox), "UID SEARCH " .. critere, "%* SEARCH"))
  table.sort(trouves)
  if #trouves == 0 then error("aucun email ne correspond dans " .. r.mailbox, 0) end
  return json.array({ math.tointeger(trouves[#trouves]) })
end

function M.avancer(c, a)
  if c and c.uidvalidity == a.uidvalidity then
    return { uidvalidity = c.uidvalidity, uidnext = math.max(c.uidnext, a.uidnext) }
  end
  return c
end

return M
