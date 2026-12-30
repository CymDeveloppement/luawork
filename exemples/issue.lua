-- Exemple : traite les nouvelles issues GitHub qui portent le label « agent ». L'IA classe l'issue :
-- modification demandée → un agent la fait sur une branche agent/issue-<n>, poussée et proposée en PR (qui renvoie
-- à l'issue) ; question → un agent y répond en lisant le code. La réponse est postée sur l'issue, avec le lien de
-- la PR. Les commentaires laissés ensuite sur la PR sont traités par commentaire_pr.lua (branche agent/*).
-- Pour l'adapter : DEPOT, BASE ; gh connecté ; le moteur de l'IA dans .env. Sans label = …, toute nouvelle issue
-- compte.
-- Lancement : lua5.4 exemples/issue.lua (le premier lancement prend les issues existantes pour référence)
require "luaWork"

local DEPOT = "proprietaire/depot"
local BASE = "develop"
-- Seuls ces comptes pilotent l'agent : le texte de l'issue devient sa consigne
local AUTEURS = { "ton-compte-github" }
if DEPOT:find("^proprietaire/") or AUTEURS[1] == "ton-compte-github" then
  error("exemple à configurer : DEPOT, BASE et AUTEURS en tête du script", 0)
end

every_new_issue { DEPOT, label = "agent", author = AUTEURS }
local i = start_workflow "issue"   -- { issue, url, author, title, body, labels, created_at }
workdir { clone = "https://github.com/" .. DEPOT .. ".git" }

local demande = ("Issue #%d : %s\n\n%s"):format(i.issue, tostring(i.title), tostring(i.body))

-- 1. L'IA classe l'issue
local action = classify { demande, context = false, categories = {
  modification = "demande une modification du code : correction de bug, évolution, nouvelle fonctionnalité",
  question = "pose une question sur le code ou le fonctionnement",
  rien = "ni l'un ni l'autre : note, tâche hors code, discussion" } }.data
if action == "rien" then
  end_workflow()
  return
end

-- 2. L'agent travaille sur une branche à jour de BASE (une question : la branche n'est jamais poussée)
new_branch { "agent/issue-" .. i.issue, from = BASE }
local consigne = ("%s a ouvert cette issue :\n\"\"\"\n%s\n\"\"\"\n\n"):format(i.author, demande)
  .. (action == "modification"
    and ("Fais ce qu'elle demande par le plus petit changement possible, dans le style du code existant. Si elle est "
      .. "ambiguë, trop large ou dangereuse, ne modifie rien et explique pourquoi, avec les questions à poser. Ton "
      .. "résumé sera posté sur l'issue.")
    or "Réponds à la question en lisant le code ; ne modifie rien. Réponse en Markdown, précise, courte.")
local travail = agent { consigne, mode = action == "modification" and "ecriture" or "lecture", max_steps = 40 }

-- 3. Modification : commits, push, PR vers BASE (about : l'issue, donnée à l'IA ; footer : lien vers l'issue)
local reponse = ("@%s %s"):format(i.author, tostring(travail.data.answer))
if action == "modification" then
  local commits = commit_ai { travail, stop = false }.data.commits
  if #commits > 0 then
    push()
    no_retry "branche poussée"   -- publié : un échec plus loin ne relance pas tout (agent, PR, commentaires)
    local pr = pull_request_ai { base = BASE, about = demande, footer = ("Issue #%d"):format(i.issue) }
    reponse = reponse .. "\n\n**Pull request :** " .. pr.data.url
  end
end

-- 4. Réponse sur l'issue
comment_issue { reponse, issue = i.issue, by = "réponse à " .. i.author }
no_retry "réponse publiée"
end_workflow()
