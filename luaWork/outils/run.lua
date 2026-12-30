-- Lance une commande ou un script et récupère sa sortie (standard et erreurs) dans data.
--   run "./scripts/sauvegarde.sh"
--   run { "python3 analyse.py", args = { fichier }, dir = "scripts", stdin = true, ok_codes = { 0, 1 } }
-- command (ou le premier élément) : la ligne de commande, passée telle quelle au shell (sh ; Windows : cmd.exe),
--   depuis le workdir du workflow (sans start_workflow : le dossier où le script est lancé).
-- args : arguments ajoutés à la commande, chacun protégé (espaces, guillemets…) : à utiliser pour toute valeur
--   venue d'ailleurs (email, fichier, IA), jamais collée dans command.
-- dir : dossier où lancer la commande (relatif : depuis le workdir) ; stdin = true : data envoyé sur l'entrée standard (texte, ou JSON).
-- isolated = "lecture" | "jetable" | "ecriture" (ou true = "lecture") : commande lancée dans le bac à sable
--   (cdc EF16), qui ne voit que dir (monté en /projet, dossier courant par défaut), sans réseau ; options ro,
--   exclude, timeout (secondes, 60 par défaut). Sans bac à sable possible : erreur, la commande n'est pas lancée.
-- ok_codes : codes de sortie acceptés (0 par défaut). Un autre code est une erreur : en mode suivi, le workflow
--   s'arrête. Sortie : data = texte (fins de ligne LF, sans les retours à la ligne finaux).
local systeme = require("systeme")
local json = require("json")
local travail = require("travail")

local LIGNES_ERREUR = 10   -- fin de la sortie reprise dans le message d'erreur

local etape = tool("run", function(input, argument)
  local cmd, opt = argument, {}
  if type(argument) == "table" then cmd, opt = argument.command, argument end
  if type(cmd) ~= "string" or not cmd:find("%S") then return fail("commande manquante") end
  if opt.args ~= nil then
    if type(opt.args) ~= "table" then return fail("args doit être une liste") end
    for _, a in ipairs(opt.args) do cmd = cmd .. " " .. systeme.argument(a) end
  end
  local dir = travail.chemin(opt.dir) or travail.dossier
  if dir ~= nil then
    local d = type(dir) == "string" and systeme.info(dir)
    if not d or d.type ~= "dossier" then return fail("dossier absent : " .. tostring(dir)) end
  end
  local codes = opt.ok_codes or { 0 }
  if type(codes) ~= "table" then codes = { codes } end

  local entree
  if opt.stdin then entree = type(input.data) == "string" and input.data or json.encode(input.data) end
  local sortie, code, fin
  if opt.isolated then
    local r, err = systeme.isoler(cmd, { dossier = dir or ".", mode = opt.isolated ~= true and opt.isolated or nil,
      ro = opt.ro, exclude = opt.exclude, duree = opt.timeout, entree = entree })
    if not r then return fail(err) end
    if r.depassee then return fail("durée dépassée (" .. (opt.timeout or 60) .. " s)") end
    sortie, code, fin = r.sortie, r.code, r.fin
  else
    local coupee
    sortie, code, fin, coupee = systeme.commande(cmd, { dossier = dir, entree = entree })
    if coupee then return fail(("sortie trop longue (plus de %d octets) : commande interrompue"):format(systeme.MAX_SORTIE)) end
  end
  sortie = sortie:gsub("\r\n", "\n"):gsub("\n+$", "")

  if fin == "exit" then
    for _, c in ipairs(codes) do
      if c == code then return ok(sortie) end
    end
  end
  local lignes = {}
  for l in sortie:gmatch("[^\n]+") do lignes[#lignes + 1] = l end
  local extrait = table.concat(lignes, "\n", math.max(1, #lignes - LIGNES_ERREUR + 1))
  return fail((fin == "signal" and "arrêtée par le signal " or "code de sortie ") .. tostring(code)
    .. (extrait ~= "" and (" :\n" .. extrait) or ""))
end)

-- { "ls", dir = … } devient { command = "ls", dir = … } : l'argument d'un outil doit pouvoir s'écrire en JSON
return function(argument)
  if type(argument) == "table" and argument[1] ~= nil and argument.command == nil then
    local copie = {}
    for k, v in pairs(argument) do copie[k] = v end
    copie.command, copie[1] = argument[1], nil
    argument = copie
  end
  return etape(argument)
end
