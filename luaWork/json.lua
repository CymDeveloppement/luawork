-- Mini bibliothèque JSON (encode / decode), Lua pur, sans dépendance

local M = {}

-- Marque une table comme liste JSON : une liste vide s'encode alors en [] et non en {}
local LISTE = {}
function M.array(t)
  return setmetatable(t or {}, LISTE)
end

local ECHAPPEMENTS = {
  ['"'] = '\\"', ['\\'] = '\\\\', ['\b'] = '\\b', ['\f'] = '\\f',
  ['\n'] = '\\n', ['\r'] = '\\r', ['\t'] = '\\t',
}

local function encoder_chaine(s)
  return '"' .. s:gsub('[%c"\\]', function(c)
    return ECHAPPEMENTS[c] or ("\\u%04x"):format(c:byte())
  end) .. '"'
end

-- Une table est une liste si toutes ses clés sont des entiers positifs.
-- Renvoie la taille (les trous, ex. issus de null, seront encodés en null)
local function taille_liste(t)
  local max = 0
  for k in pairs(t) do
    if math.type(k) ~= "integer" or k < 1 then return nil end
    if k > max then max = k end
  end
  return max
end

local function encoder(v, niveau)
  local tv = type(v)
  if v == nil then
    return "null"
  elseif tv == "boolean" then
    return tostring(v)
  elseif tv == "number" then
    if v ~= v or v == math.huge or v == -math.huge then return "null" end
    if math.type(v) == "integer" then return tostring(v) end
    return ("%.17g"):format(v)
  elseif tv == "string" then
    return encoder_chaine(v)
  elseif tv == "table" then
    if next(v) == nil then return getmetatable(v) == LISTE and "[]" or "{}" end
    local pad = "\n" .. ("  "):rep(niveau + 1)
    local fin = "\n" .. ("  "):rep(niveau)
    local parties = {}
    local n = taille_liste(v)
    if n then
      for i = 1, n do parties[i] = encoder(v[i], niveau + 1) end
      return "[" .. pad .. table.concat(parties, "," .. pad) .. fin .. "]"
    end
    local cles = {}
    for k in pairs(v) do
      if type(k) ~= "string" then error("clé JSON non textuelle : " .. tostring(k)) end
      cles[#cles + 1] = k
    end
    table.sort(cles)
    for i, k in ipairs(cles) do
      parties[i] = encoder_chaine(k) .. ": " .. encoder(v[k], niveau + 1)
    end
    return "{" .. pad .. table.concat(parties, "," .. pad) .. fin .. "}"
  end
  error("type non encodable en JSON : " .. tv)
end

function M.encode(v)
  return encoder(v, 0)
end

local SIMPLES = {
  b = "\b", f = "\f", n = "\n", r = "\r", t = "\t",
  ['"'] = '"', ["\\"] = "\\", ["/"] = "/",
}

function M.decode(texte)
  local pos = 1

  local function erreur(msg)
    error(("JSON invalide (position %d) : %s"):format(pos, msg), 0)
  end

  local function espaces()
    pos = texte:find("[^ \t\r\n]", pos) or #texte + 1
  end

  local function chaine()
    pos = pos + 1 -- saute le guillemet ouvrant
    local morceaux = {}
    while true do
      local c = texte:sub(pos, pos)
      if c == "" then erreur("chaîne non terminée") end
      if c == '"' then
        pos = pos + 1
        return table.concat(morceaux)
      elseif c == "\\" then
        local e = texte:sub(pos + 1, pos + 1)
        if SIMPLES[e] then
          morceaux[#morceaux + 1] = SIMPLES[e]
          pos = pos + 2
        elseif e == "u" then
          local code = tonumber(texte:sub(pos + 2, pos + 5):match("^%x%x%x%x$") or "", 16)
          if not code then erreur("séquence \\u invalide") end
          pos = pos + 6
          -- Paire de substitution UTF-16 (emojis, etc.)
          if code >= 0xD800 and code <= 0xDBFF and texte:sub(pos, pos + 1) == "\\u" then
            local bas = tonumber(texte:sub(pos + 2, pos + 5):match("^%x%x%x%x$") or "", 16)
            if bas and bas >= 0xDC00 and bas <= 0xDFFF then
              code = 0x10000 + (code - 0xD800) * 0x400 + (bas - 0xDC00)
              pos = pos + 6
            end
          end
          morceaux[#morceaux + 1] = utf8.char(code)
        else
          erreur("échappement inconnu")
        end
      else
        local fin = texte:find('["\\]', pos) or #texte + 1
        morceaux[#morceaux + 1] = texte:sub(pos, fin - 1)
        pos = fin
      end
    end
  end

  local valeur

  local function objet()
    pos = pos + 1
    local obj = {}
    espaces()
    if texte:sub(pos, pos) == "}" then pos = pos + 1; return obj end
    while true do
      espaces()
      if texte:sub(pos, pos) ~= '"' then erreur("clé attendue") end
      local cle = chaine()
      espaces()
      if texte:sub(pos, pos) ~= ":" then erreur("':' attendu") end
      pos = pos + 1
      obj[cle] = valeur()
      espaces()
      local s = texte:sub(pos, pos)
      pos = pos + 1
      if s == "}" then return obj end
      if s ~= "," then erreur("',' ou '}' attendu") end
    end
  end

  local function liste()
    pos = pos + 1
    local l, n = M.array(), 0
    espaces()
    if texte:sub(pos, pos) == "]" then pos = pos + 1; return l end
    while true do
      n = n + 1
      l[n] = valeur()
      espaces()
      local s = texte:sub(pos, pos)
      pos = pos + 1
      if s == "]" then return l end
      if s ~= "," then erreur("',' ou ']' attendu") end
    end
  end

  valeur = function()
    espaces()
    local c = texte:sub(pos, pos)
    if c == "{" then return objet()
    elseif c == "[" then return liste()
    elseif c == '"' then return chaine()
    elseif texte:sub(pos, pos + 3) == "true" then pos = pos + 4; return true
    elseif texte:sub(pos, pos + 4) == "false" then pos = pos + 5; return false
    elseif texte:sub(pos, pos + 3) == "null" then pos = pos + 4; return nil
    end
    local nombre = texte:match("^-?%d+%.?%d*[eE]?[-+]?%d*", pos)
    local n = nombre and tonumber(nombre)
    if not n then erreur("valeur inattendue") end
    pos = pos + #nombre
    return n
  end

  local resultat = valeur()
  espaces()
  if pos <= #texte then erreur("contenu en trop après la valeur") end
  return resultat
end

return M
