-- Suivi des coûts des appels IA : workflows/executions/couts.json (dossier des exécutions), cumul et mois par mois,
-- par workflow et par modèle :
--   { "total": { "appels": 412, "jetons": 18400000, "cout_usd": 63.1 },
--     "mois": { "2026-12": { "total": { … }, "workflows": { "support_app": { … } },
--                            "modeles": { "claude/opus": { … }, "api/gpt-4o": { … } } } } }
-- Un appel : ai, classify, commit_ai, pull_request_ai (une requête), agent (toute sa boucle). cout_usd : la somme des
-- coûts connus (Claude Code les donne : avec un abonnement, c'est l'équivalent au tarif de l'API, pas une facture ;
-- une API compatible OpenAI seulement si elle les renvoie, ex. OpenRouter) ; sans_cout : appels au coût inconnu.
-- Une erreur d'écriture ne fait jamais échouer le workflow (avertissement seulement).
local M = {}

local function ajouter(t, jetons, cout)
  t.appels = (t.appels or 0) + 1
  t.jetons = (t.jetons or 0) + jetons
  if cout then
    t.cout_usd = math.floor(((t.cout_usd or 0) + cout) * 1e6 + 0.5) / 1e6
  else
    t.sans_cout = (t.sans_cout or 0) + 1
  end
end

-- moteur : "claude" ou "api" ; modele : son nom ; jetons, cout (dollars) : nil si inconnus
function M.noter(moteur, modele, jetons, cout)
  jetons = math.tointeger(tonumber(jetons) or 0) or math.floor(tonumber(jetons) or 0)
  cout = tonumber(cout)
  local workflow = require("travail").workflow or "(sans workflow)"
  local nom_modele = tostring(moteur or "?") .. "/" .. tostring(modele or "?")
  local mois = os.date("%Y-%m")
  local bon, erreur = pcall(require("registre").modifier, "couts.json", function(c)
    c.total = type(c.total) == "table" and c.total or {}
    c.mois = type(c.mois) == "table" and c.mois or {}
    local m = type(c.mois[mois]) == "table" and c.mois[mois] or {}
    c.mois[mois] = m
    m.total = type(m.total) == "table" and m.total or {}
    m.workflows = type(m.workflows) == "table" and m.workflows or {}
    m.modeles = type(m.modeles) == "table" and m.modeles or {}
    m.workflows[workflow] = type(m.workflows[workflow]) == "table" and m.workflows[workflow] or {}
    m.modeles[nom_modele] = type(m.modeles[nom_modele]) == "table" and m.modeles[nom_modele] or {}
    for _, t in ipairs({ c.total, m.total, m.workflows[workflow], m.modeles[nom_modele] }) do ajouter(t, jetons, cout) end
  end)
  if not bon then print("  ⚠ coûts non enregistrés : " .. tostring(erreur)) end
end

return M
