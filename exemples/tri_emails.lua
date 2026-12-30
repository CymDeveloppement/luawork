-- Exemple : trie les nouveaux emails avec classify, et prévient sur Telegram pour les urgents.
-- Pour l'adapter : IMAP_* (boîte) et le moteur de l'IA dans .env ; TELEGRAM_* pour la notification (sinon : console).
-- Lancement : lua5.4 exemples/tri_emails.lua (le premier lancement prend la boîte telle quelle pour référence)
require "luaWork"

every_new_email()                  -- détection par STATUS IMAP : rien n'est lu tant qu'il n'y a rien de nouveau
notify_by "telegram"
local uids = start_workflow "tri_emails"
local emails = read_emails { uids = uids }.data   -- les emails restent non lus dans la boîte

local urgents = {}
for _, e in ipairs(emails) do
  local texte = ("De : %s\nSujet : %s\n\n%s"):format(tostring(e.from), tostring(e.subject), tostring(e.text):sub(1, 3000))
  -- data : le nom de la catégorie choisie ; précédé de context/_commun.md et context/tri_emails.md s'ils existent
  local categorie = classify { texte, categories = {
    urgent = "demande une action ou une réponse rapide, ou signale un problème",
    facture = "facture, devis, relance de paiement",
    info = "information, newsletter, notification automatique, publicité" } }.data
  if categorie == "urgent" then urgents[#urgents + 1] = ("%s — %s"):format(tostring(e.from), tostring(e.subject)) end
end

if #urgents > 0 then
  notify { title = #urgents .. " email(s) urgent(s)", data = table.concat(urgents, "\n") }
end
end_workflow()
