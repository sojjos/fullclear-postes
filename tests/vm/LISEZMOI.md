# Essais du bureau et du verrou dans une machine virtuelle

Ces essais ouvrent de vraies sessions XFCE dans une machine virtuelle (VM), filment l'écran et disent ce qui a été visible.
Ils se lancent à la main, avant une nouvelle version : ils ne font pas partie de `lancer-essais.sh`, car il faut une VM installée.
Ils ne contactent aucun serveur : la VM n'a pas de réseau.

## Ce qu'il faut

- Linux avec `qemu-system-x86`, `ovmf`, `xorriso` et `python3`, 4 Go de mémoire libre et 25 Go de disque.
- Une clé Full Clear (ISO) pour installer la VM, ou une copie du disque d'une VM déjà installée (VM éteinte ou en pause pendant la copie).
- **Jamais sur un vrai poste** : `preparer` ouvre dans la VM un shell root sans mot de passe sur la liaison série. Ne pas réutiliser ce disque ailleurs.

## Préparer (une fois)

```bash
cd postes/poste
tests/vm/demarrer-vm.sh ~/vm-essai cle-fullclear.iso      # installer depuis l'écran, puis éteindre
tests/vm/demarrer-vm.sh ~/vm-essai                        # démarrer le poste installé
read -rs FC_VM_ADMIN_MDP && export FC_VM_ADMIN_MDP        # mot de passe du compte administrateur de la VM
tests/vm/essai-vm.py ~/vm-essai preparer                  # compte « install », sinon FC_VM_ADMIN=...
tests/vm/essai-vm.py ~/vm-essai poser                     # facultatif : essayer les fichiers de ce dépôt sans refaire une ISO
tests/vm/essai-vm.py ~/vm-essai commande reboot           # après « poser »
```

Le mot de passe des comptes jetables (`essai1`, `essai2`...) est tiré au hasard et reste dans `~/vm-essai/mdp-essai`.

## Les essais

Commencer par les premières connexions : les autres se servent de la dernière session ouverte.

| Essai | Commande (après `tests/vm/essai-vm.py ~/vm-essai`) | Réussi si |
| --- | --- | --- |
| Premières connexions | `connexions 7` | chaque compte neuf a sa barre et son dock, un seul `xfwm4`, aucune mort ni relance de secours |
| Veille | `veille simple 5`, puis `capture`, `menu`, `inactivite`, `energie` | l'écran est couvert **avant** que le PC dorme, et couvert au réveil |
| Morts filmées | `morts 50` | `xfwm4` tué écran verrouillé, au repos puis pendant la saisie : aucune image de la session |
| Barre tuée | `barre 5` (session neuve : 5 relances au plus par session) | barre et dock tués écran verrouillé : rien de visible, une seule barre revenue après le mot de passe |
| Dossier plein | `plein 3`, puis `plein 3 avant` | `/run/user` plein, puis veille (écran ouvert, ou déjà verrouillé avant) : couvert avant de dormir, session rendue dès le premier mot de passe |
| Horloge | `horloge` | après une veille, une nouvelle demande de verrou est prise ; ne prouve rien sur l'arrêt de l'horloge |
| Reverrouillage | `reverrouillage 10` | après le bon mot de passe, la session reste ouverte au moins 60 s de suite |

Les cas de veille : `simple` (rien d'ouvert), `capture` et `menu` (un programme tient le clavier et la souris), `inactivite` (la veille
arrive 0 à 10 s après l'économiseur : troisième nombre, 2 par défaut), `energie` (demande faite par la barre et par le capot).

## Lire le résultat

- Un tour est `bon`, `ÉCHEC` ou `NON COMPTÉ` (il n'a pas pu avoir lieu). La commande rend 0 seulement si tous les tours voulus sont comptés et bons.
- Une fenêtre rose vif et la barre bleue servent de repères : le programme les cherche dans chaque image. Les images où la
  session est visible (`mort12-1.ppm`, `veille-simple-1.ppm`...) et l'écran de chaque compte (`essai7.png`) sont dans le dossier de la VM.
  Pour la veille, l'image `-1` est normale (la session avant le verrou) ; une image `-2` est une faute.
- Sans KVM, tout est beaucoup plus lent et filmer ralentit encore : les durées ne valent pas pour un vrai PC. L'ordre des événements, si.

## Vérifier que les essais savent échouer

Fait une fois, à refaire si le programme change : `fullclear-veille` remplacé par un programme vide, `veille simple 1` dit ÉCHEC (endormi
écran non couvert) ; tout le verrou tué en même temps que `xfwm4`, `morts 1` dit ÉCHEC (session visible) et garde l'image.
Une fenêtre passée « au-dessus » du verrou ne suffit pas : `xsecurelock` dessine dans une couche que rien ne recouvre.

## Ce que ces essais ne prouvent pas

La veille est simulée : le noyau arrête les programmes 5 secondes puis les relance, l'écran et le processeur ne s'éteignent pas.
Elle n'arrête pas non plus l'horloge du noyau, comme le fait une vraie veille.
Capot, batterie, Wi-Fi au réveil et vrai second écran se vérifient sur le Surface : [liste des dix gestes](../../docs/essais-surface.md).
Une mort de `xfwm4` plus courte que l'intervalle entre deux images pourrait échapper au film : le pire intervalle est affiché à chaque tour.
