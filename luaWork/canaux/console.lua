-- Canal console, utilisé par défaut (sans notify_by).
-- Notification (notify) : affichée, encadrée.
--   ┌─ Titre
--   │ texte…
--   └─
-- Question (ask, confirm) : posée au clavier, attente sans limite ; une réponse non comprise est redemandée.
--   ❓ Que faire du résumé ?
--      1. Envoyer
--      2. Archiver
--   Réponse (1-2) :
-- Lancé par le planificateur, personne n'est au clavier : la question passe au canal suivant (question.lua).
return {
  config = {},
  affichage = true,
  clavier = true,

  envoyer = function(notification)
    print("  ┌─" .. (notification.title and (" " .. notification.title) or ""))
    local texte = (notification.text or ""):gsub("%s+$", "")
    if texte ~= "" then
      for ligne in (texte .. "\n"):gmatch("(.-)\r?\n") do print(ligne == "" and "  │" or ("  │ " .. ligne)) end
    end
    print("  └─")
    return true
  end,

  demander = function(q)
    local premiere = true
    for ligne in (q.texte .. "\n"):gmatch("(.-)\r?\n") do
      print((premiere and "  ❓ " or "     ") .. ligne)
      premiere = false
    end
    local invite = " (oui/non)"
    if not q.oui_non then
      for i, libelle in ipairs(q.libelles) do print(("     %d. %s"):format(i, libelle)) end
      if #q.choix == 0 then
        invite = ""
      else
        invite = " (" .. (#q.choix == 1 and "1" or ("1-" .. #q.choix)) .. (q.libre and ", ou un texte" or "") .. ")"
      end
    end
    while true do
      io.write("  Réponse" .. invite .. " : ")
      io.flush()
      local ligne = io.read("l")
      if not ligne then
        print()
        return nil, "pas de réponse (entrée standard fermée)", true
      end
      local reponse = q.interpreter(ligne)
      if reponse then return reponse end
      if ligne:find("%S") then print("  Réponse non comprise. Réponses possibles : " .. q.possibles .. ".") end
    end
  end,
}
