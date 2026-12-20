# Installation sans réseau (ISO hors ligne)

Demande de Joska : une ISO Xubuntu qui s'installe **sans internet**. À la première session, on se connecte au Wi-Fi
ou au câble, puis les logiciels s'installent seuls. « Au plus simple » : on relance ce qui existe déjà, sans nouvelle
protection. Constat de départ : sur une Surface Laptop Go 1 sans câble, l'installation restait bloquée après les
lignes « Get:5 file:/cdrom resolute/restricted amd64 Packages ».

## Pourquoi l'installation bloquait

Sans route réseau, l'installateur (subiquity) ne teste pas le miroir. Il ne garde que la source `file:/cdrom`, d'où
ces dernières lignes. Il installait ensuite la section `packages` d'`autoinstall.yaml` : `ansible-core` et `curl` ne
sont **pas** dans l'ISO officielle (vérifié sur la liste des fichiers de `ubuntu-26.04-desktop-amd64.iso`). Le
téléchargement échouait trois fois, puis la fin de l'installation échouait aussi, sans message clair. `openssh-server`
est bien dans l'ISO. Les mises à jour (`updates`) et les codecs sont déjà sautés sans réseau.

Corrections dans `autoinstall.yaml`, avec ou sans le mode hors ligne :

- `apt: geoip: false` : pas de recherche du pays par internet (jusqu'à 10 s d'attente) ;
- `apt: fallback: offline-install` : sans miroir, l'installation se fait depuis l'ISO seule, jamais un arrêt ;
- plus de section `packages` : ce qui manque vient du pool local (mode hors ligne), sinon d'apt au premier démarrage.

## Fabriquer l'ISO

En root, dans un conteneur `ubuntu:26.04` (paquets : `curl ca-certificates gnupg xorriso rsync git openssl`, plus
`apt-utils`, installé tout seul s'il manque) :

```
SORTIE_ISO=<dossier vide> TANG_THP=<empreinte> SAVEURS=xubuntu HORS_LIGNE=oui FC_INSTALL_MDP=<mot de passe> \
  bash outils/preparer-iso.sh
```

- `HORS_LIGNE=oui` : pool local de paquets (`outils/preparer-paquets.sh` : Ansible, curl, git, Clevis, jose,
  cryptsetup et toutes leurs dépendances, environ 170 paquets, 65 Mo, téléchargés par apt avec la signature de
  l'archive Ubuntu vérifiée), installé pendant l'installation par `hors-ligne/preparer-cible.sh` avec apt limité à ce
  pool. `HORS_LIGNE=non` (défaut) : l'ISO d'avant, sauf les corrections ci-dessus.
- `FC_INSTALL_MDP` : mot de passe du compte d'installation **`install`** (administrateur, groupe `sudo`). Dans
  Coolify, Joska le saisit en valeur verrouillée. `preparer-iso.sh` en fait une empreinte SHA-512
  (`openssl passwd -6`, lu sur l'entrée standard, jamais en argument) et seule cette empreinte entre dans
  l'`autoinstall.yaml` de l'ISO. L'installateur ne demande alors plus de compte. Le mot de passe en clair n'est ni
  affiché, ni journalisé, ni écrit sur disque, ni dans le dépôt. Sans `FC_INSTALL_MDP`, l'installateur demande le
  compte comme avant.
- Pour une ISO faite depuis une autre branche que `main` : `BRANCHE_ISO=<branche>` (le commit doit être publié sur
  `origin/<branche>`), sinon l'ISO est faite sans fichier `COMMIT` (simple avertissement, pas un refus).

## Installer un PC sans câble

1. Démarrer sur la clé, confirmer l'installation et l'effacement. Tout le reste est automatique.
2. Au démarrage suivant, taper la phrase temporaire `fullclear-installation-temporaire` pour ouvrir le disque.
3. Sans réseau, le **premier démarrage ne bloque rien** : si le serveur Tang ne répond pas dans les 20 secondes, il se
   reporte seul et l'écran de connexion (LightDM) arrive.
4. Se connecter avec le compte **`install`**. Choisir le Wi-Fi avec l'**icône réseau** (nm-applet) : la connexion est
   enregistrée pour tout le système (règle polkit `50-fullclear-wifi-connexion.rules`). Autres moyens : câble, ou
   console 6 (Ctrl+Alt+F6, menu texte `fullclear-wifi`), ou `sudo fullclear-wifi`.
5. Dès que le réseau est là, le service **`fullclear-finalisation`** installe tout seul ce que le rôle base définit
   (réglages, Chrome, applications, bureautique, mises à jour, mise à jour automatique signée), avec la configuration
   embarquée dans l'ISO, puis fait un premier passage de `fullclear-ansible-pull` (branche `main`).
6. Plus tard, **câble branché**, au redémarrage : le premier démarrage habituel (écran texte) demande la clé de
   secours, lie le disque à Tang, retire la phrase temporaire et configure l'annuaire. Tant que ce n'est pas fait,
   le disque garde la phrase temporaire publique.

## La finalisation (`fullclear-finalisation`)

Service root en arrière-plan, activé à l'installation. Réseau prêt = une route par défaut et `github.com` joignable
en HTTPS. Étapes, chacune notée dans `/var/lib/fullclear/finalisation/<étape>.ok` (reprise après une coupure) :

1. **installation** : `installer-poste.sh --sans-serveur --secrets-fichier` (aucune question, aucun secret) ;
2. **mise-a-jour** : `fullclear-ansible-pull` ; après 3 échecs, laissé au timer (toutes les 4 h) ;
3. **vpn** : inscription si l'interrupteur `base_vpn_actif` est vrai.

```
fullclear-finalisation etat                       # état lisible par tous
cat /var/lib/fullclear/finalisation/historique    # actions
journalctl -u fullclear-finalisation              # journal
sudo fullclear-finalisation une-fois              # une tentative tout de suite
```

## Ce qu'il faut savoir

- **Sans câble au démarrage, le disque demande une phrase** (la phrase temporaire tant que le premier démarrage
  avec câble n'est pas fait, puis la clé de secours). Tang n'est joignable que par le câble dans l'initramfs (pas de
  Wi-Fi à cette étape). Politique inchangée : le choix « TPM + Tang » reste une décision de la direction.
- **La première connexion d'un employé exige le réseau et l'annuaire configuré** (premier démarrage avec câble et
  mot de passe de liaison) : SSSD n'a encore aucun cache pour lui. Ensuite, 7 jours hors ligne.
- **Le compte `install` marche hors ligne** (compte local). Il est administrateur (`sudo`) : c'est le compte de mise
  en route. La finalisation ne crée pas de compte `fcadmin` sans mot de passe.

## Dépannage : démarrage bloqué sur « plymouth-quit-wait »

ISO fabriquées avant le correctif (dont celle de `f035d52`) : après la phrase du disque, le démarrage restait bloqué
sur « Job plymouth-quit-wait.service/start running … / no limit ». Le premier démarrage attendait la fermeture de
l'écran de démarrage, que fait l'écran de connexion, lui-même placé après le premier démarrage. Corrigé dans
`premier-demarrage/fullclear-premier-demarrage.service` (essai `tests/essai-ordre-demarrage.sh`).

Sur un poste déjà installé avec une ancienne ISO :
- pour ce démarrage : Ctrl+Alt+F2, se connecter avec `install`, puis `sudo plymouth quit` ;
- pour de bon : `sudo sed -i 's/ plymouth-quit-wait.service//' /etc/systemd/system/fullclear-premier-demarrage.service`
  puis `sudo systemctl daemon-reload`.

## Essais

`tests/essai-hors-ligne.sh` (étape 17k de `tests/lancer-essais.sh`) : pool fabriqué, puis conteneur **coupé du
réseau** : installation depuis le pool seul, premier démarrage reporté seul sans rien bloquer, finalisation en
attente, compte `install` utilisable ; règle polkit (écrans de connexion et groupe `sudo` oui, autre compte non,
autre action non) ; menu Wi-Fi avec un faux `nmcli`. `ESSAI_FINALISATION=1` ajoute le retour du réseau avec le rôle
base complet (long).

Non essayé ici : le vrai installateur sur la Surface, le vrai Wi-Fi et nm-applet, l'écran LightDM.
