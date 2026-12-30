-- Lit les emails d'une boîte IMAP arrivés depuis une date, sans rien changer dans la boîte : les emails non
-- lus restent non lus.
--   read_emails(7)                         les 7 derniers jours
--   read_emails(last_run or 7)             depuis la dernière exécution réussie du workflow, sinon 7 jours
--   read_emails "2026-12-18T08:00:00Z"     depuis une date (UTC ; "2026-12-18" seul = minuit UTC)
--   read_emails { since = 7, mailbox = "INBOX", unread = true, max = 100, text_max = 5000 }
--     unread : seulement les non lus ; max : nombre maximal d'emails (les plus récents) ;
--     text_max : longueur maximale du texte de chaque email ; mark_read = true : les laisser marqués lus.
--   read_emails { uids = { 812, 815 } }    ces emails-là, à la place de since : ceux qu'a vus every_new_email
--                                          (tous, sans limite de nombre sauf max donné)
--   read_emails { uids = …, save_attachments = "journaux", gunzip = true }
--     save_attachments : dossier où enregistrer les pièces jointes (créé au besoin ; un fichier du même nom est
--     remplacé) ; gunzip : une pièce .gz y est décompressée (gzip, Linux), sans l'extension .gz.
-- data : liste d'emails, du plus ancien au plus récent :
--   { uid, date (heure locale), from, to, cc, subject, text, attachments, saved, unread, truncated }
--   saved : chemins des pièces jointes enregistrées (avec save_attachments)
-- Configuration dans .env : voir imap.lua (IMAP_SERVEUR, IMAP_USER, IMAP_MDP, IMAP_PORT, IMAP_CERTIFICAT).
local json = require("json")
local systeme = require("systeme")
local mime = require("mime")
local imap = require("imap")

local LIMITE = 262144   -- octets lus au plus par email : le texte vient en tête, les pièces jointes ensuite
local LIMITE_PIECES = 64 * 1024 * 1024   -- avec save_attachments : l'email entier, jusqu'à cette taille
local MOIS = { "Jan", "Feb", "Mar", "Apr", "May", "Jun", "Jul", "Aug", "Sep", "Oct", "Nov", "Dec" }

-- Début de la période, en secondes UTC : nombre de jours, ou date "AAAA-MM-JJ[THH:MM[:SS]][Z]" (UTC)
local function debut(since)
  if tonumber(since) then return os.time() - math.floor(tonumber(since) * 86400) end
  if type(since) ~= "string" then return nil end
  local a, mo, j = since:match("^(%d%d%d%d)%-(%d%d)%-(%d%d)")
  if not a then return nil end
  local h, mi, s = since:match("^%d+%-%d+%-%d+[T ](%d%d):(%d%d):?(%d*)")
  return mime.epoch(tonumber(a), tonumber(mo), tonumber(j), tonumber(h) or 0, tonumber(mi) or 0, tonumber(s) or 0)
end

-- Liste d'UID valide (entiers positifs, au moins un), triée et sans doublons ; nil sinon
local function liste_uids(v)
  if type(v) ~= "table" or #v == 0 then return nil end
  local vus, uids = {}, {}
  for _, uid in ipairs(v) do
    uid = math.tointeger(uid)
    if not uid or uid < 1 then return nil end
    if not vus[uid] then vus[uid], uids[#uids + 1] = true, uid end
  end
  table.sort(uids)
  return uids
end

-- Nom de fichier sûr pour une pièce jointe : sans dossier, sans caractère spécial, jamais caché ; sinon nil
local function nom_sur(nom)
  if type(nom) ~= "string" then return nil end
  nom = nom:match("[^/\\]*$"):gsub("[%c:*?\"<>|]", "_"):gsub("^[%.%s]+", ""):gsub("%s+$", "")
  return nom ~= "" and nom or nil
end

-- Enregistre les pièces jointes d'un email ; renvoie leurs chemins, ou nil et la raison
local function enregistrer(pieces, dossier, uid, gunzip)
  local chemins = {}
  for i, p in ipairs(pieces) do
    local nom = nom_sur(p.name) or ("piece_" .. uid .. "_" .. i)
    local chemin = dossier .. "/" .. nom
    local bon, err = pcall(systeme.ecrire_atomique, chemin, p.data)
    if not bon then return nil, err end
    if gunzip and nom:find("%.gz$") and #nom > 3 then
      local cible = chemin:sub(1, -4)
      local sortie, reussi = systeme.executer(("gzip -dc %s > %s"):format(systeme.argument(chemin),
        systeme.argument(cible .. ".tmp")))
      if not reussi then
        os.remove(cible .. ".tmp")
        return nil, "décompression impossible de " .. nom .. " : " .. sortie:gsub("%s+$", "")
      end
      os.remove(chemin)
      os.rename(cible .. ".tmp", cible)
      chemin = cible
    end
    chemins[#chemins + 1] = chemin
  end
  return chemins
end

local function tronquer(texte, max)
  if utf8.len(texte) <= max then return texte, false end
  return texte:sub(1, utf8.offset(texte, max + 1) - 1) .. "…", true
end

return tool("read_emails", function(input, argument)
  local o = type(argument) == "table" and argument or { since = argument }
  local uids_demandes, depuis
  if o.uids ~= nil then
    if o.since ~= nil then return fail("since et uids : l'un ou l'autre") end
    uids_demandes = liste_uids(o.uids)
    if not uids_demandes then
      if type(o.uids) == "table" and next(o.uids) == nil then         -- liste vide : rien à lire
        print("  0 email(s)")
        return ok(json.array())
      end
      return fail("uids invalide : une liste de numéros d'emails est attendue (ex. { 812, 815 })")
    end
  else
    local since = o.since or 7
    depuis = debut(since)
    if not depuis then return fail("since invalide : " .. tostring(since) .. " (nombre de jours, ou date AAAA-MM-JJ)") end
  end
  -- max par défaut : 100, ou tous les emails demandés avec uids (ceux qu'a vus every_new_email, dont le curseur
  -- a déjà avancé : un email laissé de côté ne serait jamais lu)
  local max, text_max = o.max or (uids_demandes and #uids_demandes) or 100, o.text_max or 5000
  local dossier = o.save_attachments
  if dossier ~= nil then
    if type(dossier) ~= "string" or not dossier:find("%S") then
      return fail("save_attachments : un dossier est attendu")
    end
    if systeme.windows and o.gunzip then return fail("gunzip : seulement sous Linux (gzip)") end
    dossier = systeme.developper(dossier)
    systeme.creer_dossier(dossier)
  end
  local limite = dossier and LIMITE_PIECES or LIMITE

  local conf, manque = imap.config()
  if not conf then return fail(manque) end
  local url = conf.url .. "/" .. imap.boite(o.mailbox or "INBOX")
  local commun = conf.commun

  -- 1. Recherche (une connexion) : tous les emails, et ceux qui sont non lus.
  --    Avec since : SINCE ne compare que des jours ; un jour de marge, puis tri à la seconde près sur la date
  --    d'arrivée de chaque email (étape 3). Avec uids : ceux de la liste qui existent encore.
  local critere
  if uids_demandes then
    critere = "UID " .. imap.ensemble(uids_demandes)
  else
    local t = os.date("!*t", depuis - 86400)
    critere = ("SINCE %d-%s-%d"):format(t.day, MOIS[t.month], t.year)
  end
  local tous, non_lus = systeme.sortie(), systeme.sortie()
  local sortie = systeme.curl(commun, {
    { url = url, request = "UID SEARCH " .. critere, output = tous },
    { url = url, request = "UID SEARCH UNSEEN " .. critere, output = non_lus },
  })
  local trouves, etaient_non_lus = imap.uids_trouves(tous.contenu), imap.uids_trouves(non_lus.contenu)
  if not (trouves and etaient_non_lus) then return fail("IMAP : " .. imap.erreur(sortie)) end
  if o.unread then trouves = etaient_non_lus end
  local non_lu = {}
  for _, uid in ipairs(etaient_non_lus) do non_lu[uid] = true end
  if uids_demandes then                          -- garde-fou : seulement les UID demandés
    local demande = {}
    for _, uid in ipairs(uids_demandes) do demande[uid] = true end
    local gardes = {}
    for _, uid in ipairs(trouves) do if demande[uid] then gardes[#gardes + 1] = uid end end
    trouves = gardes
  end

  -- 2. Lecture (une connexion) des plus récents (UID croissants = ordre d'arrivée), puis les emails non lus
  --    avant la lecture redeviennent non lus (la lecture IMAP les marque comme lus).
  table.sort(trouves)
  local choisis = table.move(trouves, math.max(1, #trouves - max + 1), #trouves, 1, {})
  local emails = json.array()
  if #choisis > 0 then
    local urls, fichiers, a_remettre = {}, {}, {}
    for i, uid in ipairs(choisis) do
      urls[i], fichiers[i] = url .. "/;UID=" .. uid .. "/;PARTIAL=0." .. limite, systeme.sortie()
      if non_lu[uid] then a_remettre[#a_remettre + 1] = uid end
    end
    local transferts = { { url = urls, output = fichiers } }
    if #a_remettre > 0 and not o.mark_read then
      transferts[2] = { url = url, request = "UID STORE " .. imap.ensemble(a_remettre) .. " -FLAGS.SILENT (\\Seen)" }
    end
    local reussi
    sortie, reussi = systeme.curl(commun, transferts)

    -- 3. Analyse de chaque email ; avec since, ceux arrivés avant le début de la période sont écartés
    local illisibles, avant = 0, 0
    for i, uid in ipairs(choisis) do
      local brut = fichiers[i].contenu
      local bon, m = pcall(mime.lire, brut, dossier ~= nil)
      if brut == "" or not bon then
        illisibles = illisibles + 1
      elseif depuis and m.arrival and m.arrival < depuis then
        avant = avant + 1
      else
        local texte, coupe = tronquer(m.text, text_max)
        local enregistres
        if dossier and #m.pieces > 0 then
          if #brut >= limite then
            print(("  ⚠ email %d : plus de %d Mo, pièces jointes non enregistrées"):format(uid, limite // 1048576))
          else
            local raison
            enregistres, raison = enregistrer(m.pieces, dossier, uid, o.gunzip)
            if not enregistres then return fail("email " .. uid .. " : " .. raison) end
            for _, c in ipairs(enregistres) do print("  pièce jointe enregistrée : " .. c) end
            enregistres = json.array(enregistres)
          end
        end
        emails[#emails + 1] = {
          uid = uid, date = m.arrival and os.date("%Y-%m-%d %H:%M", m.arrival), arrivee = m.arrival or depuis or 0,
          from = m.from, to = m.to, cc = m.cc, subject = m.subject, text = texte,
          attachments = #m.attachments > 0 and json.array(m.attachments) or nil, saved = enregistres,
          unread = non_lu[uid] == true, truncated = (coupe or #brut >= limite) or nil,
        }
      end
    end
    if illisibles == #choisis then return fail("IMAP : lecture impossible : " .. imap.erreur(sortie)) end
    if illisibles > 0 then print(("  ⚠ %d email(s) illisible(s) (supprimés entre-temps ?)"):format(illisibles)) end
    if transferts[2] and not reussi then print("  ⚠ des emails non lus sont peut-être restés marqués comme lus") end
    if #trouves > max and avant == 0 then
      print(("  ⚠ plus de %d emails : seuls les %d plus récents sont lus (option max)"):format(max, max))
    end
    table.sort(emails, function(a, b)
      if a.arrivee ~= b.arrivee then return a.arrivee < b.arrivee end
      return a.uid < b.uid
    end)
    for _, e in ipairs(emails) do e.arrivee = nil end
  end
  if uids_demandes then
    local absents = #uids_demandes - #trouves
    print(("  %d email(s)%s"):format(#emails, (absents > 0 and not o.unread)
      and (" (%d introuvable(s) : supprimés ou déplacés entre-temps ?)"):format(absents) or ""))
  else
    print(("  %d email(s) depuis le %s"):format(#emails, os.date("%d/%m/%Y %H:%M", depuis)))
  end
  return ok(emails)
end)
