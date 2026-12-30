-- Tout ce qui dépend du système (Linux ou Windows) est ici, et seulement ici.
-- Les outils (plugins) n'écrivent jamais de ligne de commande : pour un appel réseau, ils utilisent
-- systeme.curl, qui passe toutes les options à curl par un fichier de configuration.

local M = {}

-- Vrai sous Windows (le séparateur de dossiers de Lua y est l'antislash)
M.windows = package.config:sub(1, 1) == "\\"

-- Met une valeur entre guillemets pour la ligne de commande (sh ou cmd.exe). Réservé à la bibliothèque
-- et aux tests, pour des chemins de fichiers : les outils passent par systeme.curl.
function M.argument(s)
  s = tostring(s)
  if M.windows then
    -- sous cmd.exe, % et " gardent un sens spécial même entre guillemets
    assert(not s:find('[%%"]'), "caractère non accepté dans une ligne de commande Windows : " .. s)
    return '"' .. s .. '"'
  end
  return "'" .. s:gsub("'", "'\\''") .. "'"
end

-- Chemin au format du système (antislashs sous Windows), pour les commandes du système
local function natif(chemin)
  return M.windows and (chemin:gsub("/", "\\")) or chemin
end

-- Exécute une commande ; renvoie sa sortie (standard et erreurs), son succès et son code de sortie
function M.executer(cmd)
  cmd = cmd .. " 2>&1"
  if M.windows and cmd:sub(1, 1) == '"' then cmd = '"' .. cmd .. '"' end  -- cmd.exe /c ôte une paire de guillemets
  local p = assert(io.popen(cmd))
  local sortie = p:read("a")
  local ok, _, code = p:close()
  return sortie, ok == true, code
end

-- Commande de l'utilisateur (outil run), passée telle quelle au shell (sh ; Windows : cmd.exe).
-- options.dossier : dossier où la lancer ; options.entree : texte envoyé sur son entrée standard (sinon : rien,
-- pour qu'un script qui attend une saisie ne bloque pas le workflow).
-- options.max_sortie : octets lus au plus (10 Mo) ; au-delà, la lecture s'arrête et la commande est coupée (elle
-- reçoit SIGPIPE à sa prochaine écriture) : une commande qui écrit sans fin ne remplit pas la mémoire.
-- Renvoie sa sortie (standard et erreurs), son code de sortie, "exit" ou "signal" (arrêtée par un signal), et vrai
-- si la sortie a été coupée.
M.MAX_SORTIE = 10 * 1024 * 1024
function M.commande(cmd, options)
  options = options or {}
  local fichier = options.entree and M.fichier_temp(options.entree)
  local source = fichier and M.argument(natif(fichier)) or (M.windows and "NUL" or "/dev/null")
  -- entre parenthèses : les redirections valent pour toute la commande (ex. a | b) ; sous sh, les retours à la
  -- ligne évitent qu'un commentaire final (# …) n'avale la parenthèse fermante
  local ligne = M.windows and ("(" .. cmd .. ") < " .. source) or ("(\n" .. cmd .. "\n) < " .. source)
  if options.dossier then
    ligne = (M.windows and "cd /d " or "cd ") .. M.argument(natif(options.dossier)) .. " && " .. ligne
  end
  local max = options.max_sortie or M.MAX_SORTIE
  local p = assert(io.popen(ligne .. " 2>&1"))
  local sortie = p:read(max) or ""
  local coupee = #sortie >= max and p:read(1) ~= nil
  local _, fin, code = p:close()
  if fin ~= "exit" and fin ~= "signal" then fin, code = "signal", 13 end   -- tube fermé avant la fin (SIGPIPE)
  if fichier then os.remove(fichier) end
  return sortie, code, fin, coupee
end

-- ---------------------------------------------------------------------------------------------------------------
-- Isolement d'une commande (bac à sable, cdc EF16) : bubblewrap, Linux seulement. La commande ne voit que le
-- système en lecture seule et un dossier de travail, monté en /projet ; ni réseau, ni dossier personnel, ni
-- variables d'environnement. Ailleurs, ou sans bubblewrap utilisable : refus (jamais d'exécution sans isolement).
M.BWRAP = "bwrap"                       -- remplaçable par les tests (bubblewrap absent)
local ISOLE_PATH = "/usr/local/bin:/usr/bin:/bin"
local EXCLUS_TOUJOURS = { ".env*", "*.pem", "*.key", "id_rsa*", "id_ed25519*", ".git" }
local EXCLUS_SAUF = { [".env.example"] = true }
local etat_isolement                    -- { bwrap = bool, systemd = bool, message = texte } : vérifié une fois

local function reussit(cmd) return select(2, M.executer(cmd)) end

-- bubblewrap utilisable (et systemd-run --user, pour les limites de mémoire et de processus) ?
function M.isolement()
  if etat_isolement and etat_isolement.bwrap_teste == M.BWRAP then return etat_isolement end
  etat_isolement = { bwrap_teste = M.BWRAP }
  if M.windows then
    etat_isolement.message = "isolement impossible : pas encore disponible sous Windows"
  elseif not reussit(M.argument(M.BWRAP) .. " --unshare-all --ro-bind /usr /usr --ro-bind-try /bin /bin"
      .. " --ro-bind-try /lib /lib --ro-bind-try /lib64 /lib64 -- true </dev/null") then
    etat_isolement.message = "isolement impossible : bubblewrap (bwrap) absent ou inutilisable"
      .. " (espaces de noms utilisateur désactivés ?)"
  else
    etat_isolement.bwrap = true
    etat_isolement.systemd = reussit("systemd-run --user --scope -q --expand-environment=no -- true </dev/null")
    etat_isolement.timeout = reussit("timeout 5 true </dev/null")
  end
  return etat_isolement
end

-- Motif simple (* et ?) → motif Lua, appliqué à un nom (sans /) ou, s'il contient un /, au chemin relatif
local function motif_lua(glob)
  return "^" .. glob:gsub("[%^%$%(%)%%%.%[%]%+%-]", "%%%0"):gsub("%*", "[^/]*"):gsub("%?", "[^/]") .. "$"
end

-- Chemins relatifs à masquer dans le dossier : { chemin = "dossier" | "fichier" }, sans doublon (un dossier
-- masqué couvre son contenu). Motif "x/" : dossiers seulement ; motif "a/b*" : chemin depuis la racine.
local function a_masquer(dossier, motifs)
  local liste = M.fichiers(dossier, true) or {}
  local regles = {}
  for _, m in ipairs(motifs) do
    local dossier_seul = m:sub(-1) == "/"
    local g = dossier_seul and m:sub(1, -2) or m
    regles[#regles + 1] = { motif = motif_lua(g), chemin = g:find("/") ~= nil, dossier_seul = dossier_seul }
  end
  local masques, dossiers = {}, {}
  for _, f in ipairs(liste) do
    local parties = {}
    for p in f.nom:gmatch("[^/]+") do parties[#parties + 1] = p end
    local couvert = false
    for i = 1, #parties do
      local rel = table.concat(parties, "/", 1, i)
      if dossiers[rel] then couvert = true break end
      local est_dossier = i < #parties
      for _, r in ipairs(regles) do
        local cible = r.chemin and rel or parties[i]
        if (est_dossier or not r.dossier_seul) and cible:find(r.motif) and not EXCLUS_SAUF[rel] then
          if est_dossier then dossiers[rel] = true end
          masques[rel] = est_dossier and "dossier" or "fichier"
          couvert = true
          break
        end
      end
      if couvert then break end
    end
  end
  return masques
end

local function absolu(chemin)
  local p = assert(io.popen("realpath -e -- " .. M.argument(chemin) .. " 2>/dev/null"))
  local r = p:read("l")
  p:close()
  return r
end

-- Lance cmd (sh -c) isolée. options :
--   dossier : dossier de travail (obligatoire), monté en /projet ; mode : "lecture" (défaut), "jetable"
--   (modifications jetées à la fin) ou "ecriture" ; ro = { [cible] = source } : dossiers en lecture seule en plus ;
--   rw = { [cible] = source } : dossiers en écriture, quel que soit le mode (ex. la mémoire, /memoire/<id>) ;
--   exclude = { motifs } : fichiers et dossiers masqués (en plus de .env*, *.pem, *.key, id_rsa*, .git…) ;
--   duree = secondes (60) ; max_sortie = octets lus au plus (100 000) ; memoire = "2G" ; processus = 256 ;
--   entree = texte sur l'entrée standard.
-- Renvoie { sortie, code, fin = "exit" | "signal", tronquee, depassee (durée) }, ou nil et un message.
function M.isoler(cmd, options)
  options = options or {}
  local e = M.isolement()
  if not e.bwrap then return nil, e.message end
  local mode = options.mode or "lecture"
  if mode ~= "lecture" and mode ~= "jetable" and mode ~= "ecriture" then
    return nil, "mode d'isolement inconnu : " .. tostring(mode)
  end
  local dossier = type(options.dossier) == "string" and absolu(options.dossier)
  if not dossier or (M.info(dossier) or {}).type ~= "dossier" then
    return nil, "dossier de travail absent : " .. tostring(options.dossier)
  end

  local a = { M.argument(M.BWRAP), "--unshare-all", "--die-with-parent", "--new-session", "--clearenv",
              "--setenv PATH " .. ISOLE_PATH, "--setenv HOME /tmp", "--setenv LANG C.UTF-8",
              "--hostname bac-a-sable", "--ro-bind /usr /usr" }
  local function ajouter(...) for _, v in ipairs({ ... }) do a[#a + 1] = v end end
  for _, d in ipairs({ "/bin", "/sbin", "/lib", "/lib64", "/lib32" }) do ajouter("--ro-bind-try", d, d) end
  for _, f in ipairs({ "ld.so.cache", "ld.so.conf", "ld.so.conf.d", "alternatives", "ssl", "ca-certificates",
                       "php", "localtime", "mime.types" }) do
    ajouter("--ro-bind-try", "/etc/" .. f, "/etc/" .. f)
  end
  -- passwd et group minimaux : whoami, git, php ne trouvent rien de plus sur la machine
  local id = M.executer("id -u; id -g")
  local uid, gid = id:match("(%d+)%s+(%d+)")
  local passwd = M.fichier_temp(("agent:x:%s:%s:agent:/tmp:/bin/sh\n"):format(uid or 1000, gid or 1000))
  local group = M.fichier_temp(("agent:x:%s:\n"):format(gid or 1000))
  ajouter("--ro-bind", M.argument(passwd), "/etc/passwd", "--ro-bind", M.argument(group), "/etc/group")
  ajouter("--proc /proc", "--dev /dev", "--size 268435456", "--tmpfs /tmp")

  -- dossier de travail ; en lecture, un overlay temporaire permet de créer les points de montage, puis tout
  -- repasse en lecture seule (le vrai dossier n'est jamais modifié)
  local q = M.argument(dossier)
  if mode == "ecriture" then ajouter("--bind", q, "/projet")
  else ajouter("--overlay-src", q, "--tmp-overlay", "/projet") end
  local motifs = {}
  for _, m in ipairs(EXCLUS_TOUJOURS) do motifs[#motifs + 1] = m end
  for _, m in ipairs(options.exclude or {}) do motifs[#motifs + 1] = m end
  local masques, ordre = a_masquer(dossier, motifs), {}
  for rel in pairs(masques) do ordre[#ordre + 1] = rel end
  table.sort(ordre)
  for _, rel in ipairs(ordre) do
    local cible = M.argument("/projet/" .. rel)
    if masques[rel] == "dossier" then ajouter("--tmpfs", cible, "--remount-ro", cible)
    else ajouter("--ro-bind", "/dev/null", cible) end
  end
  local cibles = {}
  for cible in pairs(options.ro or {}) do cibles[#cibles + 1] = cible end
  table.sort(cibles)                     -- un dossier avant ce qu'il contient
  for _, cible in ipairs(cibles) do
    local source = absolu(options.ro[cible])
    if not source or type(cible) ~= "string" or not cible:find("^/") then
      os.remove(passwd) os.remove(group)
      return nil, "dossier en lecture seule absent ou cible invalide : " .. tostring(cible)
    end
    ajouter("--ro-bind", M.argument(source), M.argument(cible))
  end
  if mode == "lecture" then ajouter("--remount-ro", "/projet") end
  local ecrits = {}
  for cible in pairs(options.rw or {}) do ecrits[#ecrits + 1] = cible end
  table.sort(ecrits)
  for _, cible in ipairs(ecrits) do
    local source = absolu(options.rw[cible])
    if not source or (M.info(source) or {}).type ~= "dossier" or not cible:find("^/") or cible:find("^/projet") then
      os.remove(passwd) os.remove(group)
      return nil, "dossier en écriture absent ou cible invalide : " .. tostring(cible)
    end
    ajouter("--bind", M.argument(source), M.argument(cible))
  end
  ajouter("--chdir", "/projet", "--", "sh", "-c", M.argument(cmd))

  local duree = math.max(1, math.floor(options.duree or 60))
  local ligne = table.concat(a, " ")
  if e.systemd then
    ligne = ("systemd-run --user --scope -q --expand-environment=no -p MemoryMax=%s -p MemorySwapMax=0"
      .. " -p TasksMax=%d -- %s"):format(options.memoire or "2G", options.processus or 256, ligne)
  end
  if e.timeout then ligne = ("timeout -k 5 %d %s"):format(duree, ligne) end
  local fichier = options.entree and M.fichier_temp(options.entree)
  ligne = ligne .. " < " .. (fichier and M.argument(fichier) or "/dev/null") .. " 2>&1"

  local max = options.max_sortie or 100000
  local p = assert(io.popen(ligne))
  local sortie = p:read(max) or ""
  local tronquee = #sortie >= max and p:read(1) ~= nil
  local _, fin, code = p:close()          -- sortie tronquée : la commande reçoit SIGPIPE à sa prochaine écriture
  if fin ~= "exit" and fin ~= "signal" then fin, code = "signal", 13 end   -- tube fermé avant la fin (SIGPIPE)
  for _, f in ipairs({ passwd, group, fichier }) do os.remove(f) end
  return { sortie = sortie, code = code, fin = fin, tronquee = tronquee,
           depassee = e.timeout and fin == "exit" and (code == 124 or code == 137) or nil }
end

-- Attend quelques secondes (au moins une), sans occuper le processeur (ex. entre deux lectures des réponses
-- Telegram, outil ask). Windows : ping, car timeout /t refuse une entrée standard redirigée.
function M.attendre(secondes)
  local n = math.max(1, math.floor(secondes + 0.5))
  if M.windows then
    os.execute(("ping -n %d 127.0.0.1 >nul 2>&1"):format(n + 1))
  else
    os.execute("sleep " .. n)
  end
end

-- Dossier des fichiers temporaires, propre à l'utilisateur.
-- Windows : si son chemin contient des accents (ex. C:\Users\Jérôme\...), Lua le reçoit dans la page de codes
-- ANSI, alors que curl lit en UTF-8 les chemins de son fichier de configuration : on prend alors la forme
-- courte 8.3 du chemin, toujours en ASCII (si le disque en a une).
local temp
function M.dossier_temp()
  if temp then return temp end
  if not M.windows then
    temp = os.getenv("TMPDIR") or "/tmp"
  else
    temp = os.getenv("TEMP") or os.getenv("TMP") or "."
    if temp:find("[\128-\255]") and not temp:find('[%%"]') then
      local court = M.executer('for %I in ("' .. temp .. '") do @echo %~sI'):match("^%s*(.-)%s*$")
      if court ~= "" and not court:find("[\128-\255]") then temp = court end
    end
  end
  return temp
end

-- Écrit un contenu (octets exacts) dans un nouveau fichier temporaire et renvoie son chemin.
-- Linux : os.tmpname crée le fichier avec les droits 600. Windows : dans %TEMP%, propre à l'utilisateur.
function M.fichier_temp(contenu)
  local chemin
  if M.windows then
    repeat
      chemin = ("%s\\lua_work_%08x%08x.tmp"):format(M.dossier_temp(),
        math.random(0, 0x7fffffff), math.random(0, 0x7fffffff))
      local existe = io.open(chemin, "rb")
      if existe then existe:close() end
    until not existe
  else
    chemin = os.tmpname()
  end
  local f = assert(io.open(chemin, "wb"))
  f:write(contenu)
  f:close()
  return chemin
end

-- Crée un dossier (et ses parents) s'il n'existe pas
function M.creer_dossier(chemin)
  local c = M.argument(natif(chemin))
  os.execute(M.windows and ("if not exist %s mkdir %s"):format(c, c) or ("mkdir -p " .. c))
end

-- Noms des fichiers et dossiers contenus dans un dossier, triés (liste vide s'il n'existe pas)
function M.lister(dossier)
  local c = M.argument(natif(dossier))
  local p = assert(io.popen(M.windows and ("dir /b /a %s 2>nul"):format(c) or ("ls -A %s 2>/dev/null"):format(c)))
  local noms = {}
  for nom in p:lines() do noms[#noms + 1] = nom end
  p:close()
  table.sort(noms)
  return noms
end

-- Chemin qui ne commence pas par - (une commande le prendrait pour une option)
local function sur(chemin)
  return chemin:find("^%-") and ("./" .. chemin) or chemin
end

-- Windows : exécute un script PowerShell et renvoie sa sortie (en UTF-8) et son succès. Le script ne contient ni "
-- ni %, qui gardent un sens pour cmd.exe ; les chemins y sont entre apostrophes (ps). Entrée : NUL, sinon
-- PowerShell lit l'entrée standard du script Lua (redirigée) et la vide : ask n'aurait plus de réponse.
local function powershell(script)
  assert(not script:find('[%%"]'), "caractère non accepté dans une commande Windows : " .. script)
  local p = assert(io.popen('powershell -NoProfile -NonInteractive -Command "[Console]::OutputEncoding = '
    .. '[Text.Encoding]::UTF8; ' .. script .. '" <nul 2>nul'))
  local sortie = p:read("a")
  return sortie, p:close() == true
end
local function ps(s) return "'" .. natif(s):gsub("'", "''") .. "'" end

local FILETIME_1970 = 116444736000000000   -- Windows : dates en centaines de nanosecondes depuis 1601

-- Chemin donné par l'utilisateur : ~ au début désigne son dossier personnel (HOME ; Windows : USERPROFILE)
function M.developper(chemin)
  if chemin == "~" or chemin:find("^~[/\\]") then
    local maison = (M.windows and (os.getenv("USERPROFILE") or os.getenv("HOME")) or os.getenv("HOME") or "")
    return maison:gsub("[/\\]$", "") .. chemin:sub(2)
  end
  return chemin
end

-- Fichiers ordinaires d'un dossier (et de ses sous-dossiers, si recursif), triés par nom : liste de
-- { nom = chemin relatif (séparateur /), taille = octets, date = dernière modification (secondes depuis 1970),
--   marque = cette date, exacte, en texte (pour reconnaître une nouvelle version) }.
-- Renvoie aussi vrai si la liste est complète (faux si un sous-dossier n'a pas pu être lu) ; nil et un message si
-- le dossier n'existe pas. Linux : find ; Windows : PowerShell.
function M.fichiers(dossier, recursif)
  local liste, complet = {}, nil
  if M.windows then
    local sortie, ok = powershell(("$b = (Get-Item -LiteralPath %s).FullName.TrimEnd('\\') + '\\'; "
      .. "Get-ChildItem -LiteralPath $b -File%s | ForEach-Object { '{0} {1} {2}' -f "
      .. "$_.LastWriteTimeUtc.ToFileTimeUtc(), $_.Length, $_.FullName.Substring($b.Length) }")
      :format(ps(dossier), recursif and " -Recurse" or ""))
    for ligne in sortie:gmatch("[^\r\n]+") do
      local t, taille, nom = ligne:match("^(%d+) (%d+) (.+)$")
      if t then
        liste[#liste + 1] = { nom = nom:gsub("\\", "/"), taille = tonumber(taille),
                              date = (tonumber(t) - FILETIME_1970) / 1e7, marque = t }
      end
    end
    complet = ok
  else
    -- %T@ : date de modification, %s : taille, %P : chemin relatif ; noms séparés par un octet nul
    local p = assert(io.popen(("find %s %s-type f -printf '%%T@ %%s %%P\\0' 2>/dev/null"):format(
      M.argument(sur(dossier):gsub("/*$", "") .. "/"), recursif and "" or "-maxdepth 1 ")))
    local sortie = p:read("a")
    complet = p:close() == true
    for fiche in sortie:gmatch("([^\0]+)\0") do
      local t, taille, nom = fiche:match("^(%S+) (%d+) (.+)$")
      if t then liste[#liste + 1] = { nom = nom, taille = tonumber(taille), date = tonumber(t), marque = t } end
    end
  end
  if not complet or #liste == 0 then
    local d = M.info(dossier)
    if not d or d.type ~= "dossier" then return nil, "dossier absent : " .. dossier end
  end
  table.sort(liste, function(a, b) return a.nom < b.nom end)
  return liste, complet
end

-- Ce qu'est un chemin : { type = "fichier", "dossier" ou "autre", taille, date, marque } (voir M.fichiers), ou nil
-- s'il n'existe pas
function M.info(chemin)
  local sortie
  if M.windows then
    sortie = powershell(("Get-Item -LiteralPath %s | ForEach-Object { '{0} {1} {2}' -f "
      .. "$(if ($_.PSIsContainer) { 'd' } else { 'f' }), [int64]$_.Length, $_.LastWriteTimeUtc.ToFileTimeUtc() }")
      :format(ps(chemin)))
  else
    local p = assert(io.popen(("find %s -maxdepth 0 -printf '%%y %%s %%T@\\n' 2>/dev/null"):format(
      M.argument(sur(chemin)))))
    sortie = p:read("a")
    p:close()
  end
  local y, taille, t = sortie:match("^(%a) (%d+) (%S+)")
  if not y then return nil end
  return { type = y == "f" and "fichier" or y == "d" and "dossier" or "autre", taille = tonumber(taille),
           date = M.windows and (tonumber(t) - FILETIME_1970) / 1e7 or tonumber(t), marque = t }
end

-- Suffixe aléatoire, pour des noms de fichiers temporaires uniques
local function jeton()
  return ("%08x%08x"):format(math.random(0, 0x7fffffff), math.random(0, 0x7fffffff))
end

local function existe(chemin)
  local f = io.open(chemin, "rb")
  if f then f:close() end
  return f ~= nil
end

-- Crée le fichier chemin avec ce contenu, seulement s'il n'existe pas encore, et d'un seul coup : un autre
-- processus le voit complet, ou pas du tout. Renvoie vrai s'il a été créé ici.
-- Linux : un lien dur, refusé si la cible existe (sur un système de fichiers sans liens durs, une clé USB en FAT
-- par exemple, le fichier est écrit directement) ; Windows : un renommage, refusé lui aussi si la cible existe.
function M.creer_seul(chemin, contenu)
  local temp = chemin .. "." .. jeton() .. ".tmp"
  local f = io.open(temp, "wb")
  if not f then return false end
  f:write(contenu)
  f:close()
  local cree
  if M.windows then
    cree = os.rename(temp, chemin) == true
  else
    local function lier(cible) return os.execute(("ln -- %s %s 2>/dev/null"):format(M.argument(temp), M.argument(cible))) == true end
    cree = lier(chemin)
    -- Échec : chemin existe, ou pas de lien dur possible. Un fichier qui vient de disparaître (verrou repris par un
    -- autre) ne prouve pas l'absence de liens durs : on essaie donc un lien vers un nom que personne d'autre n'utilise
    local sans_liens = false
    if not cree then
      sans_liens = not lier(temp .. ".l")
      os.remove(temp .. ".l")
    end
    if sans_liens and not existe(chemin) then   -- pas de lien dur possible
      f = io.open(chemin, "wb")
      if f then
        f:write(contenu)
        f:close()
        cree = true
      end
    end
  end
  os.remove(temp)
  return cree
end

-- Remplace le contenu d'un fichier d'un seul coup (fichier temporaire, puis renommage) : un lecteur trouve
-- l'ancien contenu ou le nouveau, jamais un fichier à moitié écrit. Windows : move /y remplace la cible (os.rename
-- refuse une cible existante).
function M.ecrire_atomique(chemin, contenu)
  local temp = chemin .. "." .. jeton() .. ".tmp"
  local f = assert(io.open(temp, "wb"))
  f:write(contenu)
  f:close()
  local bon, erreur
  if M.windows then
    erreur, bon = M.executer(("move /y %s %s >nul"):format(M.argument(natif(temp)), M.argument(natif(chemin))))
  else
    bon, erreur = os.rename(temp, chemin)
  end
  if not bon then
    os.remove(temp)
    error("écriture impossible : " .. chemin .. " (" .. tostring(erreur):gsub("%s+$", "") .. ")", 0)
  end
end

-- Identité du processus Lua (Linux), pour savoir plus tard s'il tourne encore : son numéro, son heure de
-- démarrage et le numéro du démarrage de la machine (un numéro de processus finit par resservir, surtout après
-- un redémarrage). Sans /proc (autre Unix) : le numéro seul.
local function lire_proc(chemin)
  local f = io.open(chemin, "rb")
  if not f then return nil end
  local contenu = f:read("a")
  f:close()
  return contenu
end
local function demarrage_processus(pid)   -- 22e champ de /proc/<pid>/stat, compté après le nom entre parenthèses
  local stat = lire_proc("/proc/" .. pid .. "/stat")
  local champs = {}
  for champ in (stat and stat:match("^.*%)%s+(.*)$") or ""):gmatch("%S+") do champs[#champs + 1] = champ end
  return champs[20]
end
local function demarrage_machine()
  return (lire_proc("/proc/sys/kernel/random/boot_id") or ""):match("[%x%-]+")
end

function M.processus()
  local stat = lire_proc("/proc/self/stat")
  if stat then
    return ("%s %s %s"):format(stat:match("^%d+"), demarrage_processus("self") or "?", demarrage_machine() or "?")
  end
  local p = io.popen("echo $PPID")   -- le parent du shell, c'est Lua
  local pid = p and p:read("l") or "?"
  if p then p:close() end
  return pid
end

-- Vrai si le processus d'identité donnée (M.processus) tourne encore
function M.processus_actif(identite)
  local pid, debut, machine = tostring(identite):match("^(%d+) (%S+) (%S+)$")
  if pid then
    if machine ~= (demarrage_machine() or "?") then return false end   -- la machine a redémarré depuis
    return demarrage_processus(pid) == debut
  end
  pid = tostring(identite):match("^(%d+)$")
  return pid ~= nil and os.execute("kill -0 " .. pid .. " 2>/dev/null") == true
end

-- Reprise d'un verrou abandonné (Linux) : chemin contenait present, jugé abandonné ; le remplace par contenu.
-- Le retirer sans précaution serait une course : deux processus le voient abandonné, le premier le retire et
-- prend le verrou, le second retire alors ce verrou tout neuf et le prend aussi. La reprise se fait donc sous un
-- second verrou (chemin.reprise), en relisant le fichier : seul le contenu abandonné qu'on a vu est retiré.
-- Vrai si ce processus a pris le verrou ; sinon faux (nouvel essai à faire par l'appelant).
function M.reprendre(chemin, present, contenu)
  local reprise = chemin .. ".reprise"
  if M.creer_seul(reprise, M.processus()) then
    local g = io.open(chemin, "rb")
    local encore = g and g:read("a")
    if g then g:close() end
    if encore == present then os.remove(chemin) end
    local pris = M.creer_seul(chemin, contenu)
    os.remove(reprise)
    return pris
  end
  local r = io.open(reprise, "rb")
  local qui = r and r:read("a")
  if r then r:close() end
  if qui and qui ~= "" and not M.processus_actif(qui) then
    os.remove(reprise)                       -- reprise abandonnée (processus tué pendant ces quelques lignes)
  end
  return false
end

local tenus = {}   -- Windows : verrous pris, gardés ouverts jusqu'à la fin du processus

-- Verrou entre processus (un workflow ne tourne jamais deux fois en même temps) : le fichier chemin, créé d'un seul
-- coup, qui contient le texte donné (ex. l'heure du début). Renvoie vrai si ce processus a pris le verrou ; sinon
-- faux et le texte de celui qui le détient. Un verrou abandonné (processus tué, machine éteinte) est repris.
--   Linux : le fichier nomme aussi le processus (M.processus) ; abandonné si ce processus ne tourne plus.
--   Windows : le fichier reste ouvert jusqu'à la fin du processus, et un fichier ouvert ne peut pas être renommé ;
--   abandonné s'il se laisse renommer (Windows ferme les fichiers d'un processus terminé, même tué).
function M.verrouiller(chemin, texte)
  local contenu = M.windows and texte or (M.processus() .. "\n" .. texte)
  for _ = 1, 3 do
    if M.creer_seul(chemin, contenu) then
      if M.windows then tenus[chemin] = io.open(chemin, "rb") end
      return true
    end
    local f = io.open(chemin, "rb")
    if f then                                   -- (sinon, retiré entre-temps : nouvel essai)
      local present = f:read("a")
      f:close()
      if M.windows then
        local essai = chemin .. "." .. jeton() .. ".old"
        if not os.rename(chemin, essai) then return false, present end
        os.remove(essai)                        -- abandonné
      else
        local identite, t = present:match("^([^\n]*)\n(.*)$")
        if identite and M.processus_actif(identite) then return false, t end
        if M.reprendre(chemin, present, contenu) then return true end
      end
    end
  end
  return false, nil
end

-- Retire un verrou pris par ce processus (sous Linux, seulement s'il le détient encore)
function M.deverrouiller(chemin)
  if M.windows then
    if not tenus[chemin] then return end
    tenus[chemin]:close()
    tenus[chemin] = nil
  else
    local f = io.open(chemin, "rb")
    if not f then return end
    local identite = f:read("l")
    f:close()
    if identite ~= M.processus() then return end
  end
  os.remove(chemin)
end

-- Windows : la console passe en UTF-8, pour afficher accents et symboles (▶ ✓ ✗ ↷). Sa page de codes
-- d'origine est remise quand Lua se ferme (fin du script, erreur, ou os.exit(code, true)).
local restauration
function M.console_utf8()
  if not M.windows or restauration then return end
  -- <nul : chcp lit l'entrée standard et la viderait (une entrée redirigée n'aurait plus rien pour ask)
  local origine = M.executer("chcp <nul"):match("(%d+)%D*$")   -- « Page de codes active : 850 »
  if origine == "65001" then return end
  os.execute("chcp 65001 <nul >nul 2>&1")
  if origine then
    restauration = setmetatable({}, { __gc = function() os.execute("chcp " .. origine .. " <nul >nul 2>&1") end })
  end
end

-- Windows : page de codes ANSI du système ("1252", "65001" pour UTF-8…), qui sert aux noms de fichiers de Lua
-- (io.open, os.rename…) ; nil ailleurs ou si elle est illisible. Lue une fois.
local page_ansi
function M.page_ansi()
  if not M.windows then return nil end
  if page_ansi == nil then
    page_ansi = M.executer("reg query HKLM\\SYSTEM\\CurrentControlSet\\Control\\Nls\\CodePage /v ACP <nul")
      :match("ACP%s+REG_SZ%s+(%d+)") or false
  end
  return page_ansi or nil
end

-- Contenu à transmettre à curl par un fichier temporaire (corps d'une requête, email…) :
--   data_binary = systeme.contenu(texte)   ou   upload_file = systeme.contenu(texte)
function M.contenu(texte)
  return { contenu = texte }
end

-- Fichier que curl remplit (option output) ; après l'appel, son contenu est dans le champ contenu :
--   local f = systeme.sortie()   systeme.curl { url = ..., output = f }   print(f.contenu)
-- contenu vaut "" si curl n'a rien écrit (transfert en échec).
function M.sortie()
  return { sortie = true }
end

local ECHAPPEMENTS = { ["\\"] = "\\\\", ['"'] = '\\"', ["\n"] = "\\n", ["\r"] = "\\r", ["\t"] = "\\t", ["\v"] = "\\v" }

-- Texte d'un fichier de configuration curl : une option par ligne, valeur entre guillemets.
--   { max_time = 600, ssl_reqd = true, mail_rcpt = { "a@x.fr", "b@y.fr" } }
--   → max-time = "600"   ssl-reqd   mail-rcpt = "a@x.fr"   mail-rcpt = "b@y.fr"
function M.config_curl(options)
  local noms, lignes = {}, {}
  for nom in pairs(options) do noms[#noms + 1] = nom end
  table.sort(noms)
  for _, nom in ipairs(noms) do
    local option, valeurs = nom:gsub("_", "-"), options[nom]
    if type(valeurs) ~= "table" then valeurs = { valeurs } end
    for _, v in ipairs(valeurs) do
      if v == true then
        lignes[#lignes + 1] = option
      elseif v then
        lignes[#lignes + 1] = option .. ' = "' .. tostring(v):gsub('[\\"\n\r\t\v]', ECHAPPEMENTS) .. '"'
      end
    end
  end
  return table.concat(lignes, "\n") .. "\n"
end

-- Lance curl avec toutes ses options dans un fichier de configuration (curl -q -K fichier) : la ligne de
-- commande ne contient qu'un chemin, sur tous les systèmes, et jamais de secret (-q : ignore ~/.curlrc).
-- Options : celles de curl, avec _ à la place de - (max_time, mail_rcpt…) ; silent, show_error et globoff
-- (les [ ] et { } d'une URL restent tels quels) sont ajoutées.
--   systeme.curl(options)                    un transfert (ou plusieurs URL avec les mêmes options)
--   systeme.curl(options, { t1, t2, … })     plusieurs transferts à la suite, dans la même connexion si
--                                            possible (curl --next) : chaque ti complète les options
-- Renvoie la sortie de curl (réponse, ou message d'erreur) et son succès. Avec plusieurs transferts, le
-- succès est celui du dernier : vérifier le résultat de chacun (ex. le contenu de ses systeme.sortie()).
function M.curl(options, transferts)
  local temporaires, sorties, fichiers = {}, {}, {}
  local function preparer(nom, v)
    if type(v) ~= "table" then return v end
    if fichiers[v] then return fichiers[v] end                -- même repère dans plusieurs transferts
    local chemin
    if v.sortie then                                          -- fichier que curl remplit
      chemin = M.fichier_temp("")
      sorties[v] = chemin
    elseif v.contenu then                                     -- contenu à transmettre → fichier temporaire
      chemin = M.fichier_temp(v.contenu)
      if nom:find("^data") then chemin = "@" .. chemin end
    else                                                      -- liste de valeurs
      local liste = {}
      for i, e in ipairs(v) do liste[i] = preparer(nom, e) end
      return liste
    end
    temporaires[#temporaires + 1] = chemin:gsub("^@", "")
    fichiers[v] = chemin
    return chemin
  end
  local groupes = {}
  for _, transfert in ipairs(transferts or { {} }) do
    local config = { silent = true, show_error = true, globoff = true }
    for nom, valeur in pairs(options) do config[nom] = preparer(nom, valeur) end
    for nom, valeur in pairs(transfert) do config[nom] = preparer(nom, valeur) end
    groupes[#groupes + 1] = M.config_curl(config)
  end
  local fichier = M.fichier_temp(table.concat(groupes, "next\n"))
  temporaires[#temporaires + 1] = fichier
  local bon, sortie, ok = pcall(M.executer, "curl -q -K " .. M.argument(fichier))
  for repere, chemin in pairs(sorties) do
    local f = io.open(chemin, "rb")
    repere.contenu = f and f:read("a") or ""
    if f then f:close() end
  end
  for _, chemin in ipairs(temporaires) do os.remove(chemin) end   -- secrets effacés dans tous les cas
  if not bon then error(sortie, 0) end
  return sortie, ok
end

return M
