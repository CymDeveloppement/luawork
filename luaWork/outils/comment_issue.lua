-- Ajoute un commentaire à une issue GitHub (cdc EF18), par exemple la réponse d'un agent :
--   comment_issue { reponse, issue = 42 }                  la réponse d'un agent (data.answer), ou un texte
--   comment_issue { "Texte", issue = 42, title = "## …" }  title : ajouté en tête du commentaire
--   comment_issue { "Texte", issue = 42, repo = "o/depot" } repo : sans clone du dépôt dans le workdir
-- issue : numéro ou adresse, obligatoire. by : précision ajoutée à la signature (comme comment_pr).
-- Chaque commentaire porte une marque invisible (<!-- luawork -->). Avec gh (GH dans .env).
-- data : { issue, url = adresse du commentaire }. Code commun : commentaire.lua.
return (require("commentaire").fabrique("issue"))
