# Installer un Microsoft Surface Laptop Go avec la clé USB Full Clear

Modèle visé : Surface Laptop Go 1 (Intel i5-1035G1, écran 12,4 pouces 1536 x 1024, Wi-Fi Intel AX201, TPM 2.0,
disque eMMC ou SSD selon le modèle). Noyau standard d'Ubuntu 26.04, sans linux-surface ni dépôt tiers.
Ce document n'a pas pu être essayé sur l'appareil : ce qui n'est pas vérifié est signalé.

## Ce qu'il faut

- La clé USB Full Clear (ISO Ubuntu 26.04).
- **Ne brancher aucun autre disque ou clé USB que la clé d'installation et l'adaptateur pendant l'installation** :
  l'installation efface le plus grand disque branché (hors clé d'installation), qui pourrait être un disque externe.
- Réseau : rien n'est obligatoire avec la clé hors ligne (`docs/installation-hors-ligne.md`) ; le Wi-Fi se choisit
  après l'installation. L'adaptateur USB-Ethernet reste utile pour la clé habituelle.
- Le chargeur branché.
- Plus de clé de secours ni de mot de passe du disque : le disque n'est plus chiffré (décision de Joska du 20/12/2026).

## Étape 1 : sous Windows, avant d'effacer (important)

Windows est effacé par l'installation. Avant, encore sous Windows :

1. **Windows Update jusqu'au bout**, y compris les mises à jour facultatives et le microprogramme Surface. Elles
   apportent les nouveaux certificats Secure Boot (2023) dont Ubuntu a besoin pour ses mises à jour à partir de fin
   2026 : sans eux, le PC pourrait refuser de redémarrer après une mise à jour d'Ubuntu.
2. Vérifier, dans **PowerShell en administrateur** (clic droit sur Démarrer, « Terminal (administrateur) ») :

   ```powershell
   [System.Text.Encoding]::ASCII.GetString((Get-SecureBootUEFI db).bytes) -match 'Microsoft UEFI CA 2023'
   ```

   `True` : parfait. `False` : relancer Windows Update et redémarrer, puis revérifier. Si c'est toujours `False`,
   prévenir l'équipe avant d'installer (sinon, dernier recours : Secure Boot désactivé, voir étape 2).
3. Sauvegarder ce qui doit l'être : tout le disque est effacé.

## Étape 2 : réglages Surface UEFI

**Entrer dans Surface UEFI** (méthode sûre, depuis Windows) : Paramètres > Système > Récupération > Démarrage avancé
> « Redémarrer maintenant », puis Dépannage > Options avancées > **Paramètres du microprogramme UEFI** > Redémarrer.
Autre méthode, PC éteint : maintenir la touche **Volume +** et appuyer puis relâcher le bouton d'alimentation ;
garder Volume + enfoncé jusqu'à l'écran Surface UEFI.

Dans Surface UEFI :

| Menu | Réglage |
|---|---|
| **Security > Secure Boot** | « Change configuration » : choisir **« Microsoft & 3rd party CA »** (sans cela, la clé Ubuntu ne démarre pas). Ne pas choisir « None » sauf en dernier recours. |
| **Boot configuration** | Mettre **USB Storage** en premier (glisser vers le haut), garder Windows Boot Manager ou Internal Storage ensuite. |
| **Boot configuration > Advanced options** | **Enable Boot from USB devices : On**, **Enable alternate boot sequence : On**. |
| **Security > TPM** | Laisser activé. |
| Mot de passe UEFI | Facultatif ; s'il est posé, le noter dans le coffre de l'équipe. |

Puis **Exit > Restart now**.

## Étape 3 : démarrer sur la clé et installer

1. Brancher la clé USB et l'adaptateur USB-Ethernet (câble branché), puis le chargeur. **Rien d'autre** : aucun
   autre disque ni clé USB (voir « Ce qu'il faut »).
2. Démarrer : avec USB Storage en premier, le Surface démarre sur la clé. Sinon, PC éteint : maintenir
   **Volume −** et appuyer puis relâcher le bouton d'alimentation, garder Volume − jusqu'à ce que les points tournent.
3. **Clé Xubuntu** : l'installateur s'ouvre seul avec le bureau (sinon, après 2 minutes, double-cliquer l'icône
   « Install Xubuntu 26.04.1 LTS »), puis cliquer « Install » sur la page en anglais ; ce bouton **efface le disque**. Écran noir ou figé : redémarrer sur « Xubuntu (safe graphics) ». Détail :
   `docs/installation-hors-ligne.md`, « Démarrer la clé Xubuntu ». Clé Ubuntu : l'installateur s'ouvre tout seul.
   Il demande seulement le nom du compte d'installation (écran
   « identité », ou rien avec une clé fabriquée avec `FC_INSTALL_MDP`). Tout le reste est automatique : disque entier
   (sans chiffrement), correctifs de sécurité. Le PC redémarre à la fin. Retirer la clé USB au redémarrage.
   **Erreur affichée à la fin : réinstaller, ne jamais remettre ce PC à un employé.** Écran de connexion sans
   « Logiciels installés », ou avec « Installation pas terminée » : redémarrer et laisser branché. Remise seulement après
   `verifier-poste.sh` sans échec (`docs/installation-hors-ligne.md`).
4. **Premier démarrage** : rien à taper pour le disque. Clé hors ligne : les logiciels s'installent depuis la clé
   (5 à 10 minutes, jusqu'à 3 heures sur un PC lent), puis l'écran de connexion arrive ; l'annuaire se configure au démarrage suivant avec le réseau
   (mot de passe de liaison, RustDesk facultatif). Clé habituelle : mêmes questions tout de suite.
5. Contrôle : se connecter avec son adresse mail `prenom.nom@fullclear.be` (le compte doit être dans le groupe
   `employes` ou `administrateurs` d'authentik). Depuis le compte d'administration :
   `bash /usr/share/fullclear/poste/outils/tester-compte.sh prenom.nom@fullclear.be`.
6. **Avant de remettre le PC** : faire les 10 gestes de `docs/essais-surface.md` (veille, capot, second écran, mot de passe).

## Ce qui marche, et ce qui ne marche pas, avec le noyau standard

| Élément | Attendu | Vérifié ? |
|---|---|---|
| Démarrage de la clé (Secure Boot « Microsoft & 3rd party CA ») | oui | non (pas d'appareil) |
| Disque eMMC (`/dev/mmcblk0`, modèle 64 Go) ou SSD | oui : l'installation prend le plus grand disque branché, hors clé d'installation (`match: size: largest` ; la clé d'installation n'est jamais choisie, documentation de Subiquity). Un disque USB externe plus grand serait effacé : n'en brancher aucun | règle vérifiée, pas l'appareil |
| Clavier | oui (pris en charge par le noyau standard) | non |
| Pavé tactile | probablement oui ; sinon, une souris USB | non |
| Écran tactile | **non** sans linux-surface (pilote Intel IPTS hors du noyau standard) ; non bloquant | non |
| Wi-Fi Intel AX201 | oui (pilote iwlwifi), une fois Ubuntu démarré | non |
| Niveau de batterie | peut manquer (pilotes Surface partiellement dans le noyau standard) ; non bloquant | non |
| Caméra | non (sans importance ici) | non |

## Chiffrement : Tang au démarrage, Wi-Fi ou câble ?

**Plus d'actualité pour les nouveaux postes** : le disque n'est plus chiffré (décision de Joska du 20/12/2026). La
suite ne vaut que pour un Surface installé avec une ancienne clé (disque chiffré).

**Réponse courte : le Wi-Fi ne sert pas au démarrage. Pour que le disque s'ouvre tout seul, l'adaptateur
USB-Ethernet doit être branché, avec le câble, à CHAQUE démarrage.**

Pourquoi : le disque est ouvert avant le démarrage d'Ubuntu, dans l'initramfs. Clevis y joint le serveur Tang
(https://tang.fullclear.be) par le réseau **filaire** seulement : l'initramfs n'a ni Wi-Fi, ni mot de passe Wi-Fi (et
il ne faut pas y en mettre). Le rôle ajoute dans l'initramfs les pilotes des adaptateurs USB-Ethernet courants
(Realtek r8152, ASIX, ax88179, CDC), même s'ils n'étaient pas branchés quand l'initramfs a été fabriqué.

**Sans l'adaptateur** (ou sans réseau du bureau, ou hors du bureau) : Tang ne répond pas, le disque ne s'ouvre pas
tout seul. L'écran demande alors le mot de passe du disque : seule la **clé de secours** l'ouvre (après une attente
du réseau qui peut durer un moment ; non mesuré sur l'appareil). Un employé sans clé de secours ne peut pas démarrer
le PC. Brancher l'adaptateur et redémarrer suffit.

Si le portable doit démarrer hors du bureau, il faut une décision de la direction :

- **TPM + Tang au choix** (`base_clevis_tpm2: true`, `base_clevis_seuil: 1`) : le disque s'ouvre aussi sans réseau,
  grâce au TPM du Surface. Plus pratique, mais un portable volé démarre jusqu'à l'écran de connexion (il faut encore
  un compte et son mot de passe). Sur ce modèle, le disque est soudé : l'argument « disque sorti du PC » ne joue pas.
- **TPM ET Tang** (`base_clevis_seuil: 2`) : plus sûr, mais ne démarre jamais hors du bureau sans clé de secours.
- Rester sur Tang seul (actuel) : adaptateur branché à chaque démarrage, au bureau.

## Fond d'écran

Écran 3:2 (1536 x 1024) : le rôle installe tout seul la version 3:2 du fond Full Clear
(`base_fond_ecran_format: auto`, lecture de la résolution de l'écran intégré).
