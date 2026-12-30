-- Lit une issue GitHub et toute sa conversation, par exemple pour qu'un agent réponde au dernier commentaire :
--   read_issue(42)                          l'issue 42 du dépôt cloné dans le workdir
--   read_issue(i)                           i : l'entrée de every_new_issue ou de every_issue_comment ({ issue = … })
--   read_issue { 42, repo = "o/depot" }     sans clone du dépôt dans le workdir
-- data : { issue, url, title, author, state, labels, body, created_at,
--          comments = { { author, body, created_at, url, luawork } }, text }
--   luawork : commentaire posté par un workflow (comment_issue, marque <!-- luawork -->) ; text : le fil en Markdown
--   (issue puis commentaires, avec auteur et date ; les marques et signatures de luaWork retirées), à donner à ai ou
--   agent. Avec gh (GH dans .env).
local json = require("json")
local depot = require("depot")
local travail = require("travail")
local commentaire = require("commentaire")

local MAX_SORTIE = 20 * 1024 * 1024

-- Texte d'un commentaire de luaWork sans sa marque ni sa signature (premier paragraphe : « 🤖 **luaWork** · … »)
local function nettoyer(corps)
  corps = corps:gsub("\r\n", "\n"):gsub("%s*" .. commentaire.MARQUE:gsub("%p", "%%%0") .. "%s*", "\n")
  corps = corps:gsub("^[^\n]*%*%*[^\n]*%*%*[^\n]*\n\n", "", 1)
  return (corps:gsub("^%s+", ""):gsub("%s+$", ""))
end

local etape = tool("read_issue", function(input, o)
  local n = math.tointeger(tonumber(o.issue))
  if not n or n <= 0 then return fail("numéro d'issue manquant : read_issue(42) ou read_issue(entrée du déclencheur)") end
  local dir = travail.dossier
  if not o.repo and type(dir) ~= "string" then return fail("dépôt inconnu : repo = \"o/depot\", ou un workdir cloné") end
  local args = { "issue", "view", tostring(n), "--json", "number,url,title,author,state,labels,body,createdAt,comments" }
  if o.repo then args[#args + 1] = "--repo" args[#args + 1] = o.repo end
  local sortie, err = depot.gh(args, not o.repo and dir or nil, MAX_SORTIE)
  if not sortie then return fail(("issue #%d illisible : %s"):format(n, tostring(err))) end
  local bon, v = pcall(json.decode, sortie)
  if not bon or type(v) ~= "table" or not math.tointeger(v.number) then
    return fail(("issue #%d : réponse illisible de gh : %s"):format(n, sortie:sub(1, 200)))
  end
  local function login(a) return type(a) == "table" and a.login or nil end
  local labels = json.array()
  for _, l in ipairs(type(v.labels) == "table" and v.labels or {}) do
    if type(l) == "table" and type(l.name) == "string" then labels[#labels + 1] = l.name end
  end
  local data = { issue = n, url = v.url, title = type(v.title) == "string" and v.title or "", author = login(v.author),
                 state = v.state, labels = labels, body = type(v.body) == "string" and v.body or "",
                 created_at = v.createdAt, comments = json.array() }
  local lignes = { ("# Issue #%d : %s"):format(n, data.title),
                   ("Ouverte par @%s le %s (%s)"):format(tostring(data.author), tostring(data.created_at), tostring(v.state)),
                   "", data.body }
  for _, c in ipairs(type(v.comments) == "table" and v.comments or {}) do
    local corps = type(c.body) == "string" and c.body or ""
    local auto = corps:find(commentaire.MARQUE, 1, true) ~= nil
    data.comments[#data.comments + 1] = { author = login(c.author), body = corps, created_at = c.createdAt,
                                          url = c.url, luawork = auto }
    lignes[#lignes + 1] = ""
    lignes[#lignes + 1] = ("## @%s, le %s%s"):format(tostring(login(c.author)), tostring(c.createdAt),
      auto and " (réponse automatique de l'agent)" or "")
    lignes[#lignes + 1] = auto and nettoyer(corps) or corps
  end
  data.text = table.concat(lignes, "\n")
  print(("  issue #%d : %s (%d commentaire(s))"):format(n, data.title:sub(1, 60), #data.comments))
  return ok(data)
end)

return function(argument)
  local o = {}
  if type(argument) == "table" and not argument.status then
    for k, v in pairs(argument) do if k ~= 1 then o[k] = v end end
    local premier = argument[1]
    if type(premier) == "table" then o.issue = o.issue or premier.issue else o.issue = o.issue or premier end
  else
    o.issue = argument
  end
  o = { issue = o.issue, repo = o.repo }       -- seulement ce qui sert (l'entrée d'un déclencheur a d'autres champs)
  if math.tointeger(tonumber(o.issue)) then o.title = "#" .. math.tointeger(tonumber(o.issue)) end
  return etape(o)
end
