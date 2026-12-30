-- Exemple : corrige les nouvelles alertes de sécurité Dependabot. Une exécution par paquet et par fichier de
-- dépendances (ses alertes arrivent ensemble) : un agent monte le paquet à une version corrigée sur une branche
-- agent/dependabot-<paquet>, vérifie que le code l'utilise encore correctement, puis la branche est poussée et
-- proposée en PR vers BASE. S'il ne peut rien corriger sans risque, il explique pourquoi (affiché, rien de poussé).
-- Pour l'adapter : DEPOT, BASE, les filtres ; alertes activées dans le dépôt (Settings → Code security → Dependabot
-- alerts) ; gh connecté ; le moteur de l'IA dans .env. Les alertes existantes servent de référence : pour l'une
-- d'elles, lancer le script avec son numéro (lua5.4 exemples/dependabot.lua 249).
-- Lancement : lua5.4 exemples/dependabot.lua (le premier lancement prend les alertes existantes pour référence)
require "luaWork"

local DEPOT = "proprietaire/depot"
local BASE = "develop"
if DEPOT:find("^proprietaire/") then error("exemple à configurer : DEPOT et BASE en tête du script", 0) end

every_dependabot_alert { DEPOT, severity = "medium", scope = "runtime", check = "1 h" }
local a = start_workflow "dependabot"
-- { repo, ecosystem, package, manifest, scope, relationship, severity, slug, url, numbers, patched,
--   text (les alertes en texte, prêtes pour l'agent et la PR),
--   alerts = { { number, severity, ghsa, cve, summary, description, cvss, cwes, vulnerable_range, patched, … } } }
workdir { clone = "https://github.com/" .. DEPOT .. ".git" }

-- 1. L'agent monte le paquet sur une branche à jour de BASE
new_branch { "agent/dependabot-" .. a.slug, from = BASE }
local travail = agent { "Corrige ces vulnérabilités signalées par Dependabot :\n\n" .. a.text .. "\n\n"
  .. "Monte le paquet à la plus petite version qui les corrige toutes, en mettant à jour le fichier de dépendances et "
  .. "son fichier lock (avec le gestionnaire de paquets s'il est disponible). Pour une dépendance indirecte, monte "
  .. "le paquet qui l'apporte, ou force la version (overrides, resolutions). Vérifie dans le code que l'usage du "
  .. "paquet reste compatible (changements de l'API entre les versions) et adapte-le si besoin. S'il n'existe pas "
  .. "de version corrigée, ou si la montée est trop risquée, ne modifie rien et explique pourquoi.",
  mode = "ecriture", max_steps = 40 }

-- 2. Commits, push, PR vers BASE
local commits = commit_ai { travail, stop = false }.data.commits
if #commits > 0 then
  push()
  no_retry "branche poussée"   -- publié : un échec plus loin ne relance pas tout
  pull_request_ai { base = BASE, about = a.text, footer = "Alertes Dependabot : " .. a.url }
else
  show("Rien de corrigé pour " .. a.package .. " :\n" .. tostring(travail.data.answer))
end
end_workflow()
