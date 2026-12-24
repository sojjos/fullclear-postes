# Postes Ubuntu Full Clear

Installation et configuration des 5 à 6 PC partagés sous Ubuntu Desktop 26.04 LTS.
Les employés se connectent avec leur compte de l'annuaire (authentik, ou LLDAP en option ; SSSD en LDAPS),
sans droits d'administration. Le serveur (annuaire, RustDesk, Tang) est préparé à part.

Deux chemins :
- **PC déjà installé** : une commande dans le terminal (section suivante). Pas de chiffrement du disque.
- **PC neuf ou réinstallé** : clé USB d'installation automatique, disque NON chiffré depuis la décision de Joska du
  20/12/2026 (rien à taper au démarrage ; voir « Chiffrement du disque »).

## PC déjà installé : une commande

Dans un terminal du PC, avec un compte qui a `sudo` :

```
curl -fsSL https://raw.githubusercontent.com/sojjos/fullclear-postes/main/installer-poste.sh | sudo bash
```

Si `curl` n'est pas installé : `wget -qO- https://raw.githubusercontent.com/sojjos/fullclear-postes/main/installer-poste.sh | sudo bash`.
Options après `bash -s --`, par exemple `... | sudo bash -s -- --sans-serveur` (liste : `--aide`).
Le bureau est détecté (GNOME pour Ubuntu, XFCE pour Xubuntu) ; `--bureau gnome` ou `--bureau xfce` le force.

Ce que fait `installer-poste.sh` :
1. vérifie Ubuntu : 26.04 prévue ; **24.04 passe aussi** (essayé en conteneur : rôle, second passage sans changement,
   SSSD et connexions) ; une autre version est refusée sauf `--forcer` ;
2. installe Ansible depuis apt (`ansible-core`) ;
3. télécharge une **version fixe** de ce dépôt (archive GitHub d'un tag ou d'un commit) et vérifie son **SHA256** ;
   rien n'est appliqué si l'empreinte ne correspond pas ;
4. teste l'annuaire (`postes.fullclear.be:636`). S'il ne répond pas, ou avec `--sans-serveur`, il saute SSSD et le dit ;
5. demande au clavier, sans les afficher ni les écrire sur le disque : le mot de passe du compte de liaison (si SSSD),
   la configuration et le mot de passe RustDesk (vide = plus tard), le mot de passe de `fcadmin` (seulement s'il faut
   créer ce compte) et la clé SSH publique de l'administrateur (tant que celle du script est d'exemple).
   Les questions passent par le terminal (`/dev/tty`), même avec `curl | sudo bash`. Avec `--coffre FICHIER`, les secrets
   sont lus dans un coffre Ansible chiffré ;
6. applique le rôle `base` sur ce PC (connexion locale), sans dépôt git sur le poste : fond et logo, raccourcis,
   réglages verrouillés, Terminal réservé au groupe sudo, mises à jour de sécurité, RustDesk, compte `fcadmin` + clé SSH,
   et SSSD si l'annuaire répond. Journal : `/var/log/fullclear-installation.log` (0600, sans secret) ;
7. affiche ce qui a été appliqué et ce qui a été **sauté**. On relance la même commande plus tard (par exemple quand
   l'annuaire existe) : un second passage ne change rien d'autre.

**Pas de chiffrement dans ce mode** (`base_chiffrement: false`) : on ne chiffre pas un disque déjà installé.
Pour un disque chiffré, réinstaller avec la clé USB.

**Comptes locaux existants** : rien n'est retiré ni modifié (mot de passe, dossier, groupes). Ils peuvent toujours se
connecter (SSSD s'ajoute à côté des comptes locaux ; les comptes de l'annuaire commencent à 2000). Ce qui change pour eux :
les réglages verrouillés du bureau (fond, veille, Alt+F2...) s'appliquent à tous, et le Terminal n'est plus utilisable
que par les membres du groupe `sudo`. Les membres actuels de `sudo` le restent ; le script les affiche avant et après.
Pour en retirer un : `--retirer-sudo NOM` (répétable). Il refuse de retirer `fcadmin` et le compte qui lance la commande.
Attention : si un compte local porte le même nom qu'un compte de l'annuaire, c'est le compte local qui l'emporte.

**Publication** (ce dossier est la racine du dépôt public `sojjos/fullclear-postes`) :
1. pousser le contenu sur GitHub (commit ou tag, par exemple `v1`) ;
2. `outils/publier-version.sh v1` : télécharge l'archive de cette version, calcule son SHA256 et l'écrit dans
   `installer-poste.sh` (`VERSION_CONFIG=`, `SHA256=`) ; commiter et pousser ce changement sur `main`.
   Tant que `VERSION_CONFIG="A_PUBLIER"`, le script refuse de télécharger ;
3. pour servir plus tard l'archive depuis le VPS : la copier sur le VPS et lancer
   `... | sudo bash -s -- --archive https://<vps>/fullclear-postes-v1.tar.gz --sha256 <empreinte>`.
GitHub a déjà changé une fois l'empreinte de ses archives (2023) avant de revenir en arrière : si l'empreinte ne
correspond plus, le script s'arrête sans rien appliquer ; refaire l'étape 2.

## Contenu

| Chemin | Rôle |
|---|---|
| `autoinstall.yaml` | installation automatique (Ubuntu et Xubuntu), sans secret : disque entier en LVM, sans chiffrement, compte d'administration demandé par l'installateur, mises à jour, copie de ce dossier et service du premier démarrage |
| `premier-demarrage/` | service et script du premier démarrage : demande les secrets au clavier (liaison de l'annuaire, RustDesk), configure le poste ; ancien chemin clé de secours et Tang pour un disque déjà chiffré |
| `installer-poste.sh` | une commande pour configurer un PC déjà installé (voir plus haut) |
| `hors-ligne/`, `outils/preparer-paquets.sh` | ISO qui s'installe sans réseau (`HORS_LIGNE=oui`) : pool local de paquets, premier démarrage sans réseau, Wi-Fi depuis l'écran de connexion, finalisation au premier réseau (voir `docs/installation-hors-ligne.md`) |
| `sssd/sssd.conf.j2` | modèle SSSD : connexion LDAPS à l'annuaire (authentik ou LLDAP), cache des identifiants, hors ligne 30 jours, accès aux groupes `employes` et `administrateurs` |
| `dconf/` | GNOME (Ubuntu) : réglages verrouillés du bureau et de l'écran de connexion GDM |
| `libreoffice/` | valeurs par défaut de LibreOffice : docx, xlsx et pptx, sans question, bienvenue ni astuce du jour |
| `xfce/`, `lightdm/` | XFCE (Xubuntu) : fond par défaut, script d'ouverture de session, kiosque ; écran de connexion LightDM |
| `unattended-upgrades/` | mises à jour automatiques : correctifs de sécurité, et Google Chrome |
| `raccourcis/` | raccourcis Odoo, Google Drive et Assistant IA Full Clear |
| `logiciels/` | installation des applications ArtCraft aux versions épinglées (script lancé par Ansible) |
| `images/`, `marque/` | fond Full Clear (16:9 et 16:10), logo de connexion et icônes, générés depuis le set graphique officiel copié dans `marque/` (`outils/generer-images.sh`, `outils/fond-ecran.py`, voir `images/LISEZMOI.md`) ; aperçu `docs/apercu-fond-ecran.png` |
| `outils/preparer-iso.sh` | fabrique les ISO Ubuntu et Xubuntu 26.04 (chaque mois, sur le serveur) ; `outils/cles/` : clé publique des images Ubuntu |
| `outils/publier-version.sh` | fige la version téléchargée par `installer-poste.sh` (empreinte SHA256) |
| `outils/diagnostic-annuaire.sh` | diagnostic d'un poste « Offline » : certificat, TLS, liaison, journal SSSD |
| `pull/`, `ansible/poste-pull.yml`, `cles/signataires-autorises` | mise à jour automatique signée (timer toutes les 4 h, commits signés seulement) |
| `docs/surface-laptop-go.md` | installer un Microsoft Surface Laptop Go avec la clé USB : réglages Surface UEFI, clé, adaptateur USB-Ethernet, ce qui marche ou pas |
| `docs/publication.md` | procédure de publication : clé de signature, fusion, `publier-version.sh`, ISO, contrôles |
| `outils/tester-compte.sh` | contrôle d'un employé sur un poste : `getent passwd` et `id` avec son adresse mail, dossier, groupe personnel, groupe employes ou administrateurs |
| `ansible/` | inventaire d'exemple, rôles `base` (postes) et `tang` (variante : Tang sur une petite machine du bureau), playbooks `site.yml` (par SSH), `poste-local.yml` (sur le PC lui-même), `tang.yml` et `logiciel.yml` |
| `tests/` | essais en conteneur (`tests/lancer-essais.sh`) |
| `tests/vm/` | essais à la main dans une machine virtuelle, écran filmé : premières connexions, veille, verrou ([mode d'emploi](tests/vm/LISEZMOI.md)) |

Aucun secret dans le dépôt ni dans les ISO. Les secrets sont tapés au clavier (installateur, premier démarrage,
`installer-poste.sh`) ou rangés dans `ansible/coffre.yml`, chiffré par `ansible-vault` et jamais commité
(voir `ansible/coffre.exemple.yml`).

## Clé USB : les deux ISO

Fabriquées chaque mois sur le serveur (hébergement protégé par authentik, côté équipe serveur), dans un conteneur
`ubuntu:26.04` non privilégié, sans montage, à la racine de ce dépôt :

```
SORTIE_ISO=<dossier vide> TANG_THP=<empreinte de tang.fullclear.be> bash outils/preparer-iso.sh
```

Paquets du conteneur : `curl ca-certificates gnupg xorriso rsync python3-yaml` (et `git` pour cloner le dépôt).
Sortie : `fullclear-ubuntu-26.04-AAAAMM.iso`, `fullclear-xubuntu-26.04-AAAAMM.iso` et `SHA256SUMS`.

Le script prend la dernière ISO officielle 26.04.x (Ubuntu Desktop, Xubuntu Desktop), vérifie la signature GPG de
`SHA256SUMS` avec la clé des images Ubuntu (`outils/cles/ubuntu-cdimage.asc`, empreinte
`843938DF228D22F7B3742BC0D94AA3F0EFE21092` contrôlée à chaque fois) puis le SHA256 de l'ISO, et y ajoute sans rien
monter (`xorriso`, démarrage UEFI et BIOS conservé) `autoinstall.yaml` et ce dossier (sans essais ni fichiers
locaux) avec l'empreinte Tang. Il refuse si une signature manque, si `TANG_THP` manque, ou si le contenu ressemble à un
secret (clé privée, valeur de secret dans les variables). `CACHE_ISO` garde les ISO officielles d'un mois à l'autre.

**Aucun secret dans l'ISO.** Le compte d'administration est demandé par l'installateur (ou donné à la fabrication par
`FC_INSTALL_MDP`, empreinte seulement). Le disque n'est plus chiffré (décision du 20/12/2026). Les secrets (compte de
liaison, RustDesk, clé SSH) sont tapés au premier démarrage.

Écrire l'ISO sur une clé (repérer la clé avec `lsblk`) :
`sudo dd if=fullclear-ubuntu-26.04-AAAAMM.iso of=/dev/sdX bs=4M status=progress oflag=sync`.
L'installateur demande une confirmation avant d'effacer le disque : on la garde volontairement.

### Avant d'installer : à savoir

- **Tout le disque est effacé, Windows compris.** Sauvegarder avant. À l'écran de confirmation, **vérifier le
  disque choisi** (nom et taille) : c'est le plus grand disque branché, hors clé d'installation. Débrancher tout autre
  disque ou clé USB pendant l'installation.
- **Disque** : SSD, NVMe ou eMMC de préférence ; un PC qui n'a qu'un disque dur (HDD) s'installe aussi.
- **Clé USB laissée branchée** après l'installation : le PC peut redémarrer sur la clé au lieu du disque. La retirer
  quand l'installateur le demande ; sinon, choisir le disque dans le menu de démarrage du PC.
- **Carte graphique NVIDIA** avec pilote propriétaire et démarrage sécurisé (Secure Boot) : l'installation du pilote
  demande d'enregistrer une clé MOK (écran bleu au redémarrage suivant, mot de passe choisi pendant l'installation).
  Les postes Full Clear n'installent pas ce pilote (`drivers: install: false`) : le pilote libre suffit.
- **Wi-Fi d'entreprise (802.1X, identifiant et mot de passe par personne)** : pas pris en charge par le menu
  `fullclear-wifi` ni à l'écran de connexion. Utiliser le câble, ou un Wi-Fi à mot de passe partagé (WPA2 ou WPA3
  personnel), pour le premier démarrage.

### Installer un PC avec la clé

Sans câble réseau (Surface Laptop Go, Wi-Fi seulement) : utiliser l'ISO fabriquée avec `HORS_LIGNE=oui` et suivre
`docs/installation-hors-ligne.md` (installation et premier démarrage sans réseau, finalisation seule au premier réseau).
Avec l'ISO habituelle :

1. **Réseau branché** (mises à jour, annuaire, logiciels).
2. Démarrer sur la clé, **sans aucun autre disque branché**, et confirmer l'effacement. Clé Xubuntu :
   l'installateur s'ouvre seul avec le bureau (`INSTALLATEUR_AUTO=non` à la fabrication pour s'en passer ; sinon icône
   « Install Xubuntu 26.04.1 LTS »), puis « Install » sur la page en anglais (ce bouton efface le disque) ;
   « safe graphics » au menu de la clé si l'écran reste noir. Détail : `docs/installation-hors-ligne.md`.
3. L'installateur demande le compte d'administration : taper `fcadmin` et son mot de passe.
   Le reste est automatique (langue, clavier, disque, correctifs de sécurité). Le PC redémarre ; rien à taper au
   démarrage (disque non chiffré).
4. **Premier démarrage** (un seul écran texte, avant l'écran de connexion) : attente du réseau (Entrée pour passer,
   « w » pour choisir un Wi-Fi), puis le mot de passe du compte de liaison, testé tout de suite et redemandé s'il est
   refusé, la configuration RustDesk (Entrée pour passer), la clé SSH de l'administrateur. Le poste configure
   l'annuaire, les réglages, Chrome et les applications, puis l'écran de connexion arrive (pas de redémarrage). En
   cas d'échec : « r » réessayer, « p » passer. Sans réponse pendant 2 minutes, l'écran de connexion arrive. Ce qui
   est passé revient au démarrage suivant (attente du réseau ramenée à 20 s après 3 reports). SSSD n'est activé
   qu'après une liaison réussie : avant, il reste arrêté, jamais en échec.
   Un poste installé par une ancienne clé (disque chiffré) garde l'ancien chemin : clé de secours, Tang, redémarrage.

## Ordre des étapes

1. **Serveur prêt** : annuaire joignable en LDAPS sur `postes.fullclear.be:636` (certificat au nom
   `postes.fullclear.be`), compte de liaison `liaison-postes`, groupes `employes` et `administrateurs`, serveur RustDesk.
   **Tang sur le VPS**, en HTTPS : `https://tang.fullclear.be` ; recopier son empreinte (`tang-show-keys`)
   dans `base_tang_serveurs`.
   **Postes branchés en Ethernet** : le disque se déverrouille au démarrage par le réseau filaire seulement.
2. **Installer chaque PC** avec la clé USB (voir « Installer un PC avec la clé ») ; ou, pour un PC déjà installé,
   la commande `installer-poste.sh`. Son nom est `fc-poste-` suivi de 6 caractères (numéro de série).
3. **Inventaire** : `cd ansible && cp inventaire.exemple.ini inventaire.ini`, y mettre le nom et l'adresse IP de chaque poste.
4. **Coffre** : `cp coffre.exemple.yml coffre.yml`, remplir, puis `ansible-vault encrypt coffre.yml`.
5. **Configurer les postes** (chiffrement Clevis + Tang et clé de secours, SSSD, dconf, mises à jour, RustDesk) :
   `ansible-galaxy collection install -r requirements.yml`
   `ansible-playbook site.yml -e @coffre.yml --ask-vault-pass --ask-become-pass`
6. **Première connexion de chaque employé, en ligne**, sur chaque poste qu'il utilisera. Il tape son **adresse mail
   `prenom.nom@fullclear.be`** et le même mot de passe que Google (connexion unique Google vers authentik) dans le
   champ « identifiant » libre de l'écran de connexion (aucune liste de comptes n'est affichée). Son dossier personnel
   est créé : `/home/<nom d'utilisateur authentik>`, sans « @ ».
   **Le compte doit être membre du groupe `employes` ou `administrateurs` dans authentik**, sinon la connexion est
   refusée. Les administrateurs d'authentik (« authentik Admins ») n'y sont **pas** par défaut : les ajouter aussi.
   **Attendre 5 minutes après la création d'un compte ou son ajout à un groupe** : un compte neuf a mis jusqu'à 303 s
   à devenir visible dans l'annuaire LDAP (relevé par l'équipe serveur). Avant, le poste répond « utilisateur inconnu »
   ou refuse l'accès. Contrôle sur le poste : `bash outils/tester-compte.sh prenom.nom@fullclear.be`.
   Ensuite il peut se connecter hors ligne pendant 30 jours après sa dernière connexion en ligne réussie.
7. **Mots de passe** : ils se changent dans authentik, pas sur le poste.
8. **Installer un logiciel** sur un poste, un groupe ou tous :
   `ansible-playbook logiciel.yml --ask-become-pass -e cible=bureau -e '{"paquets": ["vlc"]}'`
   (`cible` = nom d'un poste, d'un groupe de l'inventaire, ou `postes` ; `snaps` pour le Snap Store ; `-e etat=absent` pour retirer).

## Essais

`tests/lancer-essais.sh` (depuis ce dossier) enchaîne : `ansible-lint` (profil production), `--syntax-check`,
validation de `autoinstall.yaml` avec le schéma JSON de subiquity, la commande de nom d'hôte, la fabrication
d'une ISO factice, puis le rôle `base` deux fois sur un conteneur Ubuntu 26.04 avec systemd (le second passage
ne doit rien changer), 35 contrôles dans le conteneur, le playbook `logiciel.yml`, et un essai SSSD de bout en bout
contre un annuaire OpenLDAP qui imite l'avant-poste authentik (connexion, dossier personnel, groupe refusé,
certificat refusé, hors ligne, refus après 8 jours, accepté à 6 jours), et le chiffrement sur un volume LUKS
factice avec un Tang en conteneur derrière HTTPS (clé de secours ajoutée, liaison Tang, phrase d'installation supprimée,
clé délivrée par Tang acceptée, initramfs dracut contenant Clevis, curl, les certificats, le DNS et le réseau,
scénario « PC volé » avec rotation des clés, rien sans Tang, clé de secours toujours valable, aucun secret dans la sortie).

Puis `installer-poste.sh` sur un Ubuntu 26.04 « déjà installé » avec deux comptes existants (commande publique
simulée par un serveur HTTP local : deux passages, le second sans changement, comptes et sudo préservés, empreinte
fausse refusée, aucun secret sur le disque, SSSD ajouté au passage suivant, `--retirer-sudo`), la variante LLDAP contre
la vraie image LLDAP v0.6.4, et (avec `IMAGE_UBUNTU_2404`) le même essai de l'installateur sur Ubuntu 24.04
et sur Xubuntu 24.04 (XFCE, LightDM ; `BUREAU_ESSAI=xfce`), et les contrôles de l'annuaire sur cinq cas
(certificat absent, autre certificat, clé privée dans `--ca`, fichier DER avec mauvais puis bon mot de passe).

Également : `essai-artcraft.sh` (faux GitHub local : installation aux versions épinglées, « dernière release »
non épinglée ignorée, montée de version par épinglage, `.deb` modifié refusé malgré le `SHA256SUMS.txt` de
l'éditeur, épinglage invalide refusé, `.deb` introuvable, pas de timer, retrait complet ; `ARTCRAFT_REEL=1`
installe les vraies versions épinglées), `essai-pull.sh` (mise à jour automatique : timer, aucune clé = refus, commit non signé ou signé par une
autre clé = refus sans rien appliquer, commit signé appliqué, retour en arrière refusé, batterie faible, verrou), `essai-iso.sh` (refus sans empreinte Tang, sans signature Ubuntu, avec une clé privée ; `ISO_REEL=1`
fabrique les deux vraies ISO et contrôle leur contenu ; `controler-installateur-auto.sh <ISO>` contrôle l'ouverture
automatique de l'installateur Xubuntu sur une ISO déjà fabriquée), `essai-ssh.sh` (vraies
connexions SSH : clé, mot de passe, employé refusé, anciens fichiers retirés), `essai-installation-inachevee.sh`
(limite du premier démarrage, message « Installation pas terminée »), `essai-telechargements.sh` (serveur lent, puis en
erreur, puis bon : le rôle continue), `essai-demarrage-xfwm4.sh` (xfwm4 prêt avant le reste de la session, mort reproduite
sans cela), `essai-garde-xfwm4.sh`
(gestionnaire de fenêtres XFCE mort au démarrage ou en session : relancé, 5 fois au plus), `essai-verrou.sh` (verrou de l'écran XFCE),
`essai-veille.sh` (jamais endormi écran ouvert), `essai-demandes-verrou.sh` (demandes de verrou qui croisent le mot de passe),
`essai-verrou-pam.sh` (son mot de passe : annuaire, hors ligne, clavier belge),
`essai-premier-demarrage.sh` (poste « sorti de la clé » :
disque chiffré avec la phrase publique, Tang en HTTPS, réponses au clavier, phrase supprimée, clé de secours et Tang
valables, aucun secret écrit), `essai-hors-ligne.sh` (installation sans réseau : pool local installé dans un conteneur
coupé du réseau, premier démarrage hors ligne, finalisation au retour du réseau, polkit Wi-Fi, menu Wi-Fi ; voir
`docs/installation-hors-ligne.md`) et `essai-iso-qemu.sh` (démarrage d'une ISO dans QEMU, captures d'écran).

Non essayé ici, à faire sur un vrai PC : démarrage de la clé et installation complète (dont la disposition `lvm`
chiffrée), déverrouillage par Tang pendant un vrai démarrage (DHCP, DNS et HTTPS dans l'initramfs dracut), option TPM, ouverture réelle du
volume (pas de device-mapper en conteneur), bureau GNOME sous Wayland, écran de connexion GDM, capture DRM de
RustDesk, agent RustDesk relié au serveur, avant-poste LDAP réel d'authentik.

## Mise à jour automatique signée

Pour pousser à distance fonds d'écran, raccourcis, règles dconf, applications et réglages SSSD : chaque poste a un
timer `fullclear-ansible-pull` (5 minutes après le démarrage, après le réseau, puis toutes les 4 heures avec un
décalage au hasard de 20 minutes). Le script `/usr/local/sbin/fullclear-ansible-pull` :

1. saute le passage sur batterie à 30 % ou moins (sur secteur, ou sans batterie, il passe toujours) ;
2. ne tourne jamais deux fois en même temps (verrou `/run/fullclear/ansible-pull.lock`), ni pendant une
   installation (verrou `/run/fullclear/installation.lock`, pris aussi par `installer-poste.sh` et par `site.yml`
   pendant tout le rôle, rendu même en cas d'échec ; lancement coupé net : `sudo systemctl stop fullclear-role` sur le
   poste, sinon le verrou tombe seul après 2 heures), ni tant que le
   premier démarrage n'est pas terminé (`/etc/fullclear/premier-demarrage`) ; avec moins de 1 Go libre sur `/` ou
   `/var`, le passage est sauté (état `disque-plein`) ;
3. télécharge la branche suivie du dépôt (`main` par défaut, `base_pull_branche`) dans `/var/lib/fullclear/depot` ;
4. **vérifie la signature du commit** avec `git verify-commit` et la liste `cles/signataires-autorises`
   (installée en `/etc/fullclear/signataires-autorises`) : commit non signé, mal signé ou signé par une autre clé
   = **refus, rien n'est appliqué** ;
   Le message (signé) du commit de tête doit contenir la ligne **`Branche: main`** (la branche suivie) : un commit
   signé pour une autre branche, poussé de force sur `main`, est refusé ;
5. refuse aussi un retour en arrière : le nouveau commit doit descendre du dernier commit appliqué. Le point de
   départ est le commit installé, posé par `installer-poste.sh` (identifiant de commit de l'archive GitHub) ou par
   `site.yml` lancé depuis un clone du dépôt ; un poste neuf n'accepte donc pas un commit signé plus ancien. Si ce
   commit est inconnu (archive sans identifiant de commit, comme une archive refaite à la main, ou `site.yml` lancé
   hors d'un clone git), `installer-poste.sh` l'écrit en **ATTENTION** : le poste accepte alors n'importe quel commit
   signé jusqu'à son premier passage réussi ;
6. applique `ansible/poste-pull.yml`, **sans aucun secret** : bureau, fonds, raccourcis, dconf, Chrome, ArtCraft
   (toujours aux versions épinglées), mises à jour, configuration SSSD (le mot de passe de liaison déjà en place
   n'est ni lu ni réécrit). Le chiffrement, le compte fcadmin et les réglages RustDesk restent le travail
   d'`installer-poste.sh`. Les choix faits à l'installation (bureau, annuaire, ArtCraft, Chrome) sont notés dans
   `/etc/fullclear/poste.yml`.

Journal : `journalctl -u fullclear-ansible-pull`. État du dernier passage (date, sha, résultat `ok`, `refus`,
`echec`, `saute` ou `disque-plein`, détail) : `/var/lib/fullclear/dernier-passage`, affiché par `verifier-poste.sh`. Passage à la
main : `sudo systemctl start fullclear-ansible-pull`.

**Poste jamais lié à l'annuaire** : tant que le premier démarrage n'est pas terminé (liaison faite), le poste ne
reçoit **aucune** mise à jour signée (le passage est sauté, état `saute`). Les correctifs de sécurité d'Ubuntu
(unattended-upgrades) continuent, eux. Faire le premier démarrage avec le réseau dès que possible.

**SSH** : réservé au groupe `sudo` (`AllowGroups sudo`, `/etc/ssh/sshd_config.d/00-fullclear.conf`) : `fcadmin` et
`install` seulement, jamais un employé de l'annuaire. Le fichier commence par `00-` parce que `sshd` garde la première
valeur lue : il passe avant `50-cloud-init.conf`. Les anciens noms (`90-fullclear.conf`,
`50-fullclear-cle-seulement.conf`) sont retirés à la mise à jour.

- Poste installé par la clé Full Clear : par clé SSH seulement, mot de passe refusé.
- Poste préparé **sans** la clé (comme le ThinkPad) : le rôle ne touche pas au mot de passe SSH, pour ne pas couper le
  seul accès. Pour le refuser : vérifier d'abord, depuis un autre PC, que `ssh -o PasswordAuthentication=no <compte>@<poste>`
  ouvre bien une session, puis, sur le poste,
  `echo "PasswordAuthentication no" | sudo tee -a /etc/ssh/sshd_config.d/00-fullclear.conf` et
  `sudo systemctl reload ssh`. Le rôle garde ce choix.

**Branche d'essai** (pour plus tard) : `base_pull_branche` existe, mais faire suivre une branche `essai` à 1 ou 2 postes
n'est pas encore simple. Un poste refuse tout commit qui ne descend pas du dernier commit appliqué : en revenant sur
`main`, il refuserait `main` tant que `essai` n'y est pas fusionné. À faire avec une règle claire (essai toujours
fusionné dans `main`, ou point de départ remis à zéro au changement de branche).

Pourquoi pas `ansible-pull --verify-commit` tel quel : il se fie à tout le trousseau GnuPG de root et ne sait pas
lire les signatures SSH ; le script fait la même chose (récupérer, vérifier, appliquer en local) avec une liste de
clés dédiée et le refus des retours en arrière.

**Signer une publication** (clé SSH ed25519 dédiée ; la clé privée ne quitte pas la machine de la personne qui publie
et **doit être protégée par une phrase de passe** : cette clé vaut root sur tous les postes) :

```bash
ssh-keygen -t ed25519 -C "publication-postes" -f ~/.ssh/fullclear-postes-publication
git config gpg.format ssh
git config user.signingkey ~/.ssh/fullclear-postes-publication.pub
git commit -S -m "..." -m "Branche: main"     # ou git config commit.gpgsign true ; la ligne Branche est obligatoire
```

Ajouter la clé publique à `cles/signataires-autorises`, une ligne :
`publication-postes namespaces="git" ssh-ed25519 AAAA...`. Tant que ce fichier ne contient aucune clé, les postes
refusent tout passage automatique. Le premier ajout de clé arrive sur les postes par `installer-poste.sh` (ou
`site.yml`) ; ensuite, changer la liste demande un commit signé par une clé déjà autorisée.
`base_pull: false` retire le timer.

**Attention à la ligne `Branche: main`** : `git cherry-pick`, `git commit --amend` et `git rebase` recopient le
message du commit, donc cette ligne. Un commit signé préparé sur une autre branche (essai, brouillon) ne doit
**jamais** la porter : sinon, poussé de force sur `main`, il serait accepté. N'ajouter la ligne qu'au moment de
publier sur `main`. **Protéger `main` sur GitHub** contre le push forcé et la suppression (règle de branche
« Block force pushes » et « Restrict deletions ») : c'est la barrière qui reste si quelqu'un obtient l'accès au compte
qui publie sans la clé de signature.

## Habillage Full Clear

Fond sombre Full Clear (bleu nuit presque noir, logo FC à droite, « FULL CLEAR » et trait rouge), fidèle à la
référence du set graphique : voir `images/LISEZMOI.md` et l'aperçu `docs/apercu-fond-ecran.png`. Installé sous
`/usr/share/fullclear/images/fond-ecran.png`, au format de l'écran : `base_fond_ecran_format: auto` (par défaut)
choisit 16:9, 16:10 ou 3:2 d'après la résolution native lue dans `/sys/class/drm` (écran intégré d'abord, 16:9 si
inconnue) ; `16x9`, `16x10` ou `3x2` pour forcer.

| Où | Comment | Verrouillé |
|---|---|---|
| bureau GNOME (Ubuntu) | dconf `org/gnome/desktop/background` (`picture-uri`, `picture-uri-dark`) | oui |
| écran verrouillé GNOME | dconf `org/gnome/desktop/screensaver/picture-uri` | oui |
| écran de connexion GDM | dconf de GDM `com/ubuntu/login-screen` (réglage d'Ubuntu, 24.04 et 26.04) | oui |
| bureau XFCE (Xubuntu) | xfdesktop (`xfce4-desktop.xml`), remis à chaque ouverture de session | remis à chaque session |
| écran de connexion LightDM | `lightdm-gtk-greeter` : `background`, thème `Yaru-blue-dark` | fichier système |
| thème sombre | GNOME : `color-scheme='prefer-dark'`, `Yaru-dark` ; XFCE : `Yaru-blue-dark`, réglage par défaut du système | non (par défaut, l'employé peut changer) |

**Nom du PC** (`base_nom_poste_auto`, vrai par défaut) : `fc-<8 derniers caractères du numéro de série>` en
minuscules (`base_nom_poste_schema: "fc-{serie}"`, numéro lu dans `/sys/class/dmi/id/product_serial`), ou
`fc-<6 caractères du machine-id>` si le numéro manque ou est générique (« To be filled by O.E.M. », que des zéros...).
Fixé une seule fois dans `/etc/fullclear/nom-poste`, puis remis à chaque passage s'il a changé ; un PC déjà nommé
autrement que par défaut garde son nom. Pour renommer un PC : écrire le nouveau nom dans `/etc/fullclear/nom-poste`
(administrateur) et relancer. Un employé ne peut pas le changer (hostnamed demande un administrateur).

**Nom du PC sur le fond** (`base_fond_nom_poste`, vrai par défaut) : petit texte gris `#8B93A5` en bas à droite
(Montserrat, sinon DejaVu Sans), écrit sur le poste par ImageMagick à partir du PNG officiel ; donc aussi sur
l'écran verrouillé et les écrans de connexion. Refait seulement si le nom, le format, le PNG ou la police changent
(`/usr/share/fullclear/images/fond-ecran.empreinte`).

**Écran de démarrage** (Plymouth) : thème `fullclear` (logo Full Clear centré sur fond `#030407`, sans texte ; base
« two-step » du spinner d'Ubuntu, qui garde la demande de la clé de secours si Tang ne répond pas). Interrupteur
`base_plymouth_fullclear`, **true par défaut depuis le 21/12/2026** (accord de Joska ; le chiffrement étant coupé,
l'initramfs ne porte plus Clevis) ; l'initramfs est refait au premier passage (false rend le thème d'Ubuntu). Le
blocage vu sur le Surface (« plymouth-quit-wait … no limit ») venait de l'ordre du service du premier démarrage, pas
du thème : corrigé, voir `docs/installation-hors-ligne.md`, « Dépannage ». Vérifié sur un vrai noyau
26.04 en conteneur (`tests/essai-plymouth.sh`) : thème, logo, Clevis, certificats et pilotes USB-Ethernet dans
l'initramfs. Aperçu : `docs/apercu-demarrage.png`.

## Logiciels

**Google Chrome** (paquet `google-chrome-stable`) est installé sur tous les postes, GNOME et XFCE, depuis le dépôt
officiel de Google (pas de snap). La clé de Google est téléchargée et son empreinte principale vérifiée
(`EB4C1BFD4F042F6DDDCCEC917721F63BD38B4796`, `base_chrome_cle_empreinte`). La clé et la source sont écrites aux
mêmes endroits et avec le même contenu que ceux du paquet Chrome lui-même (`/usr/share/keyrings/google-chrome.gpg`,
`/etc/apt/sources.list.d/google-chrome.sources`) : pas de dépôt en double, et chaque mise à jour de Chrome rafraîchit
la clé (Google ajoute une sous-clé de signature chaque année). Les mises à jour automatiques autorisent l'origine
`Google LLC:stable` en plus des correctifs de sécurité d'Ubuntu. `base_chrome: false` pour ne pas l'installer.

**Applications ArtCraft** : toute la suite stable de `storytold`, 18 applications (libres, MIT ou Apache-2.0), sur
GNOME et XFCE : AniCraft, CADCraft, Craft Anything, DeckCraft, DesignCraft, EffectCraft, FigCraft, FilmCraft,
FontCraft, GridCraft, LightCraft, MaterialCraft, PdfCraft, PhotoCraft, SoundCraft, TextureCraft, VectorCraft, WordCraft.
Laissés de côté : LoopCraft et StencilCraft (seulement des versions nightly, aucune version stable au 19 décembre
2026), ArtCraft Launcher (il installerait des applications sans passer par nos épinglages) et l'IDE ArtCraft (création
d'images et de vidéos par des services d'IA en ligne, à décider avec Joska). Elles viennent du compte GitHub `storytold`, qui **n'est pas à Full Clear** : un `.deb` s'installe
en root, donc on ne fait confiance qu'à ce qui est écrit dans ce dépôt. Chaque application est **épinglée** dans
`ansible/roles/base/defaults/main.yml` (`base_artcraft_applications`) à une version et au SHA256 de son `.deb`
x86_64 (empreintes calculées sur les `.deb` téléchargés le 18 décembre 2026 pour les quatre premières, le 19 pour
les quatorze autres, et identiques à celles affichées par GitHub). `/usr/local/sbin/fullclear-logiciels` télécharge le `.deb` de cette
version précise (`<dépôt>/releases/download/v<ver>/<app>-<ver>-linux-x86_64.deb`, jamais `releases/latest`, jamais
le `SHA256SUMS.txt` de l'éditeur), **refuse** si l'empreinte diffère de celle du dépôt, et l'installe par apt.
Il n'y a **aucune mise à jour automatique** : Ansible le lance à l'installation, puis à chaque `ansible-pull` ou
`installer-poste.sh`. Pour mettre à jour : télécharger le nouveau `.deb`, vérifier son empreinte
(`sha256sum`, à comparer au `SHA256SUMS.txt` de la release), relire les changements de l'éditeur, puis un commit
relu qui change `version` et `sha256`. Tout va dans `/var/log/fullclear-logiciels.log` ; un échec (réseau,
empreinte, apt) est noté, ne change rien et n'arrête ni les autres applications ni le poste.
`base_logiciels_artcraft: false` (ou `--sans-artcraft` de l'installateur) retire les paquets et le script.
Environ 2 Go à télécharger la première fois.

**Raccourci « Assistant IA Full Clear »** vers `https://chat.fullclear.be`, comme Odoo et Google Drive : menu,
favoris GNOME, bureau XFCE, icône générique Full Clear (bulle de dialogue).

**Raccourcis web Google** : Gmail, Google Agenda, Google Meet (visioconférence), Google Docs, Google Sheets et Google
Maps, en plus de Google Drive. Même méthode que Odoo et Drive (`raccourcis/`, `xdg-open` de l'adresse, donc Chrome),
chacun avec son icône générique Full Clear (`images/icone-*.png`, pas les logos de Google). Au menu et sur le bureau
XFCE ; dans les favoris GNOME : Chrome, Odoo, Drive, Gmail, Agenda, Assistant IA, Fichiers, Writer. Rien à installer
pour Gmail et Meet.

**Chrome seul** (`base_navigateur_chrome_seul`, vrai par défaut, seulement si Chrome est installé) : Firefox est
retiré (snap et paquet deb, dont le paquet de transition d'Ubuntu) et bloqué par apt
(`/etc/apt/preferences.d/fullclear-sans-firefox`, priorité -1 : ni mise à jour ni dépendance ne le ramènent). Chrome
devient le navigateur par défaut (http, https, html) : `/etc/xdg/mimeapps.list`, la même chose dans
`/etc/xdg/xdg-fullclear` pour XFCE (lu avant les réglages de Xubuntu), `helpers.rc` de XFCE, et les alternatives
`x-www-browser` et `gnome-www-browser`. Couper l'interrupteur lève le blocage sans réinstaller Firefox.
**Attention, pour les employés** : retirer Firefox efface aussi ses profils (le snap est retiré avec `--purge`, et
`snap remove` efface les dossiers `~/snap/firefox` : favoris, historique, mots de passe enregistrés). Sur un poste
déjà utilisé, faire exporter les favoris et les mots de passe vers Chrome avant le passage du rôle.

**ArtCraft par défaut** (`base_artcraft_par_defaut`, vrai par défaut, GNOME et XFCE ; demande de Joska du
22/12/2026) : chaque format qu'une application ArtCraft installée déclare **vraiment** dans son `.desktop` s'ouvre avec
elle (`logiciels/types-artcraft.py` lit ces déclarations sur le poste). Sur la version épinglée :

| Application | Formats ouverts par défaut |
|---|---|
| WordCraft | docx, doc, odt, rtf, modèles Word, markdown, tex |
| GridCraft | ods, csv, tsv (xlsx, xlsm, xlsb seulement si `base_artcraft_tableurs: true`) |
| DeckCraft | pptx, ppt, modèles et diaporamas PowerPoint |
| PdfCraft | pdf |
| PhotoCraft, LightCraft, VectorCraft, CADCraft, FilmCraft, SoundCraft... | images, RAW, svg, dxf et dwg, vidéos, sons, polices, 3D |

**Tableurs Excel à LibreOffice** (`base_artcraft_tableurs: false` par défaut) : xlsx, xlsm et xlsb s'ouvrent avec
LibreOffice Calc et non GridCraft, qui abandonne à l'enregistrement les extensions Excel qu'il ne connaît pas ;
GridCraft reste installé et proposé dans « Ouvrir avec » (il garde ods, csv et tsv). `true` : GridCraft par défaut.

Un format déclaré par plusieurs applications va à la première de `base_artcraft_ordre` (PdfCraft avant VectorCraft
pour les PDF, PhotoCraft avant LightCraft pour les photos). Les pages web restent à Chrome (WordCraft déclare aussi
html). **LibreOffice reste installé** : il ouvre ce qu'ArtCraft ne déclare pas (xls, odp...) et reste proposé dans
« Ouvrir avec » pour tous les formats bureautiques. `base_artcraft_par_defaut: false` : retour aux défauts d'avant
(LibreOffice pour la bureautique, PdfCraft pour les PDF) et Writer dans les favoris. Les défauts sont écrits dans
`/etc/xdg/mimeapps.list` (et `/etc/xdg/xdg-fullclear` pour XFCE) ; chacun peut choisir autrement pour lui-même.

**Favoris GNOME** (dock, verrouillés) : Chrome, Odoo, Google Drive, Gmail, Agenda, Assistant IA, Fichiers, puis
WordCraft, GridCraft, DeckCraft et PdfCraft (Writer si `base_artcraft_par_defaut` est coupé), puis Claude.

**Ce qu'a montré l'essai réel** (WordCraft 0.21.0, GridCraft 0.20.0, DeckCraft 0.20.0 ; un devis docx avec
en-tête, liste, tableau et accents, un planning xlsx avec formules, mise en forme et graphique, un pptx de trois
diapositives avec tableau) : les trois s'ouvrent dans l'application, par `xdg-open` comme par un double-clic,
avec un rendu fidèle ; les formules sont recalculées juste (contrôle de GridCraft : 8 formules sur 8, aller-retour
identique) ; un enregistrement par l'application garde texte, en-tête, pied de page, tableau et graphique. Limites
vues, à dire aux équipes, car ce sont des documents de travail :
- au démarrage, une application ArtCraft peut proposer sa mise à jour : **la refuser** ; les versions sont épinglées
  et mises à jour par le dépôt Full Clear (commit relu), jamais depuis l'application ;
- ce sont des versions 0.x, toutes récentes ; garder LibreOffice sous la main (« Ouvrir avec ») pour un document
  important ou abîmé ;
- GridCraft prévient qu'il **abandonne à l'enregistrement les extensions Excel qu'il ne connaît pas** (vu sur un
  fichier repassé par LibreOffice) : un classeur d'un client avec des fonctions avancées peut perdre des choses
  s'il est enregistré par GridCraft ;
- le `.xls` (ancien Excel) et l'`.odp` ne sont pas déclarés : ils restent à LibreOffice ;
- l'interface est en français avec la langue du poste, mais la langue de correction suit celle du document
  (un document marqué « anglais » est souligné partout) ;
- les applications montrent des boutons Discord et « Partager » de l'éditeur ; aucun compte n'est créé par le rôle.

**Lecteur PDF par défaut** (`base_pdf_par_defaut`, vrai par défaut) : PdfCraft (suite ArtCraft) ; s'il n'est pas
installé, le lecteur du bureau (Papers ou Evince sous GNOME, Atril sous XFCE).

**Claude Desktop** (`base_claude_bureau`, vrai par défaut) : l'application officielle d'Anthropic, installée d'office
depuis son dépôt officiel `https://downloads.claude.ai/claude-desktop/apt/stable` (suite `stable`, composant `main`).
Même méthode que Chrome : clé refusée si son empreinte n'est pas `31DDDE24DDFAB679F42D7BD2BAA929FF1A7ECACE`,
`Signed-By` limité à ce dépôt, et épinglage apt (`/etc/apt/preferences.d/fullclear-claude-desktop`) : de ce dépôt,
apt ne prend que le paquet `claude-desktop`. Mises à jour automatiques de cette origine (`Origin: Anthropic`).
Installé sans ses recommandations lourdes (qemu-system-x86, ovmf, virtiofsd : machines virtuelles), mais avec le
trousseau (gnome-keyring : la connexion est gardée) et le bac à sable (bubblewrap). Pas de lancement à l'ouverture
de session (le Surface a peu de mémoire). Aucun compte ni clé dans le rôle : chaque personne se connecte avec le
sien. Le paquet n'ajoute pas son propre dépôt (`/etc/default/claude-desktop` : `CLAUDE_DESKTOP_ADD_REPO="false"`,
et notre dépôt est déjà déclaré). Hors ligne : `claude-desktop` et ses dépendances sont dans le pool de l'ISO
(environ 205 Mo de plus, presque tout le paquet lui-même), la clé dans `cles/claude-desktop.asc`. Couper l'interrupteur
désinstalle Claude Desktop et retire dépôt, clé, épinglage et réglages. Réglages d'entreprise
(`/etc/claude-desktop/managed-settings.json`, root 0644, lus par l'application) : seules les extensions signées
s'installent (`isDesktopExtensionSignatureRequired`) et pas de serveur MCP local de développement
(`isLocalDevMcpEnabled: false`) ; à changer dans `base_claude_reglages_entreprise`. Une clé de dépôt (Claude comme
Chrome) est aussi refusée si le fichier contient plus d'une clé principale.

**Panne des dépôts de Chrome, Claude ou Tailscale** (`tasks/depots-tiers.yml`, un seul mécanisme) : elle n'arrête pas la
mise à jour du poste. La source qui ne répond pas est mise en pause (`Enabled: no`) le temps du passage, puis remise, même
si le rôle échoue ; coupure nette : remise au début du passage suivant. Les mises à jour quotidiennes d'Ubuntu reprennent
donc ce dépôt dès qu'il répond. L'état du passage dit quels dépôts n'ont pas répondu, et `verifier-poste.sh` affiche un
échec si un dépôt n'a pas été lu depuis plus de 7 jours. Rien n'est désinstallé ni arrêté, le VPN reste en marche.
**Signature invalide, fichier altéré ou clé d'une autre empreinte** : ce n'est pas une panne. Rien n'est installé depuis ce
dépôt, le reste de la configuration est appliqué, puis le passage finit en échec avec le nom du dépôt et le message d'apt
(`detail=` de `/var/lib/fullclear/dernier-passage`).
Pendant une installation (`installer-poste.sh`, premier démarrage) : tout le reste est posé, écran de connexion et verrou
compris, et un message « ATTENTION : le poste est installé, sauf ce qui vient de... » nomme le site (code 4).
PC installé à la main ou déjà relié à l'annuaire : rien à faire tout de suite, la mise à jour signée réessaie toutes les
4 heures, ou relancer la même commande. PC installé par la clé et jamais relié à l'annuaire : elle ne réessaie **pas** ;
redémarrer le PC avec le réseau et finir le premier démarrage (mot de passe du compte de liaison).
**« Mise à jour ok » ne veut pas dire « installation finie »** : après une installation arrêtée en chemin, RustDesk et la
liaison à l'annuaire peuvent manquer. Relancer l'installateur, puis `tests/verifier-poste.sh` : 0 échec exigé. RustDesk
installé mais pas réglé n'y donne qu'une ligne INFO : la regarder.
**Limite** : tant qu'un dépôt reste refusé, le passage finit en échec et `/var/lib/fullclear/dernier-commit-applique`
n'avance pas, même si la configuration est bien appliquée. La protection contre un retour en arrière compare alors avec le
dernier commit entièrement réussi : un commit signé plus récent que lui, mais plus ancien que celui déjà posé, passerait. Les clés sont relues avant `apt`, une fois par 30 jours, ou tout de
suite si une signature est refusée (nouvelle sous-clé) ; seule compte l'empreinte de la clé principale.
Les dépôts d'Ubuntu ne sont jamais mis en pause : leur panne arrête le passage et se voit.
**Site au goutte-à-goutte** (il envoie un octet de temps en temps, sans jamais se taire) : les délais de silence ne le
voient pas. La question à un dépôt s'arrête donc après 60 s, sa clé après 3 min, la lecture de ses listes par `apt` après
5 min ; le dépôt est écarté comme pour une panne. **Limite** : les gros téléchargements qui suivent n'ont pas encore de durée
maximale (listes relues ensuite par une tâche `apt` du rôle, paquets de Chrome, Claude Desktop et Tailscale, paquet
RustDesk). Un tel site à ce moment-là retient le passage jusqu'à la limite de 2 h du service, et ce qui vient après dans le
rôle n'est pas posé. ArtCraft est mieux tenu : sous 1000 octets par seconde pendant 60 s, l'essai est abandonné, et 30 min
au plus par essai (4 essais par application). SSH, SSSD et le verrou de l'écran sont posés avant ces téléchargements.
Nos propres réglages (verrou, SSH, SSSD, mises à jour, accueil, mise à jour signée, et le navigateur si Chrome est déjà là)
sont posés avant les logiciels tiers : un échec de ceux-ci ne les empêche pas.

**Nouvelle version d'Ubuntu** : jamais cherchée ni proposée aux employés, Full Clear décide du passage. Réglage
`Prompt=never` (`/etc/update-manager/release-upgrades.d/90-fullclear.cfg`) et programme de la session écarté
(`check-new-release-gtk`, par `dpkg-divert`) : il plantait quand les listes de paquets se renouvelaient en même temps,
avec une fenêtre « Ubuntu a rencontré une erreur interne ». Les mises à jour de sécurité ne changent pas. Pour changer
de version sur un poste d'essai : retirer ce fichier de réglage, puis `sudo do-release-upgrade`.

**Bureautique en français** (`base_logiciels_bureautique`, vrai par défaut ; `--sans-bureautique` dans
l'installateur pour les essais) : Ubuntu Desktop 26.04 n'installe plus LibreOffice, alors que les favoris le
montrent. LibreOffice Writer, Calc et Impress en français (aide comprise), dictionnaire, coupure de mots et
synonymes français, polices Carlito et Caladea (documents Microsoft : Calibri et Cambria), paquets de langue.
**Une seule version** : l'ISO Xubuntu contient déjà un LibreOffice plus ancien ; si les versions sont mélangées, tous
ses paquets passent à la plus récente (du pool sans réseau, d'Ubuntu sinon).
**Formats Office par défaut** (`base_libreoffice_formats_office`, vrai par défaut) : un nouveau document s'enregistre en
docx, xlsx ou pptx, sans question sur le format, sans fenêtre de bienvenue ni astuce du jour
(`libreoffice/fullclear.xcd`). Rien n'est verrouillé : chacun peut changer ces choix dans Outils > Options.

**Inventaire** (installé par le rôle, en plus d'Ubuntu Desktop ou Xubuntu : impression, pilotes et codecs de
l'installateur, lecteur PDF du bureau ; Firefox retiré par « Chrome seul ») :

| Logiciel | Source | Mises à jour |
|---|---|---|
| Google Chrome | dépôt officiel Google, clé vérifiée | automatiques (unattended-upgrades) |
| Claude Desktop | dépôt officiel d'Anthropic, clé vérifiée, épinglé au seul paquet | automatiques (unattended-upgrades, origine Anthropic) |
| Suite ArtCraft (18 applications) | `.deb` GitHub épinglés (version et SHA256 dans le dépôt) | par commit relu |
| LibreOffice en français, polices, langue | Ubuntu | automatiques (sécurité) |
| RustDesk (assistance à distance) | `.deb` GitHub épinglé (`base_rustdesk_version`, SHA256) | par commit relu |
| Raccourcis Odoo, Assistant IA, Google Drive, Gmail, Agenda, Meet, Docs, Sheets, Maps | pages web dans Chrome | sans objet |
| Tailscale (VPN, si activé) | dépôt officiel pkgs.tailscale.com, clé vérifiée par son empreinte | automatiques (unattended-upgrades, origine Tailscale) |
| SSSD, Clevis, Plymouth (thème, si activé), ImageMagick et Montserrat (nom sur le fond), Ansible et git (mise à jour signée) | Ubuntu | automatiques (sécurité) |

`logiciel.yml` installe un paquet en plus sur un poste ou un groupe.

## VPN (Tailscale vers le serveur Headscale de Full Clear)

**Actif par défaut** depuis le 22/12/2026 (`base_vpn_actif: true`) : serveur `base_vpn_serveur`
(défaut `https://vpn.fullclear.be`). Tang, LDAPS et le reste du poste marchent sans le VPN.

- Paquet `tailscale` du dépôt signé `pkgs.tailscale.com/stable/ubuntu` (série du poste, `resolute` en 26.04) ; la clé
  est refusée si son empreinte n'est pas `2596A99EAAB33821893C0A79458CA832957F5868` (`base_vpn_cle_empreinte`).
- `tailscaled` activé, relancé toujours (complément `Restart=always`).
- `fullclear-vpn-inscription.service` (root, après `network-online.target`, tant que `/var/lib/fullclear/vpn-inscrit`
  n'existe pas) lance `tailscale up --login-server=<serveur> --hostname=<nom du PC> --advertise-tags=tag:poste
  --accept-dns=false --accept-routes=false --qr --timeout=0`. Il est de type `simple` (pas `oneshot`) pour ne pas
  retarder l'écran de connexion pendant l'attente de l'approbation ; il se relance toutes les minutes s'il échoue.
  Une fois le poste approuvé, il crée `vpn-inscrit` et ne se relance plus.
- L'adresse et le QR d'approbation sont dans le journal : `sudo fullclear-vpn-etat` affiche le nom, le serveur,
  l'état, l'adresse VPN et la dernière adresse d'approbation ; `journalctl -u fullclear-vpn-inscription` le détail.
- `fullclear-vpn-controle.timer` (2 minutes après le démarrage, puis toutes les 10 minutes) refait `tailscale up` avec
  les mêmes options si le poste est inscrit et que l'état n'est pas `Running`.
- Le nom VPN est le nom du système (voir « Nom du PC » : `fc-<8 derniers caractères du numéro de série>`, ou
  `fc-<6 premiers caractères du machine-id>` si le numéro de série manque ou est générique).
- Verrouillage : jamais `--operator` (seul root pilote tailscale), pas d'icône dans la barre, fichiers à root,
  `tailscale0` non géré par NetworkManager, et `verifier-poste.sh` refuse toute règle polkit qui ouvrirait la gestion
  des services ou NetworkManager aux employés.
- **Fenêtre « VPN Full Clear »** (menu, administrateurs du PC seulement) : relié ou coupé, nom du PC, adresse, boutons
  « Couper » et « Remettre » ; PC pas encore approuvé : son adresse d'approbation (n'approuver qu'un PC que l'on a
  devant soi). Chaque action demande le mot de passe d'un administrateur. Le raccourci n'est lisible que par le groupe
  `sudo`. Même chose au Terminal : `sudo fullclear-vpn couper`, `sudo fullclear-vpn remettre`. Un VPN coupé le
  reste jusqu'au prochain démarrage du PC, même pendant une mise à jour signée, puis il revient seul.
- Dépôt Tailscale injoignable pendant l'installation : le reste s'installe, le VPN est repris au passage suivant.
- Aucun secret partagé : chaque poste crée sa propre clé dans `/var/lib/tailscale` à l'inscription.
- Couper l'interrupteur retire les unités, le script et la règle NetworkManager ; le paquet reste (`apt purge
  tailscale` pour l'enlever).

## Dossiers partagés (Nextcloud, par le VPN)

Chaque employé retrouve, sur tous les PC Full Clear : son **Bureau** et ses **Documents** (espace personnel, 10 Go), et
**Commun Full Clear** (`~/Commun Full Clear`, signet dans Fichiers, 50 Go pour tous). Le serveur n'est joignable que par le
VPN.

Interrupteurs : `base_nextcloud` (`false` par défaut) **et** `base_vpn_actif`. L'un sans l'autre : rien n'est posé. Serveur :
`base_nextcloud_serveur`. Les postes n'utilisent pas le DNS du VPN : `fullclear-vpn` trouve lui-même l'adresse (machine
`fc-nextcloud` portant `tag:nextcloud`), la note dans `/etc/hosts` et la suit si elle change (contrôle toutes les 10 min).

**Aucun fichier n'est déplacé** : le client synchronise les vrais dossiers `~/Documents` et `~/Bureau`, là où ils sont.
Chrome, LibreOffice et le Bureau gardent les mêmes chemins. Des fichiers déjà présents sont envoyés. Même nom et contenu
différent sur deux PC : les **deux versions** sont gardées (l'une porte « conflicted copy » dans son nom). Rien n'est
relié avant une connexion réussie ; tout reste local et normal tant que Nextcloud est absent.

- Plus de `base_nextcloud_quota_go` (10 Go) dans Documents et Bureau : ils restent sur ce PC, l'employé est prévenu, et le
  réglage se refait seul à une session suivante, une fois la place faite.
- Raccourcis du Bureau (`*.desktop`) : jamais envoyés ni reçus. Ceux de Full Clear restent propres à chaque PC, sans
  doublon, et un raccourci piégé déposé sur le serveur n'arrive sur aucun PC.
- Un fichier supprimé quelque part (autre PC, collègue dans le commun) disparaît de tous les PC, **sans passer par la
  corbeille des autres PC** (le client 4.0.6 ne sait pas le faire sous Linux). Il se récupère dans la corbeille du serveur,
  page web, « Fichiers supprimés ».
- Plus de 20 fichiers supprimés d'un coup dans un dossier, ou tout le dossier vidé : le client pose la question, d'abord
  sur le PC qui supprime, puis sur chaque autre PC, et n'efface rien avant la réponse. La croix et Échap ne ferment pas la
  fenêtre ; la touche Entrée restaure les fichiers (pour tout le monde si c'est le commun). Session fermée sans réponse :
  rien n'est effacé, la question revient à la session suivante. Jusqu'à 20 fichiers, ou si les suppressions arrivent par
  petits lots, rien n'est demandé.
- Un dossier Full Clear mis en pause par l'employé repart à la session suivante (sinon il resterait en pause sans message).
- Un client déjà réglé à la main sur tout l'espace (par exemple dans `~/Nextcloud`) est laissé tel quel.
- Compte sans accès au commun : Documents et Bureau sont reliés quand même, l'employé est prévenu, et le commun s'ajoute
  tout seul à une session suivante, une fois l'accès donné.
- Retour en arrière (`base_nextcloud: false`) : plus de synchronisation, tous les fichiers restent sur le PC à leur place.
- `base_nextcloud_documents: false` : seulement Commun Full Clear.

**Première session d'un employé.** Dès que le serveur répond, le navigateur s'ouvre seul. Il reste à se connecter avec le
compte Full Clear (si ce n'est pas déjà fait dans le navigateur) et à autoriser l'accès. Adresse et dossier sont déjà
remplis. Ces gestes ne peuvent pas être automatisés : le client doit recevoir un jeton propre à la personne, et le faire
passer par un script le rendrait lisible par d'autres. Un compte local du poste (`install`, `fcadmin`) n'est pas dérangé.

**Sans VPN, sans réseau, poste pas approuvé** : la connexion au PC est normale, aucune fenêtre ni message. Les fichiers déjà
synchronisés restent utilisables ; les changements partent au retour du serveur.

**Place sur le disque** : de vrais fichiers sont copiés sur le PC. Les « fichiers à la demande » existent sous Linux, mais
sous forme de faux fichiers `nom.docx.nextcloud` que les logiciels n'ouvrent pas : non retenus. Le client arrête de
télécharger quand il reste moins de `base_nextcloud_libre_go` (5 Go). Un nouveau dossier de plus de
`base_nextcloud_gros_dossier_mo` (500 Mo) n'est pris que si l'employé le coche dans le client.

**PC partagé** : dossiers en 0700, un employé ne lit jamais ceux d'un autre (le commun est copié une fois par employé). Un
administrateur du poste, lui, peut tout lire. **Départ d'un employé** : ses copies restent dans `/home/<nom>` et le disque
n'est pas chiffré. Désactiver son compte Nextcloud coupe l'accès, mais n'efface pas ces copies. « Effacer l'appareil »,
dans Nextcloud, ne les efface que si sa session s'ouvre encore avec le réseau. Le geste sûr reste sur place, en
administrateur : supprimer son dossier, après avoir vérifié que tout est bien sur le serveur.

**Commun de 50 Go et petits disques** : chaque employé du PC a sa propre copie du commun. Sur un Surface de 64 Go, elle
s'arrête quand il reste 5 Go libres. Garder les gros dossiers à part et ne cocher que l'utile.

**Trousseau** : le jeton est dans le trousseau GNOME, chiffré avec le mot de passe de session, jamais en clair. Il s'ouvre
tout seul, hors ligne aussi. **Si le mot de passe Full Clear change**, le trousseau garde l'ancien : une fenêtre demande de
le déverrouiller à chaque session. Deux solutions : l'application « Mots de passe et clés » (Seahorse), changer le mot de
passe du trousseau « Connexion » ; ou, ancien mot de passe oublié, supprimer
`~/.local/share/keyrings/login.keyring` puis rouvrir la session (il faudra relier Nextcloud une fois, et les mots de
passe gardés dans ce trousseau sont perdus).

**XFCE** : signets et icône dans la barre ; Thunar n'a pas les pastilles d'état (il n'existe pas de module).

**Activer sur un PC déjà installé, sans le réinstaller.** La mise à jour signée apporte le code, mais elle ne peut pas
activer le VPN d'un poste installé sans lui : `/etc/fullclear/poste.yml` garde les choix de l'installation. Une fois sur
place, avec le réseau :

```bash
sudo fullclear-activer vpn nextcloud   # note le choix et lance la mise à jour signée
sudo fullclear-vpn-etat                # adresse d'approbation, à ouvrir pour approuver le PC
```

Cela suppose que la version publiée contient cette commande : elle arrive avec la première mise à jour signée. Sur les
postes où le VPN est déjà actif, `base_nextcloud: true` dans le dépôt suffit, sans rien faire sur place.

## Annuaire : authentik (par défaut) ou LLDAP

Les valeurs sont dans `base_annuaires` (`ansible/roles/base/defaults/main.yml`) ; `base_annuaire` choisit la variante,
`base_ldap_surcharges` change une valeur, `base_ldap_ca_fichier` (ou `--ca` de `installer-poste.sh`) installe une autorité
de certification interne.

| | authentik (défaut) | LLDAP (option, `--annuaire lldap`) |
|---|---|---|
| adresse | `ldaps://postes.fullclear.be:636` | `ldaps://postes.fullclear.be:636` |
| base | `dc=ldap,dc=goauthentik,dc=io` | `dc=fullclear,dc=be` (`ou=people`, `ou=groups`) |
| liaison | `cn=liaison-postes,ou=users,...` | `uid=liaison-postes,ou=people,...`, membre de `lldap_strict_readonly` |
| classes | `user`, `group`, `member` | `posixAccount`, `groupOfUniqueNames`, `uniqueMember` |
| accès | `memberOf` employes ou administrateurs | idem |

LLDAP : les attributs Unix ne sont pas créés d'office. Créer les attributs utilisateur `uidNumber` et `gidNumber`
(entiers) et `unixShell` (texte), puis les remplir pour chaque employé ; seuls les comptes qui ont un `uidNumber` sont vus
par les postes ([guide SSSD de LLDAP](https://github.com/lldap/lldap/blob/main/example_configs/pam/README.md)).
Essayé ici avec la **vraie image LLDAP v0.6.4** en LDAPS avec une autorité interne : LLDAP renvoie bien
`posixAccount` et `memberOf` ; connexion, dossier personnel, groupes, refus et hors ligne passent.

### Contrôle de la connexion et diagnostic

Après la configuration de SSSD, le rôle teste l'annuaire avec la même bibliothèque que SSSD (`ldapsearch` de portée « base » sur la base de l'annuaire, libldap ; pas `ldapwhoami`, que l'outpost LDAP d'authentik refuse par « Protocol error (2) ») :
TLS avec le certificat servi, puis la liaison avec le compte de liaison (mot de passe passé par l'entrée standard,
jamais affiché : `no_log`). En cas d'échec, il s'arrête avec un message clair au lieu de laisser SSSD « Offline » :
- **Certificat de l'annuaire NON RECONNU**, avec l'empreinte du certificat servi et celle du certificat installé ;
- **Liaison REFUSÉE** : mot de passe ou compte de liaison incorrect (le certificat, lui, est reconnu).
Le contrôle est sauté si l'annuaire ne répond pas (`base_sssd_controle_connexion: false` pour le couper).

`--ca` (ou `base_ldap_ca_fichier`) accepte un certificat **PEM ou DER**, avec un ou plusieurs certificats ; seuls les
certificats sont gardés, et l'empreinte installée est affichée. Un fichier qui contient une **clé privée est refusé**
(rien n'est installé). Essayé : un certificat auto-signé est accepté par SSSD avec ou sans `CA:TRUE`.

Sur un poste déjà installé qui reste « Offline » : `sudo bash outils/diagnostic-annuaire.sh` (ou depuis l'archive).
Il montre l'autorité installée (format, empreinte, présence dans le magasin), le certificat servi avec et sans SNI,
le test TLS de libldap, la liaison (mot de passe demandé, non affiché) et le nombre de comptes visibles, puis les
causes relevées dans `sssd_fullclear.log`. Clé de lecture du journal : « Input/output error » sans « Bind result »
= certificat ; « Bind result: Invalid credentials(49) » = mot de passe de liaison.

## Xubuntu (XFCE et LightDM)

Le rôle choisit le bureau : **XFCE** si `xubuntu-desktop` ou `xfce4-session` est installé, ou si
`/usr/share/xsessions/xfce.desktop` existe ; sinon **GNOME**. `base_bureau: gnome|xfce` (ou `--bureau`) le force.
Le bureau retenu est affiché par Ansible et dans le bilan de `installer-poste.sh`.

| | GNOME (Ubuntu) | XFCE (Xubuntu) |
|---|---|---|
| écran de connexion | GDM (dconf) : liste masquée, logo, bannière | LightDM : `greeter-hide-users=true`, `greeter-show-manual-login=true`, `allow-guest=false` (`/etc/lightdm/lightdm.conf.d/50-fullclear.conf`) ; fond Full Clear dans lightdm-gtk-greeter |
| fond d'écran | imposé et verrouillé (dconf) | valeur système Full Clear, **remise à chaque ouverture de session** |
| raccourcis Odoo et Drive | menu et favoris | menu, et posés sur le bureau de chaque employé à l'ouverture de session (marqués sûrs) |
| Terminal | réservé au groupe sudo (Ptyxis, gnome-terminal) | réservé au groupe sudo (xfce4-terminal) |
| RustDesk | capture DRM (Wayland) | capture X11 classique, pas de capture DRM |

**Nom de connexion** : avec authentik, l'employé tape son **adresse mail** `prenom.nom@fullclear.be` (attribut `mail`,
majuscules indifférentes) ; son dossier est `/home/<nom d'utilisateur authentik (cn)>`, sans « @ ». Garde-fous
dans SSSD : seuls les comptes dont l'adresse finit par `@fullclear.be` sont vus (recherche et `re_expression`), jamais
un compte dont le `cn` ferait un dossier dangereux (vide, `.`, `..`, avec `/`) ni dont le `cn` ou le nom est celui
d'un compte système (`root`, `fcadmin`, `sudo`, `adm`… : `base_sssd_noms_reserves`) ou d'un compte local du poste
(lu dans `/etc/passwd` à chaque passage). Seuls les groupes `employes` et `administrateurs` sont lus dans l'annuaire (liste blanche
`base_ldap_groupes_autorises`) : un groupe `sudo`, `admin` ou `adm` créé dans authentik n'existe pas pour le poste. La
règle `%admin ALL=(ALL) ALL` d'Ubuntu est en plus neutralisée dans `/etc/sudoers` (vérifié par `visudo`). **Côté authentik** (réglage de l'équipe serveur, verrouillé dans son
blueprint) : l'utilisateur ne peut changer **ni son adresse mail ni son nom d'utilisateur**, et chaque adresse est
**unique** ; la synchro Google refuse déjà un identifiant égal à un compte système d'Ubuntu. authentik donne à
chaque compte un `gidNumber` égal à son `uidNumber` sans groupe correspondant : SSSD crée ce groupe personnel
(`auto_private_groups`). Un poste déjà configuré avec l'ancien nom de connexion (`cn`, comme le premier ThinkPad) est
repris au passage suivant d'Ansible : même uid, même dossier, le cache SSSD est vidé une fois (une connexion en ligne
est alors nécessaire avant de pouvoir se connecter hors ligne). Avec LLDAP, c'est l'attribut `uid`.

**Saisie manuelle de l'identifiant** : c'est le point vital. Sans elle, LightDM ne montre que les comptes locaux et
les comptes de l'annuaire ne peuvent pas se connecter. Le rôle vérifie avec `lightdm --show-config` que les trois
réglages sont bien lus, et échoue sinon. `pam_mkhomedir` s'applique aussi sous LightDM (`/etc/pam.d/lightdm` inclut
`common-session`).

Comment le fond est imposé sous XFCE : `/etc/X11/Xsession.d/61fullclear-xdg` met `/etc/xdg/xdg-fullclear` en tête de
`XDG_CONFIG_DIRS` (avant les réglages de Xubuntu) ; ce dossier contient le fond par défaut (`xfce4-desktop.xml`,
écrans `monitor0` à `monitor3`, que xfdesktop recopie vers le vrai nom de l'écran). À chaque ouverture de session,
`/usr/local/bin/fullclear-session-xfce` (lancé par `/etc/xdg/autostart`, seulement sous XFCE) efface les réglages
personnels du fond et pose les raccourcis sur le bureau.

Pourquoi pas un vrai verrou : l'attribut `locked` de xfconf ne prend pas effet (essayé avec xfconf 4.18.1 :
`IsPropertyLocked` reste faux, l'employé peut écrire), et XFCE 4.18 ne lit plus les clés kiosque de xfdesktop et du
panneau (vérifié dans les binaires : seul xfce4-session lit encore `SaveSession` et `Shutdown`). Un employé peut donc
changer son fond pendant sa session ; il revient au fond Full Clear à la connexion suivante. Le kiosque garde
seulement `SaveSession` pour le groupe sudo.

Essayé en conteneur Xubuntu 24.04 (XFCE 4.18, LightDM, lightdm-gtk-greeter, xubuntu-default-settings) : détection,
deux passages (le second sans changement), configuration LightDM lue, PAM, ordre de `XDG_CONFIG_DIRS`, fond remis
après un changement personnel (xfconf réel), raccourcis posés pour un employé, Terminal refusé, SSSD et connexions.

Essayé aussi sur le système de l'ISO officielle Xubuntu 26.04.1 (XFCE 4.20), écran virtuel (`tests/essai-xubuntu-iso.sh`) :
connexion au clavier dans LightDM, par l'annuaire puis hors ligne ; trousseau ouvert seul ; fenêtre « VPN Full Clear » et mot
de passe administrateur (agent `mate-polkit`) ; Nextcloud dans la barre ; RustDesk (image, souris, clavier, écran de
connexion). `tests/essai-disque-xubuntu.sh` : l'installateur de cette ISO, en simulation, prend bien tout un disque de 64 Go.
Non essayé : le matériel du Surface (écran, Wi-Fi, mémoire), le vrai serveur VPN, authentik, le serveur RustDesk.

## Chiffrement du disque

**Coupé depuis la décision de Joska du 20/12/2026** (écrite, après avertissement sur le risque) : plus de LUKS, de
phrase temporaire, de clé de secours ni de Tang sur les nouveaux postes ; rien à taper au démarrage, seule la connexion
au compte protège le poste. Conséquence : un disque sorti d'un PC volé se lit sans mot de passe (documents locaux,
cache des identifiants SSSD, réglages). Le code reste, derrière l'interrupteur `base_chiffrement_disque` (false par
défaut), pour les postes déjà chiffrés par une ancienne clé USB (`installer-poste.sh --chiffrement` le met à true) ;
ses essais tournent toujours (`essai-chiffrement.sh`, `essai-premier-demarrage-chiffre.sh`). La suite de cette
section décrit ce chemin.

Ce qu'un PC volé livre aussi, sans chiffrement : le mot de passe du compte de liaison de l'annuaire (en clair dans
`/etc/sssd/conf.d/90-liaison.conf`), le mot de passe permanent RustDesk, les mots de passe Wi-Fi enregistrés et le
cache SSSD des employés (30 jours). Conseils :
- compte de liaison en lecture seule et limité aux comptes des postes ; le changer à chaque PC perdu ou volé (puis
  relancer `installer-poste.sh` sur les autres postes) ; changer aussi le mot de passe RustDesk ;
- mot de passe UEFI sur chaque poste, démarrage sur USB verrouillé, Secure Boot actif.

Décision de la direction : **tout sur le VPS, Tang compris**. Le disque est chiffré par LUKS (posé par l'installateur) et
déverrouillé au démarrage par le serveur Tang du VPS, en HTTPS. Une clé de secours du coffre ouvre le disque si Tang
est injoignable.

Fonctionnement : l'installateur chiffre avec la phrase temporaire publique ; au premier démarrage
(`installer-poste.sh --chiffrement`), ou par Ansible avec le coffre, le rôle ajoute la clé de secours, lie
le volume à Tang (empreinte `thp` vérifiée), met dans l'initramfs dracut le réseau filaire (`rd.neednet=1 ip=dhcp`),
le DNS (`systemd-resolved`) et les autorités de certification (`/etc/ssl/certs/ca-certificates.crt`), puis supprime
la phrase temporaire.

HTTPS : la broche Tang de Clevis appelle `curl -sfg`, qui accepte une url `https://` et vérifie le certificat, mais
**ne suit pas les redirections** : l'url doit être exacte. Le crochet `clevis` de l'initramfs copie `curl` mais pas le
magasin de certificats : sans lui, la connexion échoue au démarrage (doc de Clevis, `clevis-encrypt-tang`,
[ticket 175](https://github.com/latchset/clevis/issues/175)). Le rôle l'ajoute donc dans la configuration de dracut
(`/etc/dracut.conf.d/90-fullclear-clevis.conf` : `install_items+=" /etc/ssl/certs/ca-certificates.crt "`, plus le module
`systemd-resolved` pour le DNS). Vérifié sur 26.04 en conteneur avec `lsinitrd` : l'initramfs contient
`clevis-decrypt-tang`, `curl`, `ca-certificates.crt`, `systemd-resolved`, `systemd-networkd` et `rd.neednet=1 ip=dhcp`.
Le paquet `systemd-cryptsetup` est nécessaire, sinon dracut n'inclut pas Clevis : le rôle l'installe.
Repli si HTTPS ou le DNS posent problème au démarrage sur un vrai PC : `http://postes.fullclear.be:7500`
(Tang n'a pas besoin de TLS : son échange ne transporte pas la clé, et `thp` fixe la clé du serveur).

**Limite assumée : Tang est joignable depuis tout Internet.** Un PC volé et démarré sur Internet se déverrouille,
tant que les clés Tang n'ont pas été changées (voir « PC volé » ci-dessous). Le disque reste protégé contre une copie
faite après la rotation, et le PC ne s'ouvre pas sans réseau filaire.

**Ethernet obligatoire au démarrage.** dracut monte le réseau filaire, pas le Wi-Fi (pas de `wpa_supplicant` par défaut,
voir [Fedora](https://discussion.fedoraproject.org/t/using-tang-clevis-via-wifi-connection-wifi-via-initrd/156439)).
Un poste en Wi-Fi seulement demandera la clé de secours à chaque démarrage (aussi après une installation sans réseau :
voir `docs/installation-hors-ligne.md`).

### Option TPM + Tang (désactivée, au choix de la direction)

`base_clevis_tpm2: true` et `base_clevis_seuil: 2`, avec un seul serveur Tang : il faut **le Tang et le TPM de ce PC**.
- Protège : un disque sorti du PC (ou copié) ne s'ouvre nulle part, même avec Tang joignable.
- Ne protège pas : le PC volé entier, démarré sur Internet avant la rotation des clés Tang (il a son TPM avec lui).
- Coûte : une mise à jour du firmware, de Secure Boot ou un changement de carte mère fait demander la clé de secours.

Non essayée ici (pas de TPM en conteneur). Avec deux Tang, TPM et seuil 2, les deux Tang suffisent sans le TPM :
garder un seul Tang pour cette option.

### PC volé : procédure côté poste

1. **Tout de suite, sur le serveur** : créer une nouvelle clé Tang (`/usr/libexec/tangd-keygen`) et cacher l'ancienne
   (renommer `<clé>.jwk` en `.<clé>.jwk`) : elle sert encore aux postes restants mais n'est plus proposée.
   **Cacher ne suffit pas** : une clé cachée déverrouille encore le PC volé. Il faut la **supprimer** (étape 3).
   Donner la nouvelle empreinte (`tang-show-keys`).
2. **Postes restants** (tous allumés, en Ethernet) : mettre la nouvelle empreinte dans `base_tang_serveurs`, puis
   `ansible-playbook site.yml -e @coffre.yml --ask-vault-pass --ask-become-pass --limit postes`.
   Le rôle lie chaque disque à la nouvelle clé puis retire l'ancienne liaison (une seule liaison Clevis à la fin).
3. **Sur le serveur, dès que tous les postes restants sont reliés** : **supprimer** l'ancienne clé (le fichier caché).
   Si le temps presse, on peut la supprimer tout de suite : les postes restants demanderont alors la clé de secours
   à leur prochain démarrage, jusqu'à l'étape 2.
   À partir de là, le PC volé ne se déverrouille plus par Tang. Un poste éteint pendant l'étape 2 demandera la clé
   de secours à son prochain démarrage ; relancer `site.yml` sur lui.
4. **Secrets qui étaient sur le disque volé**, à changer dans le coffre puis `site.yml` sur les postes restants :
   mot de passe du compte de liaison LDAP (d'abord dans authentik), mot de passe permanent RustDesk. Changer aussi le mot
   de passe local `fcadmin` des postes restants, et demander aux employés qui se sont connectés sur ce PC de changer leur
   mot de passe dans authentik (le cache SSSD hors ligne est sur le disque). La clé de secours n'est pas sur le disque :
   pas besoin de la changer.
5. Retirer le PC de `inventaire.ini` et son identifiant du serveur RustDesk.

Limite : **entre le vol et l'étape 3, un PC volé démarré sur Internet (en Ethernet) se déverrouille.** Plus l'étape 1
est rapide, plus la fenêtre est courte. Essayé ici en conteneur : avant la rotation, une copie du disque « volé »
s'ouvre ; après l'étape 3 elle ne s'ouvre plus, et le poste restant s'ouvre avec la nouvelle clé.

### Variante sans VPS (non retenue)

Le rôle `tang` et `tang.yml` installent Tang sur une petite machine du réseau local (Raspberry Pi ou mini PC) : un PC
emporté hors du bureau ne voit plus Tang et reste fermé, sans rotation à faire. Coût : la machine (environ 60 à 150 euros),
toujours allumée ; en panne, les postes demandent la clé de secours. La direction a préféré le VPS.

### Écarté

Chiffrement par TPM de l'installateur seul (`layout: hybrid`) : le bogue d'autoinstall qui ne posait pas le TPM
([2130293](https://bugs.launchpad.net/subiquity/+bug/2130293)) a expiré sans correction, la clé de secours est tirée au
hasard, pas de pilotes DKMS hors NVIDIA, et un PC volé entier démarre. Phrase à taper à chaque démarrage : bloque le
redémarrage de 3 h et la prise en main.

Le schéma JSON de subiquity ne détaille pas la section `storage` : la disposition `lvm` avec `password` suit la
référence ci-dessous mais n'est vraiment vérifiée qu'à la première installation sur un PC.

Sources : référence autoinstall de subiquity ([lien](https://canonical-subiquity.readthedocs-hosted.com/en/latest/reference/autoinstall-reference.html)) ;
Clevis, broche Tang et HTTPS ([clevis-encrypt-tang](https://github.com/latchset/clevis/blob/master/src/pins/tang/clevis-encrypt-tang.1.adoc), [ticket 175](https://github.com/latchset/clevis/issues/175)) ;
règle `sss`, TPM + Tang, rotation des clés Tang ([Red Hat](https://docs.redhat.com/en/documentation/Red_Hat_Enterprise_Linux/10/html/security_hardening/configuring-automated-unlocking-of-encrypted-volumes-by-using-policy-based-decryption)) ;
Tang en IP publique ([Oracle](https://docs.oracle.com/en/learn/nbde-oracle-linux/index.html)) ;
manuel de Clevis ([Arch](https://man.archlinux.org/man/clevis.1.en)).

## RustDesk sans personne devant l'écran

- Ubuntu 26.04 n'a plus de session GNOME sur Xorg : « All sessions based on GNOME Shell and Mutter are now Wayland-only »
  ([annonce Ubuntu 25.10](https://discourse.ubuntu.com/t/ubuntu-25-10-drops-support-for-gnome-on-xorg/62538)), et GNOME 50 a retiré la session X11.
- RustDesk, en version normale, capture sous Wayland par le portail de GNOME : fenêtre d'accord, et rien sur l'écran de connexion.
- Depuis RustDesk 1.5.4, le paquet natif peut capturer directement la carte graphique (« Use DRM screen capture »,
  option `allow-drm-capture`), « without the dialog, including at the login screen »
  ([doc Linux de RustDesk](https://rustdesk.com/docs/en/manual/linux/), [annonce](https://rustdesk.com/blog/unattended-remote-access-wayland)).
  L'option est présente dans le paquet 1.5.5 utilisé ici.

**Activée** (`base_rustdesk_capture_drm: true`, validé par la direction le 15 décembre 2026). Pas de connexion automatique,
pas de Xorg ; la sécurité repose sur le mot de passe permanent (coffre) et le serveur RustDesk privé.

**Risque NVIDIA** : la doc RustDesk signale que la capture DRM ne marche pas avec certains pilotes NVIDIA propriétaires
(ni dans les machines virtuelles sans « kernel mode setting »). Sur un tel poste, mettre `base_rustdesk_capture_drm: false`
pour ce poste dans l'inventaire (`fc-poste-xxxxxx base_rustdesk_capture_drm=false`) : RustDesk revient au portail
(accord de la personne devant l'écran). Non essayé ici : il faut un écran et une carte graphique.

### Mot de passe de prise en main (mot de passe permanent RustDesk)

Demandé au premier démarrage, facultatif : le serveur et la clé publique de l'ISO sont réglés dans tous les cas. Laissé
vide, rien n'est changé : **un mot de passe déjà réglé reste en place**. Il est redemandé à chaque nouvel essai du
premier démarrage tant qu'aucun essai n'a réussi (jamais gardé sur le disque).

- **Le choisir ou le changer** : relancer `sudo bash /usr/share/fullclear/poste/installer-poste.sh --sans-serveur`
  (la liaison à l'annuaire en place est gardée) et répondre à la question, ou taper `sudo rustdesk --password` suivi
  du nouveau mot de passe entre apostrophes (il apparaît alors dans l'historique du shell de l'administrateur).
- **Le retirer** (plus d'accès sans quelqu'un devant l'écran) : `sudo rustdesk --option verification-method
  use-temporary-password`, ce qui n'accepte plus que le mot de passe temporaire affiché à l'écran. Option de RustDesk à
  vérifier sur un poste réel avant de s'en servir.

## Limites connues

- **Terminal** : les binaires `ptyxis` (terminal par défaut d'Ubuntu 26.04), `gnome-terminal` et `xterm` sont réservés
  au groupe `sudo` (`dpkg-statoverride`, conservé aux mises à jour), Ctrl+Alt+T et Alt+F2 sont désactivés.
  C'est un frein, pas une barrière : un employé sans sudo ne peut de toute façon rien casser hors de son dossier.
- **XFCE** : le fond n'est pas verrouillé, il est remis à chaque connexion (voir « Xubuntu »). « Exécuter un
  programme » (Alt+F2, xfce4-appfinder) reste disponible : réserver le Terminal est donc un frein, pas une barrière. Il ne
  donne pas plus de droits que le compte de l'employé. Verrouillage de l'écran imposé : 10 minutes, mise en veille, capot
  fermé (veille sur batterie, écran verrouillé sur secteur), pas de mode présentation. Un employé averti peut encore arrêter
  le verrou de sa propre session, pas celui d'un écran déjà verrouillé.
- **Verrou de l'écran sous XFCE** (`xfce/fullclear-verrou`, capture `docs/apercu-verrou-xfce.png`) : un seul verrou,
  xsecurelock, pour le menu, Ctrl+Alt+L, les 10 minutes, le capot et la veille. xfce4-screensaver laissait voir les
  fenêtres quand `xfwm4` mourait écran verrouillé (`tests/mesures/`). Une session déjà ouverte pendant la mise à jour
  garde l'ancien verrou jusqu'à la déconnexion. « Password: » reste en anglais (xsecurelock ne lit pas les traductions).
  L'identifiant n'est pas affiché. Si un programme tient le clavier (menu, capture d'écran par sélection), le verrou le
  reprend. `xfce/fullclear-veille` retient la mise en veille en permanence, écran ouvert ou couvert : à chaque demande,
  il pose le verrou et ne laisse le PC s'endormir qu'une fois l'écran couvert, **en général 120 secondes au plus, puis la veille
  part quand même**. Si ce programme est tué, il est relancé en 1 à 2 secondes ; tué pendant une mise en veille en
  cours, le PC peut s'endormir écran ouvert, et le verrou est remis au réveil. Si le verrou ne peut pas se poser,
  l'écran reste ouvert ; en cas de veille, le PC s'endort au bout de 120 s, écran non couvert. Après la mise à jour qui
  apporte ce verrou, **redémarrer le PC**, puis vérifier que `busctl get-property org.freedesktop.login1
  /org/freedesktop/login1 org.freedesktop.login1.Manager InhibitDelayMaxUSec` répond `t 120000000`. Cette limite vaut
  aussi pour un arrêt du PC retenu par un programme. Dernier recours pour un verrouillage automatique impossible pendant
  60 s (45 s avant une veille) : fermer la session, coupé par défaut (`base_verrou_fermer_session`). xsecurelock tué :
  remis aussitôt, écran découvert moins de 50 ms en conteneur, plusieurs secondes sur une machine très lente. **Hors
  réseau, après 5 erreurs, même le bon mot de passe est refusé pendant 5 minutes** (SSSD), sans explication à l'écran.
  **Pour couper l'accès d'un employé, ne pas compter sur la seule expiration du compte** : xsecurelock n'en tient pas
  compte. **Départ d'un employé : reprendre le PC le jour même**, désactiver le compte dans authentik et couper les
  autres accès (Google, Odoo, Nextcloud, VPN). Sans réseau, son mot de passe ouvre encore ce PC jusqu'à 30 jours. Traces
  : `journalctl -t fullclear-verrou`.
- **Barre relancée pendant le verrouillage** : si la barre est relancée à l'instant où l'écran se verrouille, elle démarre
  sous le verrou. Elle ne s'est jamais vue (10 passages filmés sur 10) et ne reçoit pas les clics (3 par passage). Ce que la
  barre reçoit au clavier n'a pas été mesuré directement.
- **Dossier de session plein** (`/run/user/<numéro>`, rare) : le verrou, la mise en veille et le mot de passe marchent
  normalement (l'état « couvert » est un lien, qu'un dossier plein accepte). Si ce dossier n'accepte plus AUCUN fichier, même
  vide (trop de fichiers dedans), l'état ne peut plus être noté : la mise en veille attend alors 120 secondes et `xflock4` dit
  qu'il a échoué. Pendant cette attente, le verrou peut être arrêté au clavier, et l'écran découvert une seconde ou plus
  avant d'être recouvert. Se déconnecter puis se reconnecter vide ce dossier.
- **Mot de passe tapé juste avant la mise en veille** : la vérification en cours est annulée, l'écran reste fermé au réveil et
  le mot de passe est à retaper. Tant qu'une mise en veille se prépare, l'écran ne peut pas s'ouvrir : en général 120 secondes au
  plus ; si la veille elle-même reste bloquée, redémarrer le PC.
- **Clavier repris par le verrou** : pour reprendre le clavier à un programme qui le tient, une option du clavier est activée
  un court instant, puis retirée et vérifiée. Pendant cet instant, elle permet d'arrêter le verrou au clavier ; il est remis.
- **Second écran sous XFCE** (`xfce/displays.xml`) : un écran branché reste éteint jusqu'à ce que l'employé fasse Super+P et
  choisisse la disposition. Sinon la session l'allumait elle-même, même écran verrouillé, et s'y montrait un instant.
- **Failles de xsecurelock et xss-lock** : paquets du dépôt universe (1.9.0-3 et 0.4.0-1 au 23/12/2026), sans correctif de
  sécurité garanti par Canonical hors Ubuntu Pro. À surveiller : https://ubuntu.com/security/cves?package=xsecurelock
- **Bureau XFCE à l'allure d'Ubuntu** (`xfce/`, captures `docs/apercu-xubuntu-*.png`) : barre en haut, dock à gauche (module
  Docklike), thème et icônes Yaru. Posé une fois par employé, qui peut ensuite tout changer.
- **XFCE sans barre ni dock** : `xfce4-session` n'attend le gestionnaire de fenêtres (`xfwm4`) que 8 secondes, puis lance la
  barre et le bureau. Sur un PC lent, `xfwm4` pouvait mourir en examinant leurs fenêtres (« BadWindow », pas corrigé dans la
  version 4.20.0 d'Ubuntu 26.04). `fullclear-demarrer-xfwm4` le lance donc seul, avant la session, et attend qu'il réponde
  (3 minutes au plus, 3 lancements au plus s'il meurt ou se fige). Ensuite, `fullclear-garde-xfwm4` le relance s'il meurt,
  5 fois au plus par session, jamais écran verrouillé. Il relance aussi la barre
  et le dock s'ils restent cachés ou s'arrêtent : l'ancienne barre est d'abord fermée, jamais deux à la fois. **À la connexion, un PC lent peut garder un écran noir, ou le fond sans
  barre, jusqu'à 3 minutes : attendre 3 minutes avant d'éteindre.** Traces : `journalctl -t fullclear-xfwm4`. Sans barre, pour fermer la
  session : Ctrl+Alt+Suppr, puis « Déconnexion ».
- **zram** : sur un PC de 6 Go de mémoire ou moins, la moitié sert d'échange compressé (`base_zram`).
- **Droits SSSD** : sur Ubuntu 26.04, SSSD tourne sous l'utilisateur `sssd` ; ses fichiers sont donc `root:sssd 0640`
  (le service les remet ainsi à chaque démarrage). Sur 24.04, SSSD tourne en root et exige `root:root 0600`.
  Le rôle lit l'utilisateur du service et choisit. Les employés ne peuvent pas lire ces fichiers.
