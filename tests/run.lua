-- Tests automatisés : critères d'acceptation du cdc (§ 9) et corrections de la v0.14
-- Lancement, depuis la racine du projet : lua5.4 tests/run.lua
--
-- Sans réseau, sans clé, sans email : le code est copié dans un dossier temporaire SANS .env,
-- les scripts sont lancés avec un environnement vide (env -i), l'API IA est simulée par des
-- fichiers (AI_BASE_URL=file://...) et SMTP n'est jamais configuré (l'email part en brouillon).

local racine = arg[0]:match("^(.*)/tests/[^/]+$") or (arg[0]:find("^tests/") and ".") or ".."
package.path = racine .. "/?.lua;" .. package.path
local json = require("json")
local shell = require("shell")
local q = shell.quote

local function lire(chemin)
  local f = io.open(chemin)
  if not f then return nil end
  local contenu = f:read("a")
  f:close()
  return contenu
end

local function ecrire(chemin, contenu)
  local f = assert(io.open(chemin, "w"))
  f:write(contenu)
  f:close()
end

-- Copie du code dans un dossier temporaire
local dossier = shell.executer("mktemp -d -t lua_work_tests.XXXXXX"):gsub("%s+$", "")
assert(dossier:find("lua_work_tests%."), "mktemp a échoué")
shell.executer(("cd %s && cp -r outils.lua json.lua shell.lua env.lua outils workflows exemples %s")
  :format(q(racine), q(dossier)))

-- API IA simulée : curl lit la « réponse » dans un fichier
local NOTES = "Réunion de test – notes\nParticipants : Alice, Bob\nActions : Bob installe le certificat."
local SUJET_B64 = "UsOpdW5pb24gZGUgdGVzdCDigJMgbm90ZXM="   -- base64 de la première ligne de NOTES
for nom, reponse in pairs({
  ok = { choices = { { message = { content = NOTES } } } },
  erreur = { error = { message = "modèle inconnu" } },
}) do
  shell.executer("mkdir -p " .. q(dossier .. "/api_" .. nom .. "/chat"))
  ecrire(dossier .. "/api_" .. nom .. "/chat/completions", json.encode(reponse))
end
local IA_OK = { AI_BASE_URL = "file://" .. dossier .. "/api_ok", AI_MODEL = "m" }
local IA_ERREUR = { AI_BASE_URL = "file://" .. dossier .. "/api_erreur", AI_MODEL = "m" }

-- Lance « lua5.4 <commande> » dans le dossier de test, avec un environnement vide (ni .env ni clé)
--   opts.env : variables à définir ; opts.entree : texte lu par confirm ; opts.delai : limite en secondes
local function lancer(commande, opts)
  opts = opts or {}
  local vars = { "PATH=" .. os.getenv("PATH"), "LANG=C.UTF-8" }
  for k, v in pairs(opts.env or {}) do vars[#vars + 1] = k .. "=" .. v end
  for i, v in ipairs(vars) do vars[i] = q(v) end
  ecrire(dossier .. "/entree.txt", opts.entree or "")
  local cmd = ("cd %s && %s env -i %s lua5.4 %s < entree.txt 2>&1"):format(q(dossier),
    opts.delai and ("timeout " .. opts.delai) or "", table.concat(vars, " "), commande)
  local p = io.popen(cmd)
  local sortie = p:read("a")
  local _, _, code = p:close()
  return sortie, code
end

-- Écrit un petit workflow de test ; il affiche la donnée finale sous la forme FINAL=...
local function workflow(nom, corps)
  ecrire(dossier .. "/workflows/" .. nom .. ".lua", 'require "outils"\nstart_workflow "' .. nom .. '"\n'
    .. corps .. '\nprint("FINAL=" .. tostring(previous.data))\n')
end

-- Fichiers d'exécution d'un workflow, du plus ancien au plus récent
local function executions(nom)
  local liste = {}
  for f in shell.executer("ls " .. q(dossier .. "/executions") .. " 2>/dev/null"):gmatch("[^\n]+") do
    if nom == nil or f:sub(1, #nom + 1) == nom .. "_" then liste[#liste + 1] = "executions/" .. f end
  end
  table.sort(liste)
  return liste
end

local function derniere(nom) local l = executions(nom); return l[#l] end
local function etat(chemin) return json.decode(lire(dossier .. "/" .. chemin)) end

-- Statut de chaque étape, "↷" si elle a été rejouée : ex. "↷ ok ok error"
local function statuts(e)
  local l = {}
  for i, s in ipairs(e.previous.steps) do l[i] = s.replayed and "↷" or s.status end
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

print("Dossier de test : " .. dossier .. "\n")

test("demo.lua sans configuration : 5 étapes ok, actions.md produit (critères 1, 2, 3, 6, 24)", function()
  local sortie, code = lancer("workflows/demo.lua")
  verifie(code == 0, "code de sortie " .. tostring(code))
  verifie((lire(dossier .. "/actions.md") or ""):find("Bob installe le certificat", 1, true), "actions.md incomplet")
  local e = etat(derniere("demo"))
  verifie_format(e)
  verifie(statuts(e) == "ok ok ok ok ok", statuts(e))
  verifie(select(2, sortie:gsub("▶ ", "")) == 5 and select(2, sortie:gsub("✓ ", "")) == 5, "lignes ▶ / ✓ attendues")
end)

test("deux exécutions produisent deux fichiers distincts (critère 7)", function()
  local avant = #executions("demo")
  lancer("workflows/demo.lua")
  verifie(#executions("demo") == avant + 1, "pas de nouveau fichier d'exécution")
end)

local json_notes   -- exécution de notes_reunion partagée par les trois tests suivants

test("échec de ai : code 1, étape en error, clé manquante nommée (critères 4, 13, 16, 17)", function()
  local _, code = lancer("workflows/notes_reunion.lua exemples/reunion.txt equipe@test.fr", { env = IA_ERREUR })
  verifie(code == 1, "code de sortie " .. tostring(code))
  json_notes = derniere("notes_reunion")
  local e = etat(json_notes)
  verifie_format(e)
  verifie(statuts(e) == "ok error", statuts(e))
  verifie(e.previous.errorMessage:find("modèle inconnu", 1, true), "erreur de l'API non reprise")
  verifie(e.previous.errorMessage:find("AI_API_KEY", 1, true), "clé manquante non nommée : " .. e.previous.errorMessage)
  verifie(e.script == "workflows/notes_reunion.lua" and e.args[1] == "exemples/reunion.txt"
    and e.args[2] == "equipe@test.fr", "script / args mal enregistrés")
  local n = 0
  for _ in pairs(e.outputs) do n = n + 1 end
  verifie(n == 1 and e.outputs[e.previous.steps[1].id], "outputs ne doit contenir que l'étape réussie")
end)

test("reprise : étapes réussies rejouées, refus de confirm → arrêt avant l'envoi (critères 11, 18)", function()
  local sortie, code = lancer("workflows/notes_reunion.lua " .. json_notes, { env = IA_OK, entree = "n\n" })
  verifie(code == 1, "code de sortie " .. tostring(code))
  verifie(derniere("notes_reunion") == json_notes, "la reprise doit écrire dans le même fichier")
  local e = etat(json_notes)
  verifie_format(e)
  verifie(statuts(e) == "↷ ok ok ok error", statuts(e))
  verifie(#e.resumedAt == 1, "resumedAt doit contenir une date")
  verifie(sortie:find("↷ read file", 1, true), "ligne ↷ attendue")
  verifie(not lire(dossier .. "/brouillon.eml"), "aucun email ne doit être produit")
end)

test("2e reprise : notes réaffichées avant confirm, brouillon conforme (critères 12, 19)", function()
  local sortie, code = lancer("workflows/notes_reunion.lua " .. json_notes, { env = IA_OK, entree = "o\n" })
  verifie(code == 0, "code de sortie " .. tostring(code) .. "\n" .. sortie)
  verifie(statuts(etat(json_notes)) == "↷ ↷ ↷ ↷ ok ok", statuts(etat(json_notes)))
  local notes, question = sortie:find("Participants : Alice", 1, true), sortie:find("Envoyer ces notes", 1, true)
  verifie(notes and question and notes < question, "les notes doivent être réaffichées avant la question")
  local mail = lire(dossier .. "/brouillon.eml") or ""
  verifie(mail:find("\r\nTo: equipe@test.fr\r\n", 1, true), "destinataire d'origine (arg[2]) non retrouvé")
  verifie(mail:find("\r\nSubject: =?UTF-8?B?" .. SUJET_B64 .. "?=\r\n", 1, true), "sujet non encodé (RFC 2047)")
  verifie(mail:find("\r\nDate: %a%a%a, %d%d %a%a%a %d%d%d%d %d%d:%d%d:%d%d %+0000\r\n"), "en-tête Date")
  verifie(mail:find("\r\nMIME-Version: 1.0\r\n", 1, true), "en-tête MIME-Version")
  verifie(not mail:find("[^\r]\n"), "toutes les fins de ligne doivent être CRLF")
end)

test("sortie retirée du JSON : l'étape et toutes les suivantes sont réexécutées (critère 22)", function()
  local chemin = derniere("demo")
  local e = etat(chemin)
  e.outputs[e.previous.steps[2].id] = nil
  ecrire(dossier .. "/" .. chemin, json.encode(e))
  lancer("workflows/demo.lua " .. chemin)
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
  workflow("t_arg", "read_file(arg[1])")
  local _, code = lancer("workflows/t_arg.lua donnees.json")
  local e = etat(derniere("t_arg"))
  verifie(code == 0 and e.resumedAt == nil, "ne doit pas être traité comme une reprise")
  verifie(e.args[1] == "donnees.json" and e.script == "workflows/t_arg.lua", "args / script mal enregistrés")
end)

test("pendant un outil, le JSON montre son étape en running (critère 5)", function()
  ecrire(dossier .. "/outils/t_espion.lua", [[
local json = require("json")
return tool("t_espion", function(input, chemin)
  local f = io.open(chemin)
  local e = json.decode(f:read("a"))
  f:close()
  local s = e.previous.steps[#e.previous.steps]
  return ok(s.status .. "/" .. tostring(s.endedAt))
end)]])
  workflow("t_espion", 'local chemin = io.popen("ls executions/t_espion_*.json"):read("l")\nt_espion(chemin)')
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
  ecrire(dossier .. "/outils/t_plante.lua", 'return tool("t_plante", function() error("aïe") end)')
  ecrire(dossier .. "/outils/t_muet.lua", 'return tool("t_muet", function() return "rien" end)')
  ecrire(dossier .. "/t_erreurs.lua", 'require "outils"\nlocal a, b = t_plante(), t_muet()\n'
    .. 'print(a.status, a.errorMessage)\nprint(b.status, b.errorMessage)\n')
  local sortie, code = lancer("t_erreurs.lua")
  verifie(code == 0, "le script ne doit pas planter :\n" .. sortie)
  verifie(sortie:find("error\tt_plante : [^\n]*aïe"), "plantage non converti en error :\n" .. sortie)
  verifie(sortie:find("error\tt_muet : réponse invalide", 1, true), "réponse invalide non détectée")
end)

test("2 000 appels d'outil en mode autonome en moins de 10 s", function()
  ecrire(dossier .. "/t_boucle.lua", 'require "outils"\nfor i = 1, 2000 do set_data(i) end\n')
  local _, code = lancer("t_boucle.lua", { delai = 10 })
  verifie(code == 0, code == 124 and "trop lent : interrompu au bout de 10 s" or "code de sortie " .. tostring(code))
end)

test("netrc : identifiants entre guillemets (mot de passe avec espaces, guillemet, antislash)", function()
  local ligne = shell.netrc("smtp.exemple.fr", "moi@exemple.fr", 'ab cd"e\\f')
  verifie(ligne == 'machine smtp.exemple.fr login "moi@exemple.fr" password "ab cd\\"e\\\\f"\n', ligne)
end)

print(("\n%d tests réussis, %d en échec"):format(reussis, #rates))
if #rates == 0 then
  shell.executer("rm -rf " .. q(dossier))
else
  print("Dossier de test conservé pour analyse : " .. dossier)
end
os.exit(#rates == 0 and 0 or 1)
