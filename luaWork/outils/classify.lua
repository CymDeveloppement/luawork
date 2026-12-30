-- Classe un texte dans une catégorie, par l'IA :
--   local tri = classify { c.body, categories = {
--     modification = "demande une modification du code",
--     question = "pose une question à laquelle il faut répondre",
--     rien = "ni l'un ni l'autre : remerciement, approbation, discussion" } }
--   if tri.data == "rien" then … end
-- Texte : le premier élément (ou text), sinon data du message précédent. categories : { nom = description } ou
-- une liste de noms. data produit : le nom de la catégorie choisie (sa raison est affichée). Réponse hors des
-- catégories : redemandée une fois, puis échec.
-- Contexte du workflow (comme ai), sauf context = false ; model : sinon AI_MODEL (.env).
local json = require("json")
local ia = require("ia")

local etape = tool("classify", function(input, o)
  local texte = o.text
  if texte == nil then texte = input.data end
  if type(texte) ~= "string" then texte = json.encode(texte) end
  if not texte:find("%S") then return fail("texte à classer vide") end
  local cats, noms = {}, {}
  for k, v in pairs(type(o.categories) == "table" and o.categories or {}) do
    local nom, description = k, v
    if math.type(k) == "integer" then nom, description = v, nil end
    if type(nom) ~= "string" or not nom:find("%S") then return fail("catégorie invalide : " .. tostring(nom)) end
    cats[nom] = type(description) == "string" and description or ""
    noms[#noms + 1] = nom
  end
  if #noms < 2 then return fail("au moins deux catégories : categories = { nom = description, … }") end
  table.sort(noms)
  local modele, err = ia.verifier(o.model)
  if not modele then return fail(err) end

  local lignes = { "Classe le texte de l'utilisateur dans exactement une de ces catégories :" }
  for _, n in ipairs(noms) do
    lignes[#lignes + 1] = "- " .. n .. (cats[n] ~= "" and (" : " .. cats[n]) or "")
  end
  lignes[#lignes + 1] = 'Réponds uniquement par un objet JSON, sans autre texte : {"category": "<nom exact de la '
    .. 'catégorie>", "reason": "une phrase"}'
  local consigne = table.concat(lignes, "\n")
  local ctx = o.context ~= false and ia.contexte_workflow()
  if ctx then consigne = ctx .. "\n\n---\n\n" .. consigne end
  local messages = { { role = "system", content = consigne }, { role = "user", content = texte } }

  for essai = 1, 2 do
    local reponse, usage = ia.appeler(messages, modele)
    if not reponse then return fail(usage) end
    local bloc = reponse:match("```json%s*\n(.-)\n?```") or reponse:match("{.*}") or reponse
    local bon, v = pcall(json.decode, bloc)
    local choix = bon and type(v) == "table" and v.category
    if type(choix) == "string" and cats[choix] then
      print(("  → %s : %s"):format(choix, tostring(v.reason or ""):gsub("%s+", " ")))
      return ok(choix)
    end
    if essai == 1 then
      messages[#messages + 1] = { role = "assistant", content = reponse }
      messages[#messages + 1] = { role = "user", content = "Réponse invalide. Réponds uniquement par l'objet JSON, "
        .. "avec category parmi : " .. table.concat(noms, ", ") .. "." }
    else
      return fail("réponse hors des catégories (" .. table.concat(noms, ", ") .. ") : " .. reponse:sub(1, 200))
    end
  end
end)

-- { "texte", categories = … } devient { text = "texte", … } : l'argument d'un outil doit pouvoir s'écrire en JSON
return function(argument)
  local o = {}
  if type(argument) == "table" then for k, v in pairs(argument) do if k ~= 1 then o[k] = v end end end
  if type(argument) == "table" and argument[1] ~= nil and o.text == nil then o.text = argument[1] end
  return etape(o)
end
