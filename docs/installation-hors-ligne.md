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
est dans l'ISO Ubuntu mais **pas dans l'ISO Xubuntu** : la section `ssh` d'`autoinstall.yaml` arrêtait l'installation sans
réseau, disque déjà effacé (vu en machine virtuelle le 23/12/2026). Les mises à jour (`updates`) et les codecs sont déjà sautés sans réseau.

Corrections dans `autoinstall.yaml`, avec ou sans le mode hors ligne :

- `apt: geoip: false` : pas de recherche du pays par internet (jusqu'à 10 s d'attente) ;
- `apt: fallback: offline-install` : sans miroir, l'installation se fait depuis l'ISO seule, jamais un arrêt ;
- plus de section `ssh` : `openssh-server` vient du pool local, posé par `hors-ligne/preparer-cible.sh` (clé seulement,
  mot de passe refusé) ;
- plus de section `packages` : ce qui manque vient du pool local (mode hors ligne), sinon d'apt au premier démarrage ;
- installation rapide (demande de Joska du 20/12/2026, après le Surface) : `updates: security` (le reste ensuite par
  unattended-upgrades), `drivers` et `codecs` à false (postes Intel, rien à télécharger).

Contrôle automatique : `outils/controler-autoinstall.py` compare `autoinstall.yaml` aux listes de paquets de l'ISO
officielle. `outils/preparer-iso.sh` l'appelle pour chaque ISO et **refuse de la fabriquer** si l'installateur devait
télécharger quelque chose. `tests/essai-iso.sh` fait le même contrôle en quelques secondes, sans l'ISO, sur les noms
relevés dans l'ISO Xubuntu 26.04.1 (`tests/iso-xubuntu-26.04.1`). Ce contrôle lit des listes : il ne remplace pas une
installation complète, sans réseau, en machine virtuelle.

## Fabriquer l'ISO

En root, dans un conteneur `ubuntu:26.04` (paquets : `curl ca-certificates gnupg xorriso rsync git openssl python3-yaml`, plus
`apt-utils`, installé tout seul s'il manque) :

```
SORTIE_ISO=<dossier vide> TANG_THP=<empreinte> SAVEURS=xubuntu HORS_LIGNE=oui FC_INSTALL_MDP=<mot de passe> \
  bash outils/preparer-iso.sh
```

- `HORS_LIGNE=oui` : **tout est sur l'ISO**. `outils/preparer-paquets.sh` met dans `/fullclear/paquets` (environ
  2,5 Go, l'ISO Xubuntu passe d'environ 5,3 à 7,8 Go : prendre une clé de 16 Go) :
  - tous les paquets apt du rôle base et toutes leurs dépendances (Ansible, Clevis, LibreOffice en français, SSSD,
    ImageMagick, mises à jour automatiques...), de l'archive Ubuntu signée (vérifiée par apt) ;
  - Google Chrome, du dépôt Google signé par la clé dont l'empreinte est épinglée dans le rôle ;
  - RustDesk et les 18 applications ArtCraft (dont PdfCraft), refusés si leur SHA256 diffère de celui épinglé dans le
    rôle (`defaults/main.yml`) ;
  - la clé du dépôt Google (empreinte vérifiée).
  Le journal de fabrication donne l'**empreinte du pool** : deux ISO avec la même empreinte contiennent exactement les
  mêmes paquets. Le détail (nom, version, SHA256) est sur l'ISO, `/fullclear/paquets/LISTE-COMPLETE`.
  `hors-ligne/preparer-cible.sh` copie ce pool sur le poste pendant l'installation. `HORS_LIGNE=non` (défaut) : l'ISO
  d'avant, sauf les corrections ci-dessus. `POOL_COMPLET=non` : le petit pool d'avant (Ansible, Clevis seulement).
- `FC_RUSTDESK_SERVEUR` et `FC_RUSTDESK_CLE_PUBLIQUE` : serveur RustDesk de Full Clear (`rustdesk.fullclear.be`,
  ports par défaut 21115 à 21117) et sa clé publique, pas des secrets. Écrits dans
  `premier-demarrage/rustdesk.conf` ; le premier démarrage ne demande alors que le mot de passe permanent RustDesk
  (Entrée pour plus tard), jamais écrit sur l'ISO ni dans un journal. Les deux ou aucun ; une clé qui n'est pas le
  base64 d'une clé ed25519 (44 caractères) est refusée. Sans eux, la chaîne de configuration exportée est demandée,
  comme avant. La clé publique se lit sur le serveur hbbs, dans Coolify : fichier `id_ed25519.pub` du dossier de
  données de hbbs (Terminal du conteneur hbbs : `cat /root/id_ed25519.pub`, ou le volume monté en `/root` ou
  `/data`), ou au démarrage de hbbs dans ses journaux (ligne « Key: … »). Jamais `id_ed25519` sans `.pub` : c'est
  la clé privée.
- `FC_INSTALL_MDP` : mot de passe du compte d'installation **`install`** (administrateur, groupe `sudo`). Dans
  Coolify, Joska le saisit en valeur verrouillée. `preparer-iso.sh` en fait une empreinte SHA-512
  (`openssl passwd -6`, lu sur l'entrée standard, jamais en argument) et seule cette empreinte entre dans
  l'`autoinstall.yaml` de l'ISO. L'installateur ne demande alors plus de compte. Le mot de passe en clair n'est ni
  affiché, ni journalisé, ni écrit sur disque, ni dans le dépôt. Sans `FC_INSTALL_MDP`, l'installateur demande le
  compte comme avant.
- Pour une ISO faite depuis une autre branche que `main` : `BRANCHE_ISO=<branche>` (le commit doit être publié sur
  `origin/<branche>`), sinon l'ISO est faite sans fichier `COMMIT` (simple avertissement, pas un refus).

## Installer un PC sans câble

1. Démarrer sur la clé, ouvrir l'installateur et confirmer l'effacement (détail ci-dessous). Tout le reste est
   automatique.
2. Rien à taper au démarrage : le disque n'est plus chiffré (décision de Joska du 20/12/2026).
3. **Premier démarrage, sans réseau** (écran texte, avant l'écran de connexion) : le rôle base complet s'applique
   depuis le pool de la clé (`installer-poste.sh --paquets-locaux`, apt limité au pool, Chrome, RustDesk et ArtCraft
   lus en `file://` avec les mêmes empreintes) : réglages, Chrome seul, LibreOffice, ArtCraft, RustDesk, mises à
   jour automatiques. Environ 10 minutes, une seule fois ; le pool est ensuite effacé du poste.
4. Puis, si l'annuaire ne répond pas après une attente du réseau de 90 secondes au plus (20 s après 3 reports ;
   Entrée pour passer, « w » pour choisir un Wi-Fi ; le Wi-Fi enregistré « pour tous les utilisateurs » se connecte
   seul pendant ce temps), la suite (annuaire, RustDesk) se reporte seule et l'écran de connexion (LightDM ou GDM)
   arrive.
5. Se connecter avec le compte **`install`**. Choisir le Wi-Fi avec l'**icône réseau** (nm-applet). Le Wi-Fi est
   rendu disponible pour **tout le système** dès qu'il se connecte (script `90-fullclear-wifi-systeme` de
   NetworkManager : plus de restriction de compte, mot de passe gardé par le système), donc actif dès l'écran de
   connexion pour la première connexion d'un employé. Seul le Wi-Fi d'un administrateur du poste (groupe `sudo`,
   par exemple `install`) est rendu système : celui d'un employé de l'annuaire reste à lui. Limite connue : pendant la
   commande qui l'enregistre (une fraction de seconde), le mot de passe du Wi-Fi est visible dans la liste des
   processus par tout compte connecté au poste, y compris un compte de l'annuaire ; il n'est jamais écrit dans un
   journal. Autres moyens : câble, console 6 (Ctrl+Alt+F6, menu texte
   `fullclear-wifi`), ou `sudo fullclear-wifi`.
6. Au premier réseau, **`fullclear-finalisation`** ne fait plus que le premier passage de la mise à jour signée et
   le VPN (quelques secondes) : les logiciels sont déjà là.
7. **Avec le réseau**, au démarrage suivant : le premier démarrage attend la synchronisation de l'heure (30 s au
   plus), puis demande le mot de passe de liaison de l'annuaire (testé tout de suite, redemandé s'il est refusé) et
   RustDesk (facultatif, Entrée pour passer). Échec : « r » réessayer, « p » passer ; 2 minutes sans réponse : on
   passe. Pas de clé SSH ni de compte `fcadmin` demandés :
   `install` est l'administrateur. Puis l'écran de connexion arrive, sans redémarrage.

### Démarrer la clé Xubuntu et lancer l'installation

1. **Avant** : ne laisser branchés que la clé d'installation, le chargeur et, s'il y en a un, l'adaptateur réseau.
   **Aucun autre disque ni clé USB** : l'installation efface le plus grand SSD branché (sinon le plus grand disque),
   et un disque externe plus grand que celui du PC serait effacé à sa place.
2. Au menu de la clé, laisser **« Try or Install Xubuntu »** (il démarre seul après 30 secondes).
   Si le bureau n'arrive jamais (écran noir, figé ou illisible) : éteindre, redémarrer sur la clé et choisir
   **« Xubuntu (safe graphics) »** (affichage simplifié, pour l'installation seulement).
3. Le bureau Xubuntu s'affiche, puis **l'installateur s'ouvre tout seul** : il met un moment, attendre sans rien toucher.
   S'il ne s'ouvre pas après 2 minutes (ou avec une clé plus ancienne) : **double-cliquer l'icône « Install Xubuntu
   26.04.1 LTS »** sur le bureau. S'ouvrir n'efface rien : seul le bouton de l'étape 4 efface.
4. Une page **en anglais** résume l'installation : c'est normal, le poste installé sera en français. Vérifier le disque
   indiqué, puis cliquer **« Install »**. **Ce bouton efface tout le disque, sans autre question.**
   **Au clavier aussi : Tab puis Entrée lance l'installation et efface le disque, sans autre question.** En cas de doute sur le
   disque, fermer la fenêtre et éteindre : rien n'est encore effacé.
5. **Pendant la copie, ne pas éteindre.** Si l'écran devient noir, c'est la veille : toucher une touche ou la souris.
6. Le PC redémarre à la fin. Retirer la clé.
7. **Une erreur s'affiche à la fin de l'installation** (même si le PC redémarre et semble marcher) : **réinstaller depuis
   la clé, depuis le début. Ne jamais remettre ce PC à un employé** : des réglages de sécurité peuvent manquer sans que
   cela se voie. Si l'erreur revient, garder une photo de l'écran et ne pas utiliser le PC.

8. **Premier démarrage** : l'écran texte installe les logiciels (5 à 10 minutes, jusqu'à 3 heures sur un PC lent).
   Attendre « Logiciels installés » et ne pas éteindre. Si l'écran de connexion arrive **sans** ce message, ou s'il
   affiche **« Installation pas terminée »** : redémarrer le PC et le laisser branché, l'installation reprend.
   Si l'écran texte dit **« ATTENTION : le poste est installé, sauf ce qui vient de... »** : le site de Google Chrome,
   de Claude ou de Tailscale a envoyé des fichiers qui ne sont pas les bons, rien n'a été installé depuis lui. Le reste marche.
   Finir le premier démarrage (liaison à l'annuaire) : ensuite, le PC laissé branché réessaie seul toutes les 4 heures. Tant
   qu'il n'est pas relié, il ne réessaie pas. Si le message ou l'échec revient le lendemain, prévenir.
9. **Avant de remettre le PC à un employé** : une fois le réseau branché et la première mise à jour signée passée, lancer
   `sudo BUREAU=xfce bash /var/lib/fullclear/depot/tests/verifier-poste.sh` (`BUREAU=gnome` sous Ubuntu).
   **Aucune remise tant qu'une ligne « ÉCHEC » reste.**
10. **À la connexion**, un PC lent peut garder un écran noir, ou le fond sans barre, jusqu'à 3 minutes, surtout la première
    fois : **attendre 3 minutes avant d'éteindre**. Toujours pas de barre ensuite : Ctrl+Alt+Suppr, « Déconnexion », puis se
    reconnecter.

## La finalisation (`fullclear-finalisation`)

Service root en arrière-plan, activé à l'installation. Réseau prêt = une route par défaut et `github.com` joignable
en HTTPS. Étapes, chacune notée dans `/var/lib/fullclear/finalisation/<étape>.ok` (reprise après une coupure) :

1. **installation** : déjà faite en local au premier démarrage (sinon `installer-poste.sh --sans-serveur
   --secrets-fichier`, aucune question, aucun secret) ;
2. **mise-a-jour** : `fullclear-ansible-pull` ; après 3 échecs, laissé au timer (toutes les 4 h) ;
3. **vpn** : inscription si l'interrupteur `base_vpn_actif` est vrai.

```
fullclear-finalisation etat                       # état lisible par tous
cat /var/lib/fullclear/finalisation/historique    # actions
journalctl -u fullclear-finalisation              # journal
sudo fullclear-finalisation une-fois              # une tentative tout de suite
```

## Ce qu'il faut savoir

- **Heure** : fuseau Europe/Brussels (autoinstall et rôle), horloge matérielle en UTC comme le veut Linux. Un PC qui
  vient de Windows garde son horloge matérielle en heure locale : tant qu'il n'a pas eu de réseau, l'heure affichée
  avance d'1 h (2 h en été). Dès la première connexion, la synchronisation réseau la corrige et remet l'horloge
  matérielle en UTC ; plus rien à faire ensuite. Le rôle vérifie aussi que l'horloge matérielle n'est pas en heure
  locale et que la synchronisation est active.
- **Pas d'assistant de bienvenue** à la première session (gnome-initial-setup, « Activer Ubuntu Pro ») : masqué
  pour tous les comptes ; annonces Ubuntu Pro coupées dans apt.
- **Arrêt** : 10 s au plus (15 min seulement si apt ou une installation Full Clear tourne) ; noms des unités lisibles
  sur la console (`systemd.log_color=0`).

- **Plus de chiffrement du disque** (décision de Joska du 20/12/2026, après avertissement) : rien à taper au
  démarrage, câble ou pas. Un disque sorti d'un PC volé se lit sans mot de passe. Les postes déjà chiffrés par une
  ancienne clé gardent l'ancien chemin (interrupteur `base_chiffrement_disque`, voir README).
- **La première connexion d'un employé exige le réseau et l'annuaire configuré** (premier démarrage avec câble et
  mot de passe de liaison) : SSSD n'a encore aucun cache pour lui. Ensuite, 30 jours hors ligne.
- **Le compte `install` marche hors ligne** (compte local). Il est administrateur (`sudo`) : c'est le compte de mise
  en route. La finalisation ne crée pas de compte `fcadmin` sans mot de passe.

## Agrandir le système sur un PC déjà installé

Les ISO d'avant le 22/12/2026 n'utilisent pas tout le disque : la moitié sous 200 Go, 100 Go au plus au-delà. Les nouvelles
prennent tout. Sur un PC déjà installé, sans redémarrer ni rien effacer :

```bash
sudo vgs -o vg_name,vg_size,vg_free          # contrôle : VFree est la place inutilisée ; 0 = rien à faire
findmnt -n -o SOURCE,FSTYPE /                 # contrôle : doit donner /dev/mapper/...-lv et ext4
sudo lvextend -r -l +100%FREE "$(findmnt -n -o SOURCE /)"
df -h /                                       # contrôle après
```

`-r` agrandit aussi le système de fichiers. Une sauvegarde des fichiers importants avant reste prudente. Si `findmnt`
ne donne pas un volume `/dev/mapper/`, ne pas lancer la commande.

## Dépannage : l'installation semble arrêtée

- Dernière ligne « Get:... file:/cdrom resolute/restricted amd64 Packages » : l'installateur Ubuntu vient de lire la clé,
  puis il partitionne et copie tout le système **sans rien afficher**. Sur le petit disque (eMMC) d'un Surface Go, cela
  peut durer longtemps. Dans un terminal, lancer `df -h /target` deux fois à une minute d'écart : si l'espace utilisé
  augmente, attendre. Sinon, photographier `tail -30 /var/log/installer/curtin-install.log` et `sudo dmesg | tail`.
- Avec du réseau, les correctifs de sécurité sont téléchargés vers la fin, sans détail à l'écran. Sans réseau, cette
  étape est sautée.
- Notre propre copie (2 à 3 Go, tout à la fin) écrit maintenant son avancement : « copie des logiciels, 800 Mo sur
  2900 Mo ». Un disque trop petit donne un message clair au lieu d'une copie qui échoue.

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

## Saveur Ubuntu Desktop (GNOME, GDM)

La même ISO hors ligne se fait pour Ubuntu Desktop 26.04 : `SAVEURS=ubuntu` (ou `SAVEURS="ubuntu xubuntu"`), le
même pool. Aucun paquet propre à GNOME n'est à ajouter au pool : le pool contient tout ce que le rôle installe, avec
toutes les dépendances, et l'essai ci-dessous le prouve sur le vrai système de l'ISO Ubuntu (aux versions de l'ISO).

- Habillage Full Clear appliqué hors ligne, au premier démarrage : GDM (logo, fond Full Clear par
  `com.ubuntu.login-screen`, pas de liste des comptes), fond et favoris de la session GNOME (Chrome en tête),
  nom du PC sur le fond.
- Wi-Fi dès l'écran de connexion GDM : GDM d'Ubuntu accorde déjà la connexion Wi-Fi système à son écran de connexion
  (`/usr/share/polkit-1/rules.d/20-gdm.rules`, groupe `gdm`, session locale active) ; la règle Full Clear
  `50-fullclear-wifi-connexion.rules` y ajoute la recherche et l'activation du Wi-Fi (comptes `gdm` et
  `gdm-greeter-N`). NetworkManager démarre avant GDM. Un employé hors écran de connexion n'a pas ce droit.
- Sur Ubuntu Desktop 26.04, le seul terminal est Ptyxis (réservé au groupe `sudo`) ; Firefox est le paquet de
  transition vers le snap, retiré par « Chrome seul ».

Essai : `tests/essai-hors-ligne-ubuntu.sh`. Il fait de la couche `casper/minimal.squashfs` de l'ISO officielle
(source par défaut d'autoinstall, « Ubuntu Desktop (minimized) », GNOME 50, GDM 50) une image Docker, la coupe du
réseau, puis : `preparer-cible.sh`, premier démarrage (rôle complet depuis le pool, bureau GNOME détecté), réglages
GDM et GNOME lus par dconf comme les lisent l'écran de connexion et la session, droits polkit Wi-Fi réels
(`pkcheck`, comptes `gdm`, `gdm-greeter-2`, `install`, employé), puis `verifier-poste.sh` complet sans aucun échec.
`ISO_UBUNTU=<ISO vérifiée>` fabrique l'image (outil `sqfs2tar`, paquet `squashfs-tools-ng`), `POOL=<dossier>`
réutilise un pool déjà fait. Non essayé : l'affichage réel de GDM et de GNOME Shell, le vrai Wi-Fi, l'installateur.
