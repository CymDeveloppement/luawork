-- Claude Code en ligne de commande (claude -p), avec l'abonnement Claude de l'utilisateur : moteur "claude" des
-- appels ai (ia.lua) et de l'agent (outils/agent.lua). Choix dans .env : AI_ENGINE=claude (et AGENT_ENGINE pour
-- l'agent seul) ; AI_MODEL / AGENT_MODEL : sonnet, opus, haiku ou un nom complet. CLAUDE_BIN : la commande
-- (défaut : claude).
-- Claude est toujours lancé sans réglages ni CLAUDE.md de l'utilisateur (--setting-sources ""), sans serveur MCP,
-- sans skills et sans session gardée ; ses outils et ses droits sont fixés par l'appelant.
local json = require("json")
local systeme = require("systeme")
local env = require("env")

local M = {}

local MAX_TOTAL = 50 * 1024 * 1024   -- octets lus au plus sur sa sortie
local MAX_LIGNE = 4 * 1024 * 1024    -- un événement plus long est ignoré (sans le garder en mémoire)

local function commande()
  return env.get("CLAUDE_BIN") or "claude"
end

-- Jetons d'un usage de l'API (entrée, sortie, cache)
function M.jetons(u)
  if type(u) ~= "table" then return 0 end
  local n = 0
  for _, k in ipairs({ "input_tokens", "output_tokens", "cache_read_input_tokens", "cache_creation_input_tokens" }) do
    n = n + (tonumber(u[k]) or 0)
  end
  return n
end

-- Lance claude -p. o :
--   prompt (envoyé sur l'entrée standard), system (remplace le prompt système de Claude Code) ou append (ajouté
--   au sien), model, tools (liste ; {} : aucun outil), allow / deny (règles de permission), permission (mode),
--   dirs (dossiers ajoutés), dossier (dossier courant), max_turns, schema (JSON Schema de la réponse), duree
--   (secondes, 1800), evenement(e) : appelée pour chaque événement du flux.
-- Renvoie l'événement final { result, structured_output, num_turns, usage, total_cost_usd, … }, ou nil et un
-- message.
function M.lancer(o)
  local a = { systeme.argument(commande()), "-p", "--output-format", "stream-json", "--verbose",
              "--no-session-persistence", "--strict-mcp-config", "--disable-slash-commands", "--setting-sources", "''" }
  if systeme.windows then a[#a] = '""' end
  local function opt(nom, valeur) a[#a + 1] = nom a[#a + 1] = systeme.argument(valeur) end
  if o.model then opt("--model", o.model) end
  opt("--tools", table.concat(o.tools or {}, ","))
  if o.allow and #o.allow > 0 then opt("--allowedTools", table.concat(o.allow, " ")) end
  if o.deny and #o.deny > 0 then opt("--disallowedTools", table.concat(o.deny, " ")) end
  if o.permission then opt("--permission-mode", o.permission) end
  for _, d in ipairs(o.dirs or {}) do opt("--add-dir", d) end
  if o.max_turns then opt("--max-turns", tostring(math.floor(o.max_turns))) end
  if o.schema then opt("--json-schema", json.encode(o.schema)) end
  if o.system then opt("--system-prompt", o.system) end
  if o.append then opt("--append-system-prompt", o.append) end
  local ligne = table.concat(a, " ")

  local fichier = systeme.fichier_temp(o.prompt or "")
  if not systeme.windows then
    -- jamais lancé comme une session imbriquée ; mémoire plafonnée ; durée limitée
    ligne = "env -u CLAUDECODE " .. ligne
    local iso = systeme.isolement()
    if iso.systemd then
      ligne = "systemd-run --user --scope -q --expand-environment=no -p MemoryMax=4G -p MemorySwapMax=0 -- " .. ligne
    end
    if iso.timeout then ligne = ("timeout -k 10 %d %s"):format(math.floor(o.duree or 1800), ligne) end
  end
  if o.dossier then
    ligne = (systeme.windows and "cd /d " or "cd ") .. systeme.argument(o.dossier) .. " && " .. ligne
  end
  local p = assert(io.popen(ligne .. " < " .. systeme.argument(fichier) .. " 2>&1"))

  -- Lecture par morceaux : une ligne par événement JSON ; le reste (messages d'erreur) est gardé à part
  local final, bruit, reste, total, trop_long = nil, {}, "", 0, false
  local function traiter(l)
    if l == "" then return end
    local bon, e = pcall(json.decode, l)
    if bon and type(e) == "table" and e.type then
      if e.type == "result" then final = e end
      if o.evenement then o.evenement(e) end
    elseif #bruit < 20 then
      bruit[#bruit + 1] = l:sub(1, 300)
    end
  end
  while total < MAX_TOTAL do
    local morceau = p:read(65536)
    if not morceau then break end
    total = total + #morceau
    reste = reste .. morceau
    while true do
      local fin = reste:find("\n", 1, true)
      if not fin then break end
      local l = reste:sub(1, fin - 1)
      reste = reste:sub(fin + 1)
      if trop_long then trop_long = false else traiter(l) end
    end
    if #reste > MAX_LIGNE then reste, trop_long = "", true end
  end
  if not trop_long then traiter(reste) end
  local _, fin, code = p:close()
  os.remove(fichier)

  local texte_bruit = table.concat(bruit, "\n"):gsub("%s+$", "")
  if not final then
    if fin == "exit" and code == 124 then return nil, ("claude : durée dépassée (%d s)"):format(o.duree or 1800) end
    return nil, "claude : pas de réponse" .. (texte_bruit ~= "" and (" : " .. texte_bruit) or
      (" (code de sortie " .. tostring(code) .. ")"))
  end
  -- coût de l'appel (couts.json), réussi ou non : Claude Code le donne dans l'événement final
  require("couts").noter("claude", o.model or "?", M.jetons(final.usage), final.total_cost_usd)
  if final.is_error or (final.subtype and final.subtype ~= "success") then
    local raison = type(final.result) == "string" and final.result ~= "" and final.result or final.subtype
    if final.subtype == "error_max_turns" then raison = "nombre de tours maximal atteint (" .. tostring(o.max_turns) .. ")" end
    if type(final.errors) == "table" and final.errors[1] then raison = raison .. " : " .. tostring(final.errors[1]) end
    return nil, "claude : " .. tostring(raison)
  end
  return final
end

-- Appel simple (moteur des appels ai) : sans outil, dans le dossier temporaire. messages : ceux de l'API (system,
-- user, assistant). Renvoie le texte et l'usage { total_tokens, cost }, ou nil et le message.
function M.appeler(messages, model)
  local system, parties = {}, {}
  for _, m in ipairs(messages) do
    if m.role == "system" then system[#system + 1] = m.content
    elseif #messages > 2 then parties[#parties + 1] = (m.role == "assistant" and "Assistant : " or "") .. m.content
    else parties[#parties + 1] = m.content end
  end
  local final, err = M.lancer({
    prompt = table.concat(parties, "\n\n"),
    system = #system > 0 and table.concat(system, "\n\n") or "Tu es un assistant utile.",
    model = model, tools = {}, max_turns = 1, dossier = systeme.dossier_temp(), duree = 600,
  })
  if not final then return nil, err end
  if type(final.result) ~= "string" then return nil, "claude : réponse inattendue" end
  return final.result, { total_tokens = M.jetons(final.usage), cost = final.total_cost_usd }
end

return M
