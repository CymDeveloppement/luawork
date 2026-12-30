-- Exemple : répond aux commentaires des pull requests ouvertes par l'agent (branches agent/*). L'IA classe chaque
-- nouveau commentaire : modification demandée → un agent la fait sur la branche de la PR (un commit par
-- changement, poussé) puis un second agent relit ces commits ; question → un agent y répond en lisant le code.
-- La réponse est postée sur la PR. Les commentaires postés par luaWork (comment_pr) ne comptent pas : pas de boucle.
-- Pour l'adapter : DEPOT ; gh connecté ; le moteur de l'IA dans .env.
-- Lancement : lua5.4 exemples/commentaire_pr.lua (le premier lancement prend les commentaires existants pour
-- référence : seuls les suivants comptent ; ensuite, chaque minute par start_all ou la crontab)
require "luaWork"

local DEPOT = "proprietaire/depot"
-- Seuls ces comptes pilotent l'agent : le texte d'un commentaire devient sa consigne (sur un dépôt public, n'importe
-- qui pourrait sinon lui faire modifier et pousser du code)
local AUTEURS = { "ton-compte-github" }
if DEPOT:find("^proprietaire/") or AUTEURS[1] == "ton-compte-github" then
  error("exemple à configurer : DEPOT et AUTEURS en tête du script", 0)
end

-- PR ouvertes des branches agent/* seulement, commentaires des AUTEURS seulement
every_open_pr_comment { DEPOT, head = "agent/*", author = AUTEURS }
local c = start_workflow "commentaire_pr"   -- { pr, author, body, url, head, base, state, title }
workdir { clone = "https://github.com/" .. DEPOT .. ".git" }

-- 1. L'IA classe le commentaire
local action = classify { c.body, context = false, categories = {
  modification = "demande une modification du code",
  question = "pose une question à laquelle il faut répondre",
  rien = "ni l'un ni l'autre : remerciement, approbation, simple remarque, discussion entre personnes" } }.data
if action == "rien" then
  end_workflow()
  return
end

-- 2. L'agent travaille sur la branche de la PR
local depart = new_branch { c.head, from = c.base }.data.commit   -- état de la branche avant l'agent
local consigne = ([[
%s a commenté la pull request #%d (« %s ») de la branche courante, à fusionner dans %s.
Ce que la PR change (commits et diff) est dans /donnees/changements.diff.

Commentaire :
"""
%s
"""

]]):format(c.author, c.pr, tostring(c.title), c.base, c.body)
if action == "modification" then
  consigne = consigne .. "Fais la modification demandée par le plus petit changement possible. Si la demande est "
    .. "ambiguë, dangereuse ou impossible, ne modifie rien et explique pourquoi. Ton résumé sera posté en réponse : "
    .. "écris-le pour l'auteur du commentaire."
else
  consigne = consigne .. "Réponds à la question en lisant le code ; ne modifie rien. Ta réponse sera postée telle "
    .. "quelle : en Markdown, précise (fichiers et lignes), courte."
end
local travail = agent { consigne, mode = action == "modification" and "ecriture" or "lecture", max_steps = 40,
                        diff = "origin/" .. c.base }   -- les changements de la PR, fournis à l'agent (pas de règle git)

-- 3. Modification : un commit par changement, poussé
local commits = {}
if action == "modification" then
  commits = commit_ai { travail, stop = false }.data.commits
  if #commits > 0 then push() no_retry "commits poussés" end
end

-- 4. Réponse sur la PR : citation, réponse de l'agent, commits ajoutés
local citation = c.body:gsub("\r", ""):sub(1, 300):gsub("\n", "\n> ")
local reponse = ("> %s\n\n@%s %s"):format(citation, c.author, tostring(travail.data.answer))
for _, k in ipairs(commits) do reponse = reponse .. ("\n- %s %s"):format(k.commit, k.title) end
comment_pr { reponse, pr = c.pr, by = "réponse à " .. c.author }
no_retry "réponse publiée"

-- 5. Commits ajoutés : revue de sécurité par un second agent, en lecture seule
if #commits > 0 then
  local revue = agent { "Tu es relecteur sécurité. Fais la revue des commits que vient d'ajouter l'agent : "
    .. "protection affaiblie, injection, données exposées, effet de bord. Première ligne : « Verdict : OK » ou "
    .. "« Verdict : À CORRIGER », puis les problèmes (fichier, ligne, risque, correction). Sois bref.",
    diff = depart, max_steps = 30 }   -- les commits ajoutés, et leur diff
  comment_pr { revue, pr = c.pr, title = "## Revue de sécurité", by = "revue des commits ajoutés" }
end
end_workflow()
