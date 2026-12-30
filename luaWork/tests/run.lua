-- Tests automatisés : critères d'acceptation du cdc (§ 9) et évolutions des v0.14 à v0.26
-- Lancement, depuis la racine du projet :  lua5.4 luaWork/tests/run.lua   (Windows : lua54 luaWork\tests\run.lua)
--
-- Sans réseau, sans clé, sans email : le code est copié dans un dossier temporaire SANS le .env du
-- projet ; chaque script de test y est lancé avec un .env factice, les variables de configuration du
-- shell étant effacées. L'API IA est simulée par des fichiers (AI_BASE_URL=file://...) et SMTP n'est
-- jamais configuré (l'email part en brouillon).
-- Seul le lancement des scripts (effacer les variables, se placer dans le dossier) et le nettoyage final
-- dépendent du système ; le reste passe par systeme.lua, comme la bibliothèque.

-- Dossier de la bibliothèque (celui qui contient tests/) et racine du projet (son parent)
local biblio = arg[0]:match("^(.*)[/\\]tests[/\\][^/\\]+$") or (arg[0]:find("^tests[/\\]") and ".") or ".."
local projet = biblio .. "/.."
package.path = biblio .. "/?.lua;" .. package.path
local json = require("json")
local systeme = require("systeme")
local planning = require("planning")
local q = systeme.argument
local SEP = package.config:sub(1, 1)   -- séparateur de dossiers : / ou \
systeme.console_utf8()                 -- Windows : ✓ et ✗ lisibles dans la console

local function lire(chemin)
  local f = io.open(chemin, "rb")
  if not f then return nil end
  local contenu = f:read("a")
  f:close()
  return contenu
end

local function ecrire(chemin, contenu)
  local f = assert(io.open(chemin, "wb"))
  f:write(contenu)
  f:close()
end

-- Interpréteur qui exécute ces tests (arg[-1], ou avant s'il a reçu des options), utilisé pour les scripts
local i = -1
while arg[i - 1] do i = i - 1 end
local LUA = arg[i] or "lua5.4"
if LUA:find("[/\\]") and not LUA:find("^[/\\]") and not LUA:find("^%a:") then   -- chemin relatif
  LUA = systeme.executer(systeme.windows and "cd" or "pwd"):gsub("%s+$", "") .. SEP .. LUA
end

-- Dossier de test neuf (mkdir échoue si le nom existe déjà : jamais le dossier d'un autre)
local dossier
for _ = 1, 10 do
  local essai = systeme.dossier_temp() .. SEP .. ("lua_work_tests_%08x"):format(math.random(0, 0x7fffffff))
  if select(2, systeme.executer("mkdir " .. q(essai))) then dossier = essai break end
end
assert(dossier, "impossible de créer le dossier de test")

-- Copie du code (sans .env) : la bibliothèque dans luaWork/, les exemples du projet (exemples/)
local function copier(source, cible, noms)
  systeme.creer_dossier(dossier .. "/" .. cible)
  for _, nom in ipairs(noms or systeme.lister(source)) do
    local contenu = lire(source .. "/" .. nom)
    if contenu then ecrire(dossier .. "/" .. cible .. "/" .. nom, contenu)
    else assert(not noms, "fichier manquant : " .. source .. "/" .. nom) end
  end
end
copier(biblio, "luaWork")                       -- ses fichiers (les sous-dossiers ne sont pas lus ici)
copier(biblio .. "/outils", "luaWork/outils")
copier(biblio .. "/canaux", "luaWork/canaux")
copier(biblio .. "/declencheurs", "luaWork/declencheurs")
systeme.creer_dossier(dossier .. "/workflows")   -- workflows de test (ceux de l'utilisateur ne sont pas copiés)
copier(projet .. "/exemples", "exemples")
copier(projet, ".", { "tableau.lua" })          -- tableau de bord, à la racine du projet

-- API IA simulée : curl lit la « réponse » dans un fichier
local NOTES = "Réunion de test – notes\nParticipants : Alice, Bob\nActions : Bob installe le certificat."
local SUJET_B64 = "UsOpdW5pb24gZGUgdGVzdCDigJMgbm90ZXM="   -- base64 de la première ligne de NOTES
local url_dossier = "file://" .. (dossier:find("^/") and "" or "/") .. dossier:gsub("\\", "/"):gsub(" ", "%%20")
for nom, reponse in pairs({
  ok = { choices = { { message = { content = NOTES } } } },
  erreur = { error = { message = "modèle inconnu" } },
}) do
  systeme.creer_dossier(dossier .. "/api_" .. nom .. "/chat")
  ecrire(dossier .. "/api_" .. nom .. "/chat/completions", json.encode(reponse))
end
local IA_OK = { AI_BASE_URL = url_dossier .. "/api_ok", AI_MODEL = "m" }
local IA_ERREUR = { AI_BASE_URL = url_dossier .. "/api_erreur", AI_MODEL = "m" }

-- Variables lues par les outils : effacées de l'environnement des scripts de test
local VARIABLES = { "AI_BASE_URL", "AI_MODEL", "AI_API_KEY", "SMTP_SERVEUR", "SMTP_USER", "SMTP_MDP", "SMTP_PORT",
                    "SMTP_CERTIFICAT", "IMAP_SERVEUR", "IMAP_USER", "IMAP_MDP", "IMAP_PORT", "IMAP_CERTIFICAT" }

-- Lance « <lua> <commande> » dans le dossier de test ; configuration dans un .env factice
--   opts.env : variables du .env ; opts.entree : texte lu par confirm ; opts.lua_path : variable LUA_PATH
local function lancer(commande, opts)
  opts = opts or {}
  local lignes = {}
  for k, v in pairs(opts.env or {}) do lignes[#lignes + 1] = k .. "=" .. v end
  -- workdirs par défaut (start_workflow) dans le dossier de test, jamais dans ~/.cache
  if not (opts.env or {}).LUAWORK_CACHE then lignes[#lignes + 1] = "LUAWORK_CACHE=" .. dossier .. "/cache" end
  ecrire(dossier .. "/.env", table.concat(lignes, "\n") .. "\n")
  ecrire(dossier .. "/entree.txt", opts.entree or "")
  local cmd
  if systeme.windows then
    local effacer = {}
    for n, k in ipairs(VARIABLES) do effacer[n] = 'set "' .. k .. '="' end
    if opts.lua_path then
      effacer[#effacer + 1] = 'set "LUA_PATH_5_4="'
      effacer[#effacer + 1] = 'set "LUA_PATH=' .. opts.lua_path .. '"'
    end
    cmd = ("%s & cd /d %s && %s %s < entree.txt"):format(table.concat(effacer, " & "), q(dossier), q(LUA), commande)
  else
    cmd = ("cd %s && env -i %s LANG=C.UTF-8 %s %s %s < entree.txt"):format(q(dossier), q("PATH=" .. os.getenv("PATH")),
      opts.lua_path and q("LUA_PATH=" .. opts.lua_path) or "", q(LUA), commande)
  end
  local sortie, _, code = systeme.executer(cmd)
  return sortie, code
end

-- Écrit un petit workflow de test ; il affiche la donnée finale sous la forme FINAL=...
local function workflow(nom, corps)
  ecrire(dossier .. "/workflows/" .. nom .. ".lua", 'require "luaWork"\nstart_workflow "' .. nom .. '"\n'
    .. corps .. '\nprint("FINAL=" .. tostring(previous.data))\n')
end

-- Fichiers d'exécution d'un workflow, du plus ancien au plus récent
local function executions(nom)
  local liste = {}
  -- executions/ dans le dossier du script : workflows/, exemples/, ou la racine du dossier de test
  for _, d in ipairs({ "executions", "workflows/executions", "exemples/executions" }) do
    for _, f in ipairs(systeme.lister(dossier .. "/" .. d)) do
      if nom == nil or f:sub(1, #nom + 1) == nom .. "_" then liste[#liste + 1] = d .. "/" .. f end
    end
  end
  return liste
end

local function derniere(nom) local l = executions(nom); return l[#l] end
local function etat(chemin) return json.decode(lire(dossier .. "/" .. chemin)) end

-- Statut de chaque étape, "↷" si elle a été rejouée : ex. "↷ ok ok error"
local function statuts(e)
  local l = {}
  for n, s in ipairs(e.previous.steps) do l[n] = s.replayed and "↷" or s.status end
  return table.concat(l, " ")
end

local reussis, rates = 0, {}

local function test(nom, f)
  local bon, err = pcall(f)
  if bon then
    reussis = reussis + 1
    print("✓ " .. nom)
  else
    rates[#rates + 1] = nom
    print("✗ " .. nom .. "\n    → " .. tostring(err))
  end
end

local function verifie(condition, message)
  if not condition then error(message, 2) end
end

-- Format d'un état (§ 3) : chaque étape a un id, un label, des horodatages cohérents, aucune en running
local function verifie_format(e)
  for _, cle in ipairs({ "status", "data", "steps" }) do
    verifie(e.previous[cle] ~= nil, "previous." .. cle .. " manquant")
  end
  for _, s in ipairs(e.previous.steps) do
    verifie(type(s.id) == "string" and #s.id == 16 and s.id:match("^%x+$"), "id invalide : " .. tostring(s.id))
    verifie(s.label and s.startedAt and s.endedAt, "étape incomplète : " .. tostring(s.label))
    verifie(s.status ~= "running", "étape restée en running : " .. s.label)
    verifie(s.endedAt >= s.startedAt, "endedAt antérieur à startedAt : " .. s.label)
  end
end

print(("Dossier de test : %s\nInterpréteur : %s\n"):format(dossier, LUA))

test("demo.lua sans configuration : 5 étapes ok, actions.md produit (critères 1, 2, 3, 6, 24)", function()
  local sortie, code = lancer("exemples/demo.lua")
  verifie(code == 0, "code de sortie " .. tostring(code) .. "\n" .. sortie)
  verifie((lire(dossier .. "/cache/demo/actions.md") or ""):find("Bob installe le certificat", 1, true),
    "actions.md incomplet (attendu dans le workdir)")
  local e = etat(derniere("demo"))
  verifie_format(e)
  verifie(statuts(e) == "ok ok ok ok ok", statuts(e))
  verifie(select(2, sortie:gsub("▶ ", "")) == 5 and select(2, sortie:gsub("✓ ", "")) == 5, "lignes ▶ / ✓ attendues")
end)

test("deux exécutions produisent deux fichiers distincts (critère 7)", function()
  local avant = #executions("demo")
  lancer("exemples/demo.lua")
  verifie(#executions("demo") == avant + 1, "pas de nouveau fichier d'exécution")
end)

local json_notes   -- exécution de notes_reunion partagée par les trois tests suivants

test("échec de ai : code 1, étape en error, clé manquante nommée (critères 4, 13, 16, 17)", function()
  local _, code = lancer("exemples/notes_reunion.lua exemples/reunion.txt equipe@test.fr", { env = IA_ERREUR })
  verifie(code == 1, "code de sortie " .. tostring(code))
  json_notes = derniere("notes_reunion")
  local e = etat(json_notes)
  verifie_format(e)
  verifie(statuts(e) == "ok error", statuts(e))
  verifie(e.previous.errorMessage:find("modèle inconnu", 1, true), "erreur de l'API non reprise")
  verifie(e.previous.errorMessage:find("AI_API_KEY", 1, true), "clé manquante non nommée : " .. e.previous.errorMessage)
  verifie(e.script == "exemples/notes_reunion.lua" and e.args[1] == "exemples/reunion.txt"
    and e.args[2] == "equipe@test.fr", "script / args mal enregistrés")
  local n = 0
  for _ in pairs(e.outputs) do n = n + 1 end
  verifie(n == 1 and e.outputs[e.previous.steps[1].id], "outputs ne doit contenir que l'étape réussie")
end)

test("reprise : étapes réussies rejouées, refus de confirm → arrêt avant l'envoi (critères 11, 18)", function()
  local sortie, code = lancer("exemples/notes_reunion.lua " .. json_notes, { env = IA_OK, entree = "n\n" })
  verifie(code == 1, "code de sortie " .. tostring(code))
  verifie(derniere("notes_reunion") == json_notes, "la reprise doit écrire dans le même fichier")
  local e = etat(json_notes)
  verifie_format(e)
  verifie(statuts(e) == "↷ ok ok ok error", statuts(e))
  verifie(#e.resumedAt == 1, "resumedAt doit contenir une date")
  verifie(sortie:find("↷ read file", 1, true), "ligne ↷ attendue")
  verifie(not lire(dossier .. "/cache/notes_reunion/brouillon.eml"), "aucun email ne doit être produit")
end)

test("2e reprise : notes réaffichées avant confirm, brouillon conforme (critères 12, 19)", function()
  local sortie, code = lancer("exemples/notes_reunion.lua " .. json_notes, { env = IA_OK, entree = "o\n" })
  verifie(code == 0, "code de sortie " .. tostring(code) .. "\n" .. sortie)
  verifie(statuts(etat(json_notes)) == "↷ ↷ ↷ ↷ ok ok", statuts(etat(json_notes)))
  local notes, question = sortie:find("Participants : Alice", 1, true), sortie:find("Envoyer ces notes", 1, true)
  verifie(notes and question and notes < question, "les notes doivent être réaffichées avant la question")
  local mail = lire(dossier .. "/cache/notes_reunion/brouillon.eml") or ""
  verifie(mail:find("\r\nTo: equipe@test.fr\r\n", 1, true), "destinataire d'origine (arg[2]) non retrouvé")
  verifie(mail:find("\r\nSubject: =?UTF-8?B?" .. SUJET_B64 .. "?=\r\n", 1, true), "sujet non encodé (RFC 2047)")
  verifie(mail:find("\r\nDate: %a%a%a, %d%d %a%a%a %d%d%d%d %d%d:%d%d:%d%d %+0000\r\n"), "en-tête Date")
  verifie(mail:find("\r\nMIME-Version: 1.0\r\n", 1, true), "en-tête MIME-Version")
  verifie(not mail:find("[^\r]\n") and not mail:find("\r\r"), "toutes les fins de ligne doivent être CRLF")
end)

test("sortie retirée du JSON : l'étape et toutes les suivantes sont réexécutées (critère 22)", function()
  local chemin = derniere("demo")
  local e = etat(chemin)
  e.outputs[e.previous.steps[2].id] = nil
  ecrire(dossier .. "/" .. chemin, json.encode(e))
  lancer("exemples/demo.lua " .. chemin)
  verifie(statuts(etat(chemin)) == "↷ ok ok ok ok", statuts(etat(chemin)))
end)

test("consigne modifiée puis reprise : cette étape et les suivantes réexécutées (critère 23)", function()
  workflow("t_consigne", 'set_data "texte"\nai "Résume."\nsave "t_consigne.txt"')
  lancer("workflows/t_consigne.lua", { env = IA_OK })
  workflow("t_consigne", 'set_data "texte"\nai "Résume en une phrase."\nsave "t_consigne.txt"')
  lancer("workflows/t_consigne.lua " .. derniere("t_consigne"), { env = IA_OK })
  verifie(statuts(etat(derniere("t_consigne"))) == "↷ ok ok", statuts(etat(derniere("t_consigne"))))
end)

test("étape supprimée du script puis reprise : les suivantes sont réexécutées (id chaîné)", function()
  workflow("t_suppression", 'set_data "A"\nset_data "B"\nshow()')
  lancer("workflows/t_suppression.lua")
  workflow("t_suppression", 'set_data "A"\nshow()')
  local sortie = lancer("workflows/t_suppression.lua " .. derniere("t_suppression"))
  verifie(statuts(etat(derniere("t_suppression"))) == "↷ ok", statuts(etat(derniere("t_suppression"))))
  verifie(sortie:find("FINAL=A", 1, true), "donnée finale périmée :\n" .. sortie)
end)

test("deux appels identiques ont des id différents (critère 20)", function()
  workflow("t_double", 'set_data "x"\nshow()\nshow()')
  lancer("workflows/t_double.lua")
  local s = etat(derniere("t_double")).previous.steps
  verifie(s[2].id ~= s[3].id, "même id pour deux show()")
end)

test("Lua entre deux outils : aucune étape créée, set_data transmet sa valeur (critère 8)", function()
  workflow("t_lua", 'set_data "abc"\nlocal x = previous.data:upper() .. #previous.data\nset_data(x)\nshow()')
  local sortie = lancer("workflows/t_lua.lua")
  verifie(#etat(derniere("t_lua")).previous.steps == 3, "3 étapes attendues")
  verifie(sortie:find("FINAL=ABC3", 1, true), sortie)
end)

test("un .json ordinaire passé en argument reste un argument (critères 16, 21)", function()
  ecrire(dossier .. "/donnees.json", '{"a": 1}')
  workflow("t_arg", "read_file(launch_path(arg[1]))")
  local _, code = lancer("workflows/t_arg.lua donnees.json")
  local e = etat(derniere("t_arg"))
  verifie(code == 0 and e.resumedAt == nil, "ne doit pas être traité comme une reprise")
  verifie(e.args[1] == "donnees.json" and e.script == "workflows/t_arg.lua", "args / script mal enregistrés")
end)

test("pendant un outil, le JSON montre son étape en running (critère 5)", function()
  ecrire(dossier .. "/luaWork/outils/t_espion.lua", [[
local json = require("json")
return tool("t_espion", function(input, chemin)
  local f = io.open(chemin, "rb")
  local e = json.decode(f:read("a"))
  f:close()
  local s = e.previous.steps[#e.previous.steps]
  return ok(s.status .. "/" .. tostring(s.endedAt))
end)]])
  workflow("t_espion", 'local chemin\nfor _, nom in ipairs(require("systeme").lister("workflows/executions")) do\n'
    .. '  if nom:find("^t_espion_") then chemin = "workflows/executions/" .. nom end\nend\nt_espion(chemin)')
  local sortie = lancer("workflows/t_espion.lua")
  verifie(sortie:find("FINAL=running/nil", 1, true), sortie)
end)

test("mode autonome : erreur renvoyée au script, aucun fichier d'exécution (critères 9, 13)", function()
  local avant = #executions()
  local sortie, code = lancer("exemples/autonome.lua")
  verifie(code == 0, "code de sortie " .. tostring(code))
  verifie(sortie:find("Échec : AI_BASE_URL manquant", 1, true), "erreur non renvoyée au script :\n" .. sortie)
  verifie(sortie:find("- lait", 1, true), "le script doit continuer après l'erreur")
  verifie(#executions() == avant, "aucun fichier d'exécution ne doit être créé")
end)

test("outil qui plante ou répond mal : message error, pas de plantage (critère 14)", function()
  ecrire(dossier .. "/luaWork/outils/t_plante.lua", 'return tool("t_plante", function() error("aïe") end)')
  ecrire(dossier .. "/luaWork/outils/t_muet.lua", 'return tool("t_muet", function() return "rien" end)')
  ecrire(dossier .. "/t_erreurs.lua", 'require "luaWork"\nlocal a, b = t_plante(), t_muet()\n'
    .. 'print(a.status, a.errorMessage)\nprint(b.status, b.errorMessage)\n')
  local sortie, code = lancer("t_erreurs.lua")
  verifie(code == 0, "le script ne doit pas planter :\n" .. sortie)
  verifie(sortie:find("error\tt_plante : [^\n]*aïe"), "plantage non converti en error :\n" .. sortie)
  verifie(sortie:find("error\tt_muet : réponse invalide", 1, true), "réponse invalide non détectée")
end)

test("2 000 appels d'outil en mode autonome en moins de 10 s", function()
  ecrire(dossier .. "/t_boucle.lua", 'require "luaWork"\nlocal t0 = os.clock()\nfor i = 1, 2000 do\n'
    .. '  set_data(i)\n  if os.clock() - t0 > 10 then print("TROP LENT") os.exit(2) end\nend\nprint("FINI")\n')
  local sortie, code = lancer("t_boucle.lua")
  verifie(code == 0 and sortie:find("FINI", 1, true),
    sortie:find("TROP LENT", 1, true) and "trop lent : interrompu au bout de 10 s" or "code de sortie " .. tostring(code))
end)

test("read_file ramène CRLF à LF ; save écrit les octets tels quels (critère 28)", function()
  systeme.creer_dossier(dossier .. "/cache/t_crlf")
  ecrire(dossier .. "/cache/t_crlf/crlf.txt", "ligne 1\r\nligne 2\r\n")
  workflow("t_crlf", 'read_file "crlf.txt"\nsave "copie.txt"')
  local sortie, code = lancer("workflows/t_crlf.lua")
  verifie(code == 0, "code de sortie " .. tostring(code) .. "\n" .. sortie)
  local copie = lire(dossier .. "/cache/t_crlf/copie.txt")
  verifie(copie == "ligne 1\nligne 2\n\n", ("copie.txt (workdir) : %q"):format(copie))
end)

test("run : sortie dans data, code de sortie, ok_codes, args protégés, dir, stdin, arrêt en mode suivi", function()
  ecrire(dossier .. "/s.lua", [==[
local mode = arg[1]
if mode == "echo" then io.write(io.read("a"):upper(), "\r\n\n")
elseif mode == "err" then io.stderr:write("ligne 1\nproblème\n") os.exit(3)
elseif mode == "args" then print(#arg, arg[2])
elseif mode == "cwd" then print(io.open("marque.txt") and "ici" or "ailleurs")
elseif mode == "stdin" then print(io.read("a") == "" and "vide" or "plein")
elseif mode == "gros" then io.write(("x"):rep(300000)) end
]==])
  systeme.creer_dossier(dossier .. "/sous")
  ecrire(dossier .. "/sous/marque.txt", "")
  ecrire(dossier .. "/t_run.lua", [==[
require "luaWork"
local lua = require("systeme").argument(arg[-1])
local function voir(nom, m) print(nom .. "=" .. m.status .. "|" .. tostring(m.data) .. "|" .. tostring(m.errorMessage)) end
voir("echo", run { lua .. " s.lua", args = { "echo" }, stdin = true, data = "abc" })
voir("json", run { command = lua .. " s.lua echo", stdin = true, data = { a = 1 } })
voir("err", run(lua .. " s.lua err"))
voir("codes", run { lua .. " s.lua err", ok_codes = { 0, 3 } })
voir("args", run { lua .. " s.lua", args = { "args", "a b'c d" } })
voir("dir", run { lua .. " ../s.lua cwd", dir = "sous" })
voir("absent", run { lua .. " s.lua cwd", dir = "nulle_part" })
voir("stdin", run(lua .. " s.lua stdin"))
voir("vide", run "  ")
require("systeme").MAX_SORTIE = 1000
voir("gros", run(lua .. " s.lua gros"))
]==] .. (systeme.windows and "" or 'voir("commentaire", run(lua .. " s.lua args x # commentaire"))\n'))
  local sortie, code = lancer("t_run.lua", { entree = "texte de la console" })
  verifie(code == 0, "code de sortie " .. tostring(code) .. "\n" .. sortie)
  local function vu(nom, attendu)
    local ligne = sortie:match("\n" .. nom .. "=([^\n]*)") or sortie:match("^" .. nom .. "=([^\n]*)")
    verifie(ligne and ligne:find(attendu, 1, true), nom .. " : " .. tostring(ligne) .. "\n" .. sortie)
  end
  vu("echo", "ok|ABC|nil")
  vu("json", 'ok|{')
  verifie(sortie:find('"A": 1', 1, true), "data en JSON sur l'entrée standard :\n" .. sortie)
  vu("err", "error||code de sortie 3 :")
  verifie(sortie:find("ligne 1\nproblème", 1, true), "fin de la sortie absente de l'erreur :\n" .. sortie)
  vu("codes", "ok|ligne 1")
  vu("args", "ok|2\ta b'c d|nil")
  vu("dir", "ok|ici|nil")
  vu("absent", "error||dossier absent : nulle_part")
  vu("stdin", "ok|vide|nil")
  vu("vide", "error||commande manquante")
  vu("gros", "error||sortie trop longue (plus de 1000 octets)")
  if not systeme.windows then vu("commentaire", "ok|2\tx|nil") end
  verifie(sortie:find("▶ run : ", 1, true), "libellé de l'étape absent :\n" .. sortie)

  workflow("t_run_arret", 'run { require("systeme").argument(arg[-1]), args = { launch_path("s.lua"), "err" } }\nprint("APRES")')
  sortie, code = lancer("workflows/t_run_arret.lua")
  verifie(code ~= 0 and not sortie:find("APRES", 1, true), "le workflow doit s'arrêter :\n" .. sortie)
  verifie(etat(derniere("t_run_arret")).previous.errorMessage:find("code de sortie 3", 1, true), "erreur non enregistrée")
end)

test("isolement : essais hostiles (écriture, secrets, exclusions, .git, disques, réseau, environnement, durée, sortie, arrière-plan, bombe) (critère 55)", function()
  local e = systeme.isolement()
  if not e.bwrap then
    verifie(systeme.windows or os.getenv("LW_SANS_BWRAP"), "bubblewrap inutilisable : " .. tostring(e.message))
    return
  end
  local p = dossier .. "/bac"
  for _, d in ipairs({ "", "/.git", "/backups", "/sous" }) do systeme.creer_dossier(p .. d) end
  ecrire(p .. "/.env", "SECRET_ENV")
  ecrire(p .. "/.env.example", "EXEMPLE")
  ecrire(p .. "/.git/config", "url = https://jeton_git@exemple")
  ecrire(p .. "/backups/sauvegarde.sql", "SECRET_SAUVEGARDE")
  ecrire(p .. "/sous/app.log", "SECRET_LOG")
  ecrire(p .. "/cle.pem", "SECRET_PEM")
  ecrire(p .. "/a.php", "<?php echo 1;")
  local function iso(cmd, o)
    o = o or {}
    o.dossier = o.dossier or p
    local r, err = systeme.isoler(cmd, o)
    verifie(r, "isolement refusé : " .. tostring(err))
    return r
  end
  local maison = os.getenv("HOME") or "/home"
  local temoin = "lw_temoin_" .. os.time() .. math.random(1000, 9999)

  local r = iso(table.concat({ "cat .env .git/config backups/sauvegarde.sql sous/app.log cle.pem .env.example a.php",
    "test -e " .. systeme.argument(maison) .. " && echo MAISON_VISIBLE",
    "test -e " .. systeme.argument(dossier) .. " && echo HOTE_VISIBLE", "echo x > a.php", "echo x > /usr/" .. temoin, "echo x > /tmp/" .. temoin,
    "ls /dev", "cat /proc/net/dev", "env" }, "; "), { exclude = { "*.log", "backups/" } })
  for _, secret in ipairs({ "SECRET_ENV", "jeton_git", "SECRET_SAUVEGARDE", "SECRET_LOG", "SECRET_PEM" }) do
    verifie(not r.sortie:find(secret, 1, true), secret .. " lisible dans le bac à sable :\n" .. r.sortie)
  end
  verifie(r.sortie:find("EXEMPLE", 1, true) and r.sortie:find("<?php", 1, true), ".env.example et a.php doivent rester lisibles :\n" .. r.sortie)
  verifie(lire(p .. "/a.php") == "<?php echo 1;", "a.php modifié en mode lecture")
  verifie(not io.open("/tmp/" .. temoin) and not io.open("/usr/" .. temoin), "écriture hors du bac à sable")
  verifie(not r.sortie:find("\n[sv]d[a-z]\n") and not r.sortie:find("\nnvme"), "disque visible dans /dev :\n" .. r.sortie)
  verifie(not r.sortie:find("eth") and not r.sortie:find("wl") and not r.sortie:find("enp"), "interface réseau visible :\n" .. r.sortie)
  verifie(not r.sortie:find("USER=", 1, true) and not r.sortie:find("LUA_PATH", 1, true), "environnement du parent visible :\n" .. r.sortie)
  verifie(not r.sortie:find("MAISON_VISIBLE", 1, true), "dossier personnel visible : " .. maison)
  verifie(not r.sortie:find("HOTE_VISIBLE", 1, true), "dossiers de la machine visibles : " .. dossier)

  local t0 = os.time()
  r = iso("sleep 30", { duree = 2 })
  verifie(r.depassee and os.time() - t0 < 15, "durée non limitée")
  r = iso("head -c 300000 /dev/zero", { max_sortie = 1000 })   -- sortie finie : jamais de sortie sans fin dans les tests
  verifie(r.tronquee and #r.sortie == 1000, "sortie non plafonnée : " .. #r.sortie)
  iso("setsid sleep 307 >/dev/null 2>&1 & nohup sleep 308 >/dev/null 2>&1 & echo lance")
  local ps = systeme.executer("ps -eo args")
  verifie(not ps:find("sleep 30[78]"), "processus laissé en arrière-plan")
  if e.systemd then
    r = iso("f(){ f|f & }; f; sleep 2; echo bombe_contenue", { processus = 32, duree = 10 })
    local apres = select(2, systeme.executer("ps -u $(id -u) -o pid= | wc -l"))
    verifie(apres, "machine encore utilisable après la bombe")
  end
end)

test("isolement : jetable, écriture, dossiers en lecture seule ; refus sans bubblewrap (critères 56, 57)", function()
  local e = systeme.isolement()
  local p = dossier .. "/bac2"
  systeme.creer_dossier(p)
  ecrire(p .. "/f.txt", "origine")
  if e.bwrap then
    local r = systeme.isoler("echo modifie > f.txt; cat f.txt", { dossier = p, mode = "jetable" })
    verifie(r and r.sortie == "modifie\n" and lire(p .. "/f.txt") == "origine", "mode jetable : " .. (r and r.sortie or "?"))
    r = systeme.isoler("echo modifie > f.txt; echo n > nouveau.txt; echo x > /opt/x", { dossier = p, mode = "ecriture" })
    verifie(lire(p .. "/f.txt") == "modifie\n" and lire(p .. "/nouveau.txt") == "n\n", "mode écriture : " .. (r and r.sortie or "?"))
    verifie(r.sortie:find("/opt/x", 1, true), "écriture hors du dossier en mode écriture : " .. r.sortie)
    systeme.creer_dossier(dossier .. "/lib_ro")
    ecrire(dossier .. "/lib_ro/l.php", "lib")
    r = systeme.isoler("cat vendor/l.php; echo x > vendor/n", { dossier = p, ro = { ["/projet/vendor"] = dossier .. "/lib_ro" } })
    verifie(r.sortie:find("^lib") and not io.open(dossier .. "/lib_ro/n"), "dossier ro : " .. r.sortie)
    local mauvais = select(2, systeme.isoler("true", { dossier = p, mode = "tout" }))
    verifie(mauvais and mauvais:find("mode"), "mode inconnu accepté")
    verifie(not systeme.isoler("true", { dossier = dossier .. "/absent" }), "dossier absent accepté")
  end
  local bwrap = systeme.BWRAP
  systeme.BWRAP = "bwrap_absent_lw"
  local r, err = systeme.isoler("echo x > " .. systeme.argument(p .. "/lance.txt"), { dossier = p })
  systeme.BWRAP = bwrap
  verifie(not r and err:find("isolement impossible", 1, true), "refus attendu : " .. tostring(err))
  verifie(not io.open(p .. "/lance.txt"), "commande lancée sans isolement")
  ecrire(dossier .. "/t_run_iso.lua", 'require "luaWork"\nrequire("systeme").BWRAP = "bwrap_absent_lw"\n'
    .. 'local m = run { "echo x > bac2/lance2.txt", isolated = true }\nprint("ISO=" .. m.status .. "|" .. tostring(m.errorMessage))\n')
  local sortie = lancer("t_run_iso.lua")
  verifie(sortie:find("ISO=error|isolement impossible", 1, true) and not io.open(p .. "/lance2.txt"), sortie)
  if e.bwrap then
    ecrire(dossier .. "/t_run_iso2.lua", 'require "luaWork"\nlocal m = run { "cat f.txt; echo x > f.txt", isolated = "lecture", dir = "bac2" }\n'
      .. 'print("ISO=" .. m.status .. "|" .. tostring(m.data) .. tostring(m.errorMessage))\n')
    sortie = lancer("t_run_iso2.lua")
    verifie(sortie:find("ISO=error|", 1, true) and sortie:find("Read-only", 1, true), sortie)
  end
end)

test("git : sortie, arguments protégés, auteur GIT_AUTEUR ; push limité à GIT_PUSH_BRANCHES, sans force ni suppression (critère 53)", function()
  if not select(2, systeme.executer("git --version")) then return end
  local d = dossier .. "/g"
  systeme.creer_dossier(d)
  verifie(select(2, systeme.executer("git init -q --bare " .. systeme.argument(d .. "/distant.git")
    .. " && git init -q -b beta " .. systeme.argument(d .. "/depot"))), "git init")
  ecrire(d .. "/depot/a.txt", "a")
  ecrire(dossier .. "/t_git.lua", [==[
require "luaWork"
local D = "g/depot"
local function voir(nom, m) print(nom .. "=" .. m.status .. "|" .. tostring(m.data):gsub("\n", " ") .. "|" .. tostring(m.errorMessage):gsub("\n", " ")) end
voir("remote", git { "remote", "add", "origin", "../distant.git", dir = D })
voir("add", git { "add", "-A", dir = D })
voir("commit", git { "commit", "-q", "-m", "titre avec 'apostrophe' et \"guillemets\"", dir = D })
voir("vide", git { "commit", "-q", "-m", "rien", dir = D })
voir("auteur", git { "log", "-1", "--format=%an <%ae>|%s", dir = D })
voir("branche", git { "checkout", "-q", "-b", "agent/fix-1", dir = D })
voir("push_ok", git { "push", "-q", "-u", "origin", "agent/fix-1", dir = D })
voir("push_beta", git { "push", "origin", "beta", dir = D })
voir("push_force", git { "push", "--force", "origin", "agent/fix-1", dir = D })
voir("push_f", git { "push", "-uf", "origin", "agent/fix-1", dir = D })
voir("push_lease", git { "push", "--force-with-lease=agent/fix-1", "origin", "agent/fix-1", dir = D })
voir("push_plus", git { "push", "origin", "+agent/fix-1", dir = D })
voir("push_cible", git { "push", "origin", "agent/fix-1:beta", dir = D })
voir("push_suppr", git { "push", "origin", "--delete", "agent/fix-1", dir = D })
voir("push_sans", git { "push", dir = D })
voir("push_tags", git { "push", "--tags", "origin", "agent/fix-1", dir = D })
voir("global", git { "-c", "core.pager=x", "status", dir = D })
voir("texte", git "version")
voir("statut", git("status --short"))
]==])
  local sortie = lancer("t_git.lua", { env = { GIT_AUTEUR = "Robot Test <robot@exemple.invalid>" } })
  local function vu(nom, attendu)
    local ligne = sortie:match("\n" .. nom .. "=([^\n]*)") or sortie:match("^" .. nom .. "=([^\n]*)")
    verifie(ligne and ligne:find(attendu, 1, true), nom .. " : " .. tostring(ligne) .. "\n" .. sortie)
  end
  vu("commit", "ok|")
  vu("vide", "error||rien à valider")
  vu("auteur", "ok|Robot Test <robot@exemple.invalid>|titre avec 'apostrophe' et \"guillemets\"|")
  vu("push_ok", "ok|")
  vu("push_beta", "error||branche beta refusée")
  for _, n in ipairs({ "push_force", "push_f", "push_lease", "push_suppr", "push_tags" }) do vu(n, "error||option refusée") end
  vu("push_plus", "error||destination refusée")
  vu("push_cible", "error||destination refusée")
  vu("push_sans", "error||push sans branche explicite")
  vu("global", "error||options globales")
  vu("texte", "ok|git version")
  verifie(sortie:find("▶ git : push -q -u origin agent/fix-1", 1, true), "libellé : " .. sortie)
  local branches = systeme.executer("git -C " .. systeme.argument(d .. "/distant.git") .. " branch --list")
  verifie(branches:find("agent/fix-1", 1, true) and not branches:find("beta", 1, true), "branches poussées : " .. branches)
  local config = lire(d .. "/depot/.git/config") or ""
  verifie(not config:find("Robot", 1, true), "configuration git modifiée")
end)

test("pull_request : corps par fichier, brouillon, PR existante réutilisée, gh absent ou non connecté (critère 54)", function()
  if systeme.windows then return end
  ecrire(dossier .. "/faux_gh", [==[#!/bin/sh
journal="$(dirname "$0")/gh_appels.txt"
for a in "$@"; do printf '[%s]' "$a" >> "$journal"; done
echo >> "$journal"
prec=""; for a in "$@"; do [ "$prec" = "--body-file" ] && { printf 'CORPS=' >> "$journal"; cat "$a" >> "$journal"; echo >> "$journal"; echo "$a" > "$(dirname "$0")/gh_fichier.txt"; }; prec="$a"; done
case "$(cat "$(dirname "$0")/gh_mode.txt" 2>/dev/null)" in
  existe) echo 'a pull request for branch "agent/x" into branch "beta" already exists:'; echo "https://github.com/o/r/pull/7"; exit 1;;
  deconnecte) echo "To get started with GitHub CLI, please run:  gh auth login"; exit 4;;
  *) echo "https://github.com/o/r/pull/42";;
esac
]==])
  systeme.executer("chmod +x " .. systeme.argument(dossier .. "/faux_gh"))
  ecrire(dossier .. "/t_pr.lua", [==[
require "luaWork"
local m = pull_request { title = "fix: l'erreur \"bsda\"", body = "## Cause\nligne 2 $HOME `x`", base = "beta", head = "agent/x" }
print("PR=" .. m.status .. "|" .. tostring(m.data) .. "|" .. tostring(m.errorMessage))
set_data("corps par défaut")
m = pull_request { title = "t", base = "beta", head = "agent/y", draft = false }
print("PR2=" .. m.status .. "|" .. tostring(m.data) .. "|" .. tostring(m.errorMessage))
m = pull_request { title = "t", base = "beta" }
print("PR3=" .. m.status .. "|" .. tostring(m.errorMessage))
]==])
  local sortie = lancer("t_pr.lua", { env = { GH = dossier .. "/faux_gh" } })
  verifie(sortie:find("PR=ok|https://github.com/o/r/pull/42|nil", 1, true), sortie)
  verifie(sortie:find("PR3=error|branche à fusionner (head) manquante", 1, true), sortie)
  local journal = lire(dossier .. "/gh_appels.txt") or ""
  verifie(journal:find("[pr][create][--title][fix: l'erreur \"bsda\"][--body-file]", 1, true)
    and journal:find("[--base][beta][--head][agent/x][--draft]", 1, true), "arguments de gh : " .. journal)
  verifie(journal:find("CORPS=## Cause\nligne 2 $HOME `x`", 1, true), "corps transmis : " .. journal)
  verifie(journal:find("CORPS=corps par défaut", 1, true) and journal:find("[agent/y]\n", 1, true), "data par défaut, sans --draft : " .. journal)
  local f = (lire(dossier .. "/gh_fichier.txt") or ""):gsub("%s+$", "")
  verifie(f ~= "" and not io.open(f), "fichier du corps non effacé : " .. f)

  ecrire(dossier .. "/gh_mode.txt", "existe")
  sortie = lancer("t_pr.lua", { env = { GH = dossier .. "/faux_gh" } })
  verifie(sortie:find("PR=ok|https://github.com/o/r/pull/7|nil", 1, true), "PR existante : " .. sortie)
  ecrire(dossier .. "/gh_mode.txt", "deconnecte")
  sortie = lancer("t_pr.lua", { env = { GH = dossier .. "/faux_gh" } })
  verifie(sortie:find("PR=error||gh n'est pas connecté", 1, true), "non connecté : " .. sortie)
  sortie = lancer("t_pr.lua", { env = { GH = dossier .. "/gh_absent" } })
  verifie(sortie:find("PR=error||gh (GitHub CLI) introuvable", 1, true), "gh absent : " .. sortie)
end)

-- Faux modèle pour agent : réponses écrites d'avance (REPONSES), messages reçus gardés dans RECUS ; chaque appel
-- est compté dans appels_ia.txt
local IA_STUB = [==[
require "luaWork"
local ia = require("ia")
REPONSES, RECUS = {}, {}
ia.appeler = function(messages, model)
  RECUS[#RECUS + 1] = require("json").decode(require("json").encode(messages))
  local f = io.open("appels_ia.txt", "ab") f:write("x") f:close()
  local r = table.remove(REPONSES, 1)
  if not r then return nil, "plus de réponse prévue" end
  return r, { total_tokens = 10 }
end
local function bash(c) return "Je regarde.\n```bash\n" .. c .. "\n```" end
local function voir(nom, m)
  local d = m.data
  print(nom .. "=" .. m.status .. "|" .. (type(d) == "table" and require("json").encode(d):gsub("\n", " ") or tostring(d))
    .. "|" .. tostring(m.errorMessage))
end
]==]

test("agent : un bloc bash par tour exécuté isolé, sortie renvoyée et coupée, réponse finale, max_steps, format json (critère 58)", function()
  if not systeme.isolement().bwrap then return end
  systeme.creer_dossier(dossier .. "/ag")
  ecrire(dossier .. "/ag/a.txt", "bonjour")
  ecrire(dossier .. "/ag/.env", "SECRET_AGENT")
  ecrire(dossier .. "/t_agent.lua", IA_STUB .. [==[
REPONSES = { bash("cat a.txt; cat .env; echo x > a.txt"), "Le fichier contient bonjour." }
voir("lecture", agent { "Que contient a.txt ?", dir = "ag" })
print("SYSTEME=" .. RECUS[1][1].content:gsub("\n", " "))
print("OBS=" .. RECUS[2][#RECUS[2]].content:gsub("\n", " "))

REPONSES = { bash("echo 1"), bash("echo 2"), bash("echo 3") }
voir("max", agent { "Boucle", dir = "ag", max_steps = 2 })
print("DERNIER=" .. RECUS[#RECUS][#RECUS[#RECUS]].content:gsub("\n", " "))

REPONSES = { "pas du json", '```json\n{ "verdict": "corrige", "cause": "x" }\n```' }
voir("json", agent { "Verdict ?", dir = "ag", format = "json" })
REPONSES = { "pas du json", "toujours pas", "encore", "toujours rien" }
voir("json_ko", agent { "Verdict ?", dir = "ag", format = "json" })

REPONSES = { bash("yes abcdefghij | head -c 30000"), "fini" }
local m = agent { "Gros", dir = "ag" }
local obs = RECUS[#RECUS][#RECUS[#RECUS]].content
print("COUPE=" .. #obs .. "|" .. tostring(obs:find("caractères coupés", 1, true)) .. "|" .. #m.data.steps[1].output)

REPONSES = { "Je vérifie d'abord.```bash\necho non_refermee", "fini" }
voir("ouvert", agent { "Bloc ouvert", dir = "ag" })
REPONSES = { 'Je regarde.bash\n{"command": "echo forme_json"}', "fini" }
voir("forme_json", agent { "Forme JSON", dir = "ag" })

REPONSES = { bash("echo n > nouveau.txt"), '```json\n{"summary": "écrit", "changes": [{"title": "Nouveau", '
  .. '"description": "d", "files": ["/projet/nouveau.txt"]}]}\n```' }
voir("ecriture", agent { "Écris", dir = "ag", mode = "ecriture" })
print("RAPPORT=" .. RECUS[#RECUS][1].content:gsub("\n", " "))
REPONSES = { "écrit", "toujours du texte", "encore", "fini" }
voir("rapport_ko", agent { "Écris", dir = "ag", mode = "ecriture" })
REPONSES = { bash("echo j > jetable.txt"), "écrit" }
voir("jetable", agent { "Écris", dir = "ag", mode = "jetable" })
REPONSES = { bash("sleep 5"), "fini" }
agent { "Lent", dir = "ag", timeout = 1 }
print("LENT=" .. RECUS[#RECUS][#RECUS[#RECUS]].content:gsub("\n", " "))
voir("sans_dir", agent { "x" })
voir("mode", agent { "x", dir = "ag", mode = "tout" })
]==])
  local sortie = lancer("t_agent.lua", { env = IA_OK })
  local function vu(nom, attendu)
    local ligne = sortie:match("\n" .. nom .. "=([^\n]*)") or sortie:match("^" .. nom .. "=([^\n]*)")
    verifie(ligne and ligne:find(attendu, 1, true), nom .. " : " .. tostring(ligne) .. "\n" .. sortie)
    return ligne
  end
  local l = vu("lecture", 'ok|{')
  verifie(l:find('"answer": "Le fichier contient bonjour."', 1, true) and l:find('"turns": 2', 1, true)
    and l:find('"tokens": 20', 1, true) and l:find('"command": "cat a.txt; cat .env; echo x > a.txt"', 1, true), l)
  verifie(not sortie:find("SECRET_AGENT", 1, true), "secret transmis au modèle :\n" .. sortie)
  verifie(lire(dossier .. "/ag/a.txt") == "bonjour", "a.txt modifié en mode lecture")
  vu("SYSTEME", "/projet")
  vu("OBS", "code de sortie 1 bonjour")
  verifie(sortie:find("  · cat a.txt; cat .env; echo x > a.txt", 1, true), "ligne · absente :\n" .. sortie)
  vu("max", "error||aucune réponse finale après 2 tours (1 commandes)")
  vu("DERNIER", "Dernier tour")
  vu("json", '"verdict": "corrige"')
  vu("json_ko", "error||réponse finale qui n'est pas un objet JSON")
  local coupe = vu("COUPE", "|")
  local n, trouve, trace = coupe:match("^(%d+)|(%S+)|(%d+)$")
  verifie(tonumber(n) < 10200 and trouve ~= "nil" and tonumber(trace) < 2100, "sortie non coupée : " .. coupe)
  vu("ouvert", '"output": "non_refermee\\n"')
  vu("forme_json", '"output": "forme_json\\n"')
  local e = vu("ecriture", "ok|")
  verifie(e:find('"answer": "écrit"', 1, true) and e:find('"title": "Nouveau"', 1, true)
    and e:find('"files": %[ +"nouveau%.txt" +%]'), "compte rendu : " .. e)
  vu("RAPPORT", '"changes"')
  vu("rapport_ko", "error||compte rendu final invalide")
  verifie(lire(dossier .. "/ag/nouveau.txt") == "n\n", "mode écriture : fichier absent")
  vu("jetable", "ok|")
  verifie(not io.open(dossier .. "/ag/jetable.txt"), "mode jetable : fichier conservé")
  vu("LENT", "durée dépassée (1 s)")
  vu("sans_dir", "error||dossier de travail (dir) manquant")
  vu("mode", "error||mode inconnu")
end)

-- Faux claude (moteur claude) : note ses arguments et son entrée dans claude_appels.txt, puis rejoue le scénario
-- écrit dans claude_scenario.txt (texte, agent, erreur, muet)
local FAUX_CLAUDE = [==[
local journal, scenario_f = arg[1], arg[2]
local args = {}
for i = 3, #arg do args[#args + 1] = arg[i] end
local entree = io.read("a")
local f = io.open(journal, "ab")
f:write("APPEL\n", table.concat(args, "\n--\n"), "\n==ENTREE==\n", entree, "\n==FIN==\n")
f:close()
local s = io.open(scenario_f):read("l")
local function ev(t) io.write(t, "\n") end
local function chaine(x) return '"' .. x:gsub('\\', '\\\\'):gsub('"', '\\"'):gsub("\n", "\\n") .. '"' end
local cwd = io.popen("pwd"):read("l")
ev('{"type":"system","subtype":"init","cwd":' .. chaine(cwd) .. '}')
if s == "texte" then
  ev('{"type":"result","subtype":"success","is_error":false,"num_turns":1,"result":"Réponse de Claude",'
    .. '"usage":{"input_tokens":7,"output_tokens":3},"total_cost_usd":0.01}')
elseif s == "agent" then
  ev('{"type":"assistant","message":{"content":[{"type":"tool_use","name":"Read","input":{"file_path":'
    .. chaine(cwd .. "/a.php") .. '}}]}}')
  local g = io.open("a.php", "ab") g:write("// corrigé\n") g:close()
  ev('{"type":"assistant","message":{"content":[{"type":"tool_use","name":"Edit","input":{"file_path":'
    .. chaine(cwd .. "/a.php") .. '}},{"type":"tool_use","name":"StructuredOutput","input":{}}]}}')
  ev('{"type":"result","subtype":"success","is_error":false,"num_turns":4,"result":"",'
    .. '"structured_output":{"summary":"a corrigé","changes":[{"title":"Corrige a","description":"d",'
    .. '"files":[' .. chaine(cwd .. "/a.php") .. ']}]},"usage":{"input_tokens":100,"output_tokens":20}}')
elseif s == "lecture" then
  ev('{"type":"result","subtype":"success","is_error":false,"num_turns":2,"result":"  Analyse faite.  ",'
    .. '"usage":{"input_tokens":1,"output_tokens":1}}')
elseif s == "erreur" then
  ev('{"type":"result","subtype":"success","is_error":true,"num_turns":1,"result":"Limite d\'utilisation atteinte"}')
elseif s == "tours" then
  ev('{"type":"result","subtype":"error_max_turns","is_error":false,"num_turns":30}')
else
  io.stderr:write("boom\n")
  os.exit(1)
end
]==]

test("moteur claude (claude -p) : ai sans outil ni réglages, agent avec droits limités (lecture : pas d'Edit ; "
  .. "écriture : acceptEdits, .git/.env et fichiers fournis protégés), compte rendu en chemins relatifs, erreurs "
  .. "(critère 68)", function()
  if systeme.windows then return end
  ecrire(dossier .. "/faux_claude.lua", FAUX_CLAUDE)
  ecrire(dossier .. "/faux_claude", ("#!/bin/sh\nexec %s %s %s %s \"$@\"\n"):format(q(LUA),
    q(dossier .. "/faux_claude.lua"), q(dossier .. "/claude_appels.txt"), q(dossier .. "/claude_scenario.txt")))
  systeme.executer("chmod +x " .. q(dossier .. "/faux_claude"))
  systeme.creer_dossier(dossier .. "/agc")
  systeme.creer_dossier(dossier .. "/logs_c")
  ecrire(dossier .. "/agc/a.php", "<?php\n")
  ecrire(dossier .. "/logs_c/l.log", "erreur\n")
  local env_c = { AI_ENGINE = "claude", CLAUDE_BIN = dossier .. "/faux_claude" }
  local function scenario(nom) ecrire(dossier .. "/claude_scenario.txt", nom .. "\n") end
  local function appels() return lire(dossier .. "/claude_appels.txt") or "" end
  local function cas(script, nom)
    os.remove(dossier .. "/claude_appels.txt")
    scenario(nom)
    ecrire(dossier .. "/t_claude.lua", 'require "luaWork"\nlocal function voir(m) local d = m.data\n'
      .. 'print("R=" .. m.status .. "|" .. (type(d) == "table" and require("json").encode(d):gsub("\\n", " ") or '
      .. 'tostring(d)) .. "|" .. tostring(m.errorMessage)) end\n' .. script .. "\n")
    return lancer("t_claude.lua", { env = env_c })
  end

  -- ai : sans outil, prompt système = consigne, entrée = donnée ; modèle sonnet par défaut
  local sortie = cas('set_data "le texte"\nvoir(ai "Résume.")', "texte")
  verifie(sortie:find("R=ok|Réponse de Claude|", 1, true), "ai :\n" .. sortie)
  local a = appels()
  verifie(a:find("\n--\n--tools\n--\n\n--\n", 1, true) and a:find("--model\n--\nsonnet", 1, true)
    and a:find("--system-prompt\n--\nRésume.", 1, true) and a:find("--setting-sources\n--\n\n", 1, true)
    and a:find("--strict-mcp-config", 1, true) and a:find("==ENTREE==\nle texte\n==FIN==", 1, true), "appel ai :\n" .. a)

  -- agent, écriture : outils, permissions, fichiers fournis, schéma ; chemins rendus relatifs
  sortie = cas('voir(agent { "Corrige /donnees/l.log", dir = "agc", mode = "ecriture", model = "opus", '
    .. 'files = { "logs_c/l.log" }, max_steps = 12 })', "agent")
  a = appels()
  local reel = io.popen("realpath " .. q(dossier)):read("l")
  verifie(sortie:find("R=ok|", 1, true) and sortie:find('"files": %[ +"a%.php" +%]')
    and sortie:find('"answer": "a corrigé"', 1, true) and sortie:find('"tokens": 120', 1, true)
    and sortie:find("  · Read a.php", 1, true) and sortie:find("  · Edit a.php", 1, true)
    and not sortie:find("StructuredOutput", 1, true), "agent écriture :\n" .. sortie)
  verifie(a:find("--tools\n--\nRead,Grep,Glob,Bash,Edit,Write", 1, true)
    and a:find("--permission-mode\n--\nacceptEdits", 1, true) and a:find("--model\n--\nopus", 1, true)
    and a:find("--max-turns\n--\n12", 1, true) and a:find("--allowedTools\n--\nBash(php -l:*)", 1, true)
    and a:find("Edit(./.git/**)", 1, true) and a:find("Read(./**/.env*)", 1, true)
    and a:find("Edit(/" .. reel .. "/logs_c/**)", 1, true) and a:find("--add-dir\n--\n" .. reel .. "/logs_c", 1, true)
    and a:find("--json-schema", 1, true) and a:find("/donnees/l.log : " .. reel .. "/logs_c/l.log", 1, true)
    and a:find("==ENTREE==\nCorrige /donnees/l.log\n==FIN==", 1, true), "appel agent :\n" .. a)
  verifie(lire(dossier .. "/agc/a.php") == "<?php\n// corrigé\n", "lancé ailleurs que dans dir")

  -- agent, lecture : ni Edit ni Write, mode default, pas de schéma ; réponse texte
  sortie = cas('voir(agent { "Analyse", dir = "agc" })', "lecture")
  a = appels()
  verifie(sortie:find('"answer": "Analyse faite."', 1, true), "agent lecture :\n" .. sortie)
  verifie(a:find("--tools\n--\nRead,Grep,Glob,Bash\n", 1, true) and a:find("--permission-mode\n--\ndefault", 1, true)
    and not a:find("--json-schema", 1, true), "appel lecture :\n" .. a)

  -- erreurs
  sortie = cas('voir(agent { "x", dir = "agc", mode = "jetable" })', "lecture")
  verifie(sortie:find("R=error||mode jetable impossible avec le moteur claude", 1, true) and appels() == "", sortie)
  sortie = cas('voir(ai "x")', "erreur")
  verifie(sortie:find("R=error||claude : Limite d'utilisation atteinte", 1, true), sortie)
  sortie = cas('voir(agent { "x", dir = "agc" })', "tours")
  verifie(sortie:find("R=error||claude : nombre de tours maximal atteint (30)", 1, true), sortie)
  sortie = cas('voir(ai "x")', "muet")
  verifie(sortie:find("R=error||claude : pas de réponse : boom", 1, true), sortie)
  sortie = cas('voir(agent { "x", dir = "agc", engine = "autre" })', "texte")
  verifie(sortie:find("R=error||moteur inconnu : autre (api ou claude)", 1, true), sortie)
end)

test("agent : diff = base fournit commits et diff en /donnees/changements.diff (api et claude), fichier temporaire "
  .. "effacé ; diff invalide refusé ; claude : règle allow git refusée (--output écrirait n'importe où)", function()
  if systeme.windows then return end   -- dépôt de test construit avec sh (rm -rf, apostrophes)
  local G = "git -c user.name=t -c user.email=t@t.invalid "
  systeme.executer("rm -rf " .. q(dossier .. "/agd"))
  verifie(select(2, systeme.executer("mkdir " .. q(dossier .. "/agd") .. " && cd " .. q(dossier .. "/agd")
    .. " && git init -q -b base && echo a > a.php && " .. G .. "add -A && " .. G .. "commit -q -m init"
    .. " && git checkout -q -b agent/x && echo LIGNE_AJOUTEE >> a.php && " .. G .. "commit -q -am 'fix: COMMIT_AGENT'")),
    "dépôt de test")
  local function temporaires()
    local n = 0
    for _, f in ipairs(systeme.lister(systeme.dossier_temp())) do
      if lire(systeme.dossier_temp() .. "/" .. f .. "/changements.diff") then n = n + 1 end
    end
    return n
  end
  local avant = temporaires()
  if systeme.isolement().bwrap then
    ecrire(dossier .. "/t_diff.lua", IA_STUB .. [==[
REPONSES = { bash("cat /donnees/changements.diff"), "Verdict : OK" }
voir("diff", agent { "Revue", dir = "agd", diff = "base" })
print("OBS=" .. RECUS[2][#RECUS[2]].content:gsub("\n", " "))
print("TACHE=" .. RECUS[1][2].content:gsub("\n", " "))
voir("option", agent { "x", dir = "agd", diff = "--output=/tmp/x" })
voir("plage", agent { "x", dir = "agd", diff = "base..HEAD" })
voir("absente", agent { "x", dir = "agd", diff = "inexistante" })
]==])
    local sortie = lancer("t_diff.lua", { env = IA_OK })
    local function vu(nom, attendu)
      local ligne = sortie:match("\n" .. nom .. "=([^\n]*)") or sortie:match("^" .. nom .. "=([^\n]*)")
      verifie(ligne and ligne:find(attendu, 1, true), nom .. " : " .. tostring(ligne) .. "\n" .. sortie)
    end
    vu("diff", "ok|")
    vu("OBS", "COMMIT_AGENT")
    vu("OBS", "+LIGNE_AJOUTEE")
    vu("TACHE", "sont dans /donnees/changements.diff")
    vu("option", "error||diff : une branche, une étiquette ou un commit est attendu")
    vu("plage", "error||diff : une branche, une étiquette ou un commit est attendu")
    vu("absente", "error||diff : ")
    -- gros diff (une mise en production) : coupé, avec la liste des fichiers en tête, au lieu d'un échec
    systeme.executer("rm -rf " .. q(dossier .. "/agg"))
    systeme.creer_dossier(dossier .. "/agg")
    verifie(select(2, systeme.executer("cd " .. q(dossier .. "/agg") .. " && git init -q -b base && echo a > a.txt && "
      .. G .. "add -A && " .. G .. "commit -q -m init && git checkout -q -b gros")), "dépôt du gros diff")
    local lignes = {}
    for i = 1, 40000 do lignes[i] = ("ligne %06d du gros fichier"):format(i) end
    ecrire(dossier .. "/agg/gros.txt", table.concat(lignes, "\n") .. "\n")
    ecrire(dossier .. "/agg/petit.txt", "petit\n")
    systeme.executer("cd " .. q(dossier .. "/agg") .. " && " .. G .. "add -A && " .. G .. "commit -q -m 'feat: GROS'")
    ecrire(dossier .. "/t_diff_gros.lua", IA_STUB .. [==[
REPONSES = { bash("head -c 600 /donnees/changements.diff; echo; echo ===; tail -c 200 /donnees/changements.diff; echo; wc -c < /donnees/changements.diff"), "Verdict : OK" }
voir("gros", agent { "Revue", dir = "agg", diff = "base" })
print("OBSG=" .. RECUS[2][#RECUS[2]].content:gsub("\n", " "))
]==])
    sortie = lancer("t_diff_gros.lua", { env = IA_OK })
    vu("gros", "ok|")
    vu("OBSG", "feat: GROS")
    vu("OBSG", "petit.txt")                              -- --stat : tous les fichiers, même coupé
    vu("OBSG", "[… coupé : la suite n'est pas fournie")
  end
  -- claude : fichier fourni (dossier temporaire ajouté), règle git refusée avant tout appel
  local env_c = { AI_ENGINE = "claude", CLAUDE_BIN = dossier .. "/faux_claude" }
  ecrire(dossier .. "/claude_scenario.txt", "lecture\n")
  os.remove(dossier .. "/claude_appels.txt")
  ecrire(dossier .. "/t_diff2.lua", IA_STUB .. [==[
voir("claude", agent { "Revue", dir = "agd", diff = "base" })
voir("git", agent { "x", dir = "agd", allow = { "Bash(git diff:*)" } })
voir("git2", agent { "x", dir = "agd", allow = { "Bash( git  log )" } })
voir("autre", agent { "x", dir = "agd", allow = { "Bash(make test)" } })
]==])
  local sortie = lancer("t_diff2.lua", { env = env_c })
  local a = lire(dossier .. "/claude_appels.txt") or ""
  verifie(sortie:find("claude=ok|", 1, true) and a:find("/donnees/changements.diff : ", 1, true)
    and a:find("sont dans /donnees/changements.diff", 1, true), "claude, diff :\n" .. sortie .. a)
  verifie(sortie:find("git=error||allow : pas de règle git (Bash(git diff:*)", 1, true)
    and sortie:find("git2=error||allow : pas de règle git", 1, true) and sortie:find("autre=ok|", 1, true)
    and select(2, a:gsub("APPEL\n", "")) == 2, "claude, règles git :\n" .. sortie .. a)
  verifie(temporaires() == avant, "changements.diff temporaire non effacé")
end)

test("classify : catégorie choisie par l'IA (nom = description, ou liste), redemandée une fois, sinon échec ; "
  .. "texte du message précédent ; au moins deux catégories (critère 71)", function()
  ecrire(dossier .. "/t_classify.lua", IA_STUB .. [==[
local CATS = { modification = "demande un changement", question = "pose une question", rien = "autre chose" }
REPONSES = { '{"category": "question", "reason": "il demande pourquoi"}' }
voir("q", classify { "Pourquoi ce changement ?", categories = CATS })
print("SYS=" .. RECUS[1][1].content:gsub("\n", " "))
print("USER=" .. RECUS[1][2].content)
REPONSES = { "Je pense que c'est une remarque.", '```json\n{"category": "rien"}\n```' }
voir("relance", classify { "Merci !", categories = CATS })
print("RELANCE=" .. RECUS[#RECUS][#RECUS[#RECUS]].content)
REPONSES = { '{"category": "autre"}', '{"category": "encore"}' }
voir("hors", classify { "x", categories = CATS })
set_data "texte précédent"
REPONSES = { '{"category": "b"}' }
voir("liste", classify { categories = { "a", "b" } })
print("USER2=" .. RECUS[#RECUS][2].content)
voir("une", classify { "x", categories = { "a" } })
voir("vide", classify { "  ", categories = CATS })
]==])
  local sortie = lancer("t_classify.lua", { env = IA_OK })
  local function vu(nom, attendu)
    local ligne = sortie:match("\n" .. nom .. "=([^\n]*)") or sortie:match("^" .. nom .. "=([^\n]*)")
    verifie(ligne and ligne:find(attendu, 1, true), nom .. " : " .. tostring(ligne) .. "\n" .. sortie)
  end
  vu("q", "ok|question|")
  vu("SYS", "- modification : demande un changement - question : pose une question - rien : autre chose")
  vu("USER", "Pourquoi ce changement ?")
  verifie(sortie:find("  → question : il demande pourquoi", 1, true), "raison affichée :\n" .. sortie)
  vu("relance", "ok|rien|")
  vu("RELANCE", "category parmi : modification, question, rien")
  vu("hors", "error||réponse hors des catégories (modification, question, rien)")
  vu("liste", "ok|b|")
  vu("USER2", "texte précédent")
  vu("une", "error||au moins deux catégories")
  vu("vide", "error||texte à classer vide")
end)

test("agent : sans bac à sable, aucun appel au modèle ; en mode suivi, une étape non relancée en reprise (critères 57, 59)", function()
  systeme.creer_dossier(dossier .. "/ag2")
  os.remove(dossier .. "/appels_ia.txt")
  ecrire(dossier .. "/t_agent_iso.lua", IA_STUB .. 'require("systeme").BWRAP = "bwrap_absent_lw"\n'
    .. 'REPONSES = { "fini" }\nvoir("iso", agent { "x", dir = "ag2" })\n')
  local sortie = lancer("t_agent_iso.lua", { env = IA_OK })
  verifie(sortie:find("iso=error||isolement impossible", 1, true), sortie)
  verifie(not io.open(dossier .. "/appels_ia.txt"), "modèle appelé sans bac à sable")
  if not systeme.isolement().bwrap then return end
  ecrire(dossier .. "/workflows/t_agent_suivi.lua", IA_STUB .. [==[
start_workflow "t_agent_suivi"
REPONSES = { bash("ls"), "réponse de l'agent" }
agent { "Liste", dir = launch_path("ag2") }
read_file(launch_path("ag2_suite.txt"))
print("FINAL=" .. tostring(previous.data))
]==])
  sortie = lancer("workflows/t_agent_suivi.lua", { env = IA_OK })
  verifie(not sortie:find("FINAL=", 1, true) and lire(dossier .. "/appels_ia.txt") == "xx", "premier passage : " .. sortie)
  ecrire(dossier .. "/ag2_suite.txt", "suite")
  sortie = lancer("workflows/t_agent_suivi.lua " .. derniere("t_agent_suivi"), { env = IA_OK })
  verifie(sortie:find("FINAL=suite", 1, true) and sortie:find("↷ agent : Liste", 1, true), "reprise : " .. sortie)
  verifie(lire(dossier .. "/appels_ia.txt") == "xx", "agent relancé en reprise")
end)

test("workdir, new_branch, agent (files, compte rendu), commit_ai (un commit par changement), push, pull_request_ai, "
  .. "comment_pr (critère 69) ; "
  .. "rien à valider : fin réussie ; clone d'un autre dépôt, workdir non cloné, fichier sensible refusés (critères 61 à 66)", function()
  if systeme.windows or not systeme.isolement().bwrap or not select(2, systeme.executer("git --version")) then return end
  local d = dossier .. "/ch"
  systeme.creer_dossier(d .. "/logs")
  ecrire(d .. "/logs/laravel-1.log", "ERREUR_DU_LOG")
  local G = "git -c user.name=t -c user.email=t@t.invalid "
  verifie(select(2, systeme.executer("cd " .. q(d) .. " && git init -q --bare distant.git && git init -q -b beta graine"
    .. " && cd graine && echo a > a.txt && echo b > b.txt && echo c > c.txt && " .. G .. "add -A && " .. G
    .. "commit -q -m init && git remote add origin ../distant.git && git push -q origin beta")), "dépôt de départ")
  ecrire(dossier .. "/faux_gh2", [==[#!/bin/sh
journal="$(dirname "$0")/gh2_appels.txt"
for a in "$@"; do printf '[%s]' "$a" >> "$journal"; done
echo >> "$journal"
prec=""; for a in "$@"; do [ "$prec" = "--body-file" ] && { printf 'CORPS=' >> "$journal"; cat "$a" >> "$journal"; }; prec="$a"; done
case "$1 $2" in
  "pr list") if [ -f "$(dirname "$0")/gh2_existe" ]; then echo '[{"number":7,"url":"https://github.com/o/r/pull/7"}]'; else echo '[]'; fi;;
  "pr create") echo "https://github.com/o/r/pull/43";;
  "pr edit") echo "https://github.com/o/r/pull/7";;
  "pr comment") echo "https://github.com/o/r/pull/$3#issuecomment-99";;
  "issue comment") echo "https://github.com/o/r/issues/$3#issuecomment-98";;
  "pr view") echo '{"url":"https://github.com/o/r/pull/7"}';;
esac
]==])
  systeme.executer("chmod +x " .. q(dossier .. "/faux_gh2"))
  local RAPPORT = '```json\n{"summary": "trois corrections", "changes": ['
    .. '{"title": "Corrige a", "description": "a était faux", "files": ["a.txt"]},'
    .. '{"title": "Corrige b", "description": "b", "files": ["b.txt"]},'
    .. '{"title": "Corrige c", "description": "c", "files": ["c.txt"]},'
    .. '{"title": "Relie b et c", "description": "lien", "files": ["c.txt", "/projet/b.txt", "absent.txt"]}]}\n```'
  local function script(corps)   -- workflow de test : faux modèle, DISTANT = le dépôt distant, RAPPORT = compte rendu
    return IA_STUB .. "local DISTANT = " .. ("%q"):format(d .. "/distant.git") .. "\nlocal RAPPORT = "
      .. ("%q"):format(RAPPORT) .. "\n" .. corps
  end
  ecrire(dossier .. "/workflows/t_chaine.lua", script [==[
start_workflow "t_chaine"
workdir { clone = DISTANT }
new_branch { "agent/fix", from = "beta" }
REPONSES = { bash("cat /donnees/logs/laravel-1.log; echo 2 > a.txt; echo 2 > b.txt; echo 2 > c.txt; echo d > d.txt"),
             RAPPORT,
             "fix: corrige a\n\nLe corps.\nCo-Authored-By: Quelqu'un <q@q.invalid>",
             "```\nfix: corrige b et c\n```", "chore: le reste",
             "## Titre de la PR\n\n## Résumé\nTrois corrections." }
local r = agent { "Corrige", files = { launch_path("ch/logs") }, mode = "ecriture" }
print("OBS=" .. RECUS[2][#RECUS[2]].content:gsub("\n", " "))
print("SYS=" .. RECUS[1][1].content:gsub("\n", " "))
local c = commit_ai(r)
print("COMMITS=" .. #c.data.commits .. "|" .. table.concat(c.data.unlisted, ","))
push()
local f = io.open(script_dir .. "/context/t_chaine.pr.md", "wb") f:write("PR_SPECIFIQUE") f:close()
local pr = pull_request_ai { base = "beta" }
local vu_ctx = false
for _, m in ipairs(RECUS) do
  local sys = m[1].content
  if sys:find("## Résumé", 1, true) and sys:find("PR_SPECIFIQUE", 1, true)
     and sys:find("## Résumé", 1, true) < sys:find("PR_SPECIFIQUE", 1, true) then vu_ctx = true end
end
print("PRCTX=" .. tostring(vu_ctx))
print("PR=" .. pr.status .. "|" .. tostring(pr.data.url) .. "|" .. tostring(pr.data.title) .. "|" .. tostring(pr.data.created))
REPONSES = { "Verdict : À CORRIGER\n- CSRF retiré" }
local revue = agent { "Revue", mode = "lecture" }
local c1 = comment_pr { revue, title = "## Revue de sécurité" }
print("COM1=" .. c1.status .. "|" .. tostring(c1.data.pr) .. "|" .. tostring(c1.data.url))
local env = require("env")
local get = env.get
env.get = function(k) if k == "LUAWORK_NOM" then return "Robot" elseif k == "LUAWORK_ICONE" then return "https://ex.invalid/i.png" end return get(k) end
local c2 = comment_pr { "Texte libre", pr = 263, by = "essai" }
env.get = get
print("COM2=" .. c2.status .. "|" .. tostring(c2.data.pr))
REPONSES = { "## Titre 2\n\nCorps 2" }
end_workflow()
]==])
  local env = { AI_BASE_URL = "http://inutile.invalid", AI_MODEL = "m", GH = dossier .. "/faux_gh2" }
  local sortie, code = lancer("workflows/t_chaine.lua", { env = env })
  verifie(code == 0, "code de sortie " .. tostring(code) .. "\n" .. sortie)
  local function vu(nom, attendu)
    local ligne = sortie:match("\n" .. nom .. "=([^\n]*)") or sortie:match("^" .. nom .. "=([^\n]*)")
    verifie(ligne and ligne:find(attendu, 1, true), nom .. " : " .. tostring(ligne) .. "\n" .. sortie)
  end
  vu("OBS", "ERREUR_DU_LOG")
  vu("SYS", "/donnees/logs")
  vu("COMMITS", "3|d.txt")
  vu("PR", "ok|https://github.com/o/r/pull/43|Titre de la PR|true")
  vu("COM1", "ok|https://github.com/o/r/pull/43|https://github.com/o/r/pull/https://github.com/o/r/pull/43#issuecomment-99")
  vu("COM2", "ok|263")
  local W = dossier .. "/cache/t_chaine"
  verifie(lire(W .. "/a.txt") == "2\n", "workdir : clone absent ou non modifié")
  local G2 = "git -C " .. q(d .. "/distant.git") .. " "
  local commits = {}
  for sha in systeme.executer(G2 .. "log --reverse --format=%H beta..agent/fix"):gmatch("%x+") do
    local fichiers = systeme.executer(G2 .. "show --name-only --format= " .. sha):gsub("%s+", " "):match("^%s*(.-)%s*$")
    commits[#commits + 1] = { message = systeme.executer(G2 .. "show -s " .. q("--format=%an|%B") .. " " .. sha), fichiers = fichiers }
  end
  verifie(#commits == 3, "3 commits attendus : " .. #commits)
  verifie(commits[1].message:find("^luaWork|fix: corrige a\n\nLe corps%.") and commits[1].fichiers == "a.txt"
    and not commits[1].message:find("Co-Authored", 1, true), "commit de a : " .. commits[1].message .. commits[1].fichiers)
  verifie(commits[2].message:find("^luaWork|fix: corrige b et c\n") and commits[2].fichiers == "b.txt c.txt",
    "b et c dans un même commit : " .. commits[2].message .. commits[2].fichiers)
  verifie(commits[3].message:find("chore: le reste", 1, true) and commits[3].fichiers == "d.txt",
    "fichier non cité à part : " .. commits[3].message .. commits[3].fichiers)
  verifie((lire(dossier .. "/workflows/context/_commit.md") or ""):find("Conventional Commits", 1, true)
    and (lire(dossier .. "/workflows/context/_pr.md") or ""):find("## Résumé", 1, true)
    and not lire(dossier .. "/workflows/context/t_chaine.commit.md"), "contextes communs par défaut absents")
  vu("PRCTX", "true")
  local journal = lire(dossier .. "/gh2_appels.txt") or ""
  verifie(journal:find("[pr][list][--head][agent/fix][--base][beta]", 1, true)
    and journal:find("[pr][create][--title][Titre de la PR][--body-file]", 1, true)
    and journal:find("[--base][beta][--head][agent/fix][--draft]", 1, true)
    and journal:find("CORPS=🤖 **luaWork** · `t_chaine`\n\n## Résumé\nTrois corrections.", 1, true)
    and journal:find("[pr][comment][https://github.com/o/r/pull/43][--body-file]", 1, true)
    and journal:find("CORPS=🤖 **luaWork** · `t_chaine`\n\n## Revue de sécurité\n\nVerdict : À CORRIGER\n- CSRF retiré\n", 1, true)
    and journal:find("[pr][comment][263][--body-file]", 1, true) and journal:find("CORPS=<img src=\"https://ex.invalid/i.png\" width=\"20\" height=\"20\" alt=\"\" align=\"absmiddle\"> **Robot** · `t_chaine` · essai\n\nTexte libre\n", 1, true),
    "appels de gh : " .. journal)

  -- PR déjà ouverte : titre et description réécrits (gh pr edit), pas de nouvelle PR
  ecrire(dossier .. "/gh2_existe", "")
  ecrire(dossier .. "/workflows/t_chaine.lua", script [==[
start_workflow "t_chaine"
workdir { clone = DISTANT }
new_branch { "agent/fix", from = "beta" }
REPONSES = { "Titre mis à jour\n\nNouvelle description." }
local pr = pull_request_ai { base = "beta", about = "BUT_ISSUE", footer = "Issue #42" }
print("PR_EDIT=" .. tostring(pr.data.url) .. "|" .. tostring(pr.data.created))
print("ABOUT=" .. tostring(RECUS[#RECUS][2].content:find("But de la branche :\nBUT_ISSUE", 1, true) ~= nil))
local ci = comment_issue { "Réponse", issue = 42, by = "réponse à alice" }
print("ISSUE=" .. ci.status .. "|" .. tostring(ci.data.issue) .. "|" .. tostring(ci.data.url))
comment_issue { "Autre", issue = 5, repo = "o/r" }
comment_issue "sans numéro"
]==])
  sortie, code = lancer("workflows/t_chaine.lua", { env = env })
  verifie(code == 1 and sortie:find("PR_EDIT=https://github.com/o/r/pull/7|false", 1, true)
    and sortie:find("ABOUT=true", 1, true)
    and sortie:find("ISSUE=ok|42|https://github.com/o/r/issues/42#issuecomment-98", 1, true)
    and sortie:find("issue inconnue : issue = numéro ou adresse", 1, true), "PR existante, comment_issue : " .. sortie)
  journal = lire(dossier .. "/gh2_appels.txt") or ""
  verifie(journal:find("[issue][comment][42][--body-file]", 1, true)
    and journal:find("CORPS=🤖 **luaWork** · `t_chaine` · réponse à alice\n\nRéponse\n\n<!-- luawork -->", 1, true)
    and journal:find("%[issue%]%[comment%]%[5%]%[%-%-body%-file%]%[[^%]]*%]%[%-%-repo%]%[o/r%]"), "comment_issue : " .. journal)
  verifie(journal:find("[pr][edit][7][--title][Titre mis à jour][--body-file]", 1, true)
    and journal:find("CORPS=🤖 **luaWork** · `t_chaine`\n\nNouvelle description.\n\nIssue #42", 1, true) and select(2, journal:gsub("%[pr%]%[create%]", "")) == 1,
    "PR existante : " .. journal)
  os.remove(dossier .. "/gh2_existe")

  -- 2e exécution : la branche est reprise depuis origin, l'agent ne change rien → fin réussie après commit_ai
  ecrire(dossier .. "/workflows/t_chaine.lua", script [==[
start_workflow "t_chaine"
workdir { clone = DISTANT }
local b = new_branch { "agent/fix", from = "beta" }
print("CREEE=" .. tostring(b.data.created))
REPONSES = { bash("cat a.txt"), '{"summary": "déjà corrigé", "changes": []}' }
local r = agent { "Corrige", mode = "ecriture" }
commit_ai(r)
print("APRES_COMMIT")
]==])
  sortie, code = lancer("workflows/t_chaine.lua", { env = env })
  verifie(code == 0 and sortie:find("CREEE=false", 1, true) and sortie:find("rien à valider : fin du workflow", 1, true)
    and not sortie:find("APRES_COMMIT", 1, true) and sortie:find("=== Terminé", 1, true), "rien à valider : " .. sortie)

  -- comment_pr sans pull_request_ai : la PR ouverte de la branche (gh pr view) ; commentaire vide refusé
  ecrire(dossier .. "/workflows/t_chaine.lua", script [==[
start_workflow "t_chaine"
workdir { clone = DISTANT }
new_branch { "agent/fix", from = "beta" }
local c = comment_pr "Bonjour"
print("COM3=" .. tostring(c.data.pr))
comment_pr "  "
]==])
  sortie, code = lancer("workflows/t_chaine.lua", { env = env })
  journal = lire(dossier .. "/gh2_appels.txt") or ""
  verifie(code == 1 and sortie:find("COM3=https://github.com/o/r/pull/7", 1, true)
    and sortie:find("commentaire vide", 1, true) and journal:find("[pr][view][agent/fix][--json][url]", 1, true),
    "comment_pr sans PR connue : " .. sortie)

  -- fichier sensible : rien n'est validé ; puis new_branch remet le clone au propre
  ecrire(dossier .. "/workflows/t_chaine.lua", script [==[
start_workflow "t_chaine"
workdir { clone = DISTANT }
new_branch { "agent/fix", from = "beta" }
set_data "SECRET=1"
save ".env.prod"
commit_ai()
]==])
  sortie, code = lancer("workflows/t_chaine.lua", { env = env })
  verifie(code == 1 and sortie:find("fichier sensible modifié, jamais validé : .env.prod", 1, true), "sensible : " .. sortie)
  ecrire(dossier .. "/workflows/t_chaine.lua", script [==[
start_workflow "t_chaine"
workdir { clone = DISTANT }
new_branch { "agent/fix", from = "beta" }
print("PROPRE=" .. tostring(read_text(".env.prod")))
]==])
  sortie = lancer("workflows/t_chaine.lua", { env = env })
  verifie(sortie:find("PROPRE=nil", 1, true), "clone non remis au propre : " .. sortie)

  -- refus : clone d'un autre dépôt dans le même dossier ; new_branch sans clone ; push d'une branche non permise
  ecrire(dossier .. "/workflows/t_chaine.lua", script 'start_workflow "t_chaine"\nworkdir { clone = "/ailleurs.git" }\n')
  sortie, code = lancer("workflows/t_chaine.lua", { env = env })
  verifie(code == 1 and sortie:find("est un clone de", 1, true), "autre dépôt : " .. sortie)
  ecrire(dossier .. "/workflows/t_sans_clone.lua", IA_STUB .. 'start_workflow "t_sans_clone"\nworkdir(launch_path("ch/graine"))\n'
    .. 'new_branch { "agent/x", from = "beta" }\n')
  sortie, code = lancer("workflows/t_sans_clone.lua", { env = env })
  verifie(code == 1 and sortie:find("new_branch demande un workdir cloné", 1, true), "sans clone : " .. sortie)
  verifie(lire(d .. "/graine/a.txt") == "a\n", "dépôt non cloné modifié")
  ecrire(dossier .. "/workflows/t_sans_clone.lua", IA_STUB .. 'start_workflow "t_sans_clone"\nworkdir(launch_path("ch/graine"))\npush()\n')
  sortie, code = lancer("workflows/t_sans_clone.lua", { env = env })
  verifie(code == 1 and sortie:find("branche beta refusée", 1, true), "push de beta : " .. sortie)
  ecrire(dossier .. "/workflows/t_mal_place.lua", 'require "luaWork"\nworkdir "x"\n')
  sortie, code = lancer("workflows/t_mal_place.lua")
  verifie(code ~= 0 and sortie:find("workdir doit être appelé après start_workflow", 1, true), "workdir mal placé : " .. sortie)
end)

test("commit_ai : un fichier renommé (git mv ou non) validé sous ses deux noms dans un même commit ; new_branch garde les "
  .. "commits non poussés (sauvegarde/…) ; pull_request_ai sans adresse : redemandée à gh, sinon échec (jamais url = nil)",
  function()
  if systeme.windows or not select(2, systeme.executer("git --version")) then return end
  local d = dossier .. "/rn"
  systeme.creer_dossier(d)
  local G = "git -c user.name=t -c user.email=t@t.invalid "
  verifie(select(2, systeme.executer("cd " .. q(d) .. " && git init -q --bare distant.git && git init -q -b beta graine"
    .. " && cd graine && echo a > a.txt && echo b > b.txt && echo c > c.txt && " .. G .. "add -A && " .. G
    .. "commit -q -m init && git remote add origin ../distant.git && git push -q origin beta")), "dépôt de départ")
  -- faux gh : pr create n'affiche rien ; pr list donne l'adresse seulement après la création (sauf gh3_muet)
  ecrire(dossier .. "/faux_gh3", [==[#!/bin/sh
ici="$(dirname "$0")"
case "$1 $2" in
  "pr list") if [ -f "$ici/gh3_cree" ] && [ ! -f "$ici/gh3_muet" ]; then echo '[{"number":9,"url":"https://github.com/o/r/pull/9"}]'; else echo '[]'; fi;;
  "pr create") : > "$ici/gh3_cree";;
esac
]==])
  systeme.executer("chmod +x " .. q(dossier .. "/faux_gh3"))
  ecrire(dossier .. "/workflows/t_renomme.lua", IA_STUB .. "local DISTANT = " .. ("%q"):format(d .. "/distant.git") .. [==[

start_workflow "t_renomme"
workdir { clone = DISTANT }
new_branch { "agent/rn", from = "beta" }
local w = require("travail").dossier
os.rename(w .. "/a.txt", w .. "/z.txt")                                  -- renommage sans git mv
os.execute("cd '" .. w .. "' && git mv b.txt y.txt")                   -- renommage avec git mv
local f = io.open(w .. "/c.txt", "ab") f:write("c2\n") f:close()
REPONSES = { "refactor: renomme a en z", "refactor: renomme b en y", "fix: c" }
local c = commit_ai { changes = { { title = "Renomme a", files = { "z.txt" } }, { title = "Renomme b", files = { "b.txt" } },
                                  { title = "c", files = { "c.txt" } } } }
print("COMMITS=" .. #c.data.commits .. "|" .. table.concat(c.data.unlisted, ","))
for _, x in ipairs(c.data.commits) do print("FICHIERS=" .. table.concat(x.files, ",")) end
local b = new_branch { "agent/rn", from = "beta" }
print("SAUVE=" .. tostring(b.data.saved))
local b2 = new_branch { "agent/rn", from = "beta" }
print("SAUVE2=" .. tostring(b2.data.saved))
os.execute("cd '" .. w .. "' && git -c user.name=t -c user.email=t@t.invalid commit -q --allow-empty -m vide")
push()
REPONSES = { "## Titre\n\nCorps" }
local pr = pull_request_ai { base = "beta" }
print("PR=" .. pr.status .. "|" .. tostring(pr.data and pr.data.url) .. "|" .. tostring(pr.errorMessage))
]==])
  local env = { AI_BASE_URL = "http://inutile.invalid", AI_MODEL = "m", GH = dossier .. "/faux_gh3" }
  local sortie, code = lancer("workflows/t_renomme.lua", { env = env })
  verifie(sortie:find("COMMITS=3|\n", 1, true) and sortie:find("FICHIERS=z.txt,a.txt\n", 1, true)
    and sortie:find("FICHIERS=b.txt,y.txt\n", 1, true) and sortie:find("FICHIERS=c.txt\n", 1, true),
    "renommages validés sous leurs deux noms :\n" .. sortie)
  local W = dossier .. "/cache/t_renomme"
  local sauve = sortie:match("SAUVE=(sauvegarde/agent/rn%-%d+%-%d+)\n")
  verifie(sauve and sortie:find("3 commit(s) non poussé(s) sur agent/rn", 1, true) and sortie:find("SAUVE2=nil", 1, true),
    "commits non poussés gardés une fois :\n" .. sortie)
  local etats = sauve and systeme.executer("git -C " .. q(W) .. " log --format= --name-status origin/beta.." .. q(sauve)) or ""
  verifie(etats:find("R100\ta.txt\tz.txt", 1, true) and etats:find("R100\tb.txt\ty.txt", 1, true)
    and not etats:find("\nD\t", 1, true), "git voit des renommages (pas de suppression à part) :\n" .. etats)
  verifie(code == 0 and sortie:find("PR=ok|https://github.com/o/r/pull/9|nil", 1, true),
    "adresse redemandée à gh après pr create muet :\n" .. sortie)
  -- gh ne donne jamais l'adresse : échec clair, pas url = nil
  os.remove(dossier .. "/gh3_cree")
  ecrire(dossier .. "/gh3_muet", "")
  ecrire(dossier .. "/workflows/t_renomme2.lua", IA_STUB .. "local DISTANT = " .. ("%q"):format(d .. "/distant.git") .. [==[

start_workflow "t_renomme2"
workdir { clone = DISTANT }
new_branch { "agent/rn2", from = "beta" }
os.execute("cd '" .. require("travail").dossier .. "' && git -c user.name=t -c user.email=t@t.invalid commit -q --allow-empty -m vide")
push()
REPONSES = { "## Titre\n\nCorps" }
pull_request_ai { base = "beta" }
]==])
  sortie, code = lancer("workflows/t_renomme2.lua", { env = env })
  verifie(code == 1 and sortie:find("PR ouverte (agent/rn2 → beta), mais gh ne donne pas son adresse", 1, true),
    "adresse introuvable :\n" .. sortie)
end)

test("read_text et hash : fonctions standard, sans étape ni suivi", function()
  ecrire(dossier .. "/rt.txt", "ligne\r\n")
  ecrire(dossier .. "/t_std.lua", 'require "luaWork"\nlocal t = read_text("rt.txt")\nprint("RT=" .. #t .. (t:find("\\r") and "CR" or "") .. "|" .. tostring(read_text("absent.txt")))\n'
    .. 'print("H=" .. hash("abc") .. "|" .. hash("abc") .. "|" .. hash("abd") .. "|" .. hash(""))\n')
  local sortie = lancer("t_std.lua")
  verifie(sortie:find("RT=7CR|nil", 1, true), "read_text : " .. sortie)
  local a, b, c, vide = sortie:match("H=(%x+)|(%x+)|(%x+)|(%x+)")
  verifie(a and #a == 16 and a == b and a ~= c and vide == "cbf29ce484222325", "hash : " .. sortie)
  verifie(not sortie:find("▶", 1, true), "une fonction standard ne doit pas être une étape : " .. sortie)
end)

test("config_curl : une option par ligne, valeurs entre guillemets et échappées", function()
  local texte = systeme.config_curl({ user = 'moi:ab cd"e\\f', mail_rcpt = { "a@x.fr", "b@y.fr" },
    ssl_reqd = true, max_time = 120, header = "X: a\tb\nc", absent = false })
  verifie(texte == 'header = "X: a\\tb\\nc"\nmail-rcpt = "a@x.fr"\nmail-rcpt = "b@y.fr"\nmax-time = "120"\n'
    .. 'ssl-reqd\nuser = "moi:ab cd\\"e\\\\f"\n', texte)
end)

test("systeme.curl : la commande ne contient qu'un chemin, fichiers temporaires effacés (critère 29)", function()
  local executer, commande, config = systeme.executer, nil, nil
  systeme.executer = function(cmd)
    commande = cmd
    config = "\n" .. (lire(cmd:match("^curl %-q %-K ['\"](.-)['\"]$") or "") or "")   -- chaque ligne suit un \n
    return "réponse", true
  end
  local bon, sortie, reussi = pcall(systeme.curl, { url = "smtps://smtp.exemple.fr:465", user = "moi:secret 123",
    upload_file = systeme.contenu("corps du mail") })
  systeme.executer = executer
  verifie(bon and sortie == "réponse" and reussi == true, "résultat de systeme.curl : " .. tostring(sortie))
  verifie(not commande:find("secret", 1, true) and not commande:find("smtp", 1, true), "commande : " .. commande)
  verifie(config and config:find('\nuser = "moi:secret 123"\n', 1, true), "configuration : " .. tostring(config))
  verifie(config:find("\nsilent\n", 1, true) and config:find("\nshow-error\n", 1, true), "silent / show-error absents")
  local corps = config:match('\nupload%-file = "(.-)"\n'):gsub("\\\\", "\\")
  verifie(not lire(corps) and not lire(commande:match("%-K ['\"](.-)['\"]$")), "fichiers temporaires non effacés")
end)

test("systeme.argument : guillemets du shell (Linux) et de cmd.exe (Windows)", function()
  local windows = systeme.windows
  systeme.windows = false
  local posix = systeme.argument("l'été 2026")
  systeme.windows = true
  local win, refus = systeme.argument([[C:\Users\Jean Dupont\x.tmp]]), pcall(systeme.argument, "100%")
  systeme.windows = windows
  verifie(posix == [['l'\''été 2026']], posix)
  verifie(win == [["C:\Users\Jean Dupont\x.tmp"]], win)
  verifie(not refus, "% doit être refusé sous Windows")
end)

test("systeme sous Windows (simulé) : commandes cmd.exe, chemin court 8.3, page de codes rétablie", function()
  local TEMP = [[C:\Users\Jérôme\AppData\Local\Temp]]
  local commandes, fichiers, reponses = {}, {}, {
    ["chcp <nul 2>&1"] = "Page de codes active : 850\r\n",
    ['for %I in ("' .. TEMP .. '") do @echo %~sI 2>&1'] = [[C:\Users\JRME~1\AppData\Local\Temp]] .. "\r\n",
    [ [[dir /b /a "C:\projet\executions" 2>nul]] ] = "b.json\r\na.json\r\n",
  }
  local function poignee(texte)
    return { read = function() return texte end, lines = function() return texte:gmatch("[^\r\n]+") end,
             close = function() return true, "exit", 0 end }
  end
  local env = setmetatable({
    package = { config = "\\\n;\n?\n!\n-\n" },              -- package.config de Lua sous Windows
    io = {
      popen = function(cmd)
        commandes[#commandes + 1] = cmd
        local config = cmd:match('^curl %-q %-K "(.-)"')
        if config then reponses[cmd] = fichiers[config] end  -- « curl » répond par sa configuration
        return poignee(reponses[cmd] or "")
      end,
      open = function(chemin, mode)                           -- fichiers en mémoire
        if mode:find("r") then return fichiers[chemin] and poignee(fichiers[chemin]) end
        return { write = function(_, texte) fichiers[chemin] = texte end, close = function() end }
      end,
    },
    os = {
      execute = function(cmd) commandes[#commandes + 1] = cmd return true, "exit", 0 end,
      getenv = function(nom) return nom == "TEMP" and TEMP or nil end,
      remove = function(chemin) fichiers[chemin] = nil return true end,
    },
  }, { __index = _G })
  local w = assert(loadfile(biblio .. "/systeme.lua", "t", env))()
  verifie(w.windows, "mode Windows non détecté")
  w.console_utf8()
  w.creer_dossier("executions/2026")
  local noms = w.lister("C:/projet/executions")
  w.executer('"lua54" x.lua')
  local config = w.curl { url = "https://exemple.fr", data_binary = w.contenu("{}") }
  local attendues = {
    "chcp <nul 2>&1",
    "chcp 65001 <nul >nul 2>&1",
    [[if not exist "executions\2026" mkdir "executions\2026"]],
    [[dir /b /a "C:\projet\executions" 2>nul]],
    [[""lua54" x.lua 2>&1"]],                                  -- cmd /c ôte la paire de guillemets ajoutée
    'for %I in ("' .. TEMP .. '") do @echo %~sI 2>&1',
  }
  for n, attendue in ipairs(attendues) do verifie(commandes[n] == attendue, "commande " .. n .. " : " .. tostring(commandes[n])) end
  verifie(commandes[7]:find([[^curl %-q %-K "C:\Users\JRME~1\AppData\Local\Temp\lua_work_%x+%.tmp" 2>&1$]]), commandes[7])
  verifie(config:find([[data-binary = "@C:\\Users\\JRME~1\\AppData\\Local\\Temp\\lua_work_]], 1, true), config)
  verifie(noms[1] == "a.json" and noms[2] == "b.json" and #noms == 2, "lister : " .. table.concat(noms, ","))
  verifie(next(fichiers) == nil, "fichiers temporaires non effacés")
  w, env = nil, nil                                           -- fin du module : page de codes d'origine remise
  collectgarbage()
  collectgarbage()
  verifie(commandes[#commandes] == "chcp 850 <nul >nul 2>&1", "dernière commande : " .. tostring(commandes[#commandes]))
end)

-- Emails de test, avec des fins de ligne CRLF comme sur un serveur IMAP
local function crlf(t) return (t:gsub("\n", "\r\n")) end
local EMAIL_AVANT = crlf([[
Received: from mx.exemple.fr
 by imap.exemple.fr with LMTP id x;
 Thu, 17 Dec 2026 23:00:00 +0000
From: Tard <t@exemple.fr>
Subject: Avant la date

ne doit pas sortir
]])
local EMAIL_RICHE = crlf([[
Received: from mail.exemple.fr by imap.exemple.fr; Fri, 18 Dec 2026 10:30:00 +0100 (CET)
From: =?ISO-8859-1?Q?Ren=E9e_Dupr=E9?= <renee@exemple.fr>
To: moi@exemple.fr
Cc: equipe@exemple.fr
Subject: =?ISO-8859-1?Q?Compte_rendu_de_la_r=E9union?=
 =?UTF-8?B?IOKAkyDDqXTDqQ==?=
MIME-Version: 1.0
Content-Type: multipart/mixed; boundary="ext"

Préambule ignoré
--ext
Content-Type: multipart/alternative; boundary=alt

--alt
Content-Type: text/plain; charset=ISO-8859-1
Content-Transfer-Encoding: quoted-printable

Bonjour,=0AVoici le compte rendu de la r=E9union d'=E9t=E9.=
 Action : Ren=E9e envoie le planning.
--alt
Content-Type: text/html; charset=utf-8

<p>version HTML ignorée</p>
--alt--
--ext
Content-Type: application/pdf; name="cr.pdf"
Content-Disposition: attachment;
 filename*=UTF-8''compte%20rendu%20%C3%A9t%C3%A9.pdf
Content-Transfer-Encoding: base64

JVBERi0xLjQK
--ext
Content-Type: image/png; name="logo.png"
Content-Disposition: inline

iVBORw0KGgo=
--ext--
]])
local EMAIL_HTML = crlf([[
Received: from mx by imap; Sat, 19 Dec 2026 07:00:00 +0000
From: Newsletter <news@exemple.fr>
To: moi@exemple.fr
Subject: Lettre HTML
MIME-Version: 1.0
Content-Type: text/html; charset=utf-8
Content-Transfer-Encoding: base64

PGh0bWw+PGhlYWQ+PHN0eWxlPnB7Y29sb3I6cmVkfTwvc3R5bGU+PHNjcmlwdD5hbGVydCgxKTwv
c2NyaXB0PjwvaGVhZD48Ym9keT48cD5Cb25qb3VyJm5ic3A7bCZyc3F1bzsmZWFjdXRlO3F1aXBl
LDwvcD48dWw+PGxpPlBvaW50Jm5ic3A7MSAmYW1wOyAyPC9saT48bGk+Q2FmJiMyMzM7ICYjeDI2
MTU7PC9saT48L3VsPjxwPk1lcmNpPC9wPjwvYm9keT48L2h0bWw+
]])

test("mime : en-têtes RFC 2047, quoted-printable latin-1, pièce jointe RFC 2231, image intégrée ignorée", function()
  local mime = require("mime")
  local m = mime.lire(EMAIL_RICHE)
  verifie(m.from == "Renée Dupré <renee@exemple.fr>", "from : " .. tostring(m.from))
  verifie(m.subject == "Compte rendu de la réunion – été", "subject : " .. tostring(m.subject))
  verifie(m.cc == "equipe@exemple.fr" and m.to == "moi@exemple.fr", "to / cc")
  verifie(m.text == "Bonjour,\nVoici le compte rendu de la réunion d'été. Action : Renée envoie le planning.",
    ("text : %q"):format(m.text))
  verifie(#m.attachments == 1 and m.attachments[1] == "compte rendu été.pdf",
    "attachments : " .. table.concat(m.attachments, ","))
  verifie(m.arrival == 1797586200, "arrival : " .. tostring(m.arrival))   -- 2026-12-18T09:30:00Z
end)

test("mime : HTML seul en base64 → texte ; UTF-8 invalide et ISO-8859-15 convertis ; email tronqué lisible", function()
  local mime = require("mime")
  local m = mime.lire(EMAIL_HTML)
  verifie(m.text == "Bonjour l’équipe,\n\n- Point 1 & 2\n- Café ☕\n\nMerci", ("text : %q"):format(m.text))
  verifie(mime.utf8("caf\xE9 \x80", "utf-8") == "café €", "UTF-8 invalide non converti")
  verifie(mime.utf8("\xA4", "iso-8859-15") == "€" and mime.utf8("\xA4", "iso-8859-1") == "¤", "ISO-8859-15 / -1")
  local tronque = EMAIL_RICHE:sub(1, EMAIL_RICHE:find("JVBERi", 1, true) + 3)   -- coupé dans une pièce jointe
  local t = mime.lire(tronque)
  verifie(t.text:find("Renée envoie le planning", 1, true) and t.attachments[1] == "compte rendu été.pdf", "email tronqué")
  verifie(mime.date("18 Dec 26 09:30 GMT") == 1797586200 and mime.date("18-Dec-2026 10:30:00 +0100") == 1797586200
    and mime.date("Thu, 1 Jan 1970 00:00:00 +0000") == 0 and mime.date("n'importe quoi") == nil, "mime.date")
end)

test("read_emails (IMAP simulé) : un jour de marge puis tri à la seconde, non lus remis non lus, max, unread ; avec uids, "
  .. "tous les emails demandés", function()
  ecrire(dossier .. "/email_102.eml", EMAIL_AVANT)
  ecrire(dossier .. "/email_103.eml", EMAIL_RICHE)
  ecrire(dossier .. "/email_104.eml", EMAIL_HTML)
  -- curl simulé : 102 (avant la date, non lu), 103 (non lu), 104 (lu)
  ecrire(dossier .. "/t_imap.lua", [[
require "luaWork"
local systeme = require("systeme")
local requetes = {}
systeme.curl = function(commun, transferts)
  requetes[#requetes + 1] = "CONNEXION " .. commun.user .. " " .. tostring(commun.ssl_reqd) .. " " .. tostring(commun.cacert)
  if ERREUR then                                   -- connexion refusée : chaque transfert affiche l'erreur
    for _, t in ipairs(transferts) do t.output.contenu = "" end
    return ERREUR, false
  end
  for _, t in ipairs(transferts) do
    if type(t.url) == "table" then
      for i, u in ipairs(t.url) do
        requetes[#requetes + 1] = u
        local f = io.open("email_" .. u:match(";UID=(%d+)") .. ".eml", "rb") or io.open("email_103.eml", "rb")
        t.output[i].contenu = f and f:read("a") or ""
        if f then f:close() end
      end
    else
      requetes[#requetes + 1] = t.request .. " @ " .. t.url
      if t.request:find("^UID SEARCH UNSEEN UID") then t.output.contenu = "* SEARCH\r\n"
      elseif t.request:find("^UID SEARCH UID") then          -- read_emails { uids } : 1 à 150 existent
        local l = {}
        for i = 1, 150 do l[i] = i end
        t.output.contenu = "* SEARCH " .. table.concat(l, " ") .. "\r\n"
      elseif t.request:find("^UID SEARCH UNSEEN") then t.output.contenu = "* SEARCH 102 103\r\n"
      elseif t.request:find("^UID SEARCH") then t.output.contenu = "* 4 EXISTS\r\n* SEARCH 102 103 104\r\n" end
    end
  end
  return "", true
end
local function montrer(nom, r)
  for _, q in ipairs(requetes) do print(nom .. " REQ " .. q) end
  requetes = {}
  print(nom .. " STATUT " .. r.status .. " " .. tostring(r.errorMessage):gsub("\n", "\\n"))
  for _, e in ipairs(r.status == "ok" and r.data or {}) do
    print(("%s EMAIL %d | %s | unread=%s | %s | %s"):format(nom, e.uid, e.subject, tostring(e.unread),
      table.concat(e.attachments or {}, ","), e.date:match("^%d%d%d%d%-%d%d%-%d%d %d%d:%d%d$") and "date ok" or e.date))
  end
end
montrer("A", read_emails "2026-12-18T09:00:00Z")
montrer("B", read_emails { since = "2026-12-18T09:00:00Z", max = 1 })
montrer("C", read_emails { since = "2026-12-18T09:00:00Z", unread = true, mailbox = "[Gmail]/Tous les messages" })
local demandes = {}
for i = 1, 150 do demandes[i] = i end
local tous = read_emails { uids = demandes }
print("F NOMBRE " .. tostring(tous.status == "ok" and #tous.data))
requetes = {}
print("G NOMBRE " .. tostring(#read_emails({ uids = demandes, max = 20 }).data))
requetes = {}
ERREUR = "curl: (67) Login denied\ncurl: (67) Login denied\n"
montrer("D", read_emails(7))
ERREUR = ("curl: (60) SSL certificate OpenSSL verify result: self-signed certificate (18)\n"
  .. "More details here: https://curl.se/docs/sslcerts.html\n\n"):rep(2)
montrer("E", read_emails(7))
]])
  local sortie = lancer("t_imap.lua", { env = { IMAP_SERVEUR = "imap.exemple.fr", IMAP_USER = "moi@exemple.fr",
                                                IMAP_MDP = "mdp factice", IMAP_CERTIFICAT = "bridge.pem" } })
  local function lignes(prefixe)
    local l = {}
    for ligne in sortie:gmatch("[^\n]+") do
      if ligne:sub(1, #prefixe) == prefixe then l[#l + 1] = ligne:sub(#prefixe + 1) end
    end
    return table.concat(l, "\n")
  end
  local U = "imaps://imap.exemple.fr:993/INBOX"
  local attendu_a = table.concat({
    "CONNEXION moi@exemple.fr:mdp factice true bridge.pem",
    "UID SEARCH SINCE 17-Dec-2026 @ " .. U, "UID SEARCH UNSEEN SINCE 17-Dec-2026 @ " .. U,
    "CONNEXION moi@exemple.fr:mdp factice true bridge.pem",
    U .. "/;UID=102/;PARTIAL=0.262144", U .. "/;UID=103/;PARTIAL=0.262144", U .. "/;UID=104/;PARTIAL=0.262144",
    "UID STORE 102:103 -FLAGS.SILENT (\\Seen) @ " .. U }, "\n")
  verifie(lignes("A REQ ") == attendu_a, "requêtes A :\n" .. lignes("A REQ "))
  verifie(lignes("A EMAIL ") == "103 | Compte rendu de la réunion – été | unread=true | compte rendu été.pdf | date ok\n"
    .. "104 | Lettre HTML | unread=false |  | date ok", "emails A :\n" .. lignes("A EMAIL ") .. "\n" .. sortie)
  verifie(not lignes("B REQ "):find("STORE", 1, true) and lignes("B EMAIL "):match("^104 ") and not lignes("B EMAIL "):find("\n"),
    "max = 1 : seul le plus récent (104), sans STORE :\n" .. lignes("B REQ ") .. "\n" .. lignes("B EMAIL "))
  verifie(sortie:find("⚠ plus de 1 emails", 1, true), "avertissement max absent")
  verifie(lignes("C REQ "):find("imaps://imap.exemple.fr:993/%5BGmail%5D/Tous%20les%20messages/;UID=103", 1, true)
    and not lignes("C REQ "):find("UID=104", 1, true) and lignes("C EMAIL "):match("^103 [^\n]*$"),
    "unread / mailbox :\n" .. lignes("C REQ ") .. "\n" .. lignes("C EMAIL "))
  verifie(lignes("F NOMBRE ") == "150" and lignes("G NOMBRE ") == "20",
    "uids : tous les emails demandés (pas de limite à 100), sauf max donné : " .. lignes("F NOMBRE ") .. " / " .. lignes("G NOMBRE "))
  verifie(lignes("D STATUT ") == "error IMAP : curl: (67) Login denied", "erreur répétée par curl : " .. lignes("D STATUT "))
  local e = lignes("E STATUT ")
  verifie(select(2, e:gsub("%(60%)", "")) == 1 and e:find("voir IMAP_CERTIFICAT", 1, true), "certificat refusé : " .. e)
end)

test("send_email : certificat d'un serveur auto-signé (SMTP_CERTIFICAT) transmis à curl, refus expliqué", function()
  ecrire(dossier .. "/t_smtp.lua", [[
require "luaWork"
local systeme = require("systeme")
local options
systeme.curl = function(o) options = o; return REPONSE or "", REPONSE == nil end
set_data "Bonjour"
local r = send_email "a@x.fr"
print("URL " .. options.url .. " | " .. tostring(options.cacert) .. " | " .. r.status)
REPONSE = "curl: (60) SSL certificate OpenSSL verify result: self-signed certificate (18)\n"
print("ERREUR " .. send_email("a@x.fr").errorMessage:gsub("\n", " / "))
]])
  local sortie = lancer("t_smtp.lua", { env = { SMTP_SERVEUR = "127.0.0.1", SMTP_PORT = "1025",
    SMTP_USER = "moi@exemple.fr", SMTP_MDP = "mdp factice", SMTP_CERTIFICAT = "bridge.pem" } })
  verifie(sortie:find("URL smtp://127.0.0.1:1025 | bridge.pem | ok", 1, true), sortie)
  verifie(sortie:find("ERREUR échec de l'envoi : curl: (60) SSL certificate", 1, true)
    and sortie:find("voir SMTP_CERTIFICAT", 1, true), sortie)
end)

test("read_emails : configuration IMAP manquante nommée, since invalide refusé", function()
  ecrire(dossier .. "/t_imap_conf.lua", 'require "luaWork"\nprint("R1", read_emails(7).errorMessage)\n'
    .. 'print("R2", read_emails("hier").errorMessage)\n')
  local sortie = lancer("t_imap_conf.lua")
  verifie(sortie:find("R1\tIMAP_SERVEUR, IMAP_USER, IMAP_MDP manquant (fichier .env)", 1, true), sortie)
  verifie(sortie:find("R2\tsince invalide : hier", 1, true), sortie)
end)

test("last_run : nil au 1er lancement, puis début de la dernière exécution réussie ; ni un échec ni une reprise ne le dérèglent (critères 30, 40)", function()
  ecrire(dossier .. "/luaWork/outils/t_echoue.lua", 'return tool("t_echoue", function() '
    .. 'if io.open("echouer") then return fail("échec voulu") end return ok("") end)')
  workflow("t_last", 'print("LAST=" .. tostring(last_run))\nset_data "x"\nt_echoue()\nend_workflow()')
  local function last(sortie) return sortie:match("LAST=([^\n]*)") end
  local function fichier_last()   -- lastRun de t_last dans last_run.json (ancien format : la date seule)
    local e = json.decode(lire(dossier .. "/workflows/executions/last_run.json") or "{}").t_last
    return type(e) == "table" and e.lastRun or e
  end

  verifie(last(lancer("workflows/t_last.lua")) == "nil", "1er lancement : last_run doit valoir nil")
  local a = etat(derniere("t_last"))
  verifie(a.startedAt and a.lastRun == nil and fichier_last() == a.startedAt, "startedAt / last_run.json après A")
  verifie(type(json.decode(lire(dossier .. "/workflows/executions/last_run.json")).t_last) == "table",
    "last_run.json : une entrée (objet) par workflow")
  verifie(last(lancer("workflows/t_last.lua")) == a.startedAt, "2e lancement : last_run = début de A")

  -- Lancement en échec, à partir d'un last_run ancien (indépendant de l'horloge : tout tient dans la seconde)
  local ANCIEN = "2000-01-01T00:00:00Z"
  ecrire(dossier .. "/workflows/executions/last_run.json", '{"t_last": "' .. ANCIEN .. '"}')   -- ancien format (v0.16)
  ecrire(dossier .. "/echouer", "")
  local sortie, code = lancer("workflows/t_last.lua")
  local c_json = derniere("t_last")
  verifie(code == 1 and last(sortie) == ANCIEN, "lancement en échec : code " .. tostring(code))
  verifie(fichier_last() == ANCIEN, "un échec ne doit pas avancer last_run")

  -- Un autre lancement réussi plus récent, puis reprise de l'exécution en échec
  ecrire(dossier .. "/workflows/executions/last_run.json", '{"t_last": {"lastRun": "2099-01-01T00:00:00Z"}}')
  os.remove(dossier .. "/echouer")
  sortie, code = lancer("workflows/t_last.lua " .. c_json)
  verifie(code == 0 and last(sortie) == ANCIEN, "la reprise doit garder son last_run d'origine : " .. tostring(last(sortie)))
  verifie(fichier_last() == "2099-01-01T00:00:00Z", "last_run ne doit jamais reculer")
end)

test("systeme.curl : transferts enchaînés (next), options communes répétées, fichiers de sortie remplis", function()
  local executer, config = systeme.executer, nil
  systeme.executer = function(cmd)
    local chemin = cmd:match("^curl %-q %-K ['\"](.-)['\"]$")
    config = lire(chemin)
    for sortie in config:gmatch('\noutput = "(.-)"\n') do          -- « curl » écrit chaque fichier de sortie
      ecrire((sortie:gsub("\\\\", "\\")), "contenu de " .. (sortie:match("[^/\\]+$") or ""))
    end
    return "", true
  end
  local a, b = systeme.sortie(), systeme.sortie()
  local bon, err = pcall(systeme.curl, { user = "moi:secret" },
    { { url = "imap://x/INBOX", request = "UID SEARCH ALL", output = a }, { url = { "imap://x/1", "imap://x/2" }, output = { b, a } } })
  systeme.executer = executer
  verifie(bon, tostring(err))
  local groupes = {}
  for groupe in (config .. "next\n"):gmatch("(.-)next\n") do groupes[#groupes + 1] = groupe end
  verifie(#groupes == 2, "2 transferts attendus :\n" .. config)
  for _, g in ipairs(groupes) do
    verifie(g:find('user = "moi:secret"', 1, true) and g:find("globoff", 1, true), "options communes absentes :\n" .. g)
  end
  verifie(a.contenu:find("^contenu de ") and b.contenu:find("^contenu de ") and a.contenu ~= b.contenu, "sorties non remplies")
  verifie(select(2, config:gsub('output = "', "")) == 3, "le même repère doit désigner le même fichier")
end)

test("planning : fréquences comprises ou refusées ; prochaine exécution (minute, fin de mois, jour, heure, 1er lancement)", function()
  local function L(a, mo, j, h, mi, s) return os.time({ year = a, month = mo, day = j, hour = h, min = mi, sec = s or 0 }) end
  local function p(texte, dernier, maintenant) return planning.prochaine(assert(planning.lire(texte)), dernier, maintenant) end
  local r = planning.lire(" Monday  08:00 ")
  verifie(r and r.jour == 2 and r.heure == 8 and r.minute == 0 and not r.unite, "Monday 08:00")
  r = planning.lire("3 Months")
  verifie(r and r.n == 3 and r.unite == "month" and not r.heure, "3 months")
  verifie(planning.lire("7 day").n == 7 and planning.lire("week").n == 1 and planning.lire("mon").jour == 2
    and planning.lire("12:15").heure == 12 and planning.lire("1 day 12:15").unite == "day", "formes courtes")
  for _, faux in ipairs({ "", "every day", "0 day", "2 monday", "30 minutes", "1 hour", "25:00", "12:60", "lundi", "112:15" }) do
    local regle, erreur = planning.lire(faux)
    verifie(regle == nil and erreur:find("fréquence non comprise", 1, true), "devrait être refusé : " .. faux)
  end
  verifie(planning.lire(nil) == nil, "nil refusé")
  -- Intervalles : même heure, à la minute, N jours / semaines / mois plus tard
  verifie(p("1 day", L(2026, 12, 19, 8, 0, 30)) == L(2026, 12, 20, 8, 0), "1 day (secondes ignorées)")
  verifie(p("2 weeks", L(2026, 12, 19, 8, 0)) == L(2027, 1, 2, 8, 0), "2 weeks")
  verifie(p("1 month", L(2027, 1, 31, 10, 0)) == L(2027, 2, 28, 10, 0), "31 janvier + 1 mois")
  verifie(p("3 months", L(2026, 11, 30, 9, 0)) == L(2027, 2, 28, 9, 0), "3 months")
  verifie(p("1 day 12:15", L(2026, 12, 19, 7, 0)) == L(2026, 12, 20, 12, 15), "1 day 12:15")
  -- Heure fixe, jour de la semaine (le 21/12/2026 est un lundi)
  verifie(os.date("*t", L(2026, 12, 21, 12, 0)).wday == 2, "le 21/12/2026 doit être un lundi")
  verifie(p("12:15", L(2026, 12, 19, 9, 0)) == L(2026, 12, 19, 12, 15), "12:15 le jour même")
  verifie(p("12:15", L(2026, 12, 19, 12, 15)) == L(2026, 12, 20, 12, 15), "12:15 déjà fait : le lendemain")
  verifie(p("Monday", L(2026, 12, 19, 10, 0)) == L(2026, 12, 21, 0, 0), "Monday")
  verifie(p("Monday 08:00", L(2026, 12, 21, 8, 0, 5)) == L(2026, 12, 28, 8, 0), "Monday 08:00 déjà fait")
  verifie(p("Monday 08:00", L(2026, 12, 21, 7, 0)) == L(2026, 12, 21, 8, 0), "Monday 08:00 à venir")
  verifie(p("Monday", L(2026, 12, 14, 9, 0)) <= L(2026, 12, 22, 10, 0), "lundi manqué : dû le mardi (rattrapage)")
  -- Jamais lancé (un samedi à 9 h)
  local maintenant = L(2026, 12, 19, 9, 0)
  verifie(p("1 month", nil, maintenant) <= maintenant, "intervalle jamais lancé : tout de suite")
  verifie(p("12:15", nil, maintenant) == L(2026, 12, 19, 12, 15), "12:15 jamais lancé, à 9 h : à 12:15")
  verifie(p("08:00", nil, maintenant) == L(2026, 12, 19, 8, 0), "08:00 jamais lancé, à 9 h : tout de suite")
  verifie(p("Monday", nil, maintenant) == L(2026, 12, 21, 0, 0), "Monday jamais lancé, un samedi : lundi")
  verifie(p("Saturday", nil, maintenant) == L(2026, 12, 19, 0, 0), "Saturday jamais lancé, un samedi : tout de suite")
  verifie(p("1 day 12:15", nil, maintenant) == L(2026, 12, 19, 12, 15), "1 day 12:15 jamais lancé")
  verifie(planning.epoch("2026-12-18T09:30:00Z") == 1797586200 and planning.epoch("1970-01-01T00:00:00Z") == 0
    and planning.epoch(nil) == nil and planning.epoch("hier") == nil, "planning.epoch")
end)

-- Entrée d'un workflow dans executions/last_run.json
local function planif(nom) return (json.decode(lire(dossier .. "/workflows/executions/last_run.json") or "{}"))[nom] end
-- Recule dans le passé le dernier essai, l'échec et le last_run d'un workflow
local function vieillir(nom, secondes)
  local function recul(iso) return iso and os.date("!%Y-%m-%dT%H:%M:%SZ", planning.epoch(iso) - secondes) end
  local d = json.decode(lire(dossier .. "/workflows/executions/last_run.json") or "{}")
  local e = d[nom]
  if e then e.attempt, e.failedAt, e.lastRun = recul(e.attempt), recul(e.failedAt), recul(e.lastRun) end
  ecrire(dossier .. "/workflows/executions/last_run.json", json.encode(d))
end

test("every : exécuté seulement à l'heure (dernier essai, à défaut last_run) ; sinon arrêt sans fichier, muet avec --auto ; --now force", function()
  ecrire(dossier .. "/workflows/t_every.lua", 'require "luaWork"\nevery "1 day"\nstart_workflow "t_every"\n'
    .. 'print("EXECUTE " .. tostring(arg[1]))\nset_data "x"\nend_workflow()\n')
  local sortie, code = lancer("workflows/t_every.lua")
  verifie(code == 0 and sortie:find("EXECUTE nil", 1, true) and sortie:find("◷ prochaine exécution le", 1, true), sortie)
  local e = planif("t_every")
  verifie(e and e.attempt and e.lastRun and #executions("t_every") == 1, "essai et réussite notés, une exécution")
  verifie(not lire(dossier .. "/workflows/executions/every.json"), "un seul fichier d'état : last_run.json")
  sortie, code = lancer("workflows/t_every.lua")
  verifie(code == 0 and not sortie:find("EXECUTE", 1, true) and sortie:find("◷ t_every : pas encore l'heure", 1, true)
    and sortie:find("workflows/t_every.lua --now", 1, true), "relancé aussitôt :\n" .. sortie)
  verifie(#executions("t_every") == 1, "pas l'heure : aucune exécution ne doit être créée")
  sortie, code = lancer("workflows/t_every.lua --auto")
  verifie(code == 0 and sortie == "", "--auto doit être muet : [" .. sortie .. "]")
  sortie = lancer("workflows/t_every.lua --now fichier.txt")
  verifie(sortie:find("EXECUTE fichier.txt", 1, true) and #executions("t_every") == 2, "--now (retiré de arg) :\n" .. sortie)
  vieillir("t_every", 2 * 86400)
  verifie(lancer("workflows/t_every.lua --auto"):find("EXECUTE nil", 1, true), "dernier essai il y a 2 jours : dû")

  -- Workflow qui tournait avant d'avoir every (aucun essai noté, ancien format) : on part de son last_run
  ecrire(dossier .. "/workflows/t_base.lua", 'require "luaWork"\nevery "1 day"\nstart_workflow "t_base"\n'
    .. 'print("EXECUTE")\nset_data "x"\nend_workflow()\n')
  local function reussi_il_y_a(secondes)
    local d = json.decode(lire(dossier .. "/workflows/executions/last_run.json"))
    d.t_base = os.date("!%Y-%m-%dT%H:%M:%SZ", os.time() - secondes)   -- ancien format : la date seule
    ecrire(dossier .. "/workflows/executions/last_run.json", json.encode(d))
  end
  reussi_il_y_a(3600)
  sortie = lancer("workflows/t_base.lua")
  verifie(not sortie:find("EXECUTE", 1, true) and sortie:find("pas encore l'heure", 1, true),
    "réussi il y a 1 h, every \"1 day\" : pas encore l'heure\n" .. sortie)
  reussi_il_y_a(25 * 3600)
  verifie(lancer("workflows/t_base.lua --auto"):find("EXECUTE", 1, true), "réussi il y a 25 h : dû")
  e = planif("t_base")
  verifie(type(e) == "table" and e.attempt and e.lastRun, "entrée passée au nouveau format")
end)

test("every : après un échec, nouvel essai 30 min puis 1 h plus tard ; succès remis à zéro ; essai en cours jamais doublé", function()
  ecrire(dossier .. "/luaWork/outils/t_echoue.lua", 'return tool("t_echoue", function() '
    .. 'if io.open("echouer") then return fail("échec voulu") end return ok("") end)')
  ecrire(dossier .. "/workflows/t_reessai.lua", 'require "luaWork"\nevery "7 days"\nstart_workflow "t_reessai"\n'
    .. 'print("EXECUTE")\nt_echoue()\nend_workflow()\n')
  ecrire(dossier .. "/echouer", "")
  local sortie, code = lancer("workflows/t_reessai.lua --auto")
  verifie(code == 1 and sortie:find("EXECUTE", 1, true) and sortie:find("↻ nouvel essai le", 1, true), sortie)
  local e = planif("t_reessai")
  verifie(e.failures == 1 and e.failedAt and e.attempt, "échec non noté")
  verifie(lancer("workflows/t_reessai.lua --auto") == "", "nouvel essai trop tôt")
  verifie(lancer("workflows/t_reessai.lua"):find("nouvel essai après échec prévu", 1, true), "message manuel")
  vieillir("t_reessai", 31 * 60)
  sortie, code = lancer("workflows/t_reessai.lua --auto")
  verifie(code == 1 and sortie:find("EXECUTE", 1, true) and planif("t_reessai").failures == 2, "31 min après :\n" .. sortie)
  vieillir("t_reessai", 31 * 60)
  verifie(lancer("workflows/t_reessai.lua --auto") == "", "2e échec : attendre 1 h, pas 30 min")
  vieillir("t_reessai", 30 * 60)
  os.remove(dossier .. "/echouer")
  sortie, code = lancer("workflows/t_reessai.lua --auto")
  verifie(code == 0 and sortie:find("◷ prochaine exécution", 1, true), "61 min après, réparé :\n" .. sortie)
  e = planif("t_reessai")
  verifie(e.failures == nil and e.failedAt == nil, "un succès doit remettre les échecs à zéro")
  verifie(lancer("workflows/t_reessai.lua --auto") == "", "après un succès : dans 7 jours")
  -- Essai en cours (noté, ni terminé ni en échec), après un échec plus ancien : pas de second essai
  local maintenant = os.time()
  local d = json.decode(lire(dossier .. "/workflows/executions/last_run.json"))
  d.t_reessai = { attempt = os.date("!%Y-%m-%dT%H:%M:%SZ", maintenant), failures = 1,
                  failedAt = os.date("!%Y-%m-%dT%H:%M:%SZ", maintenant - 7200) }
  ecrire(dossier .. "/workflows/executions/last_run.json", json.encode(d))
  verifie(lancer("workflows/t_reessai.lua --auto") == "", "un essai en cours ne doit pas être doublé")
end)

test("every : mal placé, sans start_workflow ou fréquence non comprise → erreur claire", function()
  ecrire(dossier .. "/t_every_apres.lua", 'require "luaWork"\nstart_workflow "t_every_apres"\nevery "1 day"\n')
  local sortie, code = lancer("t_every_apres.lua")
  verifie(code ~= 0 and sortie:find("every doit être appelé avant start_workflow", 1, true), sortie)
  ecrire(dossier .. "/t_every_faux.lua", 'require "luaWork"\nevery "tous les jours"\n')
  sortie, code = lancer("t_every_faux.lua")
  verifie(code ~= 0 and sortie:find('fréquence non comprise : "tous les jours"', 1, true), sortie)
  ecrire(dossier .. "/t_every_seul.lua", 'require "luaWork"\nevery "1 day"\nset_data "x"\n')
  sortie, code = lancer("t_every_seul.lua")
  verifie(code ~= 0 and sortie:find("every doit être suivi de start_workflow", 1, true), sortie)
end)

test("planificateur et start_all() : ne lance que les workflows avec every, chacun à son heure, muet s'il n'y a "
  .. "rien à faire ; start_all ne se relance pas lui-même ; --verbose : chaque workflow et la raison de son arrêt (critère 72)", function()
  os.remove(dossier .. "/workflows/t_every.lua")
  os.remove(dossier .. "/workflows/t_reessai.lua")
  ecrire(dossier .. "/workflows/t_plan_a.lua", 'require "luaWork"\nevery "1 day"\nstart_workflow "t_plan_a"\n'
    .. 'print("A EXECUTE")\nend_workflow()\n')
  ecrire(dossier .. "/workflows/t_plan_b.lua", 'require "luaWork"\nstart_workflow "t_plan_b"\nprint("B EXECUTE")\nend_workflow()\n')
  ecrire(dossier .. "/workflows/t_plan_c.lua", 'require "luaWork"\n-- every "1 day" (désactivé)\nstart_workflow "t_plan_c"\n'
    .. 'print("C EXECUTE")\nend_workflow()\n')
  ecrire(dossier .. "/workflows/t_plan_d.lua", 'require "luaWork"\n-- every "1 day" (désactivé)\nset_data "x"\nprint("D EXECUTE")\n')
  local sortie = lancer("luaWork/planificateur.lua")
  verifie(sortie:find("A EXECUTE", 1, true) and sortie:find("%-%-%- %d%d%d%d%-%d%d%-%d%d %d%d:%d%d  workflows/t_plan_a%.lua"), sortie)
  verifie(not sortie:find("B EXECUTE", 1, true) and not sortie:find("C EXECUTE", 1, true)
    and not sortie:find("D EXECUTE", 1, true), "workflow sans every exécuté :\n" .. sortie)
  verifie(#executions("t_plan_b") == 0 and #executions("t_plan_c") == 0, "aucune exécution attendue pour B et C")
  verifie(not lancer("luaWork/planificateur.lua"):find("A EXECUTE", 1, true), "A ne doit pas s'exécuter deux fois le même jour")
  verifie(lancer("workflows/t_plan_b.lua --auto") == "", "sans every, --auto ne doit rien exécuter")

  -- start_all() : la même passe, depuis un script du dossier (qui ne se relance pas lui-même) ; dossier donné
  ecrire(dossier .. "/workflows/t_plan_e.lua", 'require "luaWork"\nevery "1 day"\nstart_workflow "t_plan_e"\n'
    .. 'print("E EXECUTE")\nend_workflow()\n')
  ecrire(dossier .. "/workflows/t_tous.lua", 'require "luaWork"\n-- every "1 day" : ne compte pas pour lui-même\n'
    .. 'print("TOUS")\nstart_all()\n')
  sortie = lancer("workflows/t_tous.lua")
  verifie(select(2, sortie:gsub("TOUS", "")) == 1 and sortie:find("E EXECUTE", 1, true)
    and not sortie:find("A EXECUTE", 1, true) and not sortie:find("B EXECUTE", 1, true), "start_all :\n" .. sortie)
  -- --verbose (ou un terminal) : chaque workflow examiné, la raison de son arrêt, ceux jamais lancés, un bilan
  sortie = lancer("workflows/t_tous.lua --verbose")
  for _, attendu in ipairs({ "── t_plan_a.lua\n◷ t_plan_a : pas encore l'heure", "·  t_plan_b.lua : ni every ni déclencheur",
                             "── t_plan_c.lua\n◷ t_plan_c : ni every ni déclencheur, à lancer à la main",
                             "── t_plan_d.lua\n◷ t_plan_d : ni start_workflow ni every", "── t_plan_e.lua\n◷ t_plan_e : pas encore",
                             "workflow(s) examiné(s), 0 exécution(s)" }) do
    verifie(sortie:find(attendu, 1, true), "--verbose, attendu « " .. attendu .. " » :\n" .. sortie)
  end
  verifie(not sortie:find("pour l'exécuter maintenant", 1, true) and not sortie:find("t_tous.lua", 1, true),
    "--verbose : ni conseils, ni start_all lui-même :\n" .. sortie)
  os.remove(dossier .. "/workflows/t_plan_e.lua")
  ecrire(dossier .. "/workflows/t_plan_e.lua", 'require "luaWork"\nevery "1 day"\nstart_workflow "t_plan_e2"\n'
    .. 'print("E2 EXECUTE")\nend_workflow()\n')
  sortie = lancer("workflows/t_tous.lua --verbose")
  verifie(sortie:find("── t_plan_e.lua\n", 1, true) and sortie:find("E2 EXECUTE", 1, true) and sortie:find("  → exécuté\n", 1, true)
    and sortie:find(", 1 exécution(s)", 1, true), "--verbose, exécution :\n" .. sortie)
  systeme.creer_dossier(dossier .. "/autres")
  ecrire(dossier .. "/autres/t_plan_f.lua", 'require "luaWork"\nevery "1 day"\nstart_workflow "t_plan_f"\n'
    .. 'print("F EXECUTE")\nend_workflow()\n')
  ecrire(dossier .. "/t_tous2.lua", 'require "luaWork"\nstart_all "autres"\n')
  sortie = lancer("t_tous2.lua")
  verifie(sortie:find("F EXECUTE", 1, true) and not sortie:find("E EXECUTE", 1, true), "start_all \"autres\" :\n" .. sortie)
  ecrire(dossier .. "/t_tous3.lua", 'require "luaWork"\nstart_workflow "t_tous3"\nstart_all()\n')
  sortie = lancer("t_tous3.lua")
  verifie(sortie:find("start_all s'appelle hors d'un workflow suivi", 1, true), "start_all suivi :\n" .. sortie)
  os.remove(dossier .. "/workflows/t_tous.lua")
  os.remove(dossier .. "/workflows/t_plan_e.lua")
end)

test("memory : dossiers et notes.md créés, id validé, plusieurs mémoires ; l'agent (api) y écrit même en lecture, "
  .. "y est guidé, et chaque appel est journalisé ; notes envoyées aux appels ai ; couts.json : cumul, mois, workflow, "
  .. "modèle (api, agent en un appel, claude avec son coût)", function()
  if systeme.windows or not systeme.isolement().bwrap then return end
  systeme.creer_dossier(dossier .. "/agm")
  ecrire(dossier .. "/agm/code.txt", "code")
  os.remove(dossier .. "/workflows/executions/couts.json")
  ecrire(dossier .. "/workflows/t_mem.lua", IA_STUB .. "AGM = " .. json.encode(dossier .. "/agm") .. "\n" .. [==[
memory "projet"
start_workflow "t_mem"
memory "projet/issue-7"
memory "projet"
print("DIR=" .. memory_dir() .. "|" .. memory_dir("projet/issue-7"))
REPONSES = { bash("head -c 4 /memoire/projet/notes.md; echo 'Le client préfère les réponses courtes.' >> /memoire/projet/notes.md; "
  .. "echo pj > /memoire/projet/issue-7/fichiers/pj.txt; echo non > code.txt"), "Noté." }
voir("ag", agent { "Travaille", dir = AGM })
print("SYS=" .. RECUS[1][1].content:gsub("\n", " "))
REPONSES = { "réponse" }
set_data "texte"
ai "Consigne"
print("CTX=" .. RECUS[#RECUS][1].content:gsub("\n", " "))
end_workflow()
]==])
  local sortie, code = lancer("workflows/t_mem.lua", { env = IA_OK })
  local M = dossier .. "/workflows/memoire"
  verifie(code == 0 and sortie:find("DIR=" .. M .. "/projet|" .. M .. "/projet/issue-7", 1, true), sortie)
  verifie(sortie:find('ag=ok|', 1, true) and sortie:find('<!--', 1, true), "l'agent lit notes.md :\n" .. sortie)
  verifie((lire(M .. "/projet/notes.md") or ""):find("Le client préfère les réponses courtes.", 1, true)
    and lire(M .. "/projet/issue-7/fichiers/pj.txt") == "pj\n" and lire(dossier .. "/agm/code.txt") == "code",
    "écriture dans la mémoire seulement")
  verifie(sortie:find("SYS=[^\n]*/memoire/projet %(mémoire « projet »%)[^\n]*/memoire/projet/issue%-7")
    and sortie:find("Commence par lire leur notes.md", 1, true), "consigne de l'agent :\n" .. sortie)
  verifie(sortie:find("CTX=# Mémoire « projet » (notes)  Le client préfère les réponses courtes.", 1, true),
    "notes en contexte de ai :\n" .. sortie)
  local journaux = systeme.lister(M .. "/projet/journal")
  local journaux2 = systeme.lister(M .. "/projet/issue-7/journal")
  local j = #journaux == 1 and lire(M .. "/projet/journal/" .. journaux[1]) or ""
  verifie(#journaux2 == 1 and journaux[1]:find("_t_mem%.md$") and j:find("## Consigne\n\nTravaille", 1, true)
    and j:find("## Réponse\n\nNoté.", 1, true), "journal :\n" .. table.concat(journaux, ",") .. "\n" .. j)
  local c = json.decode(lire(dossier .. "/workflows/executions/couts.json") or "{}")
  local mois = c.mois and c.mois[os.date("%Y-%m")] or {}
  verifie(c.total and c.total.appels == 1 and c.total.jetons == 20 and c.total.sans_cout == 1
    and mois.workflows and mois.workflows.t_mem.appels == 1 and mois.modeles["api/m"].jetons == 20,
    "agent (api) : un appel pour toute la boucle :\n" .. json.encode(c))

  -- id invalides
  for i, cas in ipairs({ { 'memory "../x"', "memory : id invalide" }, { "memory()", "memory : un id est attendu" },
                         { 'memory "a//b"', "id invalide" }, { 'memory "a/b/c/d/e/f"', "5 niveaux au plus" },
                         { "memory_dir()", "memory_dir : aucune mémoire choisie" } }) do
    ecrire(dossier .. "/t_mem_err.lua", 'require "luaWork"\n' .. cas[1] .. '\n')
    local s2, c2 = lancer("t_mem_err.lua")
    verifie(c2 ~= 0 and s2:find(cas[2], 1, true), "cas " .. i .. " :\n" .. s2)
  end

  -- ai par l'API (réponse du faux serveur) puis claude (coût fourni) : notés à part, cumulés
  workflow("t_couts", 'set_data "x"\nai "C1"\nai "C2"')
  lancer("workflows/t_couts.lua", { env = IA_OK })
  ecrire(dossier .. "/faux_claude.lua", FAUX_CLAUDE)
  ecrire(dossier .. "/faux_claude", ("#!/bin/sh\nexec %s %s %s %s \"$@\"\n"):format(q(LUA),
    q(dossier .. "/faux_claude.lua"), q(dossier .. "/claude_appels.txt"), q(dossier .. "/claude_scenario.txt")))
  systeme.executer("chmod +x " .. q(dossier .. "/faux_claude"))
  ecrire(dossier .. "/claude_scenario.txt", "texte\n")
  workflow("t_couts_c", 'memory "projet"\nset_data "x"\nai "C"\nagent { "Lis", dir = ' .. json.encode(dossier .. "/agm") .. ' }')
  os.remove(dossier .. "/claude_appels.txt")
  sortie = lancer("workflows/t_couts_c.lua", { env = { AI_ENGINE = "claude", CLAUDE_BIN = dossier .. "/faux_claude" } })
  c = json.decode(lire(dossier .. "/workflows/executions/couts.json") or "{}")
  mois = c.mois[os.date("%Y-%m")]
  verifie(mois.workflows.t_couts.appels == 2 and mois.workflows.t_couts_c.appels == 2
    and math.abs(mois.workflows.t_couts_c.cout_usd - 0.02) < 1e-9 and mois.modeles["claude/sonnet"].appels == 2
    and c.total.appels == 5, "coûts cumulés :\n" .. json.encode(c) .. "\n" .. sortie)
  -- agent claude en lecture avec une mémoire : dossier ajouté, Edit/Write permis là seulement
  local a = lire(dossier .. "/claude_appels.txt") or ""
  local agent_appel = a:match(".*APPEL\n(.*)$") or ""
  verifie(agent_appel:find("--add-dir\n--\n" .. M .. "/projet", 1, true) and agent_appel:find("Read,Grep,Glob,Bash,Edit,Write", 1, true)
    and agent_appel:find("Edit(./**)", 1, true) and agent_appel:find("--permission-mode\n--\nacceptEdits", 1, true)
    and agent_appel:find(M .. "/projet (/memoire/projet dans la consigne) (mémoire « projet »)", 1, true), "agent claude et mémoire :\n" .. agent_appel)
end)

test("contexte ai : <script>.md créé au 1er appel (modèle non envoyé), envoyé avant la consigne, context = false, mode autonome", function()
  -- curl simulé : on garde le corps de chaque requête et on répond « réponse »
  local CAPTURE = 'local systeme = require("systeme")\nlocal json = require("json")\nlocal n = 0\n'
    .. 'systeme.curl = function(o)\n  n = n + 1\n  local t = {}\n'
    .. '  for i, m in ipairs(json.decode(o.data_binary.contenu).messages) do t[i] = m.role .. "=" .. m.content:gsub("\\n", "/") end\n'
    .. '  print("APPEL" .. n .. " " .. table.concat(t, " | "))\n'
    .. '  return \'{"choices":[{"message":{"content":"réponse"}}]}\', true\nend\n'
  workflow("t_contexte", CAPTURE
    .. 'set_data "texte"\nai "Consigne 1"\n'
    .. 'local f = io.open(context_file, "ab") f:write("\\nJe suis Alex.\\n<!-- note privée -->\\n\\n\\nRéponds en français.\\n<!-- fin -->\\n") f:close()\n'
    .. 'ai "Consigne 2"\nset_data ""\nai "Question 3"\nset_data "texte"\nai { prompt = "Consigne 4", context = false }\n'
    .. 'f = io.open("commun.md", "wb") f:write("Contexte commun.") f:close()\ncontext_file = "commun.md"\nai "Consigne 5"')
  os.remove(dossier .. "/workflows/context/t_contexte.md")
  os.remove(dossier .. "/workflows/context/_commun.md")
  local sortie, code = lancer("workflows/t_contexte.lua", { env = IA_OK })
  local function appel(n) return sortie:match("APPEL" .. n .. " ([^\n]*)") end
  verifie(code == 0, sortie)
  verifie(select(2, sortie:gsub("✎ contexte créé : workflows/context/t_contexte.md", "")) == 1, "création annoncée une fois :\n" .. sortie)
  local modele = lire(dossier .. "/workflows/context/t_contexte.md") or ""
  verifie(modele:find("^<!%-%-") and modele:find("context = false", 1, true), "modèle :\n" .. modele)
  verifie(appel(1) == "system=Consigne 1 | user=texte", "le modèle seul ne doit rien envoyer : " .. tostring(appel(1)))
  local CTX = "Je suis Alex.//Réponds en français."    -- les sauts de ligne sont affichés « / »
  verifie(appel(2) == "system=" .. CTX .. "//---//Consigne 2 | user=réponse", "contexte puis consigne : " .. tostring(appel(2)))
  verifie(appel(3) == "system=" .. CTX .. " | user=Question 3", "sans donnée : " .. tostring(appel(3)))
  verifie(appel(4) == "system=Consigne 4 | user=texte", "context = false : " .. tostring(appel(4)))
  verifie(appel(5) == "system=Contexte commun.//---//Consigne 5 | user=réponse", "context_file changé : " .. tostring(appel(5)))
  verifie(not sortie:find("note privée", 1, true), "un commentaire ne doit pas être envoyé")
  -- Mode autonome : ni fichier ni contexte
  ecrire(dossier .. "/t_autonome_ia.lua", 'require "luaWork"\n' .. CAPTURE .. 'set_data "x"\nai "C"\n')
  sortie = lancer("t_autonome_ia.lua", { env = IA_OK })
  verifie(appel(1) == "system=C | user=x" and not lire(dossier .. "/t_autonome_ia.md")
    and not lire(dossier .. "/context/t_autonome_ia.md"), "mode autonome :\n" .. sortie)
  -- context/_commun.md : créé (commentaire seul, rien d'envoyé), puis envoyé avant le contexte du workflow
  verifie((lire(dossier .. "/workflows/context/_commun.md") or ""):find("commun à tous les workflows", 1, true),
    "_commun.md non créé")
  ecrire(dossier .. "/workflows/context/_commun.md", "Commun.")
  ecrire(dossier .. "/workflows/context/t_contexte2.md", "Propre.")
  workflow("t_contexte2", CAPTURE .. 'set_data "x"\nai "C"\nclassify { "y", categories = { "a", "b" } }')
  sortie = lancer("workflows/t_contexte2.lua", { env = IA_OK })
  verifie(appel(1) == "system=Commun.//---//Propre.//---//C | user=x"
    and sortie:find("contexte : workflows/context/_commun.md + workflows/context/t_contexte2.md", 1, true)
    and (appel(2) or ""):find("^system=Commun%.//%-%-%-//Propre%.//%-%-%-//Classe"), "commun puis propre :\n" .. sortie)
end)

-- notify, ask : systeme.curl remplacé dans le script de test. Chaque appel est noté dans APPELS (URL, en-tête,
-- corps JSON, destinataires et texte d'un email) ; réponse selon l'URL : SMTP réussi, Slack REPONSE_SLACK ou "ok",
-- Telegram : sendMessage, la prochaine de REPONSES_TG ou un succès ; getUpdates, la prochaine de UPDATES, sinon
-- UPDATES_DEFAUT ou aucune mise à jour ; les autres méthodes réussissent. Une réponse { sortie, false } simule un
-- échec de curl. L'horloge est simulée : os.time rend HORLOGE, qui n'avance que par systeme.attendre (compté dans
-- ATTENTES) ; un script peut la régler (HORLOGE = os.time { … }).
-- noter(nom, r) range le résultat d'un appel d'outil et ses appels à curl dans RAPPORT, que fin() écrit dans
-- rapport.json.
local NOTIF_STUB = [==[
require "luaWork"
local json = require("json")
local systeme = require("systeme")
APPELS, REPONSES_TG, RAPPORT, UPDATES, ATTENTES = {}, {}, {}, {}, 0
local os_time = os.time
HORLOGE = os_time()
os.time = function(t) if t then return os_time(t) end return HORLOGE end
systeme.attendre = function(s) ATTENTES, HORLOGE = ATTENTES + 1, HORLOGE + s end
local function reponse(r, defaut)
  if type(r) == "table" then return r[1], r[2] end
  return r or defaut, true
end
systeme.curl = function(o)
  local corps = o.data_binary and o.data_binary.contenu
  local bon, decode = pcall(json.decode, corps or "")
  APPELS[#APPELS + 1] = { url = o.url, header = o.header, corps = bon and decode or corps, rcpt = o.mail_rcpt,
                          mail = o.upload_file and o.upload_file.contenu }
  if o.url:find("^smtp") then return "", true end
  if o.url:find("hooks.slack.com", 1, true) then return REPONSE_SLACK or "ok", true end
  if o.url:find("/getUpdates$") then
    return reponse(table.remove(UPDATES, 1) or UPDATES_DEFAUT, '{"ok":true,"result":[]}')
  end
  if not o.url:find("/sendMessage$") then return '{"ok":true,"result":true}', true end
  return reponse(table.remove(REPONSES_TG, 1), '{"ok":true,"result":{"message_id":1}}')
end
-- Mises à jour Telegram : réponse de getUpdates
function maj(liste) return json.encode({ ok = true, result = liste }) end
function noter(nom, r)
  RAPPORT[nom] = { status = r.status, erreur = r.errorMessage, data = r.data, appels = APPELS }
  APPELS = {}
end
function fin()
  local f = assert(io.open("rapport.json", "wb"))
  f:write(json.encode(RAPPORT))
  f:close()
end
]==]

-- Texte affiché par Telegram pour un message HTML (sans balises, entités remplacées), et sa longueur en UTF-16
local function visible(html) return (html:gsub("<[^>]+>", ""):gsub("&lt;", "<"):gsub("&gt;", ">"):gsub("&amp;", "&")) end
local function utf16(s)
  local n = 0
  for _, c in utf8.codes(s) do n = n + (c >= 0x10000 and 2 or 1) end
  return n
end

local TELEGRAM = { TELEGRAM_TOKEN = "123:ABC-def_ghi", TELEGRAM_CHAT_ID = "4242" }

local function rapport(sortie)
  return json.decode(assert(lire(dossier .. "/rapport.json"), "rapport.json absent :\n" .. sortie))
end

test("notify : par défaut dans la console (message encadré), donnée transmise ; canal non configuré nommé", function()
  os.remove(dossier .. "/rapport.json")
  ecrire(dossier .. "/t_notify_console.lua", NOTIF_STUB .. [==[
set_data "ligne 1\n\nligne 3"
noter("console", notify "Titre")
RAPPORT.console.apres = previous.data
noter("sans_config", notify { title = "Titre", channels = "telegram, slack, email" })
fin()
]==])
  local sortie, code = lancer("t_notify_console.lua")
  verifie(code == 0, "code " .. tostring(code) .. " :\n" .. sortie)
  local r = rapport(sortie)
  verifie(sortie:find("▶ notify : Titre\n  ┌─ Titre\n  │ ligne 1\n  │\n  │ ligne 3\n  └─\n✓ notify : Titre", 1, true),
    "affichage dans la console :\n" .. sortie)
  verifie(r.console.status == "ok" and #r.console.appels == 0 and r.console.apres == "ligne 1\n\nligne 3",
    "console : " .. json.encode(r.console))
  verifie(r.sans_config.erreur == "telegram : TELEGRAM_TOKEN, TELEGRAM_CHAT_ID manquant (fichier .env) ; slack : "
    .. "SLACK_WEBHOOK manquant (fichier .env) ; email : NOTIF_EMAIL, SMTP_SERVEUR, SMTP_USER, SMTP_MDP manquant (fichier .env)"
    and #r.sans_config.appels == 0, "sans configuration : " .. json.encode(r.sans_config))
end)

test("notify_by : canaux des notify qui suivent ; canal inconnu ou non configuré → erreur dès notify_by", function()
  ecrire(dossier .. "/t_notify_by.lua", 'require "luaWork"\nnotify_by "telegram, pigeon"\nprint("APRES")\n')
  local sortie, code = lancer("t_notify_by.lua", { env = TELEGRAM })
  verifie(code == 1 and not sortie:find("APRES", 1, true) and sortie:find("t_notify_by.lua:2: notify_by : pigeon : "
    .. "canal inconnu (canaux disponibles : console, email, slack, telegram)", 1, true), "canal inconnu :\n" .. sortie)
  ecrire(dossier .. "/t_notify_by.lua", 'require "luaWork"\nnotify_by { "Slack" }\nprint("APRES")\n')
  sortie, code = lancer("t_notify_by.lua")
  verifie(code == 1 and not sortie:find("APRES", 1, true)
    and sortie:find("notify_by : slack : SLACK_WEBHOOK manquant (fichier .env)", 1, true), "non configuré :\n" .. sortie)
  ecrire(dossier .. "/t_notify_by.lua", 'require "luaWork"\nnotify_by ""\n')
  sortie, code = lancer("t_notify_by.lua")
  verifie(code == 1 and sortie:find("notify_by : aucun canal", 1, true), "aucun canal :\n" .. sortie)
end)

test("notify : telegram (titre en gras, HTML échappé, texte long en messages numérotés), donnée transmise, erreurs sans le jeton (critère 42)", function()
  os.remove(dossier .. "/rapport.json")
  ecrire(dossier .. "/t_notif.lua", NOTIF_STUB .. [==[
notify_by "telegram"
set_data "Réunion <demain> & café"
noter("simple", notify "Résumé du jour")
RAPPORT.simple.apres = previous.data
local lignes = {}
for i = 1, 60 do lignes[i] = ("ligne %02d "):format(i) .. ("x"):rep(90) end
lignes[61], lignes[62], lignes[63] = ("é"):rep(5000), ("😀"):rep(2500), "fin"
set_data(table.concat(lignes, "\n"))
noter("long", notify "Long")
RAPPORT.long.texte = previous.data
set_data "x"
REPONSES_TG = { '{"ok":false,"error_code":400,"description":"Bad Request: chat not found"}' }
noter("refus", notify "Refus")
set_data "x"
REPONSES_TG = { { "curl: (6) Could not resolve host in https://api.telegram.org/bot123:ABC-def_ghi/sendMessage", false } }
noter("reseau", notify "Réseau")
set_data ""
noter("titre_seul", notify "Ping")
noter("vide", notify())
set_data "x"
noter("inconnu", notify { title = "x", channels = "pigeon" })
noter("invalide", notify { title = "x", channels = "../x" })
notify_by "console, telegram"
set_data "x"
noter("les_deux", notify "Double")
fin()
]==])
  local sortie, code = lancer("t_notif.lua", { env = TELEGRAM })
  verifie(code == 0, "code " .. tostring(code) .. " :\n" .. sortie)
  local r = rapport(sortie)
  local s = r.simple
  verifie(s.status == "ok" and s.apres == "Réunion <demain> & café" and #s.appels == 1, "simple : " .. json.encode(s))
  local a = s.appels[1]
  verifie(a.url == "https://api.telegram.org/bot123:ABC-def_ghi/sendMessage", "URL : " .. tostring(a.url))
  verifie(a.header == "Content-Type: application/json", "en-tête : " .. tostring(a.header))
  verifie(a.corps.chat_id == "4242" and a.corps.parse_mode == "HTML" and a.corps.link_preview_options.is_disabled == true,
    "corps : " .. json.encode(a.corps))
  verifie(a.corps.text == "<b>Résumé du jour</b>\n\nRéunion &lt;demain&gt; &amp; café", "texte : " .. a.corps.text)
  verifie(sortie:find("\n  telegram : envoyé\n", 1, true) and not sortie:find("┌─ Résumé du jour", 1, true), sortie)

  s = r.long
  verifie(s.status == "ok" and #s.appels >= 4, "texte long : " .. tostring(s.erreur) .. ", " .. #s.appels .. " messages")
  local corps = {}
  for i, ap in ipairs(s.appels) do
    local entete = ("<b>Long</b> (%d/%d)\n\n"):format(i, #s.appels)
    verifie(ap.corps.text:sub(1, #entete) == entete, "en-tête du message " .. i .. " : " .. ap.corps.text:sub(1, 40))
    verifie(utf16(visible(ap.corps.text)) <= 4096, "message " .. i .. " trop long : " .. utf16(visible(ap.corps.text)))
    corps[i] = visible(ap.corps.text:sub(#entete + 1))
  end
  verifie(table.concat(corps):gsub("\n", "") == s.texte:gsub("\n", ""), "texte perdu ou déplacé par le découpage")
  verifie(corps[1]:find("^ligne 01 ") and corps[#corps]:find("\nfin$"), "ordre des messages")
  verifie(sortie:find("telegram : envoyé (" .. #s.appels .. " messages)", 1, true), sortie)

  verifie(r.refus.status == "error" and r.refus.erreur == "telegram : Bad Request: chat not found (400)",
    "refus : " .. tostring(r.refus.erreur))
  verifie(r.reseau.erreur and r.reseau.erreur:find("<jeton>", 1, true) and not r.reseau.erreur:find("ABC-def", 1, true),
    "réseau : " .. tostring(r.reseau.erreur))
  verifie(not sortie:find("ABC-def", 1, true), "le jeton ne doit jamais être affiché :\n" .. sortie)
  verifie(r.titre_seul.status == "ok" and r.titre_seul.appels[1].corps.text == "<b>Ping</b>",
    "titre seul : " .. json.encode(r.titre_seul))
  verifie(r.vide.erreur == "rien à envoyer : ni titre ni donnée" and #r.vide.appels == 0, "vide : " .. json.encode(r.vide))
  verifie(r.inconnu.erreur == "pigeon : canal inconnu (canaux disponibles : console, email, slack, telegram)",
    "inconnu : " .. tostring(r.inconnu.erreur))
  verifie(r.invalide.erreur == "../x : nom de canal invalide", "invalide : " .. tostring(r.invalide.erreur))
  verifie(r.les_deux.status == "ok" and #r.les_deux.appels == 1 and sortie:find("┌─ Double\n  │ x\n  └─\n  telegram : envoyé", 1, true),
    "console et telegram :\n" .. sortie)
end)

test("notify : plusieurs canaux (notify_by), slack et email, échec d'un canal nommé, channels pour un appel", function()
  os.remove(dossier .. "/rapport.json")
  ecrire(dossier .. "/t_notif_canaux.lua", NOTIF_STUB .. [==[
notify_by "telegram, Slack"
set_data "ligne <1>\nligne 2"
noter("deux", notify "Titre")
REPONSE_SLACK = "invalid_token"
noter("slack_refuse", notify "Titre")
REPONSE_SLACK = nil
set_data "ligne <1>\nligne 2"
noter("email", notify { title = "Resume du jour", channels = { "email" } })
fin()
]==])
  local sortie, code = lancer("t_notif_canaux.lua", { env = { TELEGRAM_TOKEN = "123:ABC-def_ghi",
    TELEGRAM_CHAT_ID = "4242", SLACK_WEBHOOK = "https://hooks.slack.com/services/T0/B0/secretXYZ",
    NOTIF_EMAIL = "moi@x.fr, toi@y.fr", SMTP_SERVEUR = "127.0.0.1", SMTP_PORT = "1025", SMTP_USER = "moi@x.fr",
    SMTP_MDP = "mdp factice" } })
  verifie(code == 0, "code " .. tostring(code) .. " :\n" .. sortie)
  local r = rapport(sortie)
  local s = r.deux
  verifie(s.status == "ok" and #s.appels == 2 and s.appels[1].url:find("api.telegram.org", 1, true)
    and s.appels[2].url == "https://hooks.slack.com/services/T0/B0/secretXYZ", "deux canaux : " .. json.encode(s))
  verifie(s.appels[2].corps.text == "*Titre*\nligne &lt;1&gt;\nligne 2", "slack : " .. json.encode(s.appels[2].corps))
  verifie(r.slack_refuse.erreur == "slack : invalid_token (déjà envoyé : telegram)",
    "slack refusé : " .. tostring(r.slack_refuse.erreur))
  verifie(not sortie:find("secretXYZ", 1, true), "l'URL du webhook ne doit jamais être affichée :\n" .. sortie)
  s = r.email
  verifie(s.status == "ok" and #s.appels == 1 and s.appels[1].url == "smtp://127.0.0.1:1025"
    and s.appels[1].rcpt[1] == "moi@x.fr" and s.appels[1].rcpt[2] == "toi@y.fr", "email : " .. json.encode(s))
  local mail = s.appels[1].mail
  verifie(mail:find("\r\nTo: moi@x.fr, toi@y.fr\r\n", 1, true) and mail:find("\r\nSubject: Resume du jour\r\n", 1, true)
    and mail:find("\r\n\r\nligne <1>\r\nligne 2$"), "email : " .. mail)
end)

test("notify : en reprise, une notification déjà partie n'est pas renvoyée", function()
  ecrire(dossier .. "/luaWork/outils/t_echoue.lua", 'return tool("t_echoue", function() '
    .. 'if io.open("echouer") then return fail("échec voulu") end return ok("") end)')
  ecrire(dossier .. "/workflows/t_notif_reprise.lua", 'require "luaWork"\nlocal systeme = require("systeme")\n'
    .. 'systeme.curl = function() print("CURL APPELÉ") return \'{"ok":true,"result":{}}\', true end\n'
    .. 'notify_by "telegram"\nstart_workflow "t_notif_reprise"\nset_data "x"\nnotify "Essai"\nt_echoue()\nend_workflow()\n')
  ecrire(dossier .. "/echouer", "")
  local sortie, code = lancer("workflows/t_notif_reprise.lua", { env = TELEGRAM })
  os.remove(dossier .. "/echouer")
  local _, appels = sortie:gsub("CURL APPELÉ", "")
  verifie(code == 1 and appels == 1, "1er lancement (code " .. tostring(code) .. ") :\n" .. sortie)
  sortie, code = lancer("workflows/t_notif_reprise.lua " .. derniere("t_notif_reprise"), { env = TELEGRAM })
  verifie(code == 0 and not sortie:find("CURL APPELÉ", 1, true) and sortie:find("↷ notify : Essai", 1, true),
    "reprise (code " .. tostring(code) .. ") :\n" .. sortie)
end)

-- Méthodes de l'API Telegram appelées, dans l'ordre : "sendMessage getUpdates …"
local function methodes(appels)
  local l = {}
  for i, a in ipairs(appels) do l[i] = a.url:match("/([%w_]+)$") or a.url end
  return table.concat(l, " ")
end

test("ask : dans la console, oui / non, choix (texte ou numéro), texte libre ; réponse renvoyée, data transmis ; sans réponse, default ou erreur ; arguments vérifiés (critère 43)", function()
  os.remove(dossier .. "/rapport.json")
  ecrire(dossier .. "/t_ask_console.lua", NOTIF_STUB .. [==[
set_data "donnée"
local r, m = ask "Envoyer ?"
RAPPORT.oui = { r = r, data = m.data, apres = previous.data }
RAPPORT.numero = ask { "Que faire ?", options = { "Envoyer", "Archiver", "Rien" } }
RAPPORT.texte = ask { "Que faire ?", options = { "Envoyer", "Archiver" }, free_text = true }
RAPPORT.libre = ask { question = "Objet ?", free_text = true }
set_data "donnée"
r, m = ask { "Encore ?", default = "Non" }
RAPPORT.defaut = { r = r, status = m.status, data = m.data }
r, m = ask "Encore ?"
RAPPORT.sans = { rien = r == nil, erreur = m.errorMessage }
local erreurs = {}
for i, a in ipairs({ {}, { "x", option = { "a" } }, { "x", options = {} }, { "x", options = { "a", " A " } },
    { "x", options = { "a", 3 } }, { "x", default = "peut-être" }, { "x", options = { "a", "b" }, default = "c" },
    { "x", wait = "3 jours" }, { "x", wait = 0 }, { "x", wait = "25 h" }, { "x", free_text = "oui" },
    { "x", channels = "" } }) do
  local _, message = ask(a)
  erreurs[i] = message.errorMessage
end
erreurs[#erreurs + 1] = confirm({ "x", options = { "a" } }).errorMessage
RAPPORT.erreurs, RAPPORT.appels = erreurs, #APPELS
fin()
]==])
  local sortie, code = lancer("t_ask_console.lua", { entree = "peut-être\nOUI\n2\narchiver\n  Mon objet  \n" })
  verifie(code == 0, "code " .. tostring(code) .. " :\n" .. sortie)
  local r = rapport(sortie)
  verifie(r.oui.r == "oui" and r.oui.data == "donnée" and r.oui.apres == "donnée", "oui : " .. json.encode(r.oui))
  verifie(r.numero == "Archiver" and r.texte == "Archiver" and r.libre == "Mon objet",
    "choix : " .. json.encode({ r.numero, r.texte, r.libre }))
  verifie(r.defaut.r == "non" and r.defaut.status == "ok" and r.defaut.data == "donnée", "défaut : " .. json.encode(r.defaut))
  verifie(r.sans.rien and r.sans.erreur == "console : pas de réponse (entrée standard fermée)", "sans réponse : " .. json.encode(r.sans))
  local attendu = { "question manquante",
    "clé inconnue : option (possibles : question, options, free_text, wait, default, channels)",
    'options : une liste de textes, ex. { "Envoyer", "Archiver" }', "options : « A » en double",
    "options : le choix n° 2 n'est pas un texte", "default : « peut-être » n'est pas une réponse possible (oui, non)",
    "default : « c » n'est pas une réponse possible (a, b)",
    'wait : durée non comprise : "3 jours" (exemples : 90, "30 s", "10 min", "2 h")',
    "wait : entre 1 s et 24 h",
    "wait : entre 1 s et 24 h", "free_text : true ou false",
    "channels : aucun canal", "options et free_text sont réservés à ask" }
  for i, e in ipairs(attendu) do
    verifie(r.erreurs[i] == e, ("argument invalide n° %d : %s"):format(i, tostring(r.erreurs[i])))
  end
  verifie(r.appels == 0, "la console ne doit rien envoyer")
  verifie(sortie:find("  ❓ Envoyer ?\n  Réponse (oui/non) :   Réponse non comprise. Réponses possibles : oui, non.\n"
    .. "  Réponse (oui/non) : ✓ ask : Envoyer ?", 1, true), "oui / non :\n" .. sortie)
  verifie(sortie:find("✓ ask : Envoyer %?  %(%d+ s%)  →  oui\n"), "la ligne ✓ doit montrer la réponse :\n" .. sortie)
  verifie(sortie:find("  ❓ Que faire ?\n     1. Envoyer\n     2. Archiver\n     3. Rien\n  Réponse (1-3) : ✓ ask", 1, true),
    "choix numérotés :\n" .. sortie)
  verifie(sortie:find("  Réponse (1-2, ou un texte) : ", 1, true) and sortie:find("  ❓ Objet ?\n  Réponse : ✓", 1, true),
    "invites :\n" .. sortie)
  verifie(sortie:find("  console : pas de réponse (entrée standard fermée) → réponse par défaut : non\n", 1, true), sortie)
end)

test("ask : telegram, boutons (réponse par bouton), réponse écrite (Répondre, ou message après la question) ; le reste est ignoré ; réponse non comprise signalée une fois ; heure limite affichée, retirée à la fin ; confirm (critère 43)", function()
  os.remove(dossier .. "/rapport.json")
  ecrire(dossier .. "/t_ask_tg.lua", NOTIF_STUB .. [==[
notify_by "telegram"
set_data "donnée"
local avant = {
  { update_id = 1, callback_query = { id = "a", data = "luawork:1", message = { message_id = 99, chat = { id = 4242 } } } },
  { update_id = 2, callback_query = { id = "b", data = "tgn:0", message = { message_id = 100, chat = { id = 4242 } } } },
  { update_id = 3, callback_query = { id = "c", data = "luawork:1", message = { message_id = 100, chat = { id = 777 } } } },
  { update_id = 4, message = { message_id = 101, date = 1001, chat = { id = 4242 }, text = "peut-être",
                               reply_to_message = { message_id = 100 } } },
  { update_id = 5, message = { message_id = 102, date = 1002, chat = { id = 4242 }, text = "/distant" } },
  { update_id = 6, message = { message_id = 103, date = 1003, chat = { id = 4242 }, text = "bonjour" } },
}
local apres = table.move(avant, 1, #avant, 1, {})
apres[#apres + 1] = { update_id = 7, callback_query = { id = "d", data = "luawork:2",
                                                        message = { message_id = 100, chat = { id = 4242 } } } }
REPONSES_TG = { '{"ok":true,"result":{"message_id":100,"date":1000}}' }
UPDATES = { maj(avant), maj(apres) }
HORLOGE = os.time { year = 2025, month = 1, day = 15, hour = 9, min = 0, sec = 0 }
local r, m = ask "Envoyer le résumé ?"
noter("bouton", m)
RAPPORT.bouton.r, RAPPORT.bouton.attentes = r, ATTENTES

REPONSES_TG = { '{"ok":true,"result":{"message_id":200,"date":2000}}' }
UPDATES = { maj({
  { update_id = 10, message = { message_id = 150, date = 1500, chat = { id = 4242 }, text = "ancien message" } },
  { update_id = 11, message = { message_id = 201, date = 2001, chat = { id = 9 }, text = "autre chat" } },
  { update_id = 12, message = { message_id = 202, date = 2002, chat = { id = 4242 }, text = "/local" } },
  { update_id = 13, message = { message_id = 203, date = 2003, chat = { id = 4242 }, text = "  Réunion <jeudi> & café  " } },
}) }
r, m = ask { "Objet de l'email ?", free_text = true }
noter("libre", m)
RAPPORT.libre.r = r

REPONSES_TG = { '{"ok":true,"result":{"message_id":300,"date":3000}}' }
UPDATES = { maj({ { update_id = 20, message = { message_id = 301, date = 3001, chat = { id = 4242 }, text = "archiver",
                                                reply_to_message = { message_id = 300 } } } }) }
HORLOGE = os.time { year = 2025, month = 1, day = 15, hour = 23, min = 30, sec = 0 }   -- heure limite le lendemain
r, m = ask { "Que faire du résumé ?", options = { "Envoyer à l'équipe", "Archiver", "Rien" }, free_text = true,
             wait = "2 h" }
noter("options", m)
RAPPORT.options.r = r

REPONSES_TG = { '{"ok":true,"result":{"message_id":400,"date":4000}}' }
UPDATES = { maj({ { update_id = 30, callback_query = { id = "e", data = "luawork:2",
                                                       message = { message_id = 400, chat = { id = 4242 } } } } }) }
noter("confirm", confirm "Envoyer ?")
fin()
]==])
  local sortie, code = lancer("t_ask_tg.lua", { env = TELEGRAM })
  verifie(code == 0, "code " .. tostring(code) .. " :\n" .. sortie)
  local r = rapport(sortie)
  local s = r.bouton
  verifie(s.status == "ok" and s.r == "non" and s.data == "donnée" and s.attentes == 1, "bouton : " .. json.encode(s))
  verifie(methodes(s.appels) == "sendMessage getUpdates sendMessage getUpdates answerCallbackQuery editMessageText",
    "appels : " .. methodes(s.appels))
  local q = s.appels[1].corps
  verifie(s.appels[1].url == "https://api.telegram.org/bot123:ABC-def_ghi/sendMessage" and q.chat_id == "4242"
    and q.parse_mode == "HTML" and q.text == "❓ <b>Envoyer le résumé ?</b>\n<i>Réponse attendue jusqu'à 10:00.</i>",
    "question : " .. json.encode(q))
  local clavier = q.reply_markup.inline_keyboard
  verifie(#clavier == 1 and clavier[1][1].text == "Oui" and clavier[1][1].callback_data == "luawork:1"
    and clavier[1][2].text == "Non" and clavier[1][2].callback_data == "luawork:2", "boutons : " .. json.encode(clavier))
  verifie(s.appels[2].corps.limit == 100 and s.appels[2].corps.offset == nil, "getUpdates ne doit rien consommer")
  local aide = s.appels[3].corps
  verifie(aide.text == "Réponse non comprise. Réponses possibles : oui, non." and aide.reply_parameters.message_id == 101,
    "aide : " .. json.encode(aide))
  verifie(s.appels[5].corps.callback_query_id == "d" and s.appels[5].corps.text == "Réponse reçue : Non",
    "accusé : " .. json.encode(s.appels[5].corps))
  local fin_q = s.appels[6].corps
  verifie(fin_q.message_id == 100 and fin_q.text == "❓ <b>Envoyer le résumé ?</b>\n\n✅ Non" and fin_q.reply_markup == nil,
    "question close : " .. json.encode(fin_q))
  verifie(sortie:find("  telegram : question envoyée, réponse attendue jusqu'à 10:00\n", 1, true)
    and sortie:find("  telegram : réponse non comprise, ignorée : « peut-être »\n", 1, true)
    and sortie:find("✓ ask : Envoyer le résumé %?  %(%d+ s%)  →  non\n"), "affichage :\n" .. sortie)

  s = r.libre
  verifie(s.status == "ok" and s.r == "Réunion <jeudi> & café" and methodes(s.appels) == "sendMessage getUpdates editMessageText",
    "texte libre : " .. json.encode(s))
  q = s.appels[1].corps
  verifie(q.text == "❓ <b>Objet de l'email ?</b>\n<i>Répondre à ce message.</i>\n<i>Réponse attendue jusqu'à 10:00.</i>"
    and q.reply_markup.force_reply == true, "question à texte libre : " .. json.encode(q))
  -- Close : la question ne garde que son texte et la réponse (consignes retirées)
  verifie(s.appels[3].corps.text == "❓ <b>Objet de l'email ?</b>\n\n✅ Réunion &lt;jeudi&gt; &amp; café",
    "question close : " .. s.appels[3].corps.text)

  s = r.options
  verifie(s.status == "ok" and s.r == "Archiver", "options : " .. json.encode(s))
  clavier = s.appels[1].corps.reply_markup.inline_keyboard
  verifie(#clavier == 3 and clavier[1][1].text == "Envoyer à l'équipe" and clavier[3][1].callback_data == "luawork:3",
    "un bouton par ligne : " .. json.encode(clavier))
  -- Heure limite le lendemain (23 h 30 + 2 h)
  verifie(s.appels[1].corps.text == "❓ <b>Que faire du résumé ?</b>\n<i>Toucher un bouton, ou répondre à ce message.</i>"
    .. "\n<i>Réponse attendue jusqu'au 16/01 à 01:30.</i>", s.appels[1].corps.text)
  verifie(s.appels[#s.appels].corps.text == "❓ <b>Que faire du résumé ?</b>\n\n✅ Archiver", s.appels[#s.appels].corps.text)
  verifie(sortie:find("  telegram : question envoyée, réponse attendue jusqu'au 16/01 à 01:30\n", 1, true), sortie)

  verifie(r.confirm.status == "error" and r.confirm.erreur == "annulé par l'utilisateur", "confirm : " .. json.encode(r.confirm))
  verifie(r.confirm.appels[1].corps.text == "❓ <b>Envoyer ?</b>\n<i>Réponse attendue jusqu'au 16/01 à 00:30.</i>",
    "question de confirm : " .. r.confirm.appels[1].corps.text)
  verifie(not sortie:find("ABC-def", 1, true), "le jeton ne doit jamais être affiché")
end)

test("ask : telegram, délai dépassé → réponse par défaut (question close) ou erreur ; Telegram injoignable ; question non partie → erreur", function()
  os.remove(dossier .. "/rapport.json")
  ecrire(dossier .. "/t_ask_delai.lua", NOTIF_STUB .. [==[
notify_by "telegram"
set_data "donnée"
REPONSES_TG = { '{"ok":true,"result":{"message_id":500,"date":5000}}' }
local r, m = ask { "Archiver ?", wait = "10 s", default = "non" }
noter("defaut", m)
RAPPORT.defaut.r, RAPPORT.defaut.attentes = r, ATTENTES
REPONSES_TG = { '{"ok":true,"result":{"message_id":501,"date":5001}}' }
noter("delai", select(2, ask { "Archiver ?", wait = 5 }))
set_data "donnée"
REPONSES_TG = { '{"ok":true,"result":{"message_id":502,"date":5002}}' }
UPDATES_DEFAUT = { "curl: (6) Could not resolve host: api.telegram.org (https://api.telegram.org/bot123:ABC-def_ghi/getUpdates)", false }
r, m = ask { "Archiver ?", wait = 4, default = "oui" }
noter("injoignable", m)
RAPPORT.injoignable.r = r
UPDATES_DEFAUT = nil
REPONSES_TG = { '{"ok":false,"error_code":400,"description":"Bad Request: chat not found"}' }
noter("refus", select(2, ask { "Archiver ?", default = "oui" }))
fin()
]==])
  local sortie, code = lancer("t_ask_delai.lua", { env = TELEGRAM })
  verifie(code == 0, "code " .. tostring(code) .. " :\n" .. sortie)
  local r = rapport(sortie)
  local s = r.defaut
  verifie(s.status == "ok" and s.r == "non" and s.data == "donnée" and s.attentes == 4, "par défaut : " .. json.encode(s))
  verifie(methodes(s.appels) == "sendMessage getUpdates getUpdates getUpdates getUpdates getUpdates editMessageText",
    "appels : " .. methodes(s.appels))
  verifie(s.appels[7].corps.text == "❓ <b>Archiver ?</b>\n\n⏱ Sans réponse : Non par défaut", s.appels[7].corps.text)
  verifie(sortie:find("  telegram : pas de réponse en 10 s → réponse par défaut : non\n", 1, true), sortie)
  s = r.delai
  verifie(s.status == "error" and s.erreur == "telegram : pas de réponse en 5 s"
    and s.appels[#s.appels].corps.text == "❓ <b>Archiver ?</b>\n\n⏱ Sans réponse", "délai : " .. json.encode(s))
  s = r.injoignable
  verifie(s.status == "ok" and s.r == "oui", "injoignable : " .. json.encode(s))
  verifie(sortie:find("  telegram : Telegram injoignable pendant l'attente : curl: (6) Could not resolve host: "
    .. "api.telegram.org (https://api.telegram.org/bot<jeton>/getUpdates) → réponse par défaut : oui\n", 1, true), sortie)
  verifie(r.refus.status == "error" and r.refus.erreur == "telegram : Bad Request: chat not found (400)"
    and #r.refus.appels == 1, "question refusée : " .. json.encode(r.refus))
  verifie(not sortie:find("ABC-def", 1, true), "le jeton ne doit jamais être affiché")
end)

test("ask : la question part sur le premier canal choisi qui sait en poser ; la console est sautée par le planificateur ; aucun canal → default ou erreur", function()
  os.remove(dossier .. "/rapport.json")
  local env = { TELEGRAM_TOKEN = "123:ABC-def_ghi", TELEGRAM_CHAT_ID = "4242",
                SLACK_WEBHOOK = "https://hooks.slack.com/services/T0/B0/secretXYZ" }
  local bouton = [[UPDATES = { maj({ { update_id = 1, callback_query = { id = "a", data = "luawork:1",
  message = { message_id = 1, chat = { id = 4242 } } } } }) }
]]
  ecrire(dossier .. "/t_ask_canaux.lua", NOTIF_STUB .. bouton .. [==[
notify_by "slack, telegram"
local r, m = ask "Envoyer ?"
noter("slack_telegram", m)
RAPPORT.slack_telegram.r = r
notify_by "slack"
noter("slack", select(2, ask "Envoyer ?"))
RAPPORT.slack_defaut = ask { "Envoyer ?", default = "oui" }
fin()
]==])
  local sortie, code = lancer("t_ask_canaux.lua", { env = env })
  verifie(code == 0, "code " .. tostring(code) .. " :\n" .. sortie)
  local r = rapport(sortie)
  verifie(r.slack_telegram.r == "oui" and not methodes(r.slack_telegram.appels):find("hooks", 1, true)
    and methodes(r.slack_telegram.appels):find("^sendMessage getUpdates"), "slack puis telegram : " .. json.encode(r.slack_telegram))
  verifie(r.slack.erreur == "aucun canal pour poser la question (slack : ne pose pas de questions)", "slack : " .. tostring(r.slack.erreur))
  verifie(r.slack_defaut == "oui", "slack, avec une réponse par défaut : " .. tostring(r.slack_defaut))

  -- Lancé par le planificateur (--auto) : personne au clavier, la console est sautée
  ecrire(dossier .. "/workflows/t_ask_auto.lua", NOTIF_STUB .. bouton .. [==[
every "1 day"
notify_by "console, telegram"
start_workflow "t_ask_auto"
print("R=" .. tostring((ask "Envoyer ?")))
end_workflow()
]==])
  sortie, code = lancer("workflows/t_ask_auto.lua --auto", { env = env })
  verifie(code == 0 and sortie:find("R=oui", 1, true) and sortie:find("telegram : question envoyée", 1, true)
    and not sortie:find("❓", 1, true), "planificateur, console et telegram :\n" .. sortie)
  ecrire(dossier .. "/workflows/t_ask_auto2.lua", NOTIF_STUB .. [==[
every "1 day"
start_workflow "t_ask_auto2"
print("R=" .. tostring((ask { "Archiver ?", default = "non" })))
ask "Archiver ?"
end_workflow()
]==])
  sortie, code = lancer("workflows/t_ask_auto2.lua --auto", { env = env, entree = "oui\noui\n" })
  verifie(code == 1 and sortie:find("  aucun canal pour poser la question (console : personne au clavier (lancé par le "
    .. "planificateur)) → réponse par défaut : non\n", 1, true) and sortie:find("R=non", 1, true)
    and sortie:find("→  aucun canal pour poser la question (console : personne au clavier", 1, true),
    "planificateur, console seule (code " .. tostring(code) .. ") :\n" .. sortie)
end)

test("ask, confirm : la réponse est notée dans le JSON (steps, outputs) ; en reprise, une question déjà répondue n'est pas reposée (critère 43)", function()
  ecrire(dossier .. "/luaWork/outils/t_echoue.lua", 'return tool("t_echoue", function() '
    .. 'if io.open("echouer") then return fail("échec voulu") end return ok("") end)')
  ecrire(dossier .. "/workflows/t_ask_reprise.lua", 'require "luaWork"\nstart_workflow "t_ask_reprise"\nset_data "x"\n'
    .. 'local r = ask { "Choix ?", options = { "A", "B" } }\nprint("R=" .. tostring(r))\nconfirm "Sûr ?"\nt_echoue()\n'
    .. 'end_workflow()\n')
  ecrire(dossier .. "/echouer", "")
  local sortie, code = lancer("workflows/t_ask_reprise.lua", { entree = "b\noui\n" })
  os.remove(dossier .. "/echouer")
  verifie(code == 1 and sortie:find("R=B", 1, true), "1er lancement (code " .. tostring(code) .. ") :\n" .. sortie)
  local chemin = derniere("t_ask_reprise")
  local e = etat(chemin)
  local steps = e.previous.steps
  verifie(steps[2].answer == "B" and steps[3].answer == "oui" and steps[1].answer == nil, "steps : " .. json.encode(steps))
  verifie(e.outputs[steps[2].id].answer == "B" and e.outputs[steps[2].id].data == "x" and e.outputs[steps[3].id].answer == "oui",
    "outputs : " .. json.encode(e.outputs))
  sortie, code = lancer("workflows/t_ask_reprise.lua " .. chemin)
  verifie(code == 0 and sortie:find("R=B", 1, true) and not sortie:find("❓", 1, true)
    and sortie:find("↷ ask : Choix ?  (déjà fait, sortie précédente réutilisée)  →  B\n", 1, true)
    and sortie:find("↷ confirm : Sûr ?  (déjà fait, sortie précédente réutilisée)  →  oui\n", 1, true),
    "reprise (code " .. tostring(code) .. ") :\n" .. sortie)
  verifie(statuts(etat(chemin)) == "↷ ↷ ↷ ok", statuts(etat(chemin)))
end)

test("bibliothèque : require \"<son dossier>\", quel que soit son nom ; ses modules passent avant ceux installés ailleurs", function()
  systeme.creer_dossier(dossier .. "/ailleurs")   -- modules de même nom placés avant elle dans LUA_PATH
  for _, nom in ipairs({ "json", "systeme", "env", "mime", "planning", "registre", "declencheurs", "imap" }) do
    ecrire(dossier .. "/ailleurs/" .. nom .. ".lua", 'error("module étranger chargé : ' .. nom .. '")')
  end
  ecrire(dossier .. "/t_biblio.lua", 'require "autre_nom"\nrequire "mime"\nrequire "imap"\nset_data "x"\nshow()\n'
    .. 'print("BIBLIO OK")\n')
  assert(os.rename(dossier .. "/luaWork", dossier .. "/autre_nom"))
  local sortie, code = lancer("t_biblio.lua", { lua_path = "ailleurs/?.lua;;" })
  assert(os.rename(dossier .. "/autre_nom", dossier .. "/luaWork"))
  verifie(code == 0 and sortie:find("BIBLIO OK", 1, true), "code " .. tostring(code) .. " :\n" .. sortie)
end)

-- Déclencheurs (EF14) -----------------------------------------------------------------------------------------------
-- Horloge des workflows de test : décalée du nombre de secondes écrit dans horloge.txt (un fichier tout juste créé
-- devient « stable », un délai après échec s'écoule…)
ecrire(dossier .. "/t_horloge.lua", [==[
local f = io.open("horloge.txt", "rb")
local decalage = f and tonumber(f:read("a")) or 0
if f then f:close() end
local os_time = os.time
os.time = function(t) if t then return os_time(t) end return os_time() + decalage end
]==])
local function horloge(secondes) ecrire(dossier .. "/horloge.txt", tostring(secondes)) end

-- Date de modification d'un fichier : il y a tant de secondes (négatif : dans le futur)
local function dater(chemin, secondes)
  local t = os.time() - secondes
  if systeme.windows then
    systeme.executer(("powershell -NoProfile -Command \"(Get-Item -LiteralPath '%s').LastWriteTimeUtc = "
      .. "[DateTimeOffset]::FromUnixTimeSeconds(%d).UtcDateTime\""):format(chemin:gsub("/", "\\"), t))
  else
    systeme.executer(("touch -d @%d %s"):format(t, q(chemin)))
  end
end

-- Outil de test : échoue si son argument est vrai, sinon transmet data
ecrire(dossier .. "/luaWork/outils/t_si.lua",
  'return tool("t_si", function(input, echouer) if echouer then return fail("échec voulu") end return ok(input.data) end)')

-- Workflow de test à déclencheur : affiche son entrée (ENTREE=<JSON sur une ligne>), puis exécute corps
local function declenche(nom, declaration, corps)
  ecrire(dossier .. "/workflows/" .. nom .. ".lua", 'require "t_horloge"\nrequire "luaWork"\n' .. declaration
    .. '\nlocal entree = start_workflow "' .. nom .. '"\n'
    .. 'print("ENTREE=" .. (require("json").encode(entree):gsub("%s*\\n%s*", " ")))\n' .. (corps or "")
    .. '\nend_workflow()\n')
end
local function entree_de(sortie) return sortie:match("ENTREE=([^\n]*)") end
local function decl(nom) return (planif(nom) or {}).trigger or {} end

test("déclencheurs : mal placés, en double, options ou configuration invalides → erreur dès l'appel", function()
  local cas = {
    { 'start_workflow "t_normal"\nevery_new_file "x"', "t_decl_err.lua:3: every_new_file doit être appelé avant start_workflow" },
    { 'set_data "x"\nevery_new_file "x"', "every_new_file doit être appelé avant le premier outil" },
    { 'every_new_file { "x", when = 3 }', "every_new_file : when : une fonction est attendue" },
    { 'every_new_file { "x", motif = "*.pdf" }', "every_new_file : option inconnue : motif (possibles : at_most, check, "
      .. "days, existing, failed_to, hours, move_to, pattern, recursive, when)" },
    { "every_new_file()", 'every_new_file : dossier manquant : every_new_file "~/dossier"' },
    { 'every_new_file { "x", pattern = 3 }', "every_new_file : pattern : un motif est un texte" },
    { 'every_new_file { "x", recursive = "oui" }', "every_new_file : recursive : true ou false" },
    { 'every_new_file { "x", check = "bientôt" }', 'every_new_file : check : durée non comprise : "bientôt"' },
    { 'every_new_file { "x", hours = "8h-20h" }', 'every_new_file : hours : heures non comprises : "8h-20h"' },
    { 'every_new_file { "x", days = "Lun-Ven" }', 'every_new_file : days : jours non compris : "Lun-Ven"' },
    { "every_new_email()", "every_new_email : IMAP_SERVEUR, IMAP_USER, IMAP_MDP manquant (fichier .env)" },
    { 'every_new_email "INBOX"', "every_new_email : pas d'argument principal" },
    { 'every_telegram_command "/resume"', "every_telegram_command : TELEGRAM_TOKEN, TELEGRAM_CHAT_ID manquant (fichier .env)" },
    { 'every_new_line { "j.log", match = "[a" }', "every_new_line : match : motif invalide" },
    { 'every_condition "x"', "every_condition : fonction manquante" },
    { 'every_success_of { "a", "b" }', "every_success_of : option inconnue : 2" },
    { 'every_new_file "x"\nset_data "y"', "every_new_file doit être suivi de start_workflow, avant le premier outil" },
    { 'every_new_file "x"\nstart_workflow("t_e", "entrée")',
      "avec every_new_file, l'entrée du workflow est ce qui l'a déclenché : ne pas en passer à start_workflow" },
    { 'every_success_of "t_e"\nstart_workflow "t_e"', "every_success_of : un workflow ne peut pas suivre ses propres réussites" },
  }
  for i, c in ipairs(cas) do
    ecrire(dossier .. "/t_decl_err.lua", 'require "luaWork"\n' .. c[1] .. '\nprint("APRES")\n')
    local sortie, code = lancer("t_decl_err.lua")
    verifie(code ~= 0 and not sortie:find("APRES", 1, true) and sortie:find(c[2], 1, true), "cas " .. i .. " :\n" .. sortie)
  end
  verifie(#executions("t_e") == 0 and not lire(dossier .. "/workflows/executions/t_e.lock"), "rien ne doit être écrit")
end)

test("every_new_file : l'existant sert de référence ; un fichier par exécution, le plus ancien d'abord, entrée et valeur "
  .. "rendue ; motifs, sous-dossiers, cachés, temporaires, en cours d'écriture ignorés ; rien de nouveau → arrêt sans rien "
  .. "écrire ; fichier renommé = nouveau (critères 44, 46)", function()
  local B = dossier .. "/boite"
  systeme.creer_dossier(B .. "/sous/.cache")
  for _, nom in ipairs({ "ancien.txt", "sous/ancien2.txt" }) do ecrire(B .. "/" .. nom, "x") end
  horloge(120)
  declenche("t_nf", 'every_new_file { "boite", pattern = { "*.txt", "*.MD" }, recursive = true }',
    'print("DATA=" .. previous.data)')
  local sortie, code = lancer("workflows/t_nf.lua --auto")
  verifie(code == 0 and sortie == "◷ t_nf : première vérification ; l'état présent sert de référence (every_new_file boite)\n",
    "première activation :\n" .. sortie)
  verifie(#executions("t_nf") == 0, "aucune exécution à la première activation")
  verifie(table.concat(decl("t_nf").cursor.files, ",") == "ancien.txt,sous/ancien2.txt", json.encode(decl("t_nf")))
  local avant = lire(dossier .. "/workflows/executions/last_run.json")
  verifie(lancer("workflows/t_nf.lua --auto") == "", "rien de nouveau : --auto doit être muet")
  sortie = lancer("workflows/t_nf.lua --now")
  verifie(sortie == "◷ t_nf : rien de nouveau (every_new_file boite)\n", "--now sans événement :\n" .. sortie)
  verifie(lire(dossier .. "/workflows/executions/last_run.json") == avant and #executions("t_nf") == 0, "rien ne doit être écrit")

  -- Nouveaux fichiers (dates échelonnées) ; ignorés : cachés, temporaires, autres motifs ; un en cours d'écriture
  local fichiers = { ["c.txt"] = 300, ["sous/a.txt"] = 200, ["d.MD"] = 100, ["b.TXT"] = 50, [".cache.txt"] = 400,
    ["sous/.cache/y.txt"] = 400, ["x.txt.part"] = 400, ["~$doc.txt"] = 400, ["notes.txt~"] = 400, ["e.pdf"] = 400,
    ["s.swp"] = 400, ["frais.txt"] = -100 }
  for nom, age in pairs(fichiers) do
    ecrire(B .. "/" .. nom, nom)
    dater(B .. "/" .. nom, age)
  end
  for n, attendu in ipairs({ "c.txt", "sous/a.txt", "d.MD", "b.TXT" }) do
    sortie, code = lancer("workflows/t_nf.lua --auto")
    verifie(code == 0 and entree_de(sortie) == '"boite/' .. attendu .. '"' and sortie:find("DATA=boite/" .. attendu, 1, true)
      and sortie:find("◆ every_new_file : " .. attendu, 1, true), "exécution " .. n .. " : " .. attendu .. " attendu :\n" .. sortie)
  end
  local e = etat(derniere("t_nf"))
  verifie(e.input == "boite/b.TXT" and e.trigger.type == "every_new_file" and e.trigger.event == "b.TXT"
    and e.trigger.advance == "b.TXT" and e.trigger.source == "every_new_file boite pattern=*.md,*.txt recursive",
    "JSON d'exécution : " .. json.encode(e.trigger))
  sortie = lancer("workflows/t_nf.lua")
  verifie(sortie == "◷ t_nf : rien de nouveau (every_new_file boite : 1 fichier(s) en cours d'écriture)\n", sortie)
  verifie(#executions("t_nf") == 4, "4 exécutions attendues")

  -- Un fichier supprimé sort du curseur ; renommé, c'est un nouveau fichier
  os.remove(B .. "/c.txt")
  assert(os.rename(B .. "/sous/a.txt", B .. "/sous/a2.txt"))
  sortie = lancer("workflows/t_nf.lua --auto")
  verifie(entree_de(sortie) == '"boite/sous/a2.txt"', "fichier renommé :\n" .. sortie)
  local noms = table.concat(decl("t_nf").cursor.files, ",")
  verifie(not noms:find("c.txt", 1, true) and not noms:find("sous/a.txt", 1, true) and noms:find("sous/a2.txt", 1, true), noms)

  -- existing = true : les fichiers déjà là sont traités ; dossier absent : vérification impossible
  systeme.creer_dossier(dossier .. "/boite2")
  ecrire(dossier .. "/boite2/vieux.txt", "v")
  declenche("t_nf2", 'every_new_file { "boite2", existing = true }')
  verifie(entree_de(lancer("workflows/t_nf2.lua --auto")) == '"boite2/vieux.txt"', "existing = true")
  declenche("t_nf3", 'every_new_file "absent"')
  sortie, code = lancer("workflows/t_nf3.lua")
  verifie(code == 0 and sortie == "⚠ t_nf3 : vérification impossible : dossier absent : absent\n", sortie)
end)

test("every_new_file : un fichier passé en argument au script remplace le prochain nouveau fichier, aussitôt ; "
  .. "curseur intact, pas de move_to, un échec n'est pas compté ; fichier absent → erreur (critère 67)", function()
  local M = dossier .. "/manuel"
  systeme.creer_dossier(M)
  ecrire(M .. "/deja.txt", "d")
  ecrire(dossier .. "/ailleurs.log", "a")
  horloge(120)
  declenche("t_man", 'every_new_file { "manuel", move_to = "Traités" }',
    't_si(io.open("echec_man") ~= nil)')
  ecrire(dossier .. "/echec_man", "")
  local sortie, code = lancer("workflows/t_man.lua ailleurs.log")
  verifie(code ~= 0 and entree_de(sortie) == json.encode(dossier .. "/ailleurs.log")
    and sortie:find("◆ every_new_file : " .. dossier .. "/ailleurs.log (imposé en argument)", 1, true),
    "fichier imposé, en échec :\n" .. sortie)
  verifie(decl("t_man").cursor == nil and decl("t_man").attempts == nil, "échec compté : " .. json.encode(decl("t_man")))
  os.remove(dossier .. "/echec_man")
  sortie, code = lancer("workflows/t_man.lua " .. q(M .. "/deja.txt"))
  verifie(code == 0 and entree_de(sortie) == json.encode(M .. "/deja.txt"), "fichier imposé, réussite :\n" .. sortie)
  verifie(lire(M .. "/deja.txt") == "d" and decl("t_man").cursor == nil, "move_to ou curseur touchés")
  verifie(#executions("t_man") == 2, "2 exécutions attendues")
  sortie, code = lancer("workflows/t_man.lua absent.log")
  verifie(code ~= 0 and sortie:find("every_new_file : fichier introuvable : " .. dossier .. "/absent.log", 1, true)
    and #executions("t_man") == 2, "fichier absent :\n" .. sortie)
  -- Sans argument : le déclencheur reprend son cours (avec move_to, les fichiers présents sont traités)
  sortie = lancer("workflows/t_man.lua")
  verifie(entree_de(sortie) == '"manuel/deja.txt"' and lire(M .. "/Traités/deja.txt") == "d"
    and #executions("t_man") == 3, "sans argument :\n" .. sortie)
end)

test("every_pr_comment : référence à la première activation, un commentaire de PR par exécution, ni issues ni "
  .. "commentaires de comment_pr ; pr, contains ; every_open_pr_comment et head ; options invalides ; GitHub "
  .. "injoignable (critère 70)", function()
  if systeme.windows then return end
  ecrire(dossier .. "/faux_gh_com", [==[#!/bin/sh
d="$(dirname "$0")"
for a in "$@"; do printf '[%s]' "$a" >> "$d/gh_com_appels.txt"; done; echo >> "$d/gh_com_appels.txt"
[ -f "$d/gh_panne" ] && { echo "HTTP 502" >&2; exit 1; }
if [ "$1 $2" = "pr view" ]; then
  echo "hint: if you need to wait for this pull request, use gh event listen" >&2
  [ "$3" = 12 ] && { echo "pas du json"; exit 0; }
  case "$3" in 8) etat=MERGED; tete=agent/x;; 9) etat=OPEN; tete=feature/y;; *) etat=OPEN; tete=agent/x;; esac
  echo '{"headRefName":"'"$tete"'","baseRefName":"beta","state":"'"$etat"'","title":"Titre '"$3"'"}'
elif [ "$2" = "--paginate" ]; then cat "$d/gh_com.jsonl" 2>/dev/null; else cat "$d/gh_max.txt"; fi
]==])
  systeme.executer("chmod +x " .. q(dossier .. "/faux_gh_com"))
  local env_g = { GH = dossier .. "/faux_gh_com" }
  local function com(id, pr, auteur, corps, genre)
    return ('{"id":%d,"author":"%s","body":%s,"url":"https://github.com/o/r/%s/%d#issuecomment-%d",'
      .. '"created_at":"2026-12-22T10:%02d:00Z"}\n'):format(id, auteur, json.encode(corps), genre or "pull", pr, id, id % 60)
  end
  ecrire(dossier .. "/gh_max.txt", "100\n")
  os.remove(dossier .. "/gh_com.jsonl")
  declenche("t_prc", 'every_pr_comment "o/r"')
  local sortie, code = lancer("workflows/t_prc.lua", { env = env_g })
  verifie(code == 0 and sortie:find("première vérification", 1, true) and #executions("t_prc") == 0
    and decl("t_prc").cursor.id == 100, "première activation :\n" .. sortie .. json.encode(decl("t_prc")))
  ecrire(dossier .. "/gh_com.jsonl", com(90, 5, "alice", "vieux") .. com(101, 5, "alice", "Merci")
    .. com(102, 7, "alice", "une issue", "issues") .. com(103, 6, "moi", "Revue\n\n<!-- luawork -->")
    .. com(104, 6, "bob", "@agent corrige"))
  sortie = lancer("workflows/t_prc.lua", { env = env_g })
  local e = entree_de(sortie) or ""
  verifie(e:find('"id": 101', 1, true) and e:find('"pr": 5', 1, true) and e:find('"author": "alice"', 1, true)
    and e:find('"body": "Merci"', 1, true) and sortie:find("◆ every_pr_comment : #5 @alice : Merci", 1, true)
    and e:find('"head": "agent/x"', 1, true) and e:find('"base": "beta"', 1, true) and e:find('"state": "OPEN"', 1, true)
    and e:find('"title": "Titre 5"', 1, true),
    "1er commentaire :\n" .. sortie)
  sortie = lancer("workflows/t_prc.lua", { env = env_g })
  verifie((entree_de(sortie) or ""):find('"id": 104', 1, true), "2e commentaire (issue et comment_pr ignorés) :\n" .. sortie)
  sortie = lancer("workflows/t_prc.lua", { env = env_g })
  verifie(sortie:find("rien de nouveau", 1, true) and #executions("t_prc") == 2, "rien de nouveau :\n" .. sortie)
  local appels = lire(dossier .. "/gh_com_appels.txt") or ""
  verifie(appels:find("[api][repos/o/r/issues/comments?per_page=1&sort=created&direction=desc][--jq]", 1, true)
    and appels:find("[api][--paginate][repos/o/r/issues/comments?per_page=100&sort=created&direction=asc&since=", 1, true)
    and appels:find("[pr][view][5][--repo][o/r][--json][headRefName,baseRefName,state,title]", 1, true),
    "appels de gh :\n" .. appels)

  -- une PR, contains (majuscules indifférentes)
  declenche("t_prc2", 'every_pr_comment { "o/r", pr = 6, contains = "@AGENT" }')
  sortie = lancer("workflows/t_prc2.lua", { env = env_g })
  verifie(decl("t_prc2").cursor.id == 104, "première activation (pr) : " .. json.encode(decl("t_prc2")))
  ecrire(dossier .. "/gh_com.jsonl", com(105, 6, "carol", "rien à voir") .. com(106, 6, "carol", "Hey @Agent, regarde")
    .. com(107, 8, "carol", "@agent autre PR"))
  sortie = lancer("workflows/t_prc2.lua", { env = env_g })
  verifie((entree_de(sortie) or ""):find('"id": 106', 1, true), "pr et contains :\n" .. sortie)
  verifie((lire(dossier .. "/gh_com_appels.txt") or ""):find("[api][--paginate][repos/o/r/issues/6/comments?per_page=100&since=", 1, true),
    "lecture de la seule PR 6")
  sortie = lancer("workflows/t_prc2.lua", { env = env_g })
  verifie(sortie:find("rien de nouveau", 1, true), "107 (autre PR) ignoré :\n" .. sortie)

  -- every_open_pr_comment, head : PR fusionnée (8) et autre branche (9) écartées, sans relecture ensuite
  ecrire(dossier .. "/gh_max.txt", "107\n")
  declenche("t_prc3", 'every_open_pr_comment { "o/r", head = "agent/*" }')
  lancer("workflows/t_prc3.lua", { env = env_g })
  ecrire(dossier .. "/gh_com.jsonl", com(108, 8, "dan", "sur une PR fusionnée") .. com(109, 9, "dan", "autre branche")
    .. com(110, 6, "dan", "Pourquoi ce changement ?") .. com(111, 9, "dan", "encore l'autre branche"))
  sortie = lancer("workflows/t_prc3.lua", { env = env_g })
  verifie((entree_de(sortie) or ""):find('"id": 110', 1, true) and #executions("t_prc3") == 1,
    "PR ouverte agent/* seule :\n" .. sortie)
  sortie = lancer("workflows/t_prc3.lua", { env = env_g })
  verifie(sortie:find("rien de nouveau", 1, true) and #executions("t_prc3") == 1 and decl("t_prc3").cursor.id == 111,
    "écartés passés par le curseur :\n" .. sortie .. json.encode(decl("t_prc3")))
  -- réponse illisible de gh pr view : vérification impossible, le commentaire n'est pas écarté
  ecrire(dossier .. "/gh_com.jsonl", com(112, 12, "eve", "question ?"))
  sortie, code = lancer("workflows/t_prc3.lua", { env = env_g })
  verifie(code == 0 and sortie:find("vérification impossible : PR #12 : réponse illisible", 1, true)
    and decl("t_prc3").cursor.id == 111, "PR illisible :\n" .. sortie .. json.encode(decl("t_prc3")))
  ecrire(dossier .. "/t_prc_err.lua", 'require "luaWork"\nevery_open_pr_comment { "o/r", head = 3 }\n')
  sortie, code = lancer("t_prc_err.lua", { env = env_g })
  verifie(code ~= 0 and sortie:find("every_open_pr_comment : head : un motif de branche", 1, true), sortie)

  -- GitHub injoignable : vérification impossible, rien d'exécuté
  ecrire(dossier .. "/gh_panne", "")
  sortie, code = lancer("workflows/t_prc2.lua", { env = env_g })
  verifie(code == 0 and sortie:find("vérification impossible : GitHub injoignable", 1, true), "panne :\n" .. sortie)
  os.remove(dossier .. "/gh_panne")

  -- options invalides
  for i, c in ipairs({ { 'every_pr_comment "x"', 'dépôt invalide : every_pr_comment "propriétaire/dépôt"' },
                       { 'every_pr_comment { "o/r", pr = "abc" }', "pr : un numéro de pull request est attendu" },
                       { 'every_pr_comment { "o/r", contains = "" }', "contains : un texte" },
                       { 'every_pr_comment { "o/r", author = {} }', "author : un nom de compte GitHub" } }) do
    ecrire(dossier .. "/t_prc_err.lua", 'require "luaWork"\n' .. c[1] .. '\n')
    sortie, code = lancer("t_prc_err.lua", { env = env_g })
    verifie(code ~= 0 and sortie:find(c[2], 1, true), "cas " .. i .. " :\n" .. sortie)
  end
end)

test("every_new_issue : référence à la première activation, une issue ouverte par exécution, ni PR ni issue fermée ; "
  .. "label, author, contains ; écartées passées par le curseur ; GitHub injoignable ; options invalides", function()
  if systeme.windows then return end
  ecrire(dossier .. "/faux_gh_iss", [==[#!/bin/sh
d="$(dirname "$0")"
for a in "$@"; do printf '[%s]' "$a" >> "$d/gh_iss_appels.txt"; done; echo >> "$d/gh_iss_appels.txt"
[ -f "$d/gh_panne" ] && { echo "HTTP 502" >&2; exit 1; }
echo "hint: bruit sur stderr" >&2
case "$2" in *per_page=1) echo 50;; *) cat "$d/gh_iss.jsonl" 2>/dev/null;; esac
]==])
  systeme.executer("chmod +x " .. q(dossier .. "/faux_gh_iss"))
  local env_i = { GH = dossier .. "/faux_gh_iss" }
  local function iss(n, auteur, titre, corps, etat, labels)
    return json.encode({ number = n, author = auteur, title = titre, body = corps, state = etat or "open",
      url = "https://github.com/o/r/issues/" .. n, labels = labels or {}, created_at = "2026-12-22T10:00:00Z" })
      :gsub("\n%s*", "") .. "\n"   -- une ligne par issue, comme gh --jq
  end
  os.remove(dossier .. "/gh_iss.jsonl")
  declenche("t_iss", 'every_new_issue "o/r"')
  local sortie, code = lancer("workflows/t_iss.lua", { env = env_i })
  verifie(code == 0 and sortie:find("première vérification", 1, true) and #executions("t_iss") == 0
    and decl("t_iss").cursor.number == 50, "première activation :\n" .. sortie .. json.encode(decl("t_iss")))
  -- 49 : ancienne ; 51 : fermée ; 52 : retenue ; 53 : postée par luaWork ; 54 : retenue (l'API rend la plus récente d'abord)
  ecrire(dossier .. "/gh_iss.jsonl", iss(54, "bob", "Question", "Pourquoi ?") .. iss(53, "moi", "x", "y\n<!-- luawork -->")
    .. iss(52, "alice", "Bouton cassé", "Le bouton\nne marche pas", "open", { "bug" }) .. iss(51, "alice", "fermée", "", "closed")
    .. iss(49, "alice", "vieille", ""))
  sortie = lancer("workflows/t_iss.lua", { env = env_i })
  local e = entree_de(sortie) or ""
  verifie(e:find('"issue": 52', 1, true) and e:find('"author": "alice"', 1, true) and e:find('"title": "Bouton cassé"', 1, true)
    and e:find('"labels": %[%s*"bug"%s*%]') and sortie:find("◆ every_new_issue : #52 @alice : Bouton cassé", 1, true),
    "1re issue :\n" .. sortie)
  sortie = lancer("workflows/t_iss.lua", { env = env_i })
  verifie((entree_de(sortie) or ""):find('"issue": 54', 1, true), "2e issue (53 de luaWork ignorée) :\n" .. sortie)
  sortie = lancer("workflows/t_iss.lua", { env = env_i })
  verifie(sortie:find("rien de nouveau", 1, true) and #executions("t_iss") == 2 and decl("t_iss").cursor.number == 54,
    "rien de nouveau :\n" .. sortie .. json.encode(decl("t_iss")))
  local appels = lire(dossier .. "/gh_iss_appels.txt") or ""
  verifie(appels:find("[api][repos/o/r/issues?state=all&sort=created&direction=desc&per_page=1][--jq][.[0].number // 0]", 1, true)
    and appels:find("[api][repos/o/r/issues?state=all&sort=created&direction=desc&per_page=100][--jq][.[] | select(.pull_request == null)", 1, true),
    "appels de gh :\n" .. appels)

  -- label (majuscules indifférentes), author, contains (titre ou corps)
  declenche("t_iss2", 'every_new_issue { "o/r", label = { "Agent", "urgent" }, author = "carol", contains = "@AGENT" }')
  lancer("workflows/t_iss2.lua", { env = env_i })
  ecrire(dossier .. "/gh_iss.jsonl", iss(58, "carol", "@agent fais-le", "", "open", { "agent" })
    .. iss(57, "dan", "@agent", "", "open", { "agent" }) .. iss(56, "carol", "rien", "sans mention", "open", { "agent" })
    .. iss(55, "carol", "@agent sans label", ""))
  sortie = lancer("workflows/t_iss2.lua", { env = env_i })
  verifie((entree_de(sortie) or ""):find('"issue": 58', 1, true) and decl("t_iss2").cursor.number == 58,
    "filtres :\n" .. sortie .. json.encode(decl("t_iss2")))
  sortie = lancer("workflows/t_iss2.lua", { env = env_i })
  verifie(sortie:find("rien de nouveau", 1, true) and #executions("t_iss2") == 1, "écartées passées :\n" .. sortie)

  ecrire(dossier .. "/gh_panne", "")
  sortie, code = lancer("workflows/t_iss.lua", { env = env_i })
  os.remove(dossier .. "/gh_panne")
  verifie(code == 0 and sortie:find("vérification impossible : GitHub injoignable", 1, true), "panne :\n" .. sortie)

  for i, c in ipairs({ { 'every_new_issue "x"', 'dépôt invalide : every_new_issue "propriétaire/dépôt"' },
                       { 'every_new_issue { "o/r", label = "" }', "label : un nom de label" },
                       { 'every_new_issue { "o/r", contains = 3 }', "contains : un texte" },
                       { 'every_new_issue { "o/r", author = {} }', "author : un nom de compte GitHub" } }) do
    ecrire(dossier .. "/t_iss_err.lua", 'require "luaWork"\n' .. c[1] .. '\n')
    sortie, code = lancer("t_iss_err.lua", { env = env_i })
    verifie(code ~= 0 and sortie:find(c[2], 1, true), "cas " .. i .. " :\n" .. sortie)
  end
end)

test("every_dependabot_alert : référence, un événement par paquet et fichier, filtres (severity, scope, ignore), "
  .. "curseur sans saut, alerte imposée, alertes désactivées, options invalides", function()
  if systeme.windows then return end
  ecrire(dossier .. "/faux_gh_dep", [==[#!/bin/sh
d="$(dirname "$0")"
for a in "$@"; do printf '[%s]' "$a" >> "$d/gh_dep_appels.txt"; done; echo >> "$d/gh_dep_appels.txt"
[ -f "$d/gh_dep_off" ] && { echo "gh: Dependabot alerts are disabled for this repository. (HTTP 403)" >&2; exit 1; }
case "$*" in *per_page=1\ *) echo 50;; *) cat "$d/gh_dep.jsonl" 2>/dev/null;; esac
]==])
  systeme.executer("chmod +x " .. q(dossier .. "/faux_gh_dep"))
  local env_d = { GH = dossier .. "/faux_gh_dep" }
  local function al(n, eco, paquet, fichier, gravite, portee, corrige)
    return json.encode({ number = n, state = "open", url = "https://github.com/o/r/security/dependabot/" .. n,
      ecosystem = eco, package = paquet, manifest = fichier, severity = gravite, scope = portee,
      relationship = "direct", ghsa = "GHSA-" .. n, summary = "faille " .. n, description = "détail " .. n,
      cwes = {}, references = { "https://exemple.invalid/" .. n }, vulnerable_range = "< 2.0", patched = corrige,
      created_at = "2026-12-30T10:00:00Z" }):gsub("\n%s*", "") .. "\n"
  end
  os.remove(dossier .. "/gh_dep.jsonl")
  declenche("t_dep", 'every_dependabot_alert { "o/r", severity = "medium", scope = "runtime", ignore = "theme/" }')
  local sortie, code = lancer("workflows/t_dep.lua", { env = env_d })
  verifie(code == 0 and sortie:find("première vérification", 1, true) and #executions("t_dep") == 0
    and decl("t_dep").cursor.number == 50, "première activation :\n" .. sortie .. json.encode(decl("t_dep")))

  -- 49 : ancienne ; 51 et 53 : même paquet, même fichier ; 52 : développement ; 55 : thème ignoré ; 56 : low
  ecrire(dossier .. "/gh_dep.jsonl", al(49, "npm", "vieux", "package-lock.json", "high", "runtime")
    .. al(51, "npm", "lodash", "package-lock.json", "high", "runtime", "4.17.21")
    .. al(52, "npm", "vite", "package-lock.json", "critical", "development", "5.0.1")
    .. al(53, "npm", "lodash", "package-lock.json", "medium", "runtime", "4.17.21")
    .. al(54, "composer", "laravel/framework", "composer.json", "high", nil)
    .. al(55, "npm", "tinymce", "theme/package-lock.json", "critical", "runtime")
    .. al(56, "npm", "petit", "package-lock.json", "low", "runtime"))
  sortie = lancer("workflows/t_dep.lua", { env = env_d })
  local e = entree_de(sortie) or ""
  verifie(e:find('"package": "lodash"', 1, true) and e:find('"numbers": %[ 51, 53 %]') and e:find('"severity": "high"', 1, true)
    and e:find('"slug": "lodash"', 1, true) and e:find('"patched": %[ "4.17.21" %]') and e:find('"ghsa": "GHSA-53"', 1, true)
    and e:find('"text": "Paquet npm lodash, dans package-lock.json (dépendance direct, runtime) : 2 alertes Dependabot, '
      .. 'gravité maximale high.\\n\\n- #51 high (GHSA-51) : faille 51\\n  versions touchées : < 2.0 ; corrigée en : 4.17.21'
      .. '\\n  détail 51\\n  https://github.com/o/r/security/dependabot/51\\n\\n- #53 medium', 1, true)
    and sortie:find("◆ every_dependabot_alert : npm lodash (package-lock.json) : 2 alertes, high → 4.17.21", 1, true),
    "1er paquet :\n" .. sortie)
  sortie = lancer("workflows/t_dep.lua", { env = env_d })
  e = entree_de(sortie) or ""
  verifie(e:find('"package": "laravel/framework"', 1, true) and e:find('"slug": "laravel-framework"', 1, true)
    and e:find('"numbers": %[ 54 %]'), "2e paquet (portée inconnue gardée) :\n" .. sortie)
  sortie = lancer("workflows/t_dep.lua", { env = env_d })
  verifie(sortie:find("rien de nouveau", 1, true) and #executions("t_dep") == 2 and decl("t_dep").cursor.number == 56
    and decl("t_dep").cursor.done == nil, "rien de nouveau :\n" .. sortie .. json.encode(decl("t_dep")))
  local appels = lire(dossier .. "/gh_dep_appels.txt") or ""
  verifie(appels:find("[api][repos/o/r/dependabot/alerts?sort=created&direction=desc&per_page=1][--jq][.[0].number // 0]", 1, true)
    and appels:find("[api][--paginate][repos/o/r/dependabot/alerts?state=open&per_page=100][--jq][.[] | {number,", 1, true),
    "appels de gh :\n" .. appels)

  -- paquets entremêlés (57 a, 58 b, 59 a) : a d'abord, b n'est pas sauté
  ecrire(dossier .. "/gh_dep.jsonl", al(57, "npm", "a", "web/package-lock.json", "high", "runtime")
    .. al(58, "npm", "b", "package-lock.json", "high", "runtime") .. al(59, "npm", "a", "web/package-lock.json", "high", "runtime"))
  sortie = lancer("workflows/t_dep.lua", { env = env_d })
  e = entree_de(sortie) or ""
  verifie(e:find('"numbers": %[ 57, 59 %]') and e:find('"slug": "a-web"', 1, true), "paquet a :\n" .. sortie)
  sortie = lancer("workflows/t_dep.lua", { env = env_d })
  verifie((entree_de(sortie) or ""):find('"numbers": %[ 58 %]'), "paquet b :\n" .. sortie .. json.encode(decl("t_dep")))
  sortie = lancer("workflows/t_dep.lua", { env = env_d })
  verifie(sortie:find("rien de nouveau", 1, true) and decl("t_dep").cursor.number == 59 and decl("t_dep").cursor.done == nil,
    "tout traité :\n" .. sortie .. json.encode(decl("t_dep")))

  -- alerte imposée : son paquet, avec ses autres alertes ouvertes du même fichier ; curseur intact
  sortie = lancer("workflows/t_dep.lua 59", { env = env_d })
  verifie((entree_de(sortie) or ""):find('"numbers": %[ 57, 59 %]'), "alerte imposée :\n" .. sortie)
  sortie = lancer("workflows/t_dep.lua 99", { env = env_d })
  verifie(sortie:find("alerte Dependabot #99 introuvable ou plus ouverte", 1, true), sortie)
  verifie(decl("t_dep").cursor.number == 59, "curseur intact après l'alerte imposée")

  ecrire(dossier .. "/gh_dep_off", "")
  sortie, code = lancer("workflows/t_dep.lua", { env = env_d })
  os.remove(dossier .. "/gh_dep_off")
  verifie(code == 0 and sortie:find("vérification impossible : alertes Dependabot désactivées sur o/r", 1, true),
    "désactivées :\n" .. sortie)

  for i, c in ipairs({ { 'every_dependabot_alert "x"', 'dépôt invalide : every_dependabot_alert "propriétaire/dépôt"' },
                       { 'every_dependabot_alert { "o/r", severity = "grave" }', "severity : low, medium, high ou critical" },
                       { 'every_dependabot_alert { "o/r", scope = "prod" }', 'scope : "runtime" ou "development"' },
                       { 'every_dependabot_alert { "o/r", ignore = {} }', "ignore : un début de chemin" },
                       { 'every_dependabot_alert { "o/r", ecosystem = 3 }', "ecosystem : un écosystème" } }) do
    ecrire(dossier .. "/t_dep_err.lua", 'require "luaWork"\n' .. c[1] .. '\n')
    sortie, code = lancer("t_dep_err.lua", { env = env_d })
    verifie(code ~= 0 and sortie:find(c[2], 1, true), "cas " .. i .. " :\n" .. sortie)
  end
end)

test("plusieurs déclencheurs (OR) : every_new_issue ou every_issue_comment, un curseur chacun, un événement par "
  .. "exécution, nom du déclencheur rendu ; when refuse (curseur passé) ; read_issue (fil, réponses de luaWork "
  .. "nettoyées) ; issue imposée en argument", function()
  if systeme.windows then return end
  ecrire(dossier .. "/faux_gh_sup", [==[#!/bin/sh
d="$(dirname "$0")"
for a in "$@"; do printf '[%s]' "$a" >> "$d/gh_sup_appels.txt"; done; echo >> "$d/gh_sup_appels.txt"
if [ "$1" = api ]; then
  case "$2" in
    --paginate) cat "$d/gh_com.jsonl" 2>/dev/null;;
    *"/issues/comments?per_page=1&"*) echo 100;;
    *"&per_page=1") echo 50;;
    *"issues?state=all"*) cat "$d/gh_iss.jsonl" 2>/dev/null;;
    */issues/61) echo '{"number":61,"author":"client","title":"Ancienne","body":"b","url":"u61","state":"open","labels":[],"created_at":"t","pr":false}';;
    */issues/62) echo '{"number":62,"author":"client","title":"PR","body":"","url":"u62","state":"open","labels":[],"created_at":"t","pr":true}';;
    *) echo "Not Found" >&2; exit 1;;
  esac
elif [ "$1 $2" = "issue view" ]; then
  case "$*" in
    *comments*) cat "$d/gh_fil.json";;
    *) [ "$3" = 60 ] && etat=CLOSED || etat=OPEN
       echo '{"state":"'"$etat"'","title":"Titre '"$3"'","labels":[{"name":"bug"}],"author":{"login":"client"}}';;
  esac
fi
]==])
  systeme.executer("chmod +x " .. q(dossier .. "/faux_gh_sup"))
  local env_s = { GH = dossier .. "/faux_gh_sup" }
  local function iss(n, auteur, titre)
    return json.encode({ number = n, author = auteur, title = titre, body = "corps " .. n, state = "open",
      url = "https://github.com/o/r/issues/" .. n, labels = {}, created_at = "2026-12-22T10:00:00Z" }):gsub("\n%s*", "") .. "\n"
  end
  local function com(id, n, auteur, corps, genre)
    return ('{"id":%d,"author":"%s","body":%s,"url":"https://github.com/o/r/%s/%d#issuecomment-%d",'
      .. '"created_at":"2026-12-22T10:%02d:00Z"}\n'):format(id, auteur, json.encode(corps), genre or "issues", n, id, id % 60)
  end
  ecrire(dossier .. "/gh_fil.json", json.encode({ number = 52, url = "u52", title = "Bouton cassé", author = { login = "client" },
    state = "OPEN", labels = { { name = "bug" } }, body = "Le bouton ne marche pas", createdAt = "2026-12-22T10:00:00Z",
    comments = { { author = { login = "bot" }, body = "🤖 **luaWork** · `t_sup` · bug\n\nQuelle page ?\n\n<!-- luawork -->\n",
                   createdAt = "2026-12-22T10:05:00Z", url = "c1" },
                 { author = { login = "client" }, body = "La page Factures", createdAt = "2026-12-22T10:06:00Z", url = "c2" } } }))
  os.remove(dossier .. "/gh_iss.jsonl")
  os.remove(dossier .. "/gh_com.jsonl")
  ecrire(dossier .. "/workflows/t_sup.lua", [[
require "luaWork"
every_new_issue     { "o/r", author = "client" }
every_issue_comment { "o/r", author = "client", when = function(c) return c.state == "OPEN" end }
local e, quel = start_workflow "t_sup"
print("ENTREE=" .. (require("json").encode(e):gsub("%s*\n%s*", " ")))
print("QUEL=" .. tostring(quel))
if e.issue == 52 and quel == "every_issue_comment" then
  local f = read_issue(e).data
  print("FIL=" .. f.text:gsub("\n", "|") .. " AUTO=" .. tostring(f.comments[1].luawork) .. "," .. tostring(f.comments[2].luawork))
end
end_workflow()
]])
  local sortie, code = lancer("workflows/t_sup.lua", { env = env_s })
  local c = decl("t_sup").cursor or {}
  verifie(code == 0 and sortie:find("première vérification", 1, true) and #executions("t_sup") == 0
    and c.t1 and c.t1.number == 50 and c.t2 and c.t2.id == 100, "première activation :\n" .. sortie .. json.encode(decl("t_sup")))

  ecrire(dossier .. "/gh_iss.jsonl", iss(53, "autre", "pas du client") .. iss(52, "client", "Bouton cassé"))
  ecrire(dossier .. "/gh_com.jsonl", com(101, 60, "client", "sur une issue fermée") .. com(102, 52, "client", "La page Factures")
    .. com(103, 52, "autre", "moi aussi") .. com(104, 5, "client", "sur une PR", "pull"))
  sortie = lancer("workflows/t_sup.lua", { env = env_s })
  verifie((entree_de(sortie) or ""):find('"issue": 52', 1, true) and sortie:find("QUEL=every_new_issue", 1, true)
    and sortie:find("◆ every_new_issue : #52 @client : Bouton cassé", 1, true), "1 : nouvelle issue :\n" .. sortie)
  sortie = lancer("workflows/t_sup.lua", { env = env_s })
  local e = entree_de(sortie) or ""
  verifie(e:find('"id": 102', 1, true) and e:find('"issue": 52', 1, true) and e:find('"state": "OPEN"', 1, true)
    and e:find('"issue_author": "client"', 1, true) and e:find('"labels": [ "bug" ]', 1, true)
    and sortie:find("QUEL=every_issue_comment", 1, true)
    and sortie:find("◆ every_issue_comment : #52 @client : La page Factures", 1, true),
    "2 : commentaire (101 refusé par when, 103 autre auteur, 104 sur une PR) :\n" .. sortie)
  verifie(sortie:find("FIL=# Issue #52 : Bouton cassé|Ouverte par @client", 1, true)
    and sortie:find("|## @bot, le 2026-12-22T10:05:00Z (réponse automatique de l'agent)|Quelle page ?|", 1, true)
    and sortie:find("|## @client, le 2026-12-22T10:06:00Z|La page Factures", 1, true)
    and not sortie:find("luaWork**", 1, true) and not sortie:find("<!--", 1, true) and sortie:find("AUTO=true,false", 1, true),
    "read_issue :\n" .. sortie)
  sortie = lancer("workflows/t_sup.lua", { env = env_s })
  c = decl("t_sup").cursor or {}
  verifie(sortie:find("rien de nouveau (every_new_issue o/r ou every_issue_comment o/r)", 1, true)
    and #executions("t_sup") == 2 and c.t2.id >= 102 and c.t1.number == 53,
    "3 : rien de nouveau :\n" .. sortie .. json.encode(c))
  -- 101 (issue 60 fermée) : lu, refusé par when, jamais exécuté
  verifie((lire(dossier .. "/gh_sup_appels.txt") or ""):find("[issue][view][60][--repo][o/r][--json][state,title,labels,author]", 1, true)
    and not sortie:find("#60", 1, true), "l'issue 60 doit être lue pour when")

  -- issue imposée : celle d'every_new_issue (le seul à en accepter une)
  sortie = lancer("workflows/t_sup.lua 61", { env = env_s })
  verifie((entree_de(sortie) or ""):find('"issue": 61', 1, true) and sortie:find("QUEL=every_new_issue", 1, true)
    and sortie:find("◆ every_new_issue : 61 (imposé en argument)", 1, true), "issue imposée :\n" .. sortie)
  sortie = lancer("workflows/t_sup.lua 62", { env = env_s })
  verifie(sortie:find("every_new_issue : #62 est une pull request, pas une issue", 1, true), sortie)
  sortie = lancer("workflows/t_sup.lua abc", { env = env_s })
  verifie(sortie:find("issue attendue en argument", 1, true), sortie)
  verifie((decl("t_sup").cursor or {}).t1.number == 53, "curseur intact après les issues imposées")

  -- when sur un déclencheur seul : refusée, l'issue est passée par le curseur
  ecrire(dossier .. "/workflows/t_when.lua", 'require "luaWork"\nevery_new_issue { "o/r", when = function(i) return '
    .. 'i.issue ~= 52 end }\nlocal e = start_workflow "t_when"\nprint("ENTREE=" .. e.issue)\nend_workflow()\n')
  os.remove(dossier .. "/gh_iss.jsonl")
  lancer("workflows/t_when.lua", { env = env_s })
  ecrire(dossier .. "/gh_iss.jsonl", iss(54, "x", "autre") .. iss(52, "client", "refusée"))
  sortie = lancer("workflows/t_when.lua", { env = env_s })
  verifie(entree_de(sortie) == "54" and decl("t_when").cursor.number == 54, "when seul :\n" .. sortie)
  verifie(lancer("workflows/t_when.lua", { env = env_s }):find("rien de nouveau", 1, true), "52 jamais traitée")
end)

test("every_new_pr : référence à la première activation, une PR par exécution ; brouillon compté quand il est prêt "
  .. "(draft = true : aussitôt) ; PR des workflows ignorées ; base, head, author, label ; checkout_pr et comment_pr", function()
  if systeme.windows then return end
  ecrire(dossier .. "/faux_gh_pr", [==[#!/bin/sh
d="$(dirname "$0")"
for a in "$@"; do printf '[%s]' "$a" >> "$d/gh_pr_appels.txt"; done; echo >> "$d/gh_pr_appels.txt"
case "$1 $2" in
  "pr comment") echo "https://github.com/o/r/pull/$3#issuecomment-1"; exit 0;;
esac
case "$2" in
  *per_page=1) echo 50;;
  repos/o/r/pulls/77) echo '{"number":77,"author":"eve","title":"Ancienne","body":"","draft":false,"state":"open","base":"main","head":"beta","labels":[],"url":"https://github.com/o/r/pull/77"}';;
  repos/o/r/pulls/78) echo '{"number":78,"state":"closed"}';;
  repos/o/r/pulls/*) echo "HTTP 404" >&2; exit 1;;
  *) cat "$d/gh_pr.jsonl" 2>/dev/null;;
esac
]==])
  systeme.executer("chmod +x " .. q(dossier .. "/faux_gh_pr"))
  local env_p = { GH = dossier .. "/faux_gh_pr" }
  local function pr(n, auteur, base, tete, brouillon, corps, labels)
    return json.encode({ number = n, author = auteur, title = "PR " .. n, body = corps or "", draft = brouillon == true,
      base = base, head = tete, url = "https://github.com/o/r/pull/" .. n, labels = labels or {},
      created_at = "2026-12-23T10:00:00Z" }):gsub("\n%s*", "") .. "\n"
  end
  os.remove(dossier .. "/gh_pr.jsonl")
  declenche("t_npr", 'every_new_pr { "o/r", base = "beta" }')
  local sortie, code = lancer("workflows/t_npr.lua", { env = env_p })
  verifie(code == 0 and sortie:find("première vérification", 1, true) and decl("t_npr").cursor.number == 50,
    "première activation :\n" .. sortie)
  -- 56 retenue ; 55 ouverte par un workflow ; 54 brouillon ; 53 vers main ; 52 retenue ; 49 ancienne
  local function liste(pret54)
    ecrire(dossier .. "/gh_pr.jsonl", pr(56, "bob", "beta", "fix/b") .. pr(55, "luawork", "beta", "agent/x", false,
      "🤖 **luaWork**\n\n<!-- luawork -->") .. pr(54, "alice", "beta", "wip", not pret54) .. pr(53, "carol", "main", "x")
      .. pr(52, "alice", "beta", "feature/a", false, "Ajoute A", { "revue" }) .. pr(49, "alice", "beta", "vieille"))
  end
  liste(false)
  sortie = lancer("workflows/t_npr.lua", { env = env_p })
  local e = entree_de(sortie) or ""
  verifie(e:find('"pr": 52', 1, true) and e:find('"base": "beta"', 1, true) and e:find('"head": "feature/a"', 1, true)
    and e:find('"body": "Ajoute A"', 1, true) and sortie:find("◆ every_new_pr : #52 @alice : PR 52", 1, true), "1re PR :\n" .. sortie)
  sortie = lancer("workflows/t_npr.lua", { env = env_p })
  verifie((entree_de(sortie) or ""):find('"pr": 56', 1, true), "2e PR (53, 54, 55 écartées) :\n" .. sortie)
  sortie = lancer("workflows/t_npr.lua", { env = env_p })
  local c = decl("t_npr").cursor
  verifie(sortie:find("rien de nouveau", 1, true) and c.number == 56 and json.encode(c.drafts):gsub("%s", "") == "[54]",
    "brouillon en attente :\n" .. sortie .. json.encode(c))
  liste(true)                                           -- 54 marquée prête à relire
  sortie = lancer("workflows/t_npr.lua", { env = env_p })
  verifie((entree_de(sortie) or ""):find('"pr": 54', 1, true), "brouillon devenu prêt :\n" .. sortie)
  sortie = lancer("workflows/t_npr.lua", { env = env_p })
  verifie(sortie:find("rien de nouveau", 1, true) and decl("t_npr").cursor.drafts == nil and #executions("t_npr") == 3,
    "plus rien en attente :\n" .. sortie .. json.encode(decl("t_npr")))
  verifie((lire(dossier .. "/gh_pr_appels.txt") or ""):find("[api][repos/o/r/pulls?state=open&sort=created&direction=desc&per_page=100]", 1, true),
    "appel de gh")
  -- une PR précise en argument (numéro ou adresse) : relue aussitôt, sans filtre (77 vise main), curseur intact
  local avant = json.encode(decl("t_npr").cursor)
  sortie = lancer("workflows/t_npr.lua https://github.com/o/r/pull/77", { env = env_p })
  verifie((entree_de(sortie) or ""):find('"pr": 77', 1, true) and (entree_de(sortie) or ""):find('"base": "main"', 1, true)
    and json.encode(decl("t_npr").cursor) == avant, "PR imposée :\n" .. sortie)
  for _, cas in ipairs({ { "78", "PR #78 fermée" }, { "79", "PR #79 introuvable" }, { "abc", "PR attendue en argument" } }) do
    sortie, code = lancer("workflows/t_npr.lua " .. cas[1], { env = env_p })
    verifie(code ~= 0 and sortie:find(cas[2], 1, true), cas[1] .. " :\n" .. sortie)
  end

  -- draft = true, author, head, label
  declenche("t_npr2", 'every_new_pr { "o/r", draft = true, author = "Alice", head = "feature/*", label = "REVUE" }')
  lancer("workflows/t_npr2.lua", { env = env_p })
  ecrire(dossier .. "/gh_pr.jsonl", pr(60, "alice", "beta", "feature/z", true, "", { "revue" }) .. pr(59, "alice", "beta", "fix/y", false, "", { "revue" })
    .. pr(58, "bob", "beta", "feature/w", false, "", { "revue" }) .. pr(57, "alice", "beta", "feature/v"))
  sortie = lancer("workflows/t_npr2.lua", { env = env_p })
  verifie((entree_de(sortie) or ""):find('"pr": 60', 1, true) and (entree_de(sortie) or ""):find('"draft": true', 1, true),
    "draft = true et filtres :\n" .. sortie)
  verifie(lancer("workflows/t_npr2.lua", { env = env_p }):find("rien de nouveau", 1, true), "57 à 59 écartées")
  for i, cas in ipairs({ { 'every_new_pr "x"', "dépôt invalide" }, { 'every_new_pr { "o/r", draft = "oui" }', "draft : true ou false" },
                         { 'every_new_pr { "o/r", base = "" }', "base : un motif de branche" } }) do
    ecrire(dossier .. "/t_npr_err.lua", 'require "luaWork"\n' .. cas[1] .. '\n')
    sortie, code = lancer("t_npr_err.lua", { env = env_p })
    verifie(code ~= 0 and sortie:find(cas[2], 1, true), "cas " .. i .. " :\n" .. sortie)
  end

  -- checkout_pr : le code de la PR (pull/<n>/head, même d'un fork) dans le clone ; comment_pr la commente
  if not select(2, systeme.executer("git --version")) then return end
  local d = dossier .. "/cpr"
  systeme.creer_dossier(d)
  local G = "git -c user.name=t -c user.email=t@t.invalid "
  verifie(select(2, systeme.executer("cd " .. q(d) .. " && git init -q --bare distant.git && git init -q -b beta graine"
    .. " && cd graine && echo a > a.txt && " .. G .. "add -A && " .. G .. "commit -q -m init && git remote add origin ../distant.git"
    .. " && git push -q origin beta && git checkout -q -b fork && echo n > nouveau.txt && " .. G .. "add -A && " .. G
    .. "commit -q -m 'PR 7' && git push -q origin fork:refs/pull/7/head")), "dépôt de départ")
  ecrire(dossier .. "/workflows/t_cpr.lua", 'require "luaWork"\nstart_workflow "t_cpr"\nworkdir { clone = '
    .. ("%q"):format(d .. "/distant.git") .. ' }\n'
    .. 'local c = checkout_pr { pr = 7, base = "beta", title = "ignoré" }\n'
    .. 'print("CPR=" .. c.status .. "|" .. tostring(c.data.pr) .. "|" .. tostring(read_text("nouveau.txt")))\n'
    .. 'print("DIFF=" .. require("depot").ok({ "diff", "--name-only", "origin/beta...HEAD" }, require("travail").dossier))\n'
    .. 'local m = comment_pr "Revue : rien à signaler"\nprint("COM=" .. m.status .. "|" .. tostring(m.data.pr))\n'
    .. 'checkout_pr(99)\n')
  sortie = lancer("workflows/t_cpr.lua", { env = env_p })
  verifie(sortie:find("CPR=ok|7|n\n", 1, true) and sortie:find("DIFF=nouveau.txt", 1, true) and sortie:find("COM=ok|7", 1, true)
    and sortie:find("▶ checkout pr : #7\n", 1, true) and sortie:find("✗ checkout pr : #99", 1, true)
    and sortie:find("PR #99 introuvable sur origin", 1, true), "checkout_pr :\n" .. sortie)
  verifie((lire(dossier .. "/gh_pr_appels.txt") or ""):find("[pr][comment][7][--body-file]", 1, true), "commentaire sur la PR 7")
end)

test("exemples : tous se compilent ; ceux de GitHub, non configurés, s'arrêtent avant tout appel (gh, IA)", function()
  for _, nom in ipairs(systeme.lister(dossier .. "/exemples")) do
    if nom:find("%.lua$") then
      local f, err = loadfile(dossier .. "/exemples/" .. nom)
      verifie(f ~= nil, "exemples/" .. nom .. " : " .. tostring(err))
    end
  end
  ecrire(dossier .. "/gh_espion", "#!/bin/sh\necho appel >> \"$(dirname \"$0\")/gh_espion.txt\"\n")
  systeme.executer("chmod +x " .. q(dossier .. "/gh_espion"))
  for _, nom in ipairs({ "erreurs_logs", "commentaire_pr", "issue", "dependabot" }) do
    local sortie, code = lancer("exemples/" .. nom .. ".lua", { env = { GH = dossier .. "/gh_espion" } })
    verifie(code ~= 0 and sortie:find("exemple à configurer : DEPOT", 1, true), nom .. " :\n" .. sortie)
  end
  verifie(not lire(dossier .. "/gh_espion.txt") and #executions("erreurs_logs") + #executions("issue") + #executions("dependabot") == 0,
    "gh appelé ou exécution écrite")
end)

test("every_new_file : un échec fait revenir le même fichier 30 min puis 1 h plus tard, les autres passent ; un arrêt "
  .. "brutal compte ; au 5e échec : mis de côté, signalé, déplacé dans Erreurs/ ; move_to et « (2) » (critères 45, 46)", function()
  local E = dossier .. "/entree"
  systeme.creer_dossier(E .. "/Traités")
  ecrire(E .. "/Traités/x.txt", "déjà là")
  ecrire(E .. "/x.txt", "x")
  dater(E .. "/x.txt", 300)
  ecrire(E .. "/y.txt", "y")
  dater(E .. "/y.txt", 200)
  ecrire(dossier .. "/echec_y.txt", "")
  horloge(120)
  declenche("t_in", 'every_new_file { "entree", move_to = "Traités", recursive = true }',
    'if io.open("boum") then error("boum") end\nt_si(io.open("echec_" .. entree:match("[^/]*$")) ~= nil)')
  local sortie, code = lancer("workflows/t_in.lua --auto")
  verifie(code == 0 and entree_de(sortie) == '"entree/x.txt"' and sortie:find("fichier déplacé : entree/Traités/x (2).txt", 1, true),
    "x, le plus ancien, déplacé sous un autre nom :\n" .. sortie)
  verifie(lire(E .. "/Traités/x (2).txt") == "x" and lire(E .. "/Traités/x.txt") == "déjà là" and not lire(E .. "/x.txt"), "x déplacé")
  verifie(#decl("t_in").cursor.files == 0, "un fichier déplacé n'a pas à rester dans le curseur")

  sortie, code = lancer("workflows/t_in.lua --auto")
  verifie(code == 1 and entree_de(sortie) == '"entree/y.txt"'
    and sortie:find("↻ nouvel essai le %d%d/%d%d/%d%d%d%d à %d%d:%d%d %(every_new_file entree : y%.txt%)"), "échec de y :\n" .. sortie)
  local tv = decl("t_in").attempts["y.txt"]
  verifie(tv and tv.count == 1 and tv.error == "échec voulu" and tv.event == "y.txt", json.encode(decl("t_in")))
  verifie(lancer("workflows/t_in.lua --auto") == "", "y doit attendre 30 min")
  verifie(lancer("workflows/t_in.lua"):find("◷ t_in : nouvel essai après échec prévu le", 1, true), "message à la main")
  ecrire(E .. "/z.txt", "z")
  dater(E .. "/z.txt", 100)
  verifie(entree_de(lancer("workflows/t_in.lua --auto")) == '"entree/z.txt"', "z ne doit pas attendre y")

  horloge(120 + 31 * 60)
  sortie, code = lancer("workflows/t_in.lua --auto")
  verifie(code == 1 and entree_de(sortie) == '"entree/y.txt"' and decl("t_in").attempts["y.txt"].count == 2, "2e essai :\n" .. sortie)
  horloge(120 + 62 * 60)
  verifie(lancer("workflows/t_in.lua --auto") == "", "après le 2e échec : 1 h d'attente, pas 30 min")
  -- 3e essai : arrêt brutal (erreur Lua, aucune étape en erreur) ; compté quand même
  ecrire(dossier .. "/boum", "")
  horloge(120 + 93 * 60)
  sortie, code = lancer("workflows/t_in.lua --auto")
  os.remove(dossier .. "/boum")
  verifie(code ~= 0 and sortie:find("boum", 1, true) and decl("t_in").attempts["y.txt"].count == 3, "arrêt brutal :\n" .. sortie)
  verifie(not lire(dossier .. "/workflows/executions/t_in.lock"), "verrou retiré après une erreur Lua")
  verifie(lancer("workflows/t_in.lua --auto") == "", "après le 3e échec : 2 h d'attente")
  horloge(120 + 214 * 60)
  sortie, code = lancer("workflows/t_in.lua --auto")
  verifie(code == 1 and decl("t_in").attempts["y.txt"].count == 4, "4e essai :\n" .. sortie)
  horloge(120 + 455 * 60)
  sortie, code = lancer("workflows/t_in.lua --auto")
  verifie(code == 1 and sortie:find("⚠ t_in : y.txt mis de côté après 5 échecs", 1, true)
    and sortie:find("fichier déplacé : entree/Erreurs/y.txt", 1, true), "5e échec :\n" .. sortie)
  verifie(lire(E .. "/Erreurs/y.txt") == "y" and not lire(E .. "/y.txt") and decl("t_in").attempts == nil, "y dans Erreurs/")
  verifie(lancer("workflows/t_in.lua") == "◷ t_in : rien de nouveau (every_new_file entree)\n", "plus rien à traiter")
end)

test("manual : seulement à la main avec --force (seul, avec every ou un déclencheur) ; sans --force : arrêt sans rien "
  .. "écrire, muet avec --auto (le planificateur ne force jamais) ; mal placé → erreur", function()
  horloge(0)
  ecrire(dossier .. "/workflows/t_manuel.lua", 'require "t_horloge"\nrequire "luaWork"\nmanual "en test"\n'
    .. 'start_workflow "t_manuel"\nset_data "fait"\nprint("EXECUTE")\nend_workflow()\n')
  local sortie, code = lancer("workflows/t_manuel.lua")
  verifie(code == 0 and sortie:find("◷ t_manuel : réservé aux lancements à la main avec --force (en test)\n", 1, true)
    and sortie:find("workflows/t_manuel.lua --force", 1, true) and not sortie:find("EXECUTE", 1, true), "sans --force :\n" .. sortie)
  verifie(lancer("workflows/t_manuel.lua --now"):find("réservé", 1, true), "--now ne suffit pas")
  verifie(lancer("workflows/t_manuel.lua --auto") == "" and lancer("workflows/t_manuel.lua --auto --force") == "",
    "planificateur : muet, même avec --force")
  verifie(#executions("t_manuel") == 0, "rien ne doit être écrit")
  sortie, code = lancer("workflows/t_manuel.lua --force")
  verifie(code == 0 and sortie:find("EXECUTE", 1, true) and #executions("t_manuel") == 1, "--force :\n" .. sortie)
  -- avec every : --force exécute même si ce n'est pas l'heure (vaut --now)
  ecrire(dossier .. "/workflows/t_manuel_e.lua", 'require "t_horloge"\nrequire "luaWork"\nevery "1 day"\nmanual()\n'
    .. 'start_workflow "t_manuel_e"\nprint("EXECUTE")\nend_workflow()\n')
  verifie(lancer("workflows/t_manuel_e.lua --auto") == "", "every + manual : planificateur muet")
  sortie = lancer("workflows/t_manuel_e.lua")
  verifie(sortie:find("◷ t_manuel_e : réservé aux lancements à la main avec --force\n", 1, true), "every + manual :\n" .. sortie)
  verifie(lancer("workflows/t_manuel_e.lua --force"):find("EXECUTE", 1, true)
    and lancer("workflows/t_manuel_e.lua --force"):find("EXECUTE", 1, true), "every + --force : deux fois de suite")
  verifie(lancer("workflows/t_manuel_e.lua --auto") == "", "every + manual : jamais par le planificateur, même à l'heure")
  -- avec un déclencheur : --force vérifie le déclencheur ; l'événement reste nécessaire
  systeme.creer_dossier(dossier .. "/boite_manuel")
  declenche("t_manuel_d", 'every_new_file "boite_manuel"\nmanual "essais"')
  verifie(lancer("workflows/t_manuel_d.lua"):find("réservé", 1, true), "déclencheur + manual sans --force")
  verifie(lancer("workflows/t_manuel_d.lua --force"):find("première vérification", 1, true), "1re activation avec --force")
  ecrire(dossier .. "/boite_manuel/a.txt", "a")
  horloge(120)
  verifie(lancer("workflows/t_manuel_d.lua --auto") == "", "déclencheur + manual : planificateur muet malgré l'événement")
  sortie = lancer("workflows/t_manuel_d.lua --force")
  verifie(entree_de(sortie) and entree_de(sortie):find("a.txt", 1, true), "événement traité avec --force :\n" .. sortie)
  verifie(lancer("workflows/t_manuel_d.lua --force"):find("rien de nouveau", 1, true), "sans événement : rien")
  -- mal placé
  for _, cas in ipairs({
    { 'start_workflow "t_m"\nmanual()', "manual doit être appelé avant start_workflow" },
    { 'set_data "x"\nmanual()', "manual doit être appelé avant le premier outil" },
    { 'manual()\nmanual()', "manual ne peut être appelé qu'une fois" },
    { 'manual(5)', "manual : la raison est un texte" },
    { 'manual()\nset_data "x"', "manual doit être suivi de start_workflow" },
  }) do
    ecrire(dossier .. "/workflows/t_m.lua", 'require "luaWork"\n' .. cas[1] .. '\n')
    sortie, code = lancer("workflows/t_m.lua --force")
    verifie(code ~= 0 and sortie:find(cas[2], 1, true), cas[1] .. " :\n" .. sortie)
  end
end)

test("verrou : un workflow planifié ou déclenché ne tourne jamais deux fois en même temps ; retiré à la fin, même après une "
  .. "erreur ; verrou abandonné (processus disparu, numéro réutilisé) repris par un seul processus (critère 51)", function()
  horloge(0)
  ecrire(dossier .. "/workflows/t_verrou.lua", 'require "t_horloge"\nrequire "luaWork"\nevery "1 day"\nstart_workflow "t_verrou"\n'
    .. 'print("EXECUTE " .. tostring(io.open("workflows/executions/t_verrou.lock") ~= nil))\n'
    .. 'if io.open("boum") then error("boum") end\nif io.open("lent") then os.execute("sleep 2") end\nend_workflow()\n')
  local V = dossier .. "/workflows/executions/t_verrou.lock"
  systeme.creer_dossier(dossier .. "/workflows/executions")
  local depuis = os.time() - 600
  assert(systeme.verrouiller(V, os.date("!%Y-%m-%dT%H:%M:%SZ", depuis)), "verrou du test non pris")
  local sortie, code = lancer("workflows/t_verrou.lua")
  verifie(code == 0 and sortie == "◷ t_verrou : déjà en cours (depuis " .. planning.heure(depuis) .. ")\n", sortie)
  verifie(lancer("workflows/t_verrou.lua --auto") == "", "--auto : muet")
  verifie(lancer("workflows/t_verrou.lua --now"):find("déjà en cours", 1, true), "--now ne passe pas outre le verrou")
  verifie(#executions("t_verrou") == 0 and not planif("t_verrou"), "verrou pris : rien ne doit être écrit")
  systeme.deverrouiller(V)
  verifie(not lire(V), "verrou du test non retiré")

  sortie, code = lancer("workflows/t_verrou.lua")
  verifie(code == 0 and sortie:find("EXECUTE true", 1, true) and not lire(V), "verrou présent pendant l'exécution, retiré après :\n" .. sortie)
  -- Verrous abandonnés : numéro de processus inexistant ; numéro d'un processus vivant (celui des tests) démarré à un autre
  -- moment (numéro réutilisé) ; machine redémarrée depuis
  local moi = systeme.processus()
  local pid, debut, machine = moi:match("^(%d+) (%S+) (%S+)$")
  local abandons = { "999999999", "999999999 1 x" }
  if pid then
    abandons[#abandons + 1] = pid .. " " .. (tonumber(debut) + 1) .. " " .. machine
    abandons[#abandons + 1] = pid .. " " .. debut .. " autre-demarrage"
  end
  for _, identite in ipairs(abandons) do
    ecrire(V, identite .. "\n2026-12-20T08:00:00Z")
    sortie, code = lancer("workflows/t_verrou.lua --now")
    verifie(code == 0 and sortie:find("EXECUTE true", 1, true) and not lire(V), "verrou abandonné (" .. identite .. ") :\n" .. sortie)
  end
  -- Erreur Lua : verrou retiré quand même
  ecrire(dossier .. "/boum", "")
  sortie, code = lancer("workflows/t_verrou.lua --now")
  os.remove(dossier .. "/boum")
  verifie(code ~= 0 and sortie:find("EXECUTE true", 1, true) and not lire(V), "erreur Lua : verrou non retiré :\n" .. sortie)
  -- Deux lancements simultanés (Linux) : le second trouve le verrou
  if not systeme.windows then
    ecrire(dossier .. "/lent", "")
    systeme.executer(("cd %s && env -i %s %s workflows/t_verrou.lua --now > a.txt 2>&1 & sleep 1; cd %s && env -i %s %s "
      .. "workflows/t_verrou.lua --now > b.txt 2>&1; wait"):format(q(dossier), q("PATH=" .. os.getenv("PATH")), q(LUA),
      q(dossier), q("PATH=" .. os.getenv("PATH")), q(LUA)))
    os.remove(dossier .. "/lent")
    local a, b = lire(dossier .. "/a.txt") or "", lire(dossier .. "/b.txt") or ""
    verifie(a:find("EXECUTE true", 1, true) and b:find("◷ t_verrou : déjà en cours", 1, true) and not b:find("EXECUTE"),
      "lancements simultanés :\n" .. a .. "\n" .. b)
    -- Verrou abandonné trouvé en même temps par 8 processus : un seul le reprend (la reprise ne retire jamais le
    -- verrou tout neuf d'un autre) ; ni verrou ni fichier de reprise laissés. Cinq essais.
    ecrire(dossier .. "/t_course.lua", 'package.path = "luaWork/?.lua;" .. package.path\nlocal s = require("systeme")\n'
      .. 'if s.verrouiller(arg[1], "x") then io.write("PRIS\\n") io.flush() os.execute("sleep 3") s.deverrouiller(arg[1]) end\n')
    local C = "workflows/executions/t_course.lock"
    for essai = 1, 5 do
      ecrire(dossier .. "/" .. C, "999999999 1 x\n2026-12-20T08:00:00Z")
      local lancements = {}
      for k = 1, 8 do lancements[k] = q(LUA) .. " t_course.lua " .. q(C) end
      local tous = systeme.executer(("cd %s && (%s & wait) 2>&1"):format(q(dossier), table.concat(lancements, " & ")))
      local _, pris = tous:gsub("PRIS", "")
      verifie(pris == 1, ("essai %d : %d processus ont pris le verrou abandonné :\n%s"):format(essai, pris, tous))
      verifie(not lire(dossier .. "/" .. C) and not lire(dossier .. "/" .. C .. ".reprise"), "verrou ou reprise laissé")
    end
    -- Reprise abandonnée (processus tué pendant la reprise) : retirée, le verrou est pris quand même
    ecrire(dossier .. "/" .. C, "999999999 1 x\n2026-12-20T08:00:00Z")
    ecrire(dossier .. "/" .. C .. ".reprise", "999999999 1 x")
    verifie(systeme.verrouiller(dossier .. "/" .. C, "y"), "reprise abandonnée : verrou non pris")
    systeme.deverrouiller(dossier .. "/" .. C)
    verifie(not lire(dossier .. "/" .. C .. ".reprise"), "reprise abandonnée laissée")
  end
end)

test("last_run.json : écrit d'un seul coup, sous un verrou court ; trois processus qui l'écrivent en même temps ne perdent "
  .. "rien ; un fichier illisible n'est pas écrasé (critère 51)", function()
  ecrire(dossier .. "/t_registre.lua", 'package.path = "luaWork/?.lua;" .. package.path\nlocal registre = require("registre")\nregistre.placer("workflows/executions")\n'
    .. 'for i = 1, 25 do registre.noter(arg[1], function(e) e.n = (e.n or 0) + 1 end) end\n')
  if not systeme.windows then
    systeme.executer(("cd %s && (%s t_registre.lua ra & %s t_registre.lua rb & %s t_registre.lua rc & wait)")
      :format(q(dossier), q(LUA), q(LUA), q(LUA)))
  else
    for _, nom in ipairs({ "ra", "rb", "rc" }) do lancer("t_registre.lua " .. nom) end
  end
  local d = json.decode(lire(dossier .. "/workflows/executions/last_run.json"))
  verifie(d.ra.n == 25 and d.rb.n == 25 and d.rc.n == 25, ("mises à jour perdues : %s %s %s"):format(d.ra.n, d.rb.n, d.rc.n))
  -- Verrou court abandonné (plus de 10 s) trouvé en même temps par trois processus : rien n'est perdu non plus
  if not systeme.windows then
    ecrire(dossier .. "/workflows/executions/last_run.json.lock", tostring(os.time() - 60))
    systeme.executer(("cd %s && (%s t_registre.lua sa & %s t_registre.lua sb & %s t_registre.lua sc & wait)")
      :format(q(dossier), q(LUA), q(LUA), q(LUA)))
    d = json.decode(lire(dossier .. "/workflows/executions/last_run.json"))
    verifie(d.sa.n == 25 and d.sb.n == 25 and d.sc.n == 25,
      ("verrou court abandonné, mises à jour perdues : %s %s %s"):format(d.sa.n, d.sb.n, d.sc.n))
  end
  for _, f in ipairs(systeme.lister(dossier .. "/workflows/executions")) do
    verifie(not f:find("%.tmp$") and f ~= "last_run.json.lock", "fichier laissé : " .. f)
  end
  -- JSON invalide (modifié à la main) : erreur, le fichier reste tel quel
  local sauvegarde = lire(dossier .. "/workflows/executions/last_run.json")
  ecrire(dossier .. "/workflows/executions/last_run.json", "{ pas du JSON")
  local sortie, code = lancer("t_registre.lua rd")
  local apres = lire(dossier .. "/workflows/executions/last_run.json")
  ecrire(dossier .. "/workflows/executions/last_run.json", sauvegarde)
  verifie(code ~= 0 and sortie:find("workflows/executions/last_run.json illisible (JSON invalide)", 1, true) and apres == "{ pas du JSON",
    "fichier illisible :\n" .. sortie)
end)

test("planificateur : lance aussi les workflows à déclencheur (every_x { … }, every_x(…)) et relance tant qu'il y a des "
  .. "événements, au plus 10 exécutions par passage (critères 38, 51)", function()
  for _, nom in ipairs(systeme.lister(dossier .. "/workflows")) do       -- workflows des tests précédents
    if nom:find("^t_") then os.remove(dossier .. "/workflows/" .. nom) end
  end
  local P = dossier .. "/pile"
  systeme.creer_dossier(P)
  for i = 1, 12 do
    ecrire(("%s/f%02d.txt"):format(P, i), "x")
    dater(("%s/f%02d.txt"):format(P, i), 1000 - i)
  end
  horloge(0)
  ecrire(dossier .. "/workflows/t_pile.lua", 'require "t_horloge"\nrequire "luaWork"\nevery_new_file{ "pile", existing = true }\n'
    .. 'local f = start_workflow "t_pile"\nprint("TRAITE " .. f)\nend_workflow()\n')
  ecrire(dossier .. "/workflows/t_cond_plan.lua", 'require "luaWork"\nevery_condition(function() return "v" end)\n'
    .. 'start_workflow "t_cond_plan"\nprint("COND EXECUTE")\nend_workflow()\n')
  local sortie = lancer("luaWork/planificateur.lua")
  local _, n = sortie:gsub("TRAITE pile/f", "")
  verifie(n == 10 and sortie:find("TRAITE pile/f01.txt", 1, true) and sortie:find("TRAITE pile/f10.txt", 1, true)
    and not sortie:find("f11", 1, true), n .. " exécutions au 1er passage :\n" .. sortie)
  verifie(sortie:find("◷ t_cond_plan : première vérification", 1, true) and not sortie:find("COND EXECUTE", 1, true),
    "every_condition(…) doit être lancé par le planificateur :\n" .. sortie)
  sortie = lancer("luaWork/planificateur.lua")
  _, n = sortie:gsub("TRAITE pile/f", "")
  verifie(n == 2 and sortie:find("TRAITE pile/f12.txt", 1, true), n .. " exécutions au 2e passage :\n" .. sortie)
  verifie(lancer("luaWork/planificateur.lua") == "", "3e passage : rien à faire, rien d'affiché")
end)

test("every_file_update : date ou taille (le contenu avec content), une minute de stabilité ; suppression sans effet, "
  .. "recréation = modification ; dossier : un fichier modifié ou nouveau par exécution (critère 46)", function()
  horloge(120)
  ecrire(dossier .. "/todo.md", "1")
  declenche("t_maj", 'every_file_update "todo.md"')
  local sortie = lancer("workflows/t_maj.lua --auto")
  verifie(sortie:find("première vérification", 1, true) and not entree_de(sortie), sortie)
  verifie(lancer("workflows/t_maj.lua --auto") == "", "inchangé")
  ecrire(dossier .. "/todo.md", "12")
  verifie(entree_de(lancer("workflows/t_maj.lua --auto")) == '"todo.md"', "taille changée")
  verifie(lancer("workflows/t_maj.lua --auto") == "", "déjà traité")
  horloge(0)
  ecrire(dossier .. "/todo.md", "123")
  sortie = lancer("workflows/t_maj.lua")
  verifie(sortie == "◷ t_maj : rien de nouveau (every_file_update todo.md : 1 fichier(s) en cours de modification)\n", sortie)
  horloge(120)
  verifie(entree_de(lancer("workflows/t_maj.lua --auto")) == '"todo.md"', "modifié, stable")
  os.remove(dossier .. "/todo.md")
  sortie = lancer("workflows/t_maj.lua")
  verifie(sortie == "◷ t_maj : rien de nouveau (every_file_update todo.md : fichier absent)\n", "supprimé :\n" .. sortie)
  ecrire(dossier .. "/todo.md", "123")
  verifie(entree_de(lancer("workflows/t_maj.lua --auto")) == '"todo.md"', "recréé = modifié")

  -- content = true : réécrit à l'identique, rien ; contenu changé, une exécution
  ecrire(dossier .. "/export.csv", "a;b")
  declenche("t_maj_c", 'every_file_update { "export.csv", content = true }')
  lancer("workflows/t_maj_c.lua --auto")
  dater(dossier .. "/export.csv", 30)
  ecrire(dossier .. "/export.csv", "a;b")
  verifie(lancer("workflows/t_maj_c.lua --auto") == "", "réécrit à l'identique")
  ecrire(dossier .. "/export.csv", "a;c")
  verifie(entree_de(lancer("workflows/t_maj_c.lua --auto")) == '"export.csv"', "contenu changé")
  verifie(lancer("workflows/t_maj_c.lua --auto") == "", "contenu déjà traité")

  -- Dossier : modifiés et nouveaux, le plus ancien d'abord ; motif respecté
  local D = dossier .. "/notes_md"
  systeme.creer_dossier(D)
  for _, nom in ipairs({ "a.md", "b.md", "c.txt" }) do ecrire(D .. "/" .. nom, nom) end
  declenche("t_maj_d", 'every_file_update { "notes_md", pattern = "*.md" }')
  lancer("workflows/t_maj_d.lua --auto")
  ecrire(D .. "/a.md", "a modifié")
  dater(D .. "/a.md", 200)
  ecrire(D .. "/b.md", "b modifié")
  dater(D .. "/b.md", 300)
  ecrire(D .. "/d.md", "nouveau")
  dater(D .. "/d.md", 100)
  ecrire(D .. "/c.txt", "c modifié")
  for _, attendu in ipairs({ "b.md", "a.md", "d.md" }) do
    sortie = lancer("workflows/t_maj_d.lua --auto")
    verifie(entree_de(sortie) == '"notes_md/' .. attendu .. '"', attendu .. " attendu :\n" .. sortie)
  end
  verifie(lancer("workflows/t_maj_d.lua --auto") == "", "c.txt ne correspond pas au motif")
end)

-- IMAP simulé pour every_new_email et read_emails : boite.json = { uidvalidity, uidnext, emails = { { uid, from,
-- subject, unseen } } } ; chaque requête est ajoutée à requetes.txt ; le fichier imap_hs rend le serveur injoignable
local IMAP_STUB = [==[
require "t_horloge"
require "luaWork"
local json = require("json")
local systeme = require("systeme")
local function lire(nom)
  local f = io.open(nom, "rb")
  if not f then return nil end
  local c = f:read("a")
  f:close()
  return c
end
local function ensemble(texte)   -- "10:12,15" → { [10] = true, [11] = true, [12] = true, [15] = true }
  local e = {}
  for morceau in texte:gmatch("[^,]+") do
    local a, b = morceau:match("^(%d+):(%d+)$")
    for uid = tonumber(a or morceau), tonumber(b or morceau) do e[uid] = true end
  end
  return e
end
systeme.curl = function(commun, transferts)
  local boite = json.decode(lire("boite.json"))
  local journal = io.open("requetes.txt", "ab")
  local hs = lire("imap_hs")
  for _, t in ipairs(transferts) do
    if type(t.url) == "table" then
      for i, u in ipairs(t.url) do
        journal:write("FETCH ", u, "\n")
        local uid = tonumber(u:match(";UID=(%d+)"))
        local texte = ""
        for _, m in ipairs(boite.emails) do
          if m.uid == uid then
            texte = m.fichier and lire(m.fichier)
              or ("From: %s\r\nSubject: %s\r\nDate: Sat, 19 Dec 2026 07:00:00 +0000\r\n\r\nTexte %d\r\n"):format(m.from, m.subject, uid)
          end
        end
        t.output[i].contenu = hs and "" or texte
      end
    else
      journal:write(t.request, " @ ", t.url, "\n")
      local r = ""
      if hs then
        r = ""
      elseif t.request:find("^STATUS") then
        r = ("* STATUS INBOX (UIDNEXT %d UIDVALIDITY %d)\r\n"):format(boite.uidnext, boite.uidvalidity)
      elseif t.request:find("^UID SEARCH") then
        local e = t.request:find("SEARCH ALL") and setmetatable({}, { __index = function() return true end })
          or ensemble(t.request:match("UID ([%d:,]+)"))
        local de, sujet = t.request:match('FROM "([^"]*)"'), t.request:match('SUBJECT "([^"]*)"')
        local l = {}
        for _, m in ipairs(boite.emails) do
          if e[m.uid] and (not t.request:find("UNSEEN") or m.unseen)
              and (not de or m.from:lower():find(de:lower(), 1, true))
              and (not sujet or m.subject:lower():find(sujet:lower(), 1, true)) then
            l[#l + 1] = m.uid
          end
        end
        if lire("imap_en_trop") then   -- serveur qui ajoute le plus grand UID de la boîte (comme pour « n:* »)
          local max = 0
          for _, m in ipairs(boite.emails) do max = math.max(max, m.uid) end
          if not e[max] then l[#l + 1] = max end
        end
        r = "* SEARCH" .. (#l > 0 and (" " .. table.concat(l, " ")) or "") .. "\r\n"
      end
      if t.output then t.output.contenu = r end
    end
  end
  journal:close()
  if hs then return "curl: (7) Failed to connect to 127.0.0.1 port 1143 after 0 ms: Couldn't connect to server\n", false end
  return "", true
end
]==]

test("every_new_email : STATUS seulement tant que rien n'arrive (aucun email lu) ; from filtre, les écartés font avancer le "
  .. "curseur ; read_emails { uids } lit exactement ces emails ; boîte recréée ; serveur injoignable (critère 47)", function()
  local IMAP = { IMAP_SERVEUR = "imap.exemple.fr", IMAP_USER = "moi@exemple.fr", IMAP_MDP = "mdp factice" }
  local boite = { uidvalidity = 7, uidnext = 10, emails = {} }
  for uid = 1, 9 do boite.emails[uid] = { uid = uid, from = "x@exemple.fr", subject = "Ancien " .. uid } end
  local function maj_boite() ecrire(dossier .. "/boite.json", json.encode(boite)) end
  local function requetes()
    local r = lire(dossier .. "/requetes.txt") or ""
    os.remove(dossier .. "/requetes.txt")
    return r
  end
  maj_boite()
  horloge(0)
  ecrire(dossier .. "/workflows/t_mail.lua", IMAP_STUB .. 'every_new_email { from = "chef@" }\nlocal uids = start_workflow "t_mail"\n'
    .. 'print("ENTREE=" .. table.concat(uids, ","))\nread_emails { uids = uids }\n'
    .. 'for _, e in ipairs(previous.data) do print("LU " .. e.uid .. " " .. e.subject .. " " .. tostring(e.unread)) end\n'
    .. 'end_workflow()\n')
  local sortie = lancer("workflows/t_mail.lua --auto", { env = IMAP })
  verifie(sortie:find("◷ t_mail : première vérification", 1, true), sortie)
  local r = requetes()
  verifie(r == 'STATUS "INBOX" (UIDNEXT UIDVALIDITY) @ imaps://imap.exemple.fr:993/\n', "1re activation : STATUS seul\n" .. r)
  verifie(lancer("workflows/t_mail.lua --auto", { env = IMAP }) == "" and not requetes():find("SEARCH", 1, true), "rien de neuf")

  boite.emails[10] = { uid = 10, from = "Chef@Exemple.fr", subject = "Facture", unseen = true }
  boite.emails[11] = { uid = 11, from = "autre@exemple.fr", subject = "Pub" }
  boite.emails[12] = { uid = 12, from = "chef@exemple.fr", subject = "Réunion" }
  boite.uidnext = 13
  maj_boite()
  sortie = lancer("workflows/t_mail.lua --auto", { env = IMAP })
  r = requetes()
  verifie(entree_de(sortie) == "10,12" and sortie:find("LU 10 Facture true", 1, true) and sortie:find("LU 12 Réunion false", 1, true)
    and not sortie:find("LU 11", 1, true), "emails du chef :\n" .. sortie)
  local controle, lecture = r:match("^(.-)(UID SEARCH UID 10,12 @.*)$")
  verifie(controle == 'STATUS "INBOX" (UIDNEXT UIDVALIDITY) @ imaps://imap.exemple.fr:993/\n'
    .. 'UID SEARCH UID 10:12 FROM "chef@" @ imaps://imap.exemple.fr:993/INBOX\n', "vérification : STATUS puis SEARCH :\n" .. r)
  verifie(lecture and lecture:find(";UID=10/", 1, true) and lecture:find(";UID=12/", 1, true) and not lecture:find(";UID=11/", 1, true)
    and lecture:find("UID STORE 10 -FLAGS.SILENT (\\Seen)", 1, true), "lecture des seuls UID 10 et 12 :\n" .. r)
  verifie(decl("t_mail").cursor.uidnext == 13 and etat(derniere("t_mail")).input[2] == 12, json.encode(decl("t_mail")))

  -- Seulement des emails écartés par from : pas d'exécution, le curseur avance
  boite.emails[13] = { uid = 13, from = "autre@exemple.fr", subject = "Pub 2" }
  boite.uidnext = 14
  maj_boite()
  local n = #executions("t_mail")
  verifie(lancer("workflows/t_mail.lua --auto", { env = IMAP }) == "" and #executions("t_mail") == n
    and decl("t_mail").cursor.uidnext == 14, "email écarté")
  requetes()
  -- Boîte recréée sur le serveur (UIDVALIDITY) : nouvelle référence, sans exécution
  boite.uidvalidity, boite.uidnext = 8, 3
  maj_boite()
  sortie = lancer("workflows/t_mail.lua --auto", { env = IMAP })
  verifie(sortie == "◷ t_mail : boîte INBOX recréée sur le serveur (UIDVALIDITY) : l'état présent devient la référence "
    .. "(every_new_email INBOX)\n" and decl("t_mail").cursor.uidnext == 3 and #executions("t_mail") == n, sortie)
  -- Serveur injoignable : vérification impossible, ni exécution ni échec
  ecrire(dossier .. "/imap_hs", "")
  sortie, code = lancer("workflows/t_mail.lua", { env = IMAP })
  os.remove(dossier .. "/imap_hs")
  verifie(code == 0 and sortie == "⚠ t_mail : vérification impossible : IMAP : curl: (7) Failed to connect to 127.0.0.1 port "
    .. "1143 after 0 ms: Couldn't connect to server\n", sortie)
  requetes()

  -- read_emails : uids et since s'excluent ; liste vide : rien à lire, sans connexion ; liste invalide
  ecrire(dossier .. "/t_uids.lua", IMAP_STUB .. 'print("A", read_emails({ uids = { 1 }, since = 7 }).errorMessage)\n'
    .. 'local r = read_emails { uids = {} }\nprint("B", r.status, #r.data)\nprint("C", read_emails({ uids = { "x" } }).errorMessage)\n')
  sortie = lancer("t_uids.lua", { env = IMAP })
  verifie(sortie:find("A\tsince et uids : l'un ou l'autre", 1, true) and sortie:find("B\tok\t0", 1, true)
    and sortie:find("C\tuids invalide", 1, true) and requetes() == "", "read_emails uids :\n" .. sortie)
  -- Serveur qui renvoie un UID non demandé : read_emails { uids } ne lit que ceux de la liste
  ecrire(dossier .. "/imap_en_trop", "")
  ecrire(dossier .. "/t_uids2.lua", IMAP_STUB .. 'for _, e in ipairs(read_emails({ uids = { 10, 12 } }).data) do '
    .. 'print("LU " .. e.uid) end\n')
  sortie = lancer("t_uids2.lua", { env = IMAP })
  os.remove(dossier .. "/imap_en_trop")
  r = requetes()
  verifie(sortie:find("LU 10\nLU 12\n", 1, true) and not sortie:find("LU 13", 1, true) and not r:find(";UID=13/", 1, true),
    "UID non demandé :\n" .. sortie .. r)
end)

test("read_emails { save_attachments, gunzip } : pièces jointes enregistrées (nom assaini, .gz décompressé) ; "
  .. "every_new_email : email imposé en argument (UID ou « dernier ») sans toucher au curseur", function()
  if systeme.windows then return end   -- pièces jointes fabriquées avec base64 et gzip ; gunzip : Linux seulement
  local IMAP = { IMAP_SERVEUR = "imap.exemple.fr", IMAP_USER = "moi@exemple.fr", IMAP_MDP = "mdp factice" }
  local function sh(cmd)
    local p = assert(io.popen(cmd))
    local r = p:read("a")
    p:close()
    return r
  end
  local journal = ("[2026-12-22 10:22:24] production.ERROR: Undefined variable $x {\"exception\":\"…\"}\n"):rep(3)
  ecrire(dossier .. "/journal.log", journal)
  local b64 = sh("base64 -w 76 " .. dossier .. "/journal.log")
  local gz = sh("gzip -9c " .. dossier .. "/journal.log | base64 -w 76")
  local function eml(nom, type_, contenu)
    return ("From: Mon appli <app@monappli.example>\r\nSubject: ERREUR APP PHP : 3 erreurs\r\n"
      .. "Date: Wed, 23 Dec 2026 07:30:00 +0000\r\nMIME-Version: 1.0\r\n"
      .. "Content-Type: multipart/mixed; boundary=b\r\n\r\n--b\r\nContent-Type: text/plain; charset=utf-8\r\n\r\n"
      .. "Journal Laravel du 22/12/2026 : 3 erreurs.\r\n--b\r\nContent-Type: %s; name=\"%s\"\r\n"
      .. "Content-Disposition: attachment; filename=\"%s\"\r\nContent-Transfer-Encoding: base64\r\n\r\n%s--b--\r\n")
      :format(type_, nom, nom, contenu:gsub("\n", "\r\n"))
  end
  ecrire(dossier .. "/m20.eml", eml("laravel-2026-12-22.log", "text/plain", b64))
  ecrire(dossier .. "/m21.eml", eml("../.laravel-2026-12-21.log.gz", "application/gzip", gz))
  local boite = { uidvalidity = 7, uidnext = 22, emails = {
    { uid = 19, from = "x@exemple.fr", subject = "Autre" },
    { uid = 20, from = "app@monappli.example", subject = "ERREUR APP PHP : 3 erreurs", fichier = "m20.eml" },
    { uid = 21, from = "app@monappli.example", subject = "ERREUR APP PHP : 3 erreurs", fichier = "m21.eml" } } }
  ecrire(dossier .. "/boite.json", json.encode(boite))
  os.remove(dossier .. "/requetes.txt")
  ecrire(dossier .. "/t_pj.lua", IMAP_STUB .. [[
local r = read_emails { uids = { 20, 21 }, save_attachments = "pj", gunzip = true }
for _, e in ipairs(r.data) do print("SAUVE " .. e.uid .. " " .. table.concat(e.saved, ",")) end
print("SANS " .. tostring(read_emails({ uids = { 20 } }).data[1].saved))
print("E1 " .. tostring(read_emails({ uids = { 20 }, save_attachments = "" }).errorMessage))
]])
  local sortie = lancer("t_pj.lua", { env = IMAP })
  verifie(sortie:find("SAUVE 20 pj/laravel-2026-12-22.log\n", 1, true)
    and sortie:find("SAUVE 21 pj/laravel-2026-12-21.log\n", 1, true) and sortie:find("SANS nil", 1, true)
    and sortie:find("E1 save_attachments : un dossier est attendu", 1, true), sortie)
  verifie(lire(dossier .. "/pj/laravel-2026-12-22.log") == journal and lire(dossier .. "/pj/laravel-2026-12-21.log") == journal
    and not lire(dossier .. "/pj/laravel-2026-12-21.log.gz"), "contenu des journaux enregistrés")
  local r = lire(dossier .. "/requetes.txt") or ""
  verifie(r:find(";UID=20/;PARTIAL=0.67108864", 1, true) and r:find(";UID=20/;PARTIAL=0.262144", 1, true),
    "email entier avec save_attachments, tronqué sinon :\n" .. r)
  os.remove(dossier .. "/requetes.txt")

  -- every_new_email : email imposé
  ecrire(dossier .. "/workflows/t_mail_impose.lua", IMAP_STUB .. 'every_new_email { from = "app@monappli", subject = "ERREUR APP" }\n'
    .. 'local uids = start_workflow "t_mail_impose"\nprint("ENTREE=" .. table.concat(uids, ","))\nend_workflow()\n')
  sortie = lancer("workflows/t_mail_impose.lua dernier", { env = IMAP })
  verifie(entree_de(sortie) == "21" and sortie:find("◆ every_new_email : dernier (imposé en argument)", 1, true), sortie)
  verifie(entree_de(lancer("workflows/t_mail_impose.lua 20", { env = IMAP })) == "20", "UID 20")
  sortie = lancer("workflows/t_mail_impose.lua abc", { env = IMAP })
  verifie(sortie:find("email attendu en argument", 1, true) and not entree_de(sortie), sortie)
  boite.emails[2], boite.emails[3] = nil, nil
  ecrire(dossier .. "/boite.json", json.encode(boite))
  sortie = lancer("workflows/t_mail_impose.lua dernier", { env = IMAP })
  verifie(sortie:find("aucun email ne correspond dans INBOX", 1, true), sortie)
  verifie(decl("t_mail_impose") == nil or decl("t_mail_impose").cursor == nil, "curseur intact : "
    .. json.encode(decl("t_mail_impose") or {}))
  os.remove(dossier .. "/requetes.txt")
end)

-- Telegram simulé pour les déclencheurs : chaque appel est ajouté à appels.jsonl ({ methode, corps }) ; getUpdates
-- répond le contenu de updates.json ; sendMessage, un numéro de message (101, 102…) ; getMe : le bot « MonBot » ; le
-- fichier telegram_hs rend Telegram injoignable
local TG_STUB = [==[
require "t_horloge"
require "luaWork"
local json = require("json")
local systeme = require("systeme")
local function lire(nom)
  local f = io.open(nom, "rb")
  if not f then return nil end
  local c = f:read("a")
  f:close()
  return c
end
systeme.curl = function(o)
  local methode = o.url:match("/([%w]+)$")
  local corps = o.data_binary and o.data_binary.contenu
  local f = io.open("appels.jsonl", "ab")
  f:write((json.encode({ methode = methode, corps = json.decode(corps or "{}") }):gsub("%s*\n%s*", " ")), "\n")
  f:close()
  if lire("telegram_hs") then return "curl: (6) Could not resolve host: api.telegram.org", false end
  if methode == "getUpdates" then return '{"ok":true,"result":' .. (lire("updates.json") or "[]") .. '}', true end
  if methode == "getMe" then return '{"ok":true,"result":{"username":"MonBot"}}', true end
  if methode == "sendMessage" then
    local n = (tonumber(lire("message_id.txt")) or 100) + 1
    local g = io.open("message_id.txt", "wb")
    g:write(tostring(n))
    g:close()
    return '{"ok":true,"result":{"message_id":' .. n .. '}}', true
  end
  return '{"ok":true,"result":true}', true
end
]==]

-- Appels à Telegram notés par TG_STUB depuis le dernier relevé
local function appels_tg()
  local l = {}
  for ligne in (lire(dossier .. "/appels.jsonl") or ""):gmatch("[^\n]+") do l[#l + 1] = json.decode(ligne) end
  os.remove(dossier .. "/appels.jsonl")
  return l
end

test("every_telegram_command : seul le chat configuré compte, le texte qui suit la commande est l'entrée ; accusé de "
  .. "réception modifié à la fin (✅, ✗) ; commande en échec ou interrompue non retentée ; trop ancienne : ignorée avec une "
  .. "réponse ; mises à jour jamais consommées (critère 48)", function()
  horloge(0)
  local maintenant = os.time()
  local mises_a_jour = {}
  local function commande(id, mid, texte, age, chat)
    mises_a_jour[#mises_a_jour + 1] = { update_id = id, message = { message_id = mid, date = maintenant - (age or 10),
      chat = { id = chat or 4242 }, text = texte } }
    ecrire(dossier .. "/updates.json", json.encode(mises_a_jour))
  end
  os.remove(dossier .. "/appels.jsonl")
  ecrire(dossier .. "/workflows/t_cmd.lua", TG_STUB .. 'every_telegram_command "/Resume"\nlocal texte = start_workflow "t_cmd"\n'
    .. 'print("ENTREE=[" .. texte .. "]")\nif io.open("boum") then error("boum") end\nt_si(io.open("echec_cmd") ~= nil)\nend_workflow()\n')
  local function lancer_cmd() return lancer("workflows/t_cmd.lua --auto", { env = TELEGRAM }) end

  commande(500, 50, "/resume déjà là")
  local sortie = lancer_cmd()
  verifie(sortie:find("première vérification", 1, true) and not sortie:find("ENTREE"), "1re activation :\n" .. sortie)
  verifie(decl("t_cmd").cursor.update_id == 500 and #appels_tg() == 1, "référence : update_id 500, un seul getUpdates")

  commande(501, 51, "/resume 3", 10, 999)               -- autre chat
  commande(502, 52, "/autre")
  commande(503, 53, "/resume@AutreBot x")               -- pour un autre bot
  commande(504, 54, "/resumex")
  commande(505, 55, "/RESUME@MonBot  3 derniers  ")
  commande(506, 56, "/resume")
  sortie = lancer_cmd()
  verifie(sortie:find("ENTREE=[3 derniers]", 1, true), "commande 505 :\n" .. sortie)
  local a = appels_tg()
  local envoi, modif
  for _, x in ipairs(a) do
    verifie(x.methode ~= "getUpdates" or x.corps.offset == nil, "getUpdates ne doit jamais consommer (offset)")
    if x.methode == "sendMessage" then envoi = x end
    if x.methode == "editMessageText" then modif = x end
  end
  verifie(envoi and envoi.corps.text == "▶ t_cmd lancé" and envoi.corps.reply_parameters.message_id == 55
    and tostring(envoi.corps.chat_id) == "4242", "accusé de réception : " .. json.encode(envoi))
  local ack = tonumber(lire(dossier .. "/message_id.txt"))
  verifie(modif and modif.corps.message_id == ack and modif.corps.text:match("^✅ t_cmd terminé %(%d+ s%)$"),
    "accusé modifié : " .. json.encode(modif))
  -- Une commande par exécution : 506 (« /resume » seul, entrée vide) au lancement suivant
  sortie = lancer_cmd()
  verifie(sortie:find("ENTREE=[]", 1, true) and etat(derniere("t_cmd")).input == "", "506, /resume seul :\n" .. sortie)
  verifie(lancer_cmd() == "", "plus rien à traiter")
  appels_tg()

  -- Échec : ✗ et l'erreur ; pas de nouvel essai
  ecrire(dossier .. "/echec_cmd", "")
  commande(507, 57, "/resume x")
  sortie, code = lancer_cmd()
  os.remove(dossier .. "/echec_cmd")
  a = appels_tg()
  verifie(code == 1 and a[#a].methode == "editMessageText" and a[#a].corps.text == "✗ t_cmd : échec voulu", "échec :\n" .. sortie)
  verifie(not sortie:find("↻", 1, true) and not sortie:find("mis de côté", 1, true), "une commande n'est pas retentée :\n" .. sortie)
  verifie(lancer_cmd() == "" and decl("t_cmd").cursor.update_id == 507 and decl("t_cmd").attempts == nil, "507 passée")
  appels_tg()
  -- Arrêt brutal : remarqué à la vérification suivante, accusé « interrompu », pas de nouvel essai
  ecrire(dossier .. "/boum", "")
  commande(508, 58, "/resume y")
  sortie, code = lancer_cmd()
  os.remove(dossier .. "/boum")
  verifie(code ~= 0 and sortie:find("ENTREE=[y]", 1, true), sortie)
  local ack2 = tonumber(lire(dossier .. "/message_id.txt"))
  appels_tg()
  verifie(lancer_cmd() == "", "pas de nouvel essai après un arrêt brutal")
  a = appels_tg()
  verifie(a[#a].methode == "editMessageText" and a[#a].corps.message_id == ack2 and a[#a].corps.text == "✗ t_cmd : interrompu",
    "accusé après arrêt brutal : " .. json.encode(a[#a]))
  -- Trop ancienne : ignorée, avec une réponse
  commande(509, 59, "/resume vieux", 3 * 3600 + 120)
  sortie = lancer_cmd()
  a = appels_tg()
  verifie(sortie == "◷ t_cmd : ⏱ /resume ignorée : envoyée il y a 3 h\n" and a[#a].methode == "sendMessage"
    and a[#a].corps.text == "⏱ /resume ignorée : envoyée il y a 3 h" and a[#a].corps.reply_parameters.message_id == 59
    and decl("t_cmd").cursor.update_id == 509, "commande trop ancienne :\n" .. sortie)
  -- Telegram injoignable : vérification impossible
  ecrire(dossier .. "/telegram_hs", "")
  sortie = lancer("workflows/t_cmd.lua", { env = TELEGRAM })
  os.remove(dossier .. "/telegram_hs")
  verifie(sortie:find("⚠ t_cmd : vérification impossible : Telegram injoignable", 1, true) and not sortie:find("ABC-def", 1, true),
    sortie)
  appels_tg()
end)

test("every_new_line : la fin du fichier sert de référence ; lignes complètes seulement, filtrées par match, 1 000 au plus "
  .. "par exécution ; texte converti en UTF-8 ; rotation du journal détectée (critère 49)", function()
  local J = dossier .. "/app.log"
  local function ajouter(texte)
    local f = assert(io.open(J, "ab"))
    f:write(texte)
    f:close()
  end
  ecrire(J, "ancienne ERR 1\nancienne ERR 2\n")
  horloge(0)
  declenche("t_ligne", 'every_new_line { "app.log", match = "ERR" }', 'print("NB=" .. select(2, entree:gsub("\\n", "")) + 1)')
  verifie(lancer("workflows/t_ligne.lua --auto"):find("première vérification", 1, true), "1re activation")
  verifie(decl("t_ligne").cursor.position == 30, json.encode(decl("t_ligne")))
  ajouter("INFO a\r\nERR b\r\nERR c (pas fin")
  local sortie = lancer("workflows/t_ligne.lua --auto")
  verifie(entree_de(sortie) == '"ERR b"', "ligne complète seulement, CRLF :\n" .. sortie)
  ajouter("ie)\nERR \233t\233 en latin-1\n")
  sortie = lancer("workflows/t_ligne.lua --auto")
  verifie(entree_de(sortie) == '"ERR c (pas finie)\\nERR été en latin-1"', "suite de la ligne, Windows-1252 :\n" .. sortie)
  ajouter("INFO seulement\n")
  local n = #executions("t_ligne")
  verifie(lancer("workflows/t_ligne.lua --auto") == "" and #executions("t_ligne") == n, "lignes écartées par match")
  verifie(decl("t_ligne").cursor.position == #lire(J), "le curseur passe les lignes écartées")
  local lot = {}
  for i = 1, 1500 do lot[i] = "ERR " .. i end
  ajouter(table.concat(lot, "\n") .. "\n")
  sortie = lancer("workflows/t_ligne.lua --auto")
  verifie(sortie:find("NB=1000", 1, true) and sortie:find("◆ every_new_line : 1000 lignes", 1, true), "1 000 au plus :\n" .. sortie)
  sortie = lancer("workflows/t_ligne.lua --auto")
  verifie(sortie:find("NB=500", 1, true) and etat(derniere("t_ligne")).input:match("^ERR 1001\n"), "la suite :\n" .. sortie)
  -- Rotation : le fichier recommence, plus court que la position
  ecrire(J, "ERR après rotation\n")
  sortie = lancer("workflows/t_ligne.lua --auto")
  verifie(entree_de(sortie) == '"ERR après rotation"' and decl("t_ligne").cursor.generation == 1, "rotation :\n" .. sortie)
  os.remove(J)
  verifie(lancer("workflows/t_ligne.lua") == "◷ t_ligne : rien de nouveau (every_new_line app.log : fichier absent)\n", "absent")
  ecrire(J, "ERR recréé\n")
  verifie(entree_de(lancer("workflows/t_ligne.lua --auto")) == '"ERR recréé"', "fichier recréé : lu depuis le début")
end)

test("every_success_of : une exécution par réussite de l'autre workflow (la dernière s'il y en a eu plusieurs), avec sa "
  .. "donnée finale ; un échec ne compte pas ; lancé d'un autre dossier (critère 49)", function()
  horloge(0)
  ecrire(dossier .. "/workflows/t_source.lua", 'require "t_horloge"\nrequire "luaWork"\nstart_workflow "t_source"\n'
    .. 'set_data { n = tonumber(arg[1]), mot = "fin" }\nt_si(arg[2] == "echec")\nend_workflow()\n')
  declenche("t_suite", 'every_success_of "t_source"')
  verifie(lancer("workflows/t_suite.lua --auto"):find("première vérification", 1, true), "1re activation")
  verifie(lancer("workflows/t_suite.lua") == "◷ t_suite : rien de nouveau (every_success_of t_source : t_source n'a jamais "
    .. "réussi)\n", "jamais réussi")
  lancer("workflows/t_source.lua 1")
  local e = planif("t_source")
  verifie(e.lastExecution == derniere("t_source"), "lastExecution : " .. tostring(e.lastExecution))
  -- t_source lancé d'un autre dossier : lastExecution est relatif à ce dossier-là ; son JSON est retrouvé quand même
  local LR = dossier .. "/workflows/executions/last_run.json"
  local registre_json = json.decode(lire(LR))
  registre_json.t_source.lastExecution = "autre/lancement/" .. e.lastExecution:match("[^/]+$")
  ecrire(LR, json.encode(registre_json))
  local sortie = lancer("workflows/t_suite.lua --auto")
  verifie(entree_de(sortie) == '{ "mot": "fin", "n": 1 }', "donnée finale de t_source :\n" .. sortie)
  verifie(lancer("workflows/t_suite.lua --auto") == "", "déjà traité")
  horloge(5)
  lancer("workflows/t_source.lua 2")
  horloge(10)
  lancer("workflows/t_source.lua 3")
  local n = #executions("t_suite")
  verifie(entree_de(lancer("workflows/t_suite.lua --auto")) == '{ "mot": "fin", "n": 3 }', "la dernière des deux réussites")
  verifie(lancer("workflows/t_suite.lua --auto") == "" and #executions("t_suite") == n + 1, "une seule exécution pour deux réussites")
  horloge(15)
  lancer("workflows/t_source.lua 4 echec")
  verifie(lancer("workflows/t_suite.lua --auto") == "", "un échec ne déclenche rien")
end)

test("every_condition : une exécution par nouvelle valeur, nil ou false remet à zéro ; vérification impossible : ni "
  .. "exécution ni échec, affichée au plus une fois par heure, signalée (notify_by) après une heure, puis au retour (critères "
  .. "49, 50)", function()
  horloge(0)
  os.remove(dossier .. "/appels.jsonl")
  os.remove(dossier .. "/valeur.txt")
  ecrire(dossier .. "/workflows/t_cond.lua", TG_STUB .. 'notify_by "telegram"\nevery_condition(function()\n'
    .. '  if io.open("cond_erreur") then error("panne du capteur") end\n  local f = io.open("valeur.txt")\n'
    .. '  if not f then return nil end\n  local v = f:read("a")\n  f:close()\n  return v ~= "" and v\nend)\n'
    .. 'local valeur = start_workflow "t_cond"\nprint("ENTREE=" .. valeur)\nend_workflow()\n')
  local function cond(option) return lancer("workflows/t_cond.lua" .. (option or " --auto"), { env = TELEGRAM }) end
  verifie(cond():find("première vérification", 1, true), "1re activation")
  ecrire(dossier .. "/valeur.txt", "v1")
  verifie(cond():find("ENTREE=v1", 1, true), "v1")
  verifie(cond() == "", "même valeur : rien")
  ecrire(dossier .. "/valeur.txt", "v2")
  verifie(cond():find("ENTREE=v2", 1, true), "v2")
  ecrire(dossier .. "/valeur.txt", "")
  verifie(cond() == "" and decl("t_cond").cursor.value == nil, "false : remise à zéro")
  ecrire(dossier .. "/valeur.txt", "v2")
  verifie(cond():find("ENTREE=v2", 1, true), "après une remise à zéro, la même valeur redéclenche")
  appels_tg()

  -- Vérification impossible
  ecrire(dossier .. "/cond_erreur", "")
  local n = #executions("t_cond")
  local sortie, code = cond()
  verifie(code == 0 and sortie:match("^⚠ t_cond : vérification impossible : erreur dans la fonction : .-panne du capteur\n$"),
    "1re fois, affichée :\n" .. sortie)
  verifie(cond() == "", "dans l'heure : plus affichée (--auto)")
  verifie(cond(""):find("vérification impossible", 1, true), "à la main : toujours affichée")
  verifie(#appels_tg() == 0, "pas encore de signalement")
  horloge(3700)
  sortie = cond()
  local a = appels_tg()
  verifie(sortie:find("⚠ t_cond : vérification impossible", 1, true) and #a == 1 and a[1].methode == "sendMessage"
    and a[1].corps.text:find("⚠ t_cond : vérification impossible depuis 1 h", 1, true)
    and a[1].corps.text:find("panne du capteur", 1, true), "après une heure, signalée :\n" .. sortie .. json.encode(a))
  verifie(cond() == "" and #appels_tg() == 0, "signalée une seule fois")
  verifie(#executions("t_cond") == n and not planif("t_cond").failures, "ni exécution ni échec")
  os.remove(dossier .. "/cond_erreur")
  ecrire(dossier .. "/valeur.txt", "v3")
  sortie = cond()
  a = appels_tg()
  verifie(sortie:find("✓ t_cond : vérification de nouveau possible", 1, true) and sortie:find("ENTREE=v3", 1, true)
    and a[1].corps.text:find("✓ t_cond : vérification de nouveau possible", 1, true), "retour :\n" .. sortie)
  verifie(decl("t_cond").unavailable == nil, "état « impossible » effacé")
  -- Valeur non sérialisable : vérification impossible aussi
  declenche("t_cond2", "every_condition(function() return { f = print } end)")
  verifie(lancer("workflows/t_cond2.lua"):find("⚠ t_cond2 : vérification impossible : valeur non sérialisable en JSON", 1, true),
    "valeur non sérialisable")
end)

test("check, hours, days, at_most respectés ; --now les ignore, mais pas l'absence d'événement ; every limite à une exécution "
  .. "par période (critère 50)", function()
  horloge(0)
  local lire_valeur = 'function() local f = io.open("%s") local v = f and f:read("a") if f then f:close() end return v end'
  ecrire(dossier .. "/c1.txt", "a")
  declenche("t_check", "every_condition { " .. lire_valeur:format("c1.txt") .. ', check = "15 min" }')
  verifie(lancer("workflows/t_check.lua --auto"):find("première vérification", 1, true), "1re activation")
  ecrire(dossier .. "/c1.txt", "b")
  verifie(lancer("workflows/t_check.lua --auto") == "", "check : pas encore")
  local sortie = lancer("workflows/t_check.lua")
  verifie(sortie:find('◷ t_check : prochaine vérification le %d%d/%d%d/%d%d%d%d à %d%d:%d%d %(check "15 min"%)\n')
    and sortie:find("t_check.lua --now", 1, true), sortie)
  verifie(entree_de(lancer("workflows/t_check.lua --now")) == '"b"', "--now ignore check")
  ecrire(dossier .. "/c1.txt", "c")
  horloge(16 * 60)
  verifie(entree_de(lancer("workflows/t_check.lua --auto")) == '"c"', "check écoulé")

  -- hours, days : hors de la plage
  horloge(0)
  local h = os.date("*t").hour
  local plage = ("%02d:00-%02d:00"):format((h + 2) % 24, (h + 3) % 24)
  local demain = ({ "Sun", "Mon", "Tue", "Wed", "Thu", "Fri", "Sat" })[os.date("*t", os.time() + 86400).wday]
  declenche("t_heures", 'every_condition { function() return "x" end, hours = "' .. plage .. '", days = "' .. demain .. '" }')
  verifie(lancer("workflows/t_heures.lua --auto") == "", "hors plage : muet")
  sortie = lancer("workflows/t_heures.lua")
  verifie(sortie:find(('◷ t_heures : hors des moments de vérification (days "%s", hours "%s")'):format(demain, plage), 1, true),
    sortie)
  verifie(lancer("workflows/t_heures.lua --now"):find("première vérification", 1, true), "--now ignore hours et days")

  -- at_most : au plus une exécution par durée ; les événements attendent
  ecrire(dossier .. "/c2.txt", "a")
  declenche("t_atmost", "every_condition { " .. lire_valeur:format("c2.txt") .. ', at_most = "2 h" }')
  lancer("workflows/t_atmost.lua --auto")
  ecrire(dossier .. "/c2.txt", "b")
  verifie(entree_de(lancer("workflows/t_atmost.lua --auto")) == '"b"', "1re exécution")
  ecrire(dossier .. "/c2.txt", "c")
  verifie(lancer("workflows/t_atmost.lua --auto") == "", "at_most : pas encore")
  verifie(lancer("workflows/t_atmost.lua"):find('prochaine exécution possible le .- %(at_most "2 h"%)'), "message at_most")
  horloge(2 * 3600 + 60)
  verifie(entree_de(lancer("workflows/t_atmost.lua --auto")) == '"c"', "2 h après")

  -- every + déclencheur : au plus une exécution par période, au premier événement
  horloge(0)
  ecrire(dossier .. "/c3.txt", "a")
  ecrire(dossier .. "/workflows/t_every_decl.lua", 'require "t_horloge"\nrequire "luaWork"\nevery "1 day"\nevery_condition('
    .. lire_valeur:format("c3.txt") .. ')\nlocal v = start_workflow "t_every_decl"\nprint("ENTREE=" .. v)\nend_workflow()\n')
  verifie(lancer("workflows/t_every_decl.lua --auto"):find("première vérification", 1, true) and not planif("t_every_decl").attempt,
    "1re activation : pas d'essai compté (every reste dû)")
  ecrire(dossier .. "/c3.txt", "b")
  verifie(lancer("workflows/t_every_decl.lua --auto"):find("ENTREE=b", 1, true), "1er événement : exécuté")
  ecrire(dossier .. "/c3.txt", "c")
  verifie(lancer("workflows/t_every_decl.lua --auto") == "", "même jour : every attend")
  verifie(lancer("workflows/t_every_decl.lua --now"):find("ENTREE=c", 1, true), "--now ignore every")
end)

test("déclencheur et reprise : l'entrée enregistrée est réutilisée sans vérifier le déclencheur ; à la réussite, le curseur "
  .. "avance comme noté ; un événement en essai passe (critère 44)", function()
  horloge(120)
  local R = dossier .. "/rep"
  systeme.creer_dossier(R)
  ecrire(R .. "/r1.txt", "1")
  dater(R .. "/r1.txt", 300)
  declenche("t_rep", 'every_new_file { "rep", existing = true }', 't_si(io.open("echec_" .. entree:match("[^/]*$")) ~= nil)')
  ecrire(dossier .. "/echec_r1.txt", "")
  local sortie, code = lancer("workflows/t_rep.lua --auto")
  local json_r1 = derniere("t_rep")
  verifie(code == 1 and entree_de(sortie) == '"rep/r1.txt"', "r1 échoue :\n" .. sortie)
  ecrire(R .. "/r2.txt", "2")
  verifie(entree_de(lancer("workflows/t_rep.lua --auto")) == '"rep/r2.txt"', "r2 passe")
  os.remove(dossier .. "/echec_r1.txt")
  ecrire(R .. "/r3.txt", "3")                         -- un nouvel événement : la reprise ne s'en occupe pas
  sortie, code = lancer("workflows/t_rep.lua " .. json_r1)
  verifie(code == 0 and sortie:find("(reprise)", 1, true) and entree_de(sortie) == '"rep/r1.txt"'
    and sortie:find("◆ every_new_file : r1.txt", 1, true), "reprise de r1 :\n" .. sortie)
  local t = decl("t_rep")
  verifie(table.concat(t.cursor.files, ",") == "r1.txt,r2.txt" and t.attempts == nil, json.encode(t))
  verifie(entree_de(lancer("workflows/t_rep.lua --auto")) == '"rep/r3.txt"' and lancer("workflows/t_rep.lua --auto") == "",
    "r3 ensuite, r1 n'est pas retraité")
end)

test("every_file_update : une version restaurée avec une date plus ancienne est traitée une fois ; la reprise d'une "
  .. "exécution ancienne ne fait pas reculer le curseur (critères 44, 46)", function()
  horloge(0)
  local F = dossier .. "/doc.txt"
  ecrire(F, "v0")
  dater(F, 600)
  declenche("t_doc", 'every_file_update "doc.txt"', 't_si(io.open("echec_doc") ~= nil)')
  lancer("workflows/t_doc.lua --auto")
  ecrire(F, "v0 restauré")                             -- cp -p, rsync -t, archive : date antérieure à la référence
  dater(F, 3600)
  verifie(entree_de(lancer("workflows/t_doc.lua --auto")) == '"doc.txt"', "version restaurée traitée")
  verifie(lancer("workflows/t_doc.lua --auto") == "", "traitée une seule fois")
  -- V1 échoue, puis V2 réussit ; la reprise de V1 ne ramène pas le curseur à V1
  ecrire(dossier .. "/echec_doc", "")
  ecrire(F, "v1")
  dater(F, 300)
  local sortie, code = lancer("workflows/t_doc.lua --auto")
  local json_v1 = derniere("t_doc")
  verifie(code == 1 and entree_de(sortie) == '"doc.txt"', "V1 échoue :\n" .. sortie)
  os.remove(dossier .. "/echec_doc")
  ecrire(F, "v2, plus long")
  dater(F, 120)
  verifie(entree_de(lancer("workflows/t_doc.lua --auto")) == '"doc.txt"', "V2 traitée")
  local curseur = json.encode(decl("t_doc").cursor)
  sortie, code = lancer("workflows/t_doc.lua " .. json_v1)
  verifie(code == 0 and sortie:find("(reprise)", 1, true), "reprise de V1 :\n" .. sortie)
  verifie(json.encode(decl("t_doc").cursor) == curseur, "curseur : " .. json.encode(decl("t_doc").cursor))
  verifie(lancer("workflows/t_doc.lua --auto") == "", "V2 n'est pas retraitée")
end)

test("every_condition : la reprise d'une exécution ancienne ne fait pas reculer le curseur ; une horloge revenue en "
  .. "arrière ne fait pas retraiter la même valeur (critères 44, 49)", function()
  horloge(0)
  ecrire(dossier .. "/val.txt", "a")
  declenche("t_val", "every_condition(function() local f = io.open('val.txt') local v = f:read('a') f:close() return v end)",
    't_si(io.open("echec_val") ~= nil)')
  lancer("workflows/t_val.lua --auto")
  ecrire(dossier .. "/echec_val", "")
  ecrire(dossier .. "/val.txt", "b")
  local sortie, code = lancer("workflows/t_val.lua --auto")
  local json_b = derniere("t_val")
  verifie(code == 1 and entree_de(sortie) == '"b"', "b échoue :\n" .. sortie)
  os.remove(dossier .. "/echec_val")
  ecrire(dossier .. "/val.txt", "c")
  verifie(entree_de(lancer("workflows/t_val.lua --auto")) == '"c"', "c traitée")
  sortie, code = lancer("workflows/t_val.lua " .. json_b)
  verifie(code == 0 and sortie:find("(reprise)", 1, true), "reprise de b :\n" .. sortie)
  verifie(decl("t_val").cursor.value == "c", "curseur : " .. json.encode(decl("t_val").cursor))
  verifie(lancer("workflows/t_val.lua --auto") == "", "c n'est pas retraitée")
  horloge(-3600)                                       -- horloge corrigée d'une heure en arrière
  ecrire(dossier .. "/val.txt", "d")
  verifie(entree_de(lancer("workflows/t_val.lua --auto")) == '"d"', "d traitée")
  verifie(lancer("workflows/t_val.lua --auto") == "", "d traitée une seule fois")
end)

test("tableau.lua : en cours (verrou d'un processus vivant, étape en cours), échec, essai en attente, verrou "
  .. "abandonné, manual, déclencheur commenté, mémoires ; détail, coûts ; rien n'est écrit", function()
  local tb = dossier .. "/tb"
  systeme.creer_dossier(tb .. "/executions")
  ecrire(tb .. "/support.lua", 'require "luaWork"\nevery_new_issue { "o/r" }\nevery_issue_comment { "o/r" }\n'
    .. 'start_workflow "support"\nmemory "projet"\nmemory("projet/issue-" .. 1)\n')
  ecrire(tb .. "/essai.lua", 'require "luaWork"\nmanual "en test"\nevery_new_email { from = "x" }\n')
  ecrire(tb .. "/ancien.lua", 'require "luaWork"\n-- every_new_issue { "o/r" }\nstart_workflow "ancien"\n')
  ecrire(tb .. "/casse.lua", 'require "luaWork"\nevery_new_file { "d" }\n')
  local maintenant = os.time()
  local function iso(dt) return os.date("!%Y-%m-%dT%H:%M:%SZ", maintenant + dt) end
  local function execution(nom, date, j) ecrire(tb .. "/executions/" .. nom .. "_" .. date .. ".json", json.encode(j)) end
  execution("support", "2026-12-23_10-00-00", { startedAt = iso(-3600), finishedAt = iso(-3500),
    trigger = { event = "#1 premier" }, previous = { status = "ok", steps = {
      { label = "read issue : #1", status = "ok", startedAt = iso(-3600), endedAt = iso(-3599) } } } })
  execution("support", "2026-12-23_11-00-00", { startedAt = iso(-600),
    trigger = { event = "#2 deuxième" }, previous = { status = "ok", steps = {
      { label = "read issue : #2", status = "ok", startedAt = iso(-600), endedAt = iso(-599) },
      { label = "agent : corrige", status = "running", startedAt = iso(-630) } } } })
  execution("casse", "2026-12-23_09-00-00", { startedAt = iso(-7200),
    trigger = { event = "f.txt" }, previous = { status = "error", errorMessage = "telegram : curl (35)", steps = {
      { label = "notify : fin", status = "error", startedAt = iso(-7200), endedAt = iso(-7199) } } } })
  ecrire(tb .. "/executions/support.lock", systeme.processus() .. "\n" .. iso(-600))
  ecrire(tb .. "/executions/casse.lock", "999999 1 autre-machine\n" .. iso(-7200))
  ecrire(tb .. "/executions/last_run.json", json.encode({
    support = { lastRun = iso(-3600), trigger = { source = "every_new_issue o/r", attempts = {
      ["t1:i:2"] = { count = 1, at = iso(-600), event = "#2 deuxième" } } } },
    casse = { trigger = { attempts = { ["f"] = { count = 2, at = iso(-7200), event = "f.txt", error = "telegram : curl (35)" } } } } }))
  ecrire(tb .. "/executions/couts.json", json.encode({ total = { appels = 3, jetons = 900, cout_usd = 1.5 },
    mois = { [os.date("%Y-%m")] = { total = { appels = 2, jetons = 600, cout_usd = 1.25, sans_cout = 1 },
      workflows = { support = { appels = 2, jetons = 600, cout_usd = 1.25 } },
      modeles = { ["claude/opus"] = { appels = 2, jetons = 600, cout_usd = 1.25 } } },
      ["2026-01"] = { total = { appels = 1, jetons = 300, cout_usd = 0.25 } } } }))
  local avant = {}
  for _, f in ipairs(systeme.lister(tb .. "/executions")) do avant[f] = lire(tb .. "/executions/" .. f) end

  local sortie, code = lancer("tableau.lua status --dir tb")
  verifie(code == 0, "status :\n" .. sortie)
  local function ligne(nom) return sortie:match("\n%s*%d+ [^ ]+ " .. nom .. " [^\n]*") or "" end
  verifie(ligne("support"):find("●", 1, true) and ligne("support"):find("en cours depuis 10 min", 1, true),
    "support en cours :\n" .. sortie)
  verifie(sortie:find("étape : agent : corrige (depuis 10 min)", 1, true), "étape en cours :\n" .. sortie)
  verifie(sortie:find("every_new_issue + every_issue_comment", 1, true), "déclencheurs :\n" .. sortie)
  -- Windows : un verrou n'y dit pas quel processus le tient (il est gardé ouvert) ; le tableau le croit tenu
  verifie(systeme.windows or (ligne("casse"):find("✗ échec", 1, true) and sortie:find("⚠ verrou abandonné", 1, true)
    and sortie:find("↻ essai 2 en échec, nouvel essai", 1, true)), "casse :\n" .. sortie)
  verifie(ligne("essai"):find("◇", 1, true) and ligne("essai"):find("manual : en test", 1, true), "manual :\n" .. sortie)
  verifie(ligne("ancien"):find("‖", 1, true) and ligne("ancien"):find("déclencheur commenté", 1, true),
    "commenté :\n" .. sortie)
  verifie(sortie:find(systeme.windows and "2 en cours" or "1 en cours", 1, true)
    and sortie:find("2 appel(s), 1,25 $ (1 au coût inconnu)", 1, true),
    "pied :\n" .. sortie)
  verifie(not sortie:find("#2 deuxième[^\n]*\n[^\n]*↻"), "l'essai en cours n'est pas annoncé en attente :\n" .. sortie)

  sortie, code = lancer("tableau.lua detail support --dir tb")
  verifie(code == 0 and sortie:find("Mémoires : projet, projet/issue-…", 1, true)
    and sortie:find("▶ agent : corrige", 1, true) and sortie:find("✓ read issue : #1", 1, false) == nil
    and sortie:find("Exécutions récentes", 1, true) and sortie:find("1 min 40 s", 1, true)
    and sortie:find("Coûts [^\n]*: 2 appel%(s%), 1,25 %$"), "détail :\n" .. sortie)
  sortie = lancer("tableau.lua detail 1 --dir tb")
  verifie(sortie:find("── ancien", 1, true), "détail par numéro :\n" .. sortie)
  sortie = lancer("tableau.lua detail casse --dir tb")
  verifie(sortie:find("Erreur : telegram : curl (35)", 1, true) and sortie:find("essai 2", 1, true),
    "détail d'un échec :\n" .. sortie)
  sortie, code = lancer("tableau.lua couts --dir tb")
  verifie(code == 0 and sortie:find("claude/opus", 1, true) and sortie:find("2026-01  1 appel(s), 0,25 $", 1, true)
    and sortie:find("Depuis le début : 3 appel(s), 1,50 $", 1, true), "coûts :\n" .. sortie)
  sortie, code = lancer("tableau.lua detail inconnu --dir tb")
  verifie(code == 1 and sortie:find("introuvable", 1, true), "inconnu :\n" .. sortie)
  verifie(select(2, lancer("tableau.lua status --dir vide")) == 1, "dossier absent : code 1")
  for _, f in ipairs(systeme.lister(tb .. "/executions")) do
    verifie(avant[f] and avant[f] == lire(tb .. "/executions/" .. f), "fichier écrit ou ajouté : " .. f)
  end
end)

test("no_retry : après lui, un échec (ou un arrêt brutal) ne donne pas de nouvel essai : événement mis de côté, "
  .. "curseur avancé ; avant lui, nouvel essai normal ; avec every, pas d'échec compté ; hors suivi : erreur", function()
  horloge(0)
  local lire_val = "every_condition(function() local f = io.open('nr.txt') local v = f:read('a') f:close() return v end)"
  ecrire(dossier .. "/nr.txt", "a")
  declenche("t_nr", lire_val, 'set_data "x"\nt_si(io.open("echec_avant") ~= nil)\nno_retry "publié"\n'
    .. 'if io.open("boum") then error("boum") end\nt_si(io.open("echec_nr") ~= nil)')
  lancer("workflows/t_nr.lua --auto")                          -- référence
  -- échec avant no_retry : nouvel essai prévu
  ecrire(dossier .. "/echec_avant", "")
  ecrire(dossier .. "/nr.txt", "b")
  local sortie, code = lancer("workflows/t_nr.lua --auto")
  verifie(code == 1 and sortie:find("↻ nouvel essai", 1, true) and decl("t_nr").attempts, "avant no_retry :\n" .. sortie)
  os.remove(dossier .. "/echec_avant")
  sortie, code = lancer("workflows/t_nr.lua --auto --now")
  verifie(code == 0 and entree_de(sortie) == '"b"' and sortie:find("⊘ no_retry : publié", 1, true), "b réussie :\n" .. sortie)
  -- échec après no_retry : mis de côté aussitôt
  ecrire(dossier .. "/echec_nr", "")
  ecrire(dossier .. "/nr.txt", "c")
  sortie, code = lancer("workflows/t_nr.lua --auto")
  verifie(code == 1 and sortie:find("mis de côté sans nouvel essai (no_retry : publié)", 1, true)
    and not sortie:find("↻", 1, true), "après no_retry :\n" .. sortie)
  verifie(decl("t_nr").attempts == nil and decl("t_nr").cursor.value == "c", "curseur : " .. json.encode(decl("t_nr")))
  verifie(etat(derniere("t_nr")).noRetry.afterStep == 2, "noRetry dans le JSON")
  verifie(lancer("workflows/t_nr.lua --auto --now") == "", "c n'est pas réessayée")
  os.remove(dossier .. "/echec_nr")
  -- arrêt brutal après no_retry : mis de côté au passage suivant, sans nouvel essai
  ecrire(dossier .. "/boum", "")
  ecrire(dossier .. "/nr.txt", "d")
  sortie, code = lancer("workflows/t_nr.lua --auto")
  verifie(code ~= 0 and sortie:find("boum", 1, true), "arrêt brutal :\n" .. sortie)
  os.remove(dossier .. "/boum")
  sortie = lancer("workflows/t_nr.lua --auto --now")
  verifie(sortie:find("mis de côté sans nouvel essai", 1, true) and not entree_de(sortie)
    and decl("t_nr").cursor.value == "d", "après l'arrêt brutal :\n" .. sortie)
  -- every : pas d'échec compté, prochaine exécution à la date normale
  ecrire(dossier .. "/echec_nre", "")
  ecrire(dossier .. "/workflows/t_nre.lua", 'require "luaWork"\nevery "1 day"\nstart_workflow "t_nre"\nset_data "x"\n'
    .. 'no_retry()\nt_si(io.open("echec_nre") ~= nil)\nend_workflow()\n')
  sortie, code = lancer("workflows/t_nre.lua --auto")
  verifie(code == 1 and sortie:find("✗ pas de nouvel essai (no_retry) ; prochaine exécution", 1, true)
    and (planif("t_nre").failures or 0) == 0, "every :\n" .. sortie)
  os.remove(dossier .. "/echec_nre")
  -- hors suivi, ou raison invalide : erreur
  ecrire(dossier .. "/workflows/t_nrx.lua", 'require "luaWork"\nno_retry()\n')
  sortie, code = lancer("workflows/t_nrx.lua")
  verifie(code ~= 0 and sortie:find("no_retry doit être appelé après start_workflow", 1, true), "hors suivi :\n" .. sortie)
  ecrire(dossier .. "/workflows/t_nrx.lua", 'require "luaWork"\nstart_workflow "t_nrx"\nno_retry(3)\n')
  sortie, code = lancer("workflows/t_nrx.lua")
  verifie(code ~= 0 and sortie:find("no_retry : la raison est un texte", 1, true), "raison :\n" .. sortie)
end)

test("new_branch : branche existante déjà mergée dans from → repart de origin/from (push en avance rapide) ; commits "
  .. "à elle sans PR ouverte → from y est fusionnée, conflit → échec ; PR ouverte, ou gh indisponible → reprise", function()
  if systeme.windows or not select(2, systeme.executer("git --version")) then return end
  local d = dossier .. "/nb"
  systeme.creer_dossier(d)
  local G = "git -c user.name=t -c user.email=t@t.invalid "
  local function sh(c) local s, bon = systeme.executer("cd " .. q(d .. "/graine") .. " && " .. c) verifie(bon, c .. " :\n" .. s) return s end
  verifie(select(2, systeme.executer("cd " .. q(d) .. " && git init -q --bare distant.git && git init -q -b beta graine"
    .. " && cd graine && printf 'l1\\nl2\\nl3\\n' > a.txt && echo b > b.txt && " .. G .. "add -A && " .. G
    .. "commit -q -m init && git remote add origin ../distant.git && git push -q origin beta")), "dépôt de départ")
  ecrire(dossier .. "/faux_gh_nb", "#!/bin/sh\ncase \"$1 $2\" in\n  \"pr list\") if [ -f \"$(dirname \"$0\")/gh_nb_ouverte\" ]; "
    .. "then echo '[{\"number\":1}]'; else echo '[]'; fi;;\nesac\n")
  systeme.executer("chmod +x " .. q(dossier .. "/faux_gh_nb"))
  -- t_nb : new_branch, affiche data, puis (si nb_modif existe) modifie le fichier qu'il nomme, valide et pousse
  ecrire(dossier .. "/workflows/t_nb.lua", "require \"luaWork\"\nlocal DISTANT = " .. ("%q"):format(d .. "/distant.git") .. [==[

start_workflow "t_nb"
workdir { clone = DISTANT }
local b = new_branch { "agent/nb", from = "beta" }
local w = require("travail").dossier
print("NB=" .. tostring(b.data.created) .. "|" .. tostring(b.data.restarted) .. "|" .. tostring(b.data.updated))
local p = io.popen("cd '" .. w .. "' && git log --format=%s origin/beta..HEAD | tr '\\n' ','") print("PROPRES=" .. p:read("a")) p:close()
local f = io.open(script_dir .. "/../nb_modif")
if f then
  local quoi = f:read("l") f:close()
  os.execute("cd '" .. w .. "' && printf 'agent\\n' >> " .. quoi .. " && git -c user.name=t -c user.email=t@t.invalid commit -qam 'fix: agent " .. quoi .. "'")
  push()
end
end_workflow()
]==])
  local env = { GH = dossier .. "/faux_gh_nb" }
  -- 1. création, un commit poussé ; puis « PR mergée » (merge commit sur beta) et beta avance
  ecrire(dossier .. "/nb_modif", "b.txt")
  local sortie, code = lancer("workflows/t_nb.lua", { env = env })
  verifie(code == 0 and sortie:find("NB=true|nil|nil", 1, true), "création :\n" .. sortie)
  sh("git fetch -q origin && " .. G .. "merge -q --no-ff --no-edit origin/agent/nb && " .. G
    .. "commit -q --allow-empty -m 'suite de beta' && git push -q origin beta")
  -- 2. déjà entièrement dans beta : repart de origin/beta, nouveau commit poussé sans force
  sortie, code = lancer("workflows/t_nb.lua", { env = env })
  verifie(code == 0 and sortie:find("agent/nb : déjà entièrement dans origin/beta, repart de là", 1, true)
    and sortie:find("NB=false|true|nil", 1, true) and sortie:find("PROPRES=\n", 1, true)
    and sortie:find("agent/nb → origin", 1, true), "branche mergée :\n" .. sortie)
  local base = systeme.executer("git -C " .. q(d .. "/distant.git") .. " merge-base --is-ancestor beta agent/nb && echo OUI")
  verifie(base:find("OUI", 1, true), "agent/nb part de beta")
  -- 3. commits à elle, PR ouverte : reprise telle quelle, même si beta a avancé
  sh(G .. "commit -q --allow-empty -m 'beta avance' && git push -q origin beta")
  ecrire(dossier .. "/gh_nb_ouverte", "")
  os.remove(dossier .. "/nb_modif")
  sortie, code = lancer("workflows/t_nb.lua", { env = env })
  verifie(code == 0 and sortie:find("reprise de agent/nb (", 1, true) and sortie:find("NB=false|nil|nil", 1, true),
    "PR ouverte :\n" .. sortie)
  -- 4. gh indisponible : reprise telle quelle, avertissement
  sortie, code = lancer("workflows/t_nb.lua", { env = { GH = dossier .. "/gh_absent" } })
  verifie(code == 0 and sortie:find("⚠ PR ouverte de agent/nb inconnue", 1, true)
    and sortie:find("NB=false|nil|nil", 1, true), "gh absent :\n" .. sortie)
  -- 5. sans PR ouverte (fermée) : beta y est fusionnée, ses commits gardés
  os.remove(dossier .. "/gh_nb_ouverte")
  sortie, code = lancer("workflows/t_nb.lua", { env = env })
  verifie(code == 0 and sortie:find("reprise de agent/nb, sans PR ouverte : origin/beta y est fusionnée", 1, true)
    and sortie:find("NB=false|nil|true", 1, true) and sortie:find("fix: agent b.txt", 1, true), "sans PR :\n" .. sortie)
  -- 6. sans PR ouverte, en conflit avec beta (même ligne modifiée) : échec, rien de poussé, clone propre
  ecrire(dossier .. "/nb_modif", "a.txt")
  sortie, code = lancer("workflows/t_nb.lua", { env = env })   -- (fusion de l'étape 5, puis commit sur a.txt, poussé)
  verifie(code == 0, "commit sur a.txt :\n" .. sortie)
  sh("printf 'beta\\n' >> a.txt && " .. G .. "commit -qam 'beta modifie a' && git push -q origin beta")
  local avant = systeme.executer("git -C " .. q(d .. "/distant.git") .. " rev-parse agent/nb")
  sortie, code = lancer("workflows/t_nb.lua", { env = env })
  verifie(code == 1 and sortie:find("agent/nb existe déjà sur origin, sans PR ouverte, avec des commits absents de beta, "
    .. "et en conflit avec origin/beta", 1, true), "conflit :\n" .. sortie)
  verifie(systeme.executer("git -C " .. q(d .. "/distant.git") .. " rev-parse agent/nb") == avant, "rien de poussé")
  local etat_clone = systeme.executer("git -C " .. q(dossier .. "/cache/t_nb") .. " status --porcelain")
  verifie(etat_clone == "", "merge annulé, clone propre :\n" .. etat_clone)
  os.remove(dossier .. "/nb_modif")
  -- 7. branche supprimée sur origin (GitHub) : fetch --prune, elle est recréée depuis beta
  systeme.executer("git -C " .. q(d .. "/distant.git") .. " branch -D agent/nb")
  sortie, code = lancer("workflows/t_nb.lua", { env = env })
  verifie(code == 0 and sortie:find("NB=true|nil|nil", 1, true) and sortie:find("créée depuis origin/beta", 1, true),
    "branche supprimée sur origin :\n" .. sortie)
end)

test("fetch_remote : rsync (ici local) : motif, skip_today, dates gardées, droits 600, seuls les fichiers nouveaux ou "
  .. "modifiés copiés ; source, hôte, to invalides ; rsync absent", function()
  if systeme.windows or not select(2, systeme.executer("rsync --version")) then return end
  local src, dst = dossier .. "/fr_src", dossier .. "/fr_dst"
  systeme.creer_dossier(src .. "/sous")
  ecrire(src .. "/laravel-a.log", "A")
  ecrire(src .. "/laravel-b.log", "B")
  ecrire(src .. "/autre.txt", "X")
  ecrire(src .. "/sous/laravel-c.log", "C")
  systeme.executer("touch -d '2026-01-02 03:04:05' " .. q(src .. "/laravel-a.log"))
  ecrire(dossier .. "/workflows/t_fr.lua", 'require "luaWork"\nlocal o = require("json").decode(arg[1])\n'
    .. 'if o.positionnel then o.positionnel = nil o[1], o.source = o.source, nil end\nlocal r = fetch_remote(o)\nprint("FR=" .. r.status .. "|" .. (r.status == "ok" and (table.concat(r.data.copied, ",") '
    .. '.. "|" .. table.concat(r.data.skipped, ",") .. "|" .. r.data.listed) or r.errorMessage))\n')
  local function fr(o, opts)
    local sortie = lancer("workflows/t_fr.lua " .. q(json.encode(o)), opts)
    return sortie:match("FR=([^\n]*)") or sortie
  end
  local base = { source = src, pattern = "laravel-*.log", to = dst, skip_today = true }
  local r = fr(base)
  verifie(r == "ok|laravel-a.log|laravel-b.log|2", "premier passage : " .. r)
  local info = systeme.executer("stat -c '%a %Y' " .. q(dst .. "/laravel-a.log"))
  local attendu = systeme.executer("stat -c '%Y' " .. q(src .. "/laravel-a.log"))
  verifie(info:match("^600 ") and info:match("(%d+)%s*$") == attendu:match("%d+"), "droits et date : " .. info)
  verifie(not lire(dst .. "/laravel-b.log") and not lire(dst .. "/autre.txt") and not lire(dst .. "/laravel-c.log"),
    "seul a copié")
  base.positionnel = true
  verifie(fr(base) == "ok||laravel-b.log|2", "rien de nouveau (forme positionnelle) : " .. fr(base))
  base.positionnel = nil
  ecrire(src .. "/laravel-a.log", "A2")
  systeme.executer("touch -d '2026-01-03 03:04:05' " .. q(src .. "/laravel-a.log"))   -- (sinon : modifié aujourd'hui)
  verifie(fr(base) == "ok|laravel-a.log|laravel-b.log|2", "a modifié recopié")
  verifie(lire(dst .. "/laravel-a.log") == "A2", "contenu à jour")
  verifie(fr({ source = src, pattern = "laravel-*.log", to = dst }) == "ok|laravel-b.log||2", "sans skip_today : b copié")
  verifie(fr({ source = "-e sh:x/", to = dst }):find("source invalide", 1, true), "source en option")
  verifie(fr({ source = "a b:x/", to = dst }):find("hôte invalide", 1, true), "hôte invalide")
  verifie(fr({ source = src }):find("dossier local (to) manquant", 1, true), "to manquant")
  verifie(fr({ source = src, to = dst, pattern = "a/b" }):find("pattern : un motif de nom", 1, true), "pattern avec /")
  verifie(fr({ source = src, to = dst }, { env = { RSYNC = dossier .. "/rsync_absent" } }):find("rsync introuvable", 1, true),
    "rsync absent")
  verifie(fr({ source = dossier .. "/fr_absent", to = dst }):find("rsync : code de sortie", 1, true), "source absente")
end)

print(("\n%d tests réussis, %d en échec"):format(reussis, #rates))
if #rates == 0 then
  assert(dossier:find("lua_work_tests_", 1, true))
  systeme.executer((systeme.windows and "rmdir /s /q " or "rm -rf ") .. q(dossier))
else
  print("Dossier de test conservé pour analyse : " .. dossier)
end
os.exit(#rates == 0 and 0 or 1)
