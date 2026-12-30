-- Envoie une notification, un titre et data, sur les canaux choisis par notify_by (par défaut : la console).
-- Transmet data inchangé.
--   notify "Titre"                                              texte : data (la donnée précédente)
--   notify { title = "Titre", data = "Texte", channels = "slack" }  channels : pour cet appel seulement
-- Si un canal échoue, notify échoue ; le message dit aussi où la notification est déjà partie.
-- Canaux : un fichier par canal dans canaux/ (console, telegram, slack, email ; voir notification.lua).
local json = require("json")
local notification = require("notification")

-- Envoie par un canal ; renvoie vrai, un détail éventuel et le canal, ou nil et l'erreur
local function envoyer(nom, message)
  local canal, erreur = notification.canal(nom)
  if not canal then return nil, erreur end
  local bon, reussi, detail = pcall(canal.envoyer, message)
  if not bon then return nil, tostring(reussi) end
  if not reussi then return nil, tostring(detail or "erreur inconnue") end
  return true, detail, canal
end

return tool("notify", function(input, argument)
  local titre, canaux = argument, nil
  if type(argument) == "table" then titre, canaux = argument.title, argument.channels end
  if titre ~= nil and type(titre) ~= "string" then return fail("titre invalide : un texte est attendu") end
  titre = titre and titre:gsub("%s+", " "):match("^ ?(.-) ?$")
  if titre == "" then titre = nil end
  local texte = input.data
  if type(texte) ~= "string" then texte = json.encode(texte) end
  if not titre and texte:match("^%s*$") then return fail("rien à envoyer : ni titre ni donnée") end
  local noms = canaux == nil and notification.choisis() or notification.liste(canaux)
  if #noms == 0 then return fail("channels : aucun canal") end

  local envoyes, erreurs = {}, {}
  for _, nom in ipairs(noms) do
    local reussi, detail, canal = envoyer(nom, { title = titre, text = texte })
    if reussi then
      envoyes[#envoyes + 1] = nom
      if not canal.affichage then        -- la console montre déjà la notification elle-même
        print("  " .. nom .. " : envoyé" .. (detail and (" (" .. tostring(detail) .. ")") or ""))
      end
    else
      erreurs[#erreurs + 1] = nom .. " : " .. detail
      print("  " .. nom .. " : échec")
    end
  end
  if #erreurs > 0 then
    local deja = #envoyes > 0 and (" (déjà envoyé : " .. table.concat(envoyes, ", ") .. ")") or ""
    return fail(table.concat(erreurs, " ; ") .. deja)
  end
  return ok(input.data)
end)
