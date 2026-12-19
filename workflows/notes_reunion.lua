-- Notes de réunion par IA, puis envoi par email après confirmation
-- Lancement : lua5.4 workflows/notes_reunion.lua [transcription.txt] [destinataires]
-- Reprise   : lua5.4 workflows/notes_reunion.lua executions/notes_reunion_<date>.json
require "outils"
start_workflow "notes_reunion"

local fichier = arg[1] or "exemples/reunion.txt"
local destinataires = arg[2] or "equipe@exemple.fr"

read_file(fichier)

local nb_mots = select(2, previous.data:gsub("%S+", ""))
local minutes = math.ceil(nb_mots / 150)

ai "Tu reçois la transcription d'une réunion. Rédige des notes concises en français. Première ligne : un titre. Puis les sections Participants, Décisions, Actions (qui / quoi / quand), Points ouverts. Texte brut, sans Markdown."
save("notes_" .. os.date("%Y-%m-%d") .. ".txt")
show()
confirm(("Envoyer ces notes (réunion de ~%d min de lecture) à %s ?"):format(minutes, destinataires))
send_email(destinataires)

end_workflow()
