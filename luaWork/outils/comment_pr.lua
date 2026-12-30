-- Ajoute un commentaire à une pull request GitHub (cdc EF18), par exemple la revue d'un second agent :
--   comment_pr(revue)                                    la réponse d'un agent (data.answer), ou un texte
--   comment_pr { revue, title = "## Revue de sécurité" } title : ajouté en tête du commentaire
--   comment_pr { "Texte", pr = 263 }                     pr : numéro ou adresse ; repo = "o/depot" sans clone
-- PR par défaut : celle de pull_request_ai, sinon la PR ouverte de la branche de new_branch. Avec gh (GH dans .env).
-- by = "revue de sécurité" : précision ajoutée à la signature (première ligne : icône et nom de .env, workflow).
-- Chaque commentaire porte une marque invisible (<!-- luawork -->) : every_pr_comment ne les compte pas.
-- data : { pr = adresse ou numéro de la PR, url = adresse du commentaire }. Code commun : commentaire.lua.
return (require("commentaire").fabrique("pr"))
