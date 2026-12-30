-- Commandes git communes aux outils git, new_branch, commit_ai, push et pull_request_ai (cdc EF15, EF18).
-- Commits signés GIT_AUTEUR (.env ; défaut « <LUAWORK_NOM> <agent@luawork.invalid> », LUAWORK_NOM valant luaWork),
-- sans changer la configuration.
-- Garde-fous du push : branche explicite, qui correspond à GIT_PUSH_BRANCHES (motifs séparés par des virgules,
-- défaut agent/*) ; ni force, ni suppression, ni source:cible, ni --all, --mirror, --tags, --prune.
local systeme = require("systeme")
local env = require("env")

local M = {}

M.MAX_SORTIE = 2 * 1024 * 1024   -- octets lus au plus par commande git (un diff énorme ne remplit pas la mémoire)

-- Options de push refusées (formes longues ; les formes courtes -f et -d sont cherchées dans les groupes -xyz)
local INTERDITES = { ["--force"] = true, ["--force-with-lease"] = true, ["--force-if-includes"] = true,
                     ["--delete"] = true, ["--mirror"] = true, ["--all"] = true, ["--branches"] = true,
                     ["--tags"] = true, ["--prune"] = true, ["--follow-tags"] = true }
local AVEC_VALEUR = { ["-o"] = true, ["--push-option"] = true, ["--receive-pack"] = false, ["--exec"] = false }

local function motif(glob)
  return "^" .. glob:gsub("[%^%$%(%)%%%.%[%]%+%-%?]", "%%%0"):gsub("%*", ".*") .. "$"
end

-- Vrai si la branche peut être poussée (GIT_PUSH_BRANCHES), sinon faux et le message
function M.branche_permise(nom)
  nom = nom:gsub("^refs/heads/", "")
  for m in (env.get("GIT_PUSH_BRANCHES") or "agent/*"):gmatch("[^,%s]+") do
    if nom:find(motif(m)) then return true end
  end
  return false, ("branche %s refusée : seules %s peuvent être poussées (GIT_PUSH_BRANCHES)")
    :format(nom, env.get("GIT_PUSH_BRANCHES") or "agent/*")
end

-- nil si le push (args = { "push", … }) est accepté, sinon la raison du refus
function M.verifier_push(args)
  local positions, i = {}, 2
  while i <= #args do
    local a = args[i]
    local long = a:match("^(%-%-[^=]+)")
    if long then
      if INTERDITES[long] then return "option refusée : " .. a end
      if AVEC_VALEUR[long] == false then return "option refusée : " .. a end
      if AVEC_VALEUR[long] and not a:find("=") then i = i + 1 end
    elseif a:find("^%-") and #a > 1 then
      if a:find("^%-[^-]*[fd]") then return "option refusée : " .. a end
      if AVEC_VALEUR[a] then i = i + 1 end
    else
      positions[#positions + 1] = a
    end
    i = i + 1
  end
  if #positions < 2 then return "push sans branche explicite (git { \"push\", \"origin\", branche })" end
  for k = 2, #positions do
    local b = positions[k]
    if b:find("[:+^~]") then return "destination refusée : " .. b .. " (ni source:cible, ni +, ni ^, ni ~)" end
    local permise, refus = M.branche_permise(b)
    if not permise then return refus end
  end
end

-- Lance git avec args (liste), dans dir ; auteur GIT_AUTEUR. Renvoie la sortie (sans retours à la ligne finaux),
-- le code de sortie, "exit" ou "signal", et vrai si la sortie a été coupée (options.max_sortie, défaut 2 Mo).
function M.git(args, dir, options)
  options = options or {}
  -- jamais de demande d'identifiants au terminal : sans accès, git échoue au lieu d'attendre une saisie
  local cmd = { systeme.windows and "git" or "GIT_TERMINAL_PROMPT=0 git" }
  local auteur = env.get("GIT_AUTEUR") or ((env.get("LUAWORK_NOM") or "luaWork") .. " <agent@luawork.invalid>")
  local nom, email = auteur:match("^%s*(.-)%s*<([^>]+)>%s*$")
  if nom and nom ~= "" then
    for _, v in ipairs({ "-c", "user.name=" .. nom, "-c", "user.email=" .. email }) do
      cmd[#cmd + 1] = systeme.argument(v)
    end
  end
  for _, a in ipairs(args) do cmd[#cmd + 1] = systeme.argument(a) end
  local sortie, code, fin, coupee = systeme.commande(table.concat(cmd, " "),
    { dossier = dir, max_sortie = options.max_sortie or M.MAX_SORTIE, entree = options.entree })
  return sortie:gsub("\r\n", "\n"):gsub("\n+$", ""), code, fin, coupee
end

-- Comme M.git, mais renvoie la sortie si la commande réussit, sinon nil et un message (fin de la sortie)
function M.ok(args, dir, options)
  local sortie, code, fin, coupee = M.git(args, dir, options)
  if fin == "exit" and code == 0 and not coupee then return sortie end
  if coupee then return nil, "git " .. args[1] .. " : sortie trop longue" end
  local lignes = {}
  for l in sortie:gmatch("[^\n]+") do lignes[#lignes + 1] = l end
  return nil, "git " .. args[1] .. " : code de sortie " .. tostring(code) .. " :\n"
    .. table.concat(lignes, "\n", math.max(1, #lignes - 9))
end

-- Branche courante du dépôt (nil si HEAD est détachée)
function M.branche(dir)
  local b = M.ok({ "symbolic-ref", "--quiet", "--short", "HEAD" }, dir)
  return b ~= "" and b or nil
end

-- Fichiers modifiés, ajoutés, supprimés ou nouveaux (non ignorés) : liste de chemins relatifs à la racine. Un fichier
-- renommé y figure sous ses deux noms ; troisième valeur : { nouveau nom = ancien nom }.
function M.modifies(dir)
  local sortie, err = M.ok({ "status", "--porcelain=v1", "-z", "--untracked-files=all" }, dir)
  if not sortie then return nil, err end
  local liste, renommes, nouveau = {}, {}, nil
  for entree in sortie:gmatch("[^%z]+") do
    if nouveau ~= nil then                                    -- ancien nom (renommage ou copie)
      if nouveau then                                         -- renommage : l'ancien nom disparaît, à valider aussi
        liste[#liste + 1] = entree
        renommes[nouveau] = entree
      end
      nouveau = nil
    else
      local etat, chemin = entree:match("^(..) (.+)$")
      if chemin then
        liste[#liste + 1] = chemin
        if etat:find("R") then nouveau = chemin elseif etat:find("C") then nouveau = false end
      end
    end
  end
  return liste, nil, renommes
end

-- gh (GitHub CLI, GH dans .env) ; max : octets lus au plus (200 000). Renvoie sa sortie, ou nil et un message clair (absent, non connecté, erreur)
function M.gh(args, dir, max)
  local a = { systeme.argument(env.get("GH") or "gh") }
  for _, v in ipairs(args) do a[#a + 1] = systeme.argument(v) end
  -- sortie d'erreur à part : gh y écrit des conseils (« hint: … ») qui ne doivent pas se mêler au JSON ; elle ne
  -- sert qu'au message d'erreur
  local erreurs = systeme.fichier_temp("")
  local sortie, code = systeme.commande(table.concat(a, " ") .. " 2>" .. systeme.argument(erreurs),
                                        { dossier = dir, max_sortie = max or 200000 })
  local f = io.open(erreurs, "rb")
  local texte_erreurs = f and f:read(20000) or ""
  if f then f:close() end
  os.remove(erreurs)
  if code == 127 or code == 9009 then      -- commande introuvable (sh ; cmd.exe)
    return nil, "gh (GitHub CLI) introuvable : l'installer, ou indiquer son chemin dans GH (.env)"
  end
  if code ~= 0 then
    sortie = texte_erreurs .. sortie
    if sortie:find("gh auth login", 1, true) or sortie:find("not logged", 1, true) then
      return nil, "gh n'est pas connecté : lancer « gh auth login »"
    end
    return nil, "gh " .. args[1] .. " " .. args[2] .. " : code de sortie " .. tostring(code) .. " :\n"
      .. sortie:gsub("%s+$", ""):sub(-1500)
  end
  return sortie
end

-- Signature de ce que luaWork publie sur GitHub (commentaires, descriptions de PR) : une ligne en tête, avec l'icône
-- et le nom de .env (LUAWORK_ICONE : un emoji ou l'adresse d'une image ; LUAWORK_NOM ; défaut 🤖 luaWork), et le
-- workflow à l'origine de l'action (quoi : un détail en plus, ex. « revue de sécurité »).
function M.signature(quoi)
  local nom = env.get("LUAWORK_NOM") or "luaWork"
  local icone = env.get("LUAWORK_ICONE") or "🤖"
  if icone:find("^https?://") then
    icone = ('<img src="%s" width="20" height="20" alt="" align="absmiddle">'):format(icone:gsub('"', "%%22"))
  end
  local origine = {}
  if require("travail").workflow then origine[#origine + 1] = "`" .. require("travail").workflow .. "`" end
  if quoi and quoi ~= "" then origine[#origine + 1] = quoi end
  return icone .. " **" .. nom .. "**" .. (#origine > 0 and (" · " .. table.concat(origine, " · ")) or "")
end

return M
