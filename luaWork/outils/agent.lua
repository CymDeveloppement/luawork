-- Confie une tâche à l'IA, qui l'accomplit en lançant elle-même des commandes shell dans le bac à sable (cdc EF16,
-- EF17), jusqu'à donner sa réponse. Boucle sur le modèle de mini-swe-agent : un bloc ```bash par tour.
--   agent { "Explique comment fonctionne la reprise d'un workflow.", dir = "/chemin/projet" }
--   agent { consigne, mode = "ecriture", files = { dossier_logs }, max_steps = 30,
--           ro = { ["/prod"] = autre_dossier }, exclude = { "*.log" }, model = "…", timeout = 120 }
-- prompt (ou le premier élément) : la tâche ; data (facultatif) : texte joint à la tâche.
-- dir : dossier de travail, vu en /projet (défaut : le workdir du workflow) ; mode : "lecture" (défaut),
-- "jetable" ou "ecriture" (EF16) : l'agent ne modifie rien sans mode = "ecriture".
-- files : fichiers ou dossiers fournis en lecture seule, chacun vu en /donnees/<son nom>.
-- diff = "origin/beta" (une branche, une étiquette ou un commit) : les commits de base..HEAD et le diff base...HEAD
-- du dossier de travail, calculés avant l'agent, lui sont fournis en /donnees/changements.diff ; c'est ainsi qu'un
-- agent de revue voit les changements (dans le bac à sable, .git est caché ; avec claude, pas de règle git).
-- max_steps : tours au plus (20) ; max_tokens : jetons au plus pour l'appel (facultatif) ; timeout : secondes par
-- commande (60) ; format = "json" : réponse finale en objet JSON ; context = false : sans le contexte du workflow ;
-- transcript = chemin : la conversation complète y est écrite en JSON.
-- data produit : { answer, steps = { { command, code, output } }, turns, tokens, model }.
-- En mode écriture (sauf format = "json"), la réponse finale est un compte rendu (pour commit_ai) : answer est
-- son résumé, et changes la liste des changements { { title, description, files = { chemins } } } (vide si rien
-- n'a été modifié).
-- Modèle : model, sinon AGENT_MODEL, sinon AI_MODEL (.env).
-- Moteur : engine, sinon AGENT_ENGINE, sinon AI_ENGINE (.env) : "api" (cette boucle, dans bwrap) ou "claude"
-- (Claude Code, voir avec_claude ; options en plus : allow = { règles de permission }, max_duration = secondes).
-- allow refuse les règles git : « Bash(git diff:*) » laisse passer git diff --output=<fichier>, qui écrit n'importe
-- où ; les commandes git en lecture seule sont déjà permises par Claude Code, qui contrôle leurs options.
-- data produit en plus avec claude : cost (dollars, indicatif avec un abonnement).
local systeme = require("systeme")
local json = require("json")
local env = require("env")
local ia = require("ia")
local travail = require("travail")

local MAX_OBSERVATION = 10000   -- caractères de sortie renvoyés au modèle à chaque tour (début et fin)
local MAX_TRACE = 2000          -- caractères de sortie gardés dans data.steps

local MODES = {
  lecture = "Les fichiers sont en lecture seule : tu ne peux rien modifier.",
  jetable = "Tu peux modifier les fichiers pour essayer (lancer un test, une vérification) : rien ne sera conservé.",
  ecriture = "Tes modifications des fichiers de /projet seront conservées : c'est ainsi que tu livres ton travail. "
    .. "Ne modifie que ce qui est nécessaire.",
}

local RAPPORT = {
  "Ta réponse finale est un compte rendu : un unique objet JSON (dans un bloc ```json), sans autre texte :",
  "```json",
  '{"summary": "ce que tu as fait, en quelques phrases",',
  ' "changes": [{"title": "titre court du changement", "description": "le problème, sa cause, la correction",',
  '              "files": ["chemin/relatif/du/fichier.php"]}]}',
  "```",
  "Un élément de changes par changement indépendant, avec tous les fichiers que tu as modifiés pour lui (chemins "
    .. "relatifs à /projet). Si tu n'as rien modifié : \"changes\": [].",
}

-- Réponse en mode écriture : le compte rendu { summary, changes }, ou nil s'il est mal formé
local function lire_rapport(v, racine)
  if type(v) ~= "table" or type(v.changes) ~= "table" then return nil end
  local changes = json.array()
  for _, c in ipairs(v.changes) do
    if type(c) ~= "table" or type(c.title) ~= "string" or type(c.files) ~= "table" then return nil end
    local fichiers = json.array()
    for _, f in ipairs(c.files) do
      if type(f) ~= "string" then return nil end
      if racine and f:sub(1, #racine + 1) == racine .. "/" then f = f:sub(#racine + 2) end
      f = f:gsub("^/projet/", ""):gsub("^%./", "")
      if f ~= "" and not f:find("^/") then fichiers[#fichiers + 1] = f end   -- hors du projet (mémoire) : ignoré
    end
    changes[#changes + 1] = { title = c.title, description = type(c.description) == "string" and c.description or "",
                              files = fichiers }
  end
  return { summary = type(v.summary) == "string" and v.summary or "", changes = changes }
end

local conso = {}     -- consommation de l'appel en cours (moteur api), notée dans couts.json à la fin
local memoires

local function consignes(o, rapport, ro)
  local cibles = {}
  for cible in pairs(ro) do cibles[#cibles + 1] = cible end
  table.sort(cibles)
  local lignes = {}
  local function l(texte) if texte then lignes[#lignes + 1] = texte end end
  for _, t in ipairs({
    "Tu es un agent qui travaille dans un bac à sable Linux, sans réseau.",
    "Le dossier de travail est /projet (dossier courant). " .. MODES[o.mode or "lecture"],
  }) do l(t) end
  if #cibles > 0 then l("Aussi disponibles en lecture seule : " .. table.concat(cibles, ", ") .. ".") end
  for _, t in ipairs({
    "",
    "Pour agir, réponds avec un court raisonnement suivi d'exactement UN bloc :",
    "```bash",
    "commande",
    "```",
    "Tu recevras son code de sortie et sa sortie. Chaque commande est limitée à " .. (o.timeout or 60)
      .. " secondes, et une sortie de plus de " .. MAX_OBSERVATION .. " caractères est coupée au milieu : préfère "
      .. "grep -rn, sed -n 'a,bp', head, wc. Pas de commande interactive (éditeur, pager) : pour modifier un "
      .. "fichier, utilise sed -i, ou cat avec un here-document.",
    "Quand tu as fini, réponds SANS aucun bloc bash : ce message est ta réponse finale.",
    "Ne te contente jamais d'annoncer ce que tu vas faire : chaque message contient soit une commande, soit la "
      .. "réponse finale.",
  }) do l(t) end
  if o.format == "json" then
    l("Ta réponse finale doit être un unique objet JSON (dans un bloc ```json), sans autre texte.")
  elseif rapport then
    for _, t in ipairs(RAPPORT) do l(t) end
  end
  l(require("memoire").consigne(function(id) return "/memoire/" .. id end))
  l("Tu as au plus " .. (o.max_steps or 20) .. " tours.")
  return table.concat(lignes, "\n")
end

-- Sortie trop longue : début et fin, avec la mention de la coupure
local function couper(texte, max)
  if #texte <= max then return texte end
  local moitie = max // 2
  return texte:sub(1, moitie) .. ("\n[… %d caractères coupés …]\n"):format(#texte - max) .. texte:sub(-moitie)
end

local function abreger(texte)
  texte = texte:gsub("%s+", " ")
  return #texte > 70 and (texte:sub(1, 69) .. "…") or texte
end

-- Commande écrite comme un appel d'outil, {"command": "…"} (habitude de modèles entraînés aux appels de fonctions)
local function commande_json(texte)
  local debut = texte:find('{%s*"command"%s*:')
  if not debut then return nil end
  local bon, v = pcall(json.decode, texte:sub(debut):match("^(.*})"))
  if bon and type(v) == "table" and type(v.command) == "string" and v.command ~= "" then return v.command end
end

-- Réponse finale en JSON : bloc ```json, sinon le texte entier ; nil si ce n'est pas un objet JSON
local function lire_json(texte)
  local bloc = texte:match("```json%s*\n(.-)\n?```") or texte:match("^%s*(.-)%s*$")
  local bon, v = pcall(json.decode, bloc)
  if bon and type(v) == "table" and next(v) ~= nil and not v[1] then return v end
end

-- transcript : la conversation complète, écrite en JSON (relecture, mise au point des consignes)
local function fini(o, messages, message)
  if type(o.transcript) == "string" then
    local f = io.open(travail.chemin(o.transcript), "wb")
    if f then f:write(json.encode(messages), "\n") f:close() end
  end
  return message
end

-- Moteur claude (claude.lua) : Claude Code fait toute la boucle, dans le dossier de travail lui-même (pas de
-- bwrap). Ses droits : lire, chercher (Read, Grep, Glob) dans ce dossier et les fichiers fournis ; modifier (Edit,
-- Write) seulement en mode écriture, seulement dans ce dossier (ni .git, ni .env*) ; une seule commande shell,
-- php -l (plus o.allow). Tout le reste (autre commande, réseau, fichier ailleurs) lui est refusé.
local SCHEMA_RAPPORT = {
  type = "object", required = { "summary", "changes" },
  properties = {
    summary = { type = "string" },
    changes = { type = "array", items = { type = "object", required = { "title", "description", "files" },
      properties = { title = { type = "string" }, description = { type = "string" },
                     files = { type = "array", items = { type = "string" } } } } },
  },
}

local function resume_outil(nom, entree, racine)
  local function rel(p)
    p = tostring(p or "")
    if p:sub(1, #racine + 1) == racine .. "/" then return p:sub(#racine + 2) end
    return p
  end
  if type(entree) ~= "table" then return nom end
  if nom == "Bash" then return entree.command or nom end
  if entree.file_path then return nom .. " " .. rel(entree.file_path) end
  if entree.pattern then return nom .. " " .. entree.pattern .. (entree.path and (" " .. rel(entree.path)) or "") end
  return nom
end

local function avec_claude(o, dir, ro, rapport, modele)
  local claude = require("claude")
  if o.mode == "jetable" then return fail("mode jetable impossible avec le moteur claude") end
  local racine = travail.reel(dir) or dir
  local ecriture = o.mode == "ecriture"
  local tools = { "Read", "Grep", "Glob", "Bash" }
  if ecriture then tools[#tools + 1] = "Edit" tools[#tools + 1] = "Write" end
  local allow = { "Bash(php -l:*)" }
  for _, r in ipairs(o.allow or {}) do
    if type(r) ~= "string" then return fail("allow : une règle de permission est attendue, ex. \"Bash(make test)\"") end
    if r:gsub("%s+", " "):match("^Bash%( ?git[ :)]") then
      return fail("allow : pas de règle git (" .. r .. " laisserait passer --output, qui écrit n'importe où) ; "
        .. "git en lecture est déjà permis ; pour une revue, diff = \"origin/<base>\" fournit les changements")
    end
    allow[#allow + 1] = r
  end
  local deny = { "Read(./**/.env*)", "Edit(./**/.env*)", "Write(./**/.env*)", "Edit(./.git/**)", "Write(./.git/**)" }
  -- mémoires (memory) : dossiers ajoutés, en écriture même en lecture (le code, lui, reste protégé par deny)
  local memoire = require("memoire")
  local memoires_reelles = {}
  for _, id in ipairs(memoire.ids) do
    local d = travail.reel(memoire.dossier(id)) or memoire.dossier(id)
    memoires_reelles[id] = d
  end
  if #memoire.ids > 0 and not ecriture then
    tools[#tools + 1] = "Edit" tools[#tools + 1] = "Write"
    deny[#deny + 1] = "Edit(./**)" deny[#deny + 1] = "Write(./**)"
  end
  -- fichiers fournis : leur dossier est ajouté (en lecture : écriture refusée) ; /donnees/<nom> renvoie à eux
  local dirs, correspondances, cibles = {}, {}, {}
  for cible in pairs(ro) do cibles[#cibles + 1] = cible end
  table.sort(cibles)
  for _, cible in ipairs(cibles) do
    local source = travail.reel(ro[cible]) or ro[cible]
    local info = systeme.info(source)
    local d = (info and info.type == "dossier") and source or source:match("^(.*)/[^/]+$") or source
    dirs[#dirs + 1] = d
    deny[#deny + 1] = "Edit(/" .. d .. "/**)"
    deny[#deny + 1] = "Write(/" .. d .. "/**)"
    correspondances[#correspondances + 1] = ("- %s : %s (lecture seule)"):format(cible, source)
  end
  local lignes = {
    "Tu travailles dans le dossier courant, " .. racine .. " ; dans la consigne, /projet le désigne. "
      .. MODES[o.mode or "lecture"],
    "La seule commande shell permise est php -l ; pour lire et chercher, utilise Read, Grep et Glob.",
    "Tu travailles seul, sans interlocuteur : ne pose aucune question, va au bout de la tâche.",
  }
  if #correspondances > 0 then
    lignes[#lignes + 1] = "Fichiers fournis (dans la consigne, /donnees/<nom> désigne le chemin indiqué) :"
    for _, c in ipairs(correspondances) do lignes[#lignes + 1] = c end
  end
  local paragraphe = memoire.consigne(function(id)       -- la consigne peut écrire /memoire/<id> : correspondance
    return memoires_reelles[id] .. " (/memoire/" .. id .. " dans la consigne)"
  end)
  if paragraphe then
    lignes[#lignes + 1] = paragraphe
    lignes[#lignes + 1] = "Les écritures dans ces dossiers de mémoire te sont permises (Edit, Write) ; elles ne sont pas "
      .. "des modifications du projet : ne les cite pas dans changes."
  end
  if rapport then
    lignes[#lignes + 1] = "Ta réponse finale est un compte rendu (summary, changes) : un élément de changes par "
      .. "changement indépendant, avec tous les fichiers modifiés pour lui (chemins relatifs au dossier courant) ; "
      .. "changes vide si tu n'as rien modifié."
  end
  local append = table.concat(lignes, "\n")
  local ctx = o.context ~= false and ia.contexte_workflow()
  if ctx then append = append .. "\n\n---\n\n" .. ctx end
  local tache = o.prompt
  if o.data ~= nil then tache = tache .. "\n\n" .. (type(o.data) == "string" and o.data or json.encode(o.data)) end

  local steps, evenements = json.array(), json.array()
  for _, id in ipairs(memoire.ids) do dirs[#dirs + 1] = memoires_reelles[id] end
  local final, err = claude.lancer({
    prompt = tache, append = append, model = modele, tools = tools, allow = allow, deny = deny,
    permission = (ecriture or #memoire.ids > 0) and "acceptEdits" or "default", dirs = dirs, dossier = racine,
    max_turns = o.max_steps or 30, duree = o.max_duration or 1800,
    schema = (rapport and SCHEMA_RAPPORT) or (o.format == "json" and { type = "object" }) or nil,
    evenement = function(e)
      if type(o.transcript) == "string" then evenements[#evenements + 1] = e end
      local m = e.type == "assistant" and type(e.message) == "table" and e.message.content
      for _, c in ipairs(type(m) == "table" and m or {}) do
        if type(c) == "table" and c.type == "tool_use" and c.name ~= "StructuredOutput" then
          local r = resume_outil(c.name, c.input, racine)
          print("  · " .. abreger(r))
          steps[#steps + 1] = { command = r }
        end
      end
    end,
  })
  if type(o.transcript) == "string" then
    local f = io.open(travail.chemin(o.transcript), "wb")
    if f then f:write(json.encode(evenements), "\n") f:close() end
  end
  if not final then return fail(err) end
  local data = { steps = steps, turns = final.num_turns, tokens = claude.jetons(final.usage), model = modele,
                 cost = final.total_cost_usd }
  local sortie = final.structured_output
  if rapport then
    local resume = lire_rapport(sortie, racine)
    if not resume then return fail("compte rendu final invalide (summary, changes)") end
    data.answer, data.changes = resume.summary, resume.changes
  elseif o.format == "json" then
    if type(sortie) ~= "table" then return fail("réponse finale qui n'est pas un objet JSON") end
    data.answer = sortie
  else
    data.answer = (tostring(final.result or "")):match("^%s*(.-)%s*$")
  end
  return ok(data)
end

-- Les changements de base..HEAD (git log, puis git diff base...HEAD) dans un fichier changements.diff, dans un
-- dossier temporaire propre à cet appel ; renvoie son chemin et ce dossier, ou nil, erreur
local MAX_DIFF = 400 * 1024
local function changements(dir, base)
  if type(base) ~= "string" or not base:match("^[%w_][%w%._/~^%-]*$") or base:find("%.%.") then
    return nil, "diff : une branche, une étiquette ou un commit est attendu, ex. \"origin/beta\""
  end
  local depot = require("depot")
  -- Sortie de git, coupée au-delà de max (une grosse PR, ex. une mise en production) : l'agent reçoit le début et
  -- l'indication de la coupure, au lieu d'un échec
  local function lire(args, max)
    local sortie, code, fin, coupee = depot.git(args, dir, { max_sortie = max })
    if coupee then return sortie .. "\n[… coupé : la suite n'est pas fournie, lire les fichiers concernés …]\n" end
    if fin == "exit" and code == 0 then return sortie end
    return nil, ("git %s : code de sortie %s :\n%s"):format(args[1], tostring(code), sortie:sub(-2000))
  end
  local log, err = lire({ "log", "--no-color", "--format=%h %s%n%w(0,2,2)%b", base .. "..HEAD", "--" }, MAX_DIFF // 4)
  if not log then return nil, "diff : " .. tostring(err) end
  local diff
  diff, err = lire({ "diff", "--no-color", "--no-ext-diff", "--stat", "--patch", base .. "...HEAD", "--" }, MAX_DIFF)
  if not diff then return nil, "diff : " .. tostring(err) end
  local dossier = os.tmpname()
  os.remove(dossier)
  if not select(2, systeme.executer((systeme.windows and "mkdir %s" or "mkdir -m 700 %s"):format(systeme.argument(dossier)))) then
    return nil, "diff : dossier temporaire impossible à créer"
  end
  local chemin = dossier .. "/changements.diff"
  local f = assert(io.open(chemin, "wb"))
  f:write(("# Commits de %s..HEAD (git log)\n\n%s\n# Diff %s...HEAD (git diff)\n\n%s"):format(base,
    log:match("%S") and log or "(aucun)\n", base, diff:match("%S") and diff or "(aucun changement)\n"))
  f:close()
  return chemin, dossier
end

-- Mémoires du workflow (memory) : { ["/memoire/<id>"] = dossier }, montées en écriture
memoires = function()
  local rw = {}
  local memoire = require("memoire")
  for _, id in ipairs(memoire.ids) do rw["/memoire/" .. id] = memoire.dossier(id) end
  return rw
end

local corps
local etape = tool("agent", function(input, o)
  local temporaire
  conso = {}
  local m = corps(input, o, function(d) temporaire = d end)
  if temporaire then
    os.remove(temporaire .. "/changements.diff")
    os.remove(temporaire)
  end
  -- moteur api : toute la boucle, réussie ou non, comptée comme un appel (claude : noté par claude.lua)
  if conso.moteur == "api" then require("couts").noter("api", conso.modele, conso.tokens, conso.cost) end
  if m.status == "ok" then require("memoire").journaliser(o, m.data) end
  return m
end)

corps = function(input, o, noter_temporaire)
  if type(o) ~= "table" or type(o.prompt) ~= "string" or o.prompt == "" then return fail("tâche (prompt) manquante") end
  local dir = travail.chemin(o.dir) or travail.dossier
  if type(dir) ~= "string" then return fail("dossier de travail (dir) manquant") end
  local d = systeme.info(dir)
  if not d or d.type ~= "dossier" then return fail("dossier absent : " .. dir) end
  if o.mode ~= nil and not MODES[o.mode] then return fail("mode inconnu : " .. tostring(o.mode)) end
  -- dossiers en lecture seule : ro, puis files (chacun en /donnees/<son nom>)
  local ro = {}
  for cible, source in pairs(o.ro or {}) do ro[cible] = travail.chemin(source) end
  if o.files ~= nil then
    local liste = type(o.files) == "string" and { o.files } or o.files
    if type(liste) ~= "table" then return fail("files doit être une liste de chemins") end
    for _, f in ipairs(liste) do
      local source = type(f) == "string" and travail.chemin(f)
      if not source or not systeme.info(source) then return fail("fichier fourni (files) absent : " .. tostring(f)) end
      local nom = source:gsub("[/\\]+$", ""):match("([^/\\]+)$")
      local cible = "/donnees/" .. (nom or "")
      if not nom or ro[cible] then return fail("deux fichiers fournis (files) portent le même nom : " .. tostring(nom)) end
      ro[cible] = source
    end
  end
  if o.diff ~= nil then
    if ro["/donnees/changements.diff"] then return fail("diff : un fichier fourni (files) s'appelle déjà changements.diff") end
    local chemin, dossier = changements(dir, o.diff)
    if not chemin then return fail(dossier) end
    noter_temporaire(dossier)
    ro["/donnees/changements.diff"] = chemin
    o = setmetatable({ prompt = o.prompt .. ("\n\nLes changements à examiner (commits de %s..HEAD et diff %s...HEAD) "
      .. "sont dans /donnees/changements.diff."):format(o.diff, o.diff) }, { __index = o })
  end
  local rapport = o.mode == "ecriture" and o.format ~= "json"
  local moteur, erreur_moteur = ia.moteur(o.engine or env.get("AGENT_ENGINE"))
  if not moteur then return fail(erreur_moteur) end
  if moteur == "claude" then
    local modele, err = ia.verifier(o.model or env.get("AGENT_MODEL"), "claude")
    if not modele then return fail(err) end
    return avec_claude(o, dir, ro, rapport, modele)
  end
  local iso = systeme.isolement()
  if not iso.bwrap then return fail(iso.message) end
  local modele, err = ia.verifier(o.model or env.get("AGENT_MODEL"), "api")
  if not modele then return fail(err) end
  local max_steps = math.max(1, math.floor(o.max_steps or 20))

  local systeme_msg = consignes(o, rapport, ro)
  local ctx = o.context ~= false and ia.contexte_workflow()
  if ctx then systeme_msg = systeme_msg .. "\n\n---\n\n" .. ctx end
  local tache = o.prompt
  if o.data ~= nil then
    tache = tache .. "\n\n" .. (type(o.data) == "string" and o.data or json.encode(o.data))
  end
  local messages = { { role = "system", content = systeme_msg }, { role = "user", content = tache } }
  local steps, tokens, relances = json.array(), 0, 0
  local cout_api
  conso.moteur, conso.modele = "api", modele

  for tour = 1, max_steps + 2 do   -- les tours en plus ne servent qu'aux relances (ni commande ni JSON valide)
    local texte, usage = ia.appeler(messages, modele, "api", true)   -- coût noté une fois, pour toute la boucle
    if not texte then return fini(o, messages, fail(usage)) end
    tokens = tokens + (tonumber(usage.total_tokens) or 0)
    if tonumber(usage.cost) then cout_api = (cout_api or 0) + tonumber(usage.cost) end
    conso.tokens, conso.cost = tokens, cout_api
    messages[#messages + 1] = { role = "assistant", content = texte }
    local cmd = texte:match("```bash[ \t]*\r?\n(.-)\r?\n?```") or texte:match("```sh[ \t]*\r?\n(.-)\r?\n?```")
      -- bloc ouvert mais jamais refermé (réponse coupée, ou oubli du modèle) : la commande va jusqu'à la fin
      or texte:match("```bash[ \t]*\r?\n(.-)%s*$") or texte:match("```sh[ \t]*\r?\n(.-)%s*$")
      or commande_json(texte)

    if not cmd then
      local reponse = texte:match("^%s*(.-)%s*$")
      local resume
      if o.format == "json" or rapport then
        reponse = lire_json(texte)
        if rapport then
          resume = lire_rapport(reponse)
          reponse = resume and resume.summary
        end
        if not reponse then
          -- ni commande ni JSON : souvent le modèle annonce ce qu'il va faire sans le faire ; trois relances de suite
          if relances >= 3 then
            return fini(o, messages, fail((rapport and "compte rendu final invalide (summary, changes) :\n"
              or "réponse finale qui n'est pas un objet JSON :\n") .. couper(texte, 500)))
          end
          relances = relances + 1
          messages[#messages + 1] = { role = "user", content = "Ce message ne contient ni commande ni réponse finale : "
            .. "rien n'a été exécuté. Envoie maintenant la commande annoncée, dans un bloc comme celui-ci :\n"
            .. "```bash\nsed -n '1,40p' chemin/du/fichier.php\n```\nOu, si tu as fini, ta réponse finale : un unique objet "
            .. "JSON valide dans un bloc ```json" .. (rapport and ", avec summary et changes (title, description, files)."
            or ".") }
          goto suivant
        end
      end
      local data = { answer = reponse, steps = steps, turns = tour, tokens = tokens, model = modele }
      if resume then data.changes = resume.changes end
      return fini(o, messages, ok(data))
    end
    if tour >= max_steps then break end   -- le dernier tour doit donner la réponse
    relances = 0

    do
      print("  · " .. abreger(cmd))
      local r, erreur = systeme.isoler(cmd, { dossier = dir, mode = o.mode, ro = ro, exclude = o.exclude,
                                             duree = o.timeout, rw = memoires() })
      if not r then return fini(o, messages, fail(erreur)) end
      local sortie = r.sortie:gsub("\r\n", "\n")
      local etat = r.depassee and ("durée dépassée (" .. (o.timeout or 60) .. " s)")
        or (r.fin == "signal" and ("arrêtée par le signal " .. tostring(r.code))) or ("code de sortie " .. tostring(r.code))
      if r.tronquee then etat = etat .. ", sortie coupée" end
      steps[#steps + 1] = { command = cmd, code = r.code, output = couper(sortie, MAX_TRACE) }
      local observation = etat .. "\n" .. couper(sortie, MAX_OBSERVATION)
      if texte:find("```bash.-```.-```bash") then
        observation = "(un seul bloc par message : seul le premier a été exécuté)\n" .. observation
      end
      local reste = max_steps - tour
      if o.max_tokens and tokens >= o.max_tokens then
        observation = observation .. "\n\nBudget épuisé : donne maintenant ta réponse finale, sans commande."
        max_steps = tour + 1   -- un dernier tour, pour la réponse
      elseif reste == 1 then
        observation = observation .. "\n\nDernier tour : donne maintenant ta réponse finale, sans commande."
      end
      messages[#messages + 1] = { role = "user", content = observation }
    end
    ::suivant::
  end
  return fini(o, messages, fail(("aucune réponse finale après %d tours (%d commandes)"):format(max_steps, #steps)))
end

-- { "tâche", dir = … } devient { prompt = "tâche", dir = … } : l'argument d'un outil doit pouvoir s'écrire en JSON
return function(argument)
  if type(argument) == "table" and argument[1] ~= nil and argument.prompt == nil then
    local copie = {}
    for k, v in pairs(argument) do copie[k] = v end
    copie.prompt, copie[1] = argument[1], nil
    argument = copie
  end
  return etape(argument)
end
