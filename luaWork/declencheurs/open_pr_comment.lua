-- every_open_pr_comment : un nouveau commentaire sur une pull request GitHub encore ouverte (cdc.md EF14). Mêmes
-- options et même entrée que every_pr_comment (pr_comment.lua) ; un commentaire sur une PR fusionnée ou fermée ne
-- lance rien.
--   every_open_pr_comment { "proprietaire/depot", head = "agent/*" }
return require("declencheurs.pr_comment").fabrique("every_open_pr_comment", true)
