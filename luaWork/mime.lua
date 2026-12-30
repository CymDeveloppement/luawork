-- Lecture d'un email brut (RFC 5322 / MIME), en Lua pur : en-têtes décodés, texte du message, noms des
-- pièces jointes, date d'arrivée. Utilisé par l'outil read_emails ; réutilisable par tout outil qui lit
-- des emails (fichier .eml…).
--
--   local mime = require("mime")
--   local m = mime.lire(brut)
--   --> { from, to, cc, subject, text, attachments = { "plan.pdf" }, arrival = secondes UTC ou nil }
--   mime.lire(brut, true)   en plus : pieces = { { name = "plan.pdf", type = "application/pdf", data = octets } }
--
-- Jeux de caractères : UTF-8 et Europe de l'Ouest (ISO-8859-1, ISO-8859-15, Windows-1252) ; tout autre
-- jeu est lu comme Windows-1252. Le texte produit est toujours de l'UTF-8 valide.

local M = {}

---------------------------------------------------------------------------------------------------------
-- Encodages de transfert

local B64 = "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/"
local VALEUR_B64 = {}
for i = 1, 64 do VALEUR_B64[B64:byte(i)] = i - 1 end

-- Base64 → octets (les caractères hors alphabet, fins de ligne comprises, sont ignorés)
local function base64(s)
  local octets, n, bits = {}, 0, 0
  for i = 1, #s do
    local v = VALEUR_B64[s:byte(i)]
    if v then
      n, bits = (n << 6 | v) & 0xFFFF, bits + 6
      if bits >= 8 then
        bits = bits - 8
        octets[#octets + 1] = string.char(n >> bits & 0xFF)
      end
    end
  end
  return table.concat(octets)
end

local function hexa(h) return string.char(tonumber(h, 16)) end

local function quoted_printable(s)
  return (s:gsub("=\r?\n", ""):gsub("=(%x%x)", hexa))
end

---------------------------------------------------------------------------------------------------------
-- Jeux de caractères → UTF-8

local CP1252 = {
  [0x80] = 0x20AC, [0x82] = 0x201A, [0x83] = 0x0192, [0x84] = 0x201E, [0x85] = 0x2026, [0x86] = 0x2020,
  [0x87] = 0x2021, [0x88] = 0x02C6, [0x89] = 0x2030, [0x8A] = 0x0160, [0x8B] = 0x2039, [0x8C] = 0x0152,
  [0x8E] = 0x017D, [0x91] = 0x2018, [0x92] = 0x2019, [0x93] = 0x201C, [0x94] = 0x201D, [0x95] = 0x2022,
  [0x96] = 0x2013, [0x97] = 0x2014, [0x98] = 0x02DC, [0x99] = 0x2122, [0x9A] = 0x0161, [0x9B] = 0x203A,
  [0x9C] = 0x0153, [0x9E] = 0x017E, [0x9F] = 0x0178,
}
local LATIN9 = { [0xA4] = 0x20AC, [0xA6] = 0x0160, [0xA8] = 0x0161, [0xB4] = 0x017D, [0xB8] = 0x017E,
                 [0xBC] = 0x0152, [0xBD] = 0x0153, [0xBE] = 0x0178 }

-- Texte en UTF-8 valide. UTF-8 (ou ASCII) annoncé mais invalide : lu comme Windows-1252. ISO-8859-1 est lu
-- comme Windows-1252, comme le font les navigateurs (les deux ne diffèrent que par des caractères de contrôle).
function M.utf8(octets, charset)
  charset = (charset or ""):lower():gsub("[%s\"']", "")
  if charset == "" or charset == "utf-8" or charset == "utf8" or charset == "us-ascii" or charset == "ascii" then
    if utf8.len(octets) then return octets end
  end
  local speciaux = (charset == "iso-8859-15" or charset == "latin9" or charset == "latin-9") and LATIN9 or CP1252
  return (octets:gsub("[\128-\255]", function(c)
    local b = c:byte()
    return utf8.char(speciaux[b] or b)
  end))
end

---------------------------------------------------------------------------------------------------------
-- En-têtes

local function mot_encode(charset, codage, texte)
  local octets
  if codage == "B" or codage == "b" then
    octets = base64(texte)
  else
    octets = texte:gsub("_", " "):gsub("=(%x%x)", hexa)
  end
  return M.utf8(octets, (charset:gsub("%*.*$", "")))   -- "UTF-8*fr" : la langue est ignorée
end

-- Valeur d'en-tête lisible : mots encodés =?charset?B|Q?…?= décodés (RFC 2047), le reste en UTF-8
function M.entete(s)
  s = s:gsub("(%?=)%s+(=%?)", "%1%2")          -- l'espace entre deux mots encodés ne compte pas
  local morceaux, pos = {}, 1
  while true do
    local debut, fin, charset, codage, texte = s:find("=%?([^?%s]+)%?([BbQq])%?([^?%s]*)%?=", pos)
    if not debut then break end
    morceaux[#morceaux + 1] = M.utf8(s:sub(pos, debut - 1))
    morceaux[#morceaux + 1] = mot_encode(charset, codage, texte)
    pos = fin + 1
  end
  morceaux[#morceaux + 1] = M.utf8(s:sub(pos))
  return table.concat(morceaux)
end

-- Bloc d'en-têtes → table (noms en minuscules, première occurrence ; lignes repliées dépliées)
local function entetes(bloc)
  local h = {}
  bloc = bloc:gsub("\n[ \t]+", " ")
  for ligne in bloc:gmatch("[^\n]+") do
    local nom, valeur = ligne:match("^([%w%-]+)%s*:%s*(.-)%s*$")
    if nom then
      nom = nom:lower()
      if h[nom] == nil then h[nom] = valeur end
    end
  end
  return h
end

-- "text/plain; charset=\"utf-8\"" → "text/plain", { charset = "utf-8" }
local function type_et_parametres(valeur)
  valeur = valeur or ""
  local principal = (valeur:match("^%s*([^;%s]*)") or ""):lower()
  local params, pos = {}, valeur:find(";", 1, true) or #valeur + 1
  while pos <= #valeur do
    local nom, debut = valeur:match("^;%s*([^=;%s]+)%s*=%s*()", pos)
    if not nom then
      pos = valeur:find(";", pos + 1, true) or #valeur + 1
    else
      local v, suite
      if valeur:sub(debut, debut) == '"' then
        v, suite = valeur:match('^"([^"]*)"?()', debut)
      else
        v, suite = valeur:match("^([^;]*)()", debut)
        v = v:gsub("%s+$", "")
      end
      params[nom:lower()] = v
      pos = valeur:find(";", suite, true) or #valeur + 1
    end
  end
  return principal, params
end

-- Valeur d'un paramètre, y compris sous la forme RFC 2231 (nom*=UTF-8''%C3%A9t%C3%A9.pdf, nom*0*=…, nom*1*=…)
local function parametre(params, nom)
  local morceaux, charset, i = {}, nil, 0
  local direct = params[nom .. "*"]
  local source = direct and { [nom .. "*0*"] = direct } or params
  while true do
    local v, encode = source[nom .. "*" .. i .. "*"], true
    if v == nil then v, encode = source[nom .. "*" .. i], false end
    if v == nil then break end
    if encode then
      if i == 0 then
        local c, reste = v:match("^([^']*)'[^']*'(.*)$")
        if c then charset, v = c, reste end
      end
      v = v:gsub("%%(%x%x)", hexa)
    end
    morceaux[#morceaux + 1] = v
    i = i + 1
  end
  if #morceaux > 0 then return M.utf8(table.concat(morceaux), charset) end
  return params[nom] and M.entete(params[nom])   -- forme simple, parfois en mots encodés (RFC 2047)
end

---------------------------------------------------------------------------------------------------------
-- Dates

-- Secondes depuis le 1er janvier 1970 d'une date UTC (calcul direct : os.time compte en heure locale)
function M.epoch(annee, mois, jour, h, mi, s)
  local a = mois <= 2 and annee - 1 or annee
  local ere = (a >= 0 and a or a - 399) // 400
  local aoe = a - ere * 400
  local doy = (153 * (mois + (mois > 2 and -3 or 9)) + 2) // 5 + jour - 1
  local doe = aoe * 365 + aoe // 4 - aoe // 100 + doy
  return (ere * 146097 + doe - 719468) * 86400 + (h or 0) * 3600 + (mi or 0) * 60 + (s or 0)
end

local MOIS = { jan = 1, feb = 2, mar = 3, apr = 4, may = 5, jun = 6, jul = 7, aug = 8, sep = 9, oct = 10, nov = 11, dec = 12 }
local ZONES = { ut = 0, utc = 0, gmt = 0, z = 0, est = -5, edt = -4, cst = -6, cdt = -5, mst = -7, mdt = -6, pst = -8, pdt = -7 }

-- Date d'email ("Thu, 18 Dec 2026 09:30:00 +0100") ou d'IMAP ("18-Dec-2026 09:30:00 +0100") → secondes UTC
function M.date(texte)
  local j, mo, a, h, mi, reste = (texte or ""):match("(%d%d?)[%s%-]+(%a%a%a)%a*[%s%-]+(%d%d%d?%d?)%s+(%d%d?):(%d%d)(.*)$")
  mo = mo and MOIS[mo:lower()]
  if not mo then return nil end
  a = tonumber(a)
  if a < 50 then a = a + 2000 elseif a < 1000 then a = a + 1900 end
  local s = tonumber(reste:match("^:(%d%d)") or 0)
  local signe, zh, zm = reste:match("([%+%-])(%d%d)(%d%d)")
  local decalage
  if signe then
    decalage = (tonumber(zh) * 3600 + tonumber(zm) * 60) * (signe == "-" and -1 or 1)
  else
    decalage = (ZONES[(reste:match("%a+") or "gmt"):lower()] or 0) * 3600
  end
  return M.epoch(a, mo, tonumber(j), tonumber(h), tonumber(mi), s) - decalage
end

---------------------------------------------------------------------------------------------------------
-- Corps

local ENTITES = {
  nbsp = " ", amp = "&", lt = "<", gt = ">", quot = '"', apos = "'", eacute = "é", egrave = "è", ecirc = "ê",
  euml = "ë", agrave = "à", acirc = "â", auml = "ä", ccedil = "ç", icirc = "î", iuml = "ï", ocirc = "ô",
  ouml = "ö", ugrave = "ù", ucirc = "û", uuml = "ü", Eacute = "É", Egrave = "È", Ecirc = "Ê", Agrave = "À",
  Ccedil = "Ç", oelig = "œ", euro = "€", laquo = "«", raquo = "»", lsquo = "‘", rsquo = "’", ldquo = "“",
  rdquo = "”", hellip = "…", ndash = "–", mdash = "—", copy = "©", reg = "®", deg = "°", middot = "·",
  bull = "•", times = "×", shy = "", zwnj = "", zwj = "",
}
local BLOCS = { br = true, p = true, div = true, tr = true, table = true, ul = true, ol = true, h1 = true,
                h2 = true, h3 = true, h4 = true, h5 = true, h6 = true, blockquote = true, hr = true }

local function insensible(mot)   -- "style" → "[Ss][Tt][Yy][Ll][Ee]"
  return (mot:gsub("%a", function(c) return "[" .. c:upper() .. c:lower() .. "]" end))
end

local function caractere(code)
  if not code or code <= 0 or code > 0x10FFFF or (code >= 0xD800 and code <= 0xDFFF) then return "" end
  return utf8.char(code)
end

-- HTML → texte brut (approché : balises retirées, blocs séparés par des retours à la ligne)
function M.html_texte(html)
  local s = html:gsub("<!%-%-.-%-%->", "")
  for _, balise in ipairs({ "head", "style", "script", "title" }) do
    local b = insensible(balise)
    s = s:gsub("<%s*" .. b .. "[^>]*>.-<%s*/%s*" .. b .. "%s*>", "")
  end
  s = s:gsub("%s+", " ")
  s = s:gsub("<%s*(/?)%s*(%a%w*)[^>]*>", function(fermante, nom)
    nom = nom:lower()
    if nom == "li" then return fermante == "" and "\n- " or "" end
    if BLOCS[nom] then return "\n" end
    return ""
  end)
  s = s:gsub("<[^>]*>", "")
  s = s:gsub("&#[xX](%x+);", function(h) return caractere(tonumber(h, 16)) end)
  s = s:gsub("&#(%d+);", function(d) return caractere(tonumber(d)) end)
  s = s:gsub("&(%a+);", function(nom) return ENTITES[nom] end)
  return s
end

-- Retire les espaces en fin de ligne et les lignes vides en trop
local function nettoyer(texte)
  texte = texte:gsub("\r\n?", "\n"):gsub("[ \t]+\n", "\n"):gsub("\n\n\n+", "\n\n")
  return (texte:gsub("^%s+", ""):gsub("%s+$", ""))
end

-- Parties d'un multipart (une partie incomplète, ex. email lu en partie, est gardée telle quelle)
local function decouper(corps, limite)
  local parties, morceau = {}, nil
  local marque = "--" .. limite
  for ligne in (corps .. "\n"):gmatch("([^\n]*)\n") do
    local l = ligne:gsub("%s+$", "")
    if l == marque or l == marque .. "--" then
      if morceau then parties[#parties + 1] = table.concat(morceau, "\n") end
      if l ~= marque then return parties end
      morceau = {}
    elseif morceau then
      morceau[#morceau + 1] = ligne
    end
  end
  if morceau and #morceau > 0 then parties[#parties + 1] = table.concat(morceau, "\n") end
  return parties
end

local function decoder(corps, h, charset)
  local codage = (h["content-transfer-encoding"] or ""):lower():gsub("%s", "")
  if codage == "base64" then corps = base64(corps)
  elseif codage == "quoted-printable" then corps = quoted_printable(corps) end
  return M.utf8(corps, charset)
end

local function parcourir(brut, res, profondeur)
  local bloc, corps = "", brut:sub(2)                   -- partie sans en-têtes : elle commence par une ligne vide
  if brut:sub(1, 1) ~= "\n" then
    local separation = brut:find("\n\n", 1, true)
    bloc = separation and brut:sub(1, separation - 1) or brut
    corps = separation and brut:sub(separation + 2) or ""
  end
  local h = entetes(bloc)
  local type_, params = type_et_parametres(h["content-type"])
  if type_ == "" then type_ = "text/plain" end
  local disposition, dparams = type_et_parametres(h["content-disposition"])
  local nom = parametre(dparams, "filename") or parametre(params, "name")
  local joint = disposition == "attachment" or nom ~= nil

  if type_:find("^multipart/") and params.boundary and profondeur < 20 then
    for _, partie in ipairs(decouper(corps, params.boundary)) do parcourir(partie, res, profondeur + 1) end
  elseif type_ == "text/plain" and not joint then
    res.textes[#res.textes + 1] = decoder(corps, h, params.charset)
  elseif type_ == "text/html" and not joint then
    res.html = res.html or decoder(corps, h, params.charset)
  elseif disposition == "attachment" or (nom and not type_:find("^image/")) then
    res.attachments[#res.attachments + 1] = nom or type_   -- pièce jointe : son nom (et son contenu si demandé)
    if res.pieces then
      local codage = (h["content-transfer-encoding"] or ""):lower():gsub("%s", "")
      local octets = codage == "base64" and base64(corps) or codage == "quoted-printable" and quoted_printable(corps)
        or corps
      res.pieces[#res.pieces + 1] = { name = nom, type = type_, data = octets }
    end
  end                                                     -- (images intégrées au message : ignorées)
  return h
end

---------------------------------------------------------------------------------------------------------

-- Email brut → { from, to, cc, subject, text, attachments, arrival } ; avec pieces vrai, aussi le contenu
-- (octets décodés) des pièces jointes : pieces = { { name (nil si absent), type, data } }
-- arrival : date d'arrivée en secondes UTC, lue dans le premier en-tête Received (ajouté par le serveur qui a
-- reçu l'email), à défaut dans l'en-tête Date ; nil si aucune date n'est lisible.
function M.lire(brut, pieces)
  brut = brut:gsub("\r\n", "\n")
  local res = { textes = {}, attachments = {}, pieces = pieces and {} or nil }
  local h = parcourir(brut, res, 0)
  local texte = #res.textes > 0 and table.concat(res.textes, "\n\n") or M.html_texte(res.html or "")
  local function valeur(nom) return h[nom] and M.entete(h[nom]) end
  return {
    from = valeur("from"), to = valeur("to"), cc = valeur("cc"), subject = valeur("subject"),
    text = nettoyer(texte), attachments = res.attachments, pieces = res.pieces,
    arrival = M.date(h.received and h.received:match(";([^;]*)$")) or M.date(h.date),
  }
end

return M
