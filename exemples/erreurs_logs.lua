-- Exemple : corrige les erreurs d'une application d'après ses logs. À chaque nouveau log (un par jour), un agent
-- prend les trois erreurs les plus fréquentes pas encore corrigées, trouve leur cause et les corrige sur une
-- branche agent/erreurs (un commit par correctif), poussée et proposée en pull request ; un second agent fait la
-- revue de sécurité de la PR et la poste en commentaire.
-- Pour l'adapter : DEPOT, BASE et LOGS ci-dessous ; gh connecté à un compte qui voit le dépôt ; dans .env, le
-- moteur de l'IA (AI_ENGINE = claude, ou AI_BASE_URL / AI_MODEL / AI_API_KEY) et, au besoin, TELEGRAM_*.
-- Lancement : lua5.4 exemples/erreurs_logs.lua                  au prochain nouveau log (--now : sans attendre)
--             lua5.4 exemples/erreurs_logs.lua chemin/app.log   tout de suite, sur ce fichier seulement
require "luaWork"

local DEPOT = "proprietaire/depot"          -- le dépôt GitHub de l'application
local BASE = "develop"                      -- la branche de départ, et la cible des PR
local LOGS = "/chemin/vers/logs"            -- seulement lu ; un fichier par jour
local PUBLIER = false   -- false : commits gardés dans le clone, sans push ni PR ; true quand tout est prêt

if DEPOT:find("^proprietaire/") then error("exemple à configurer : DEPOT, BASE et LOGS en tête du script", 0) end

every_new_file { LOGS, pattern = "*.log" }  -- un nouveau log déclenche le workflow
notify_by "telegram"                        -- notify part sur Telegram (sinon : console)
local log = start_workflow "erreurs_logs"
local impose = arg[1] ~= nil                -- un fichier passé en argument : l'agent ne traite que lui
-- Le workdir (~/.cache/luawork/erreurs_logs) devient un clone réservé au workflow : ton dépôt n'est jamais touché
workdir { clone = "https://github.com/" .. DEPOT .. ".git" }

-- Toujours la même branche, reprise là où elle en est : les correctifs des jours précédents y sont déjà
new_branch { "agent/erreurs", from = BASE }

-- En mode écriture, l'agent rend un compte rendu : un changement par correctif (titre, explication, fichiers)
local source = impose
  and ("/donnees/" .. log:match("[^/\\]+$") .. " est un log de la production (une journée).\nParmi ses erreurs")
  or "/donnees/" .. LOGS:match("[^/\\]+$") .. " contient les logs de la production, un fichier par jour.\n"
     .. "Parmi toutes leurs erreurs"
local correctifs = agent { source .. [[, prends les trois plus fréquentes qui ne sont pas encore corrigées dans le
code de cette branche, trouve leur cause et corrige chacune par le plus petit changement possible. Ne corrige que des
erreurs présentes dans les logs. Ne touche jamais à la sécurité (CSRF, authentification, droits, validation) pour
faire taire une erreur. Si une erreur ne vient pas du code (disque plein, serveur…), ne modifie rien, explique
pourquoi, et passe à la suivante.]],
  files = { impose and log or LOGS }, mode = "ecriture", max_steps = 40 }

-- Un commit par changement ; message guidé par context/_commit.md. Rien de modifié : le workflow s'arrête là
commit_ai(correctifs)
if not PUBLIER then
  print("PUBLIER = false : commits gardés dans " .. require("travail").dossier .. ", sans push ni PR")
  end_workflow()
  return
end
push()
no_retry "branche poussée"   -- publié : un échec plus loin ne relance pas tout (agent, PR, commentaires)
local pr = pull_request_ai { base = BASE }   -- PR déjà ouverte : sa description est réécrite

-- Revue de sécurité par un second agent, en lecture seule, postée sur la PR
-- (diff : commits et diff de la PR calculés avant l'agent et fournis en /donnees/changements.diff ; pas de règle git)
local revue = agent { [[
Tu es relecteur sécurité. Fais la revue de la pull request, puis lis le code autour de chaque changement. Cherche tout ce qui affaiblit la sécurité : protection retirée ou
contournée (CSRF, authentification, autorisations, validation des entrées), injection (SQL, commande, XSS), données
personnelles ou secrets exposés, erreur qui révèle des informations internes. Vérifie aussi que chaque changement
corrige la cause, sans effet de bord.
Réponds en Markdown, en français. Première ligne, exactement : « Verdict : OK » ou « Verdict : À CORRIGER ».
Puis, pour chaque problème : fichier et ligne, le risque, la correction proposée. Sois bref.]],
  diff = "origin/" .. BASE, max_steps = 30 }
comment_pr { revue, title = "## Revue de sécurité", by = "revue de sécurité automatique" }

local verdict = tostring(revue.data.answer):match("Verdict%s*:%s*([^\n]+)") or "?"
notify { title = "Correctifs proposés", data = pr.data.title .. "\n" .. pr.data.url .. "\nRevue : " .. verdict }
end_workflow()
