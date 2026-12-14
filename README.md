<img src="logo.png" alt="" width="96" align="right">

# Sac Plein

Addon WoW Forever : tu lootes avec les sacs pleins, une petite fenêtre s'ouvre à côté du butin et
liste les 5 piles de plus faible valeur de tes sacs. Un double-clic jette la pile, un clic droit
ignore l'objet.

## Fonctionnalités

- **Les 5 piles qui valent le moins** : valeur = meilleur prix unitaire × nombre d'objets, entre le
  prix au marchand et le prix à l'hôtel des ventes relevé par Auctionator.
- **Confirmation** avant de jeter une pile de qualité Inhabituelle ou mieux.
- **Clic droit pour ignorer** : l'objet n'est plus proposé, sur aucun de tes personnages.
  `/sacplein ignore` ouvre la liste des objets ignorés : un clic sur un objet l'en retire.
- **Jamais proposés** : objets sans prix, objets de quête, Pierre de foyer, coffres et objets à ouvrir,
  objets demandés par une quête du journal, dernier exemplaire d'un outil (Silex et amadou,
  pioche, couteau à dépecer…).
- **Avec « Ça sert ce truc ? »** : ce qui te sert encore (quête en cours ou à venir, recette,
  outil…) n'est pas proposé, et chaque ligne dit pourquoi l'objet est là. Parmi les 5 piles, celles
  jugées inutiles passent en premier.
- Seuls les sacs ordinaires comptent : une place dans un sac de métier ne sert pas à ramasser
  n'importe quoi.

## Prérequis

Aucun. Deux addons optionnels :

- **Auctionator** ajoute le prix à l'hôtel des ventes.
- **[Ça sert ce truc ?](https://github.com/Firnael/ca-sert-ce-truc)** écarte les objets qui te
  servent encore.

## Installation

1. Copier le dossier `SacPlein` dans `<dossier du jeu>/_forever_/Interface/AddOns/`.
2. Relancer le jeu, ou `/reload` s'il tourne déjà.

## Commandes

| Commande | Effet |
|---|---|
| `/sacplein` | Ouvre ou ferme la fenêtre |
| `/sacplein reset` | Remet la fenêtre à sa place d'origine |
| `/sacplein ignore` | Ouvre ou ferme la fenêtre des objets ignorés |
| `/sacplein ignore [lien]` | Ignore un objet, ou le propose de nouveau s'il l'était déjà |

## Licence

MIT, voir [LICENSE](LICENSE).
