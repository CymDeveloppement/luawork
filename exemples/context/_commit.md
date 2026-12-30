<!--
Consignes des messages de commit écrits par commit_ai pour tous les workflows du dossier
(context/<workflow>.commit.md, s'il existe, les complète) : modifiez-les à votre goût.
Les commentaires comme celui-ci ne sont pas envoyés ; context = false : aucune consigne.
Source : Conventional Commits 1.0.0-beta.3, https://www.conventionalcommits.org/fr/v1.0.0-beta.3/#spécification
-->
Écris le message en suivant la spécification **Conventional Commits** :

```
<type>[portée facultative]: <description>

[corps facultatif]

[pied de page facultatif]
```

## Première ligne : 64 caractères au maximum

- La ligne entière `type(portée): description` fait **64 caractères au plus**, espaces compris. Si elle dépasse,
  raccourcis la description ou retire la portée.
- Elle commence par un type en minuscules, suivi de deux-points et d'une espace :
  - `fix` : corrige un bogue ;
  - `feat` : ajoute une fonctionnalité ;
  - autres types permis : `refactor`, `perf`, `docs`, `style`, `test`, `chore`, `build`, `ci`, `revert`.
- La portée est facultative. C'est un nom court entre parenthèses, collé au type, qui désigne la partie du code
  touchée : `fix(factures):`, `feat(export):`.
  - Pas de nom de classe ni de chemin de fichier.
  - Pas d'espace avant la parenthèse.
- La description suit aussitôt le préfixe :
  - en français, à l'impératif présent (« corrige », « ajoute », « vérifie »), jamais à l'infinitif (« corriger ») ;
  - commence par une minuscule et ne finit pas par un point.

## Corps et pied de page

- Corps : après une ligne vide, quelques lignes sur le problème, sa cause et ce que change la modification.
  - Coupe les lignes vers 72 caractères.
  - Le texte de l'erreur peut être cité tel quel.
- Pied de page, facultatif : après une ligne vide, des références seulement (ex. `Fixes #13`).
- Changement cassant : le pied de page commence par `BREAKING CHANGE: ` suivi de sa description. Ça ne devrait
  pas arriver pour un correctif d'erreur.
- Pas de signature ni de mention d'outil : pas de `Co-Authored-By`, pas de `Signed-off-by`.

## Exemples

```
fix(factures): vérifie le client avant de calculer le total

find() rend null pour un identifiant inconnu : « Attempt to read
property "id" on null ». Redirige avec une erreur, comme create().
```

```
feat(export): ajoute l'export CSV des commandes
```
