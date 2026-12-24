# Essais à faire sur le Surface : 10 gestes, dans l'ordre

Environ 35 minutes. Ces essais sont ceux que nous n'avons pas pu faire sur une machine virtuelle : vraie veille, capot,
batterie, vrai second écran. À faire après l'installation complète, PC redémarré au moins une fois.

**Il faut** : le Surface, son chargeur, un écran et son câble, un téléphone pour photographier, le mot de passe du compte.

**Avant de commencer** : ouvrir une session, puis ouvrir Fichiers et une page dans Chrome. Laisser ces fenêtres ouvertes :
elles permettent de voir tout de suite si la session apparaît alors qu'elle devrait être cachée.

**Toujours attendre le bureau** : après une connexion ou un mot de passe, ne fermer le capot et ne demander la veille que
lorsque la barre, le dock et les icônes sont affichés, plus quelques secondes. La protection de la veille peut se mettre en
place une fraction de seconde après l'apparition du bureau.

**L'écran verrouillé** est tout noir au repos. Une touche affiche un fond **bleu foncé** avec la date et « Password: »
(ce mot reste en anglais, c'est normal). Aucune fenêtre, ni la barre, ni le dock ne doivent se voir, même un instant.

| N° | Geste | Ce que l'on doit voir | OK ? |
|---|---|---|---|
| 1 | Se déconnecter, puis se reconnecter. | Barre en haut, dock à gauche, icônes sur le bureau. Rouvrir ensuite Fichiers et Chrome. | |
| 2 | Appuyer sur **Ctrl+Alt+L**. Appuyer sur une touche. Taper **une seule fois** un mauvais mot de passe, puis le bon. | L'écran se couvre. Le mauvais mot de passe est refusé. Le bon rend la même session, avec ses fenêtres. Elle ne se reverrouille pas toute seule. | |
| 3 | **Chargeur branché.** Applications > Déconnexion > **Mise en veille**. Attendre 1 minute, puis réveiller le PC (bouton d'alimentation). | Le PC s'endort vraiment. Au réveil, écran verrouillé tout de suite. Après le mot de passe, le Wi-Fi revient. **Tout de suite après, Ctrl+Alt+L** : l'écran se verrouille aussitôt. Remettre le mot de passe. | |
| 4 | **Débrancher le chargeur.** Fermer le capot. Attendre 1 minute, puis rouvrir. | Le PC s'est endormi. À l'ouverture, écran verrouillé, jamais les fenêtres, même un instant. | |
| 5 | Toujours sur batterie : **clic droit sur le bureau** pour ouvrir le menu et le laisser ouvert. Fermer le capot, attendre 1 minute, rouvrir. | Pareil qu'au n° 4 : écran verrouillé, sans le menu ni les fenêtres. | |
| 6 | **Rebrancher le chargeur.** Fermer le capot. Attendre 1 minute, puis rouvrir. | Sur secteur, le PC ne s'endort pas : il se verrouille seulement. À l'ouverture, écran verrouillé. | |
| 7 | Session ouverte, brancher le second écran. Attendre 10 secondes, puis appuyer sur **Super+P** (touche Windows + P) et choisir d'étendre l'affichage. | Le second écran reste éteint jusqu'au choix. Ensuite, il s'allume avec le fond Full Clear. | |
| 8 | Avec les deux écrans allumés, déplacer une fenêtre sur le second, puis **Ctrl+Alt+L**. | Les **deux** écrans sont couverts. Aucune fenêtre visible. | |
| 9 | Écran toujours verrouillé, débrancher le second écran, attendre 5 secondes, le rebrancher. Puis taper le bon mot de passe. | Rien de la session n'apparaît sur aucun écran avant le mot de passe. Ensuite, la session revient. | |
| 10 | Ne plus toucher au PC pendant **11 minutes** (clavier, souris, écran). Puis appuyer sur une touche. | L'écran s'est verrouillé tout seul au bout de 10 minutes : le mot de passe est demandé. | |

## Une mesure en plus, à la fin

Écran verrouillé : taper le bon mot de passe, **Entrée**, et fermer **aussitôt** le capot. Attendre 30 secondes, rouvrir.
Noter seulement ce qui se passe : le PC demande le mot de passe, ou la session s'ouvre toute seule. À faire deux fois, sur
batterie. C'est une limite que nous connaissons et que nous voulons mesurer : le résultat ne fait pas refuser le PC à lui seul.

## Si quelque chose ne va pas

- **Une fenêtre se voit alors que l'écran devrait être verrouillé** (n° 2 à 6, 8 à 10) : c'est un défaut de sécurité.
  S'arrêter là, ne pas remettre le PC à un employé. Refaire le geste une fois en filmant avec le téléphone.
- **Le PC ne s'endort pas ou ne se réveille pas** (n° 3 à 5) : attendre 2 minutes. Toujours rien : maintenir le bouton
  d'alimentation 10 secondes, rallumer, et noter le numéro du geste.
- **Fond sans barre ni dock** (n° 1) : attendre 3 minutes. Toujours rien : Ctrl+Alt+Suppr, puis « Déconnexion ».
- **Le bon mot de passe est refusé** : ne pas insister. Sans réseau, après 5 erreurs, même le bon mot de passe est refusé
  pendant 5 minutes.

Pour chaque défaut, noter trois choses : **le numéro du geste, l'heure exacte, une photo**. L'heure suffit pour retrouver la
trace dans les journaux du PC.

## Ce que l'on sait déjà, et ce que l'on ne sait pas

- Déjà essayé dans une machine virtuelle, avec la version `dcede379` (relevé : `tests/mesures/series-vm-dcede379.txt`) :
  11 mises en veille simulées, écran toujours couvert avant ; 6 de plus avec le dossier de session plein ; 6 pannes du
  gestionnaire de fenêtres et 3 de la barre, écran verrouillé, rien de visible ; 5 fois, pas de nouveau verrou après le mot
  de passe ; 1 première connexion, bureau complet ; 1 refus de veille après un verrou raté. Les séries plus longues ont été
  faites sur des versions d'avant.
- Jamais essayé avant ce Surface : tout ce qui dépend du matériel, donc les gestes 3 à 9. Le verrou après 10 minutes (geste 10)
  a seulement été déclenché à la main, sans attendre le délai.
- Les noms exacts affichés par le menu de déconnexion et par Super+P peuvent varier un peu : dans ce cas, le noter aussi.
