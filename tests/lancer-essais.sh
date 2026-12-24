#!/usr/bin/env bash
# Enchaîne tous les essais possibles sans vrai PC. À lancer depuis postes/poste :
#   tests/lancer-essais.sh
# Il faut : docker, ansible (paquet pip « ansible »), ansible-lint, python3 avec jsonschema et PyYAML, xorriso.
# Variables facultatives :
#   IMAGE_UBUNTU  image de base (défaut public.ecr.aws/ubuntu/ubuntu:26.04, Docker Hub limite les téléchargements)
#   CA_PROXY      certificat à faire confiance dans le conteneur (si un proxy HTTPS intercepte le trafic)
#   CGROUP_HOTE   dossier cgroup v2 de l'hôte (défaut /sys/fs/cgroup ; /sys/fs/cgroup/unified sur un hôte hybride)
#   IMAGE_UBUNTU_2404  image Ubuntu 24.04 : ajoute l'essai de installer-poste.sh sur Ubuntu 24.04 et sur Xubuntu 24.04
#   IMAGE_LLDAP   image LLDAP (défaut ghcr.io/lldap/lldap:v0.6.4)
#   ISO_REEL=1    ajoute à l'étape 5 la fabrication des deux vraies ISO (environ 10,5 Go téléchargés ; CACHE_ISO pour les garder)
#   ISO_XUBUNTU   ISO officielle Xubuntu 26.04 déjà vérifiée : ajoute les étapes 25 à 27 (vraie session XFCE ; en root)
#   ARTCRAFT_REEL=1  ajoute à l'étape 17 l'installation des vraies versions ArtCraft épinglées, depuis GitHub (environ 2 Go)
set -euo pipefail
cd "$(dirname "$0")/.."
racine="$PWD"
travail="$(mktemp -d)"
trap 'rm -rf "$travail"; docker rm -f poste-essai tang-essai poste-installe serveur-essai lldap-essai poste-lldap >/dev/null 2>&1 || true; docker network rm essai-postes >/dev/null 2>&1 || true' EXIT
etape() { printf '\n==== %s\n' "$1"; }

etape "1. ansible-lint (profil production)"
(cd ansible && ansible-lint --profile production)

etape "2. ansible-playbook --syntax-check"
(cd ansible && ansible-playbook -i inventaire.exemple.ini site.yml --syntax-check)
(cd ansible && ansible-playbook -i inventaire.exemple.ini logiciel.yml --syntax-check -e cible=bureau)
(cd ansible && ansible-playbook -i inventaire.exemple.ini tang.yml --syntax-check)
(cd ansible && ansible-playbook poste-local.yml --syntax-check)
bash -n installer-poste.sh && echo "installer-poste.sh : syntaxe bash correcte"

etape "3. autoinstall.yaml contre le schéma de subiquity"
curl -fsSL -o "$travail/autoinstall-schema.json" \
  https://raw.githubusercontent.com/canonical/subiquity/main/autoinstall-schema.json
python3 -I tests/valider-autoinstall.py autoinstall.yaml "$travail/autoinstall-schema.json"

etape "4. Commande de nom d'hôte de autoinstall.yaml (simulée dans un conteneur)"
cmd="$(python3 -I -c 'import sys,yaml; print(yaml.safe_load(open(sys.argv[1]))["autoinstall"]["late-commands"][0])' autoinstall.yaml)"
docker run --rm -e CMD="$cmd" "${IMAGE_UBUNTU:-public.ecr.aws/ubuntu/ubuntu:26.04}" bash -c '
  mkdir -p /target/etc && printf "127.0.0.1 localhost\n127.0.1.1 fc-poste\n" > /target/etc/hosts
  echo fc-poste > /target/etc/hostname && echo 0a1b2c3d4e5f60718293a4b5c6d7e8f9 > /target/etc/machine-id
  sh -c "$CMD" && cat /target/etc/hostname && grep -q "127.0.1.1 $(cat /target/etc/hostname)$" /target/etc/hosts && echo "hosts : OK"'

etape "5. Fabrication des ISO : refus sans empreinte Tang, sans signature Ubuntu, avec une clé privée${ISO_REEL:+, puis vraies ISO}"
tests/essai-iso.sh

etape "6. Conteneur Ubuntu 26.04 avec systemd"
docker build -q -t fullclear/poste-essai --build-arg IMAGE="${IMAGE_UBUNTU:-public.ecr.aws/ubuntu/ubuntu:26.04}" \
  -f tests/Dockerfile.poste-essai tests >/dev/null
docker rm -f poste-essai >/dev/null 2>&1 || true
docker network inspect essai-postes >/dev/null 2>&1 || docker network create essai-postes >/dev/null
docker run -d --name poste-essai --network essai-postes --privileged --cgroupns=host \
  -v "${CGROUP_HOTE:-/sys/fs/cgroup}:/sys/fs/cgroup:rw" --tmpfs /run --tmpfs /run/lock fullclear/poste-essai >/dev/null
for _ in $(seq 30); do
  etat="$(docker exec poste-essai systemctl is-system-running 2>/dev/null || true)"
  case "$etat" in running|degraded) break ;; esac; sleep 1
done
echo "systemd : $etat"
if [ -n "${CA_PROXY:-}" ]; then
  docker cp "$CA_PROXY" poste-essai:/usr/local/share/ca-certificates/proxy-essai.crt
  docker exec poste-essai update-ca-certificates >/dev/null
fi

etape "7. Rôle « base » : premier passage"
(cd ansible && ansible-playbook -i ../tests/inventaire.essai.ini site.yml -e @../tests/coffre.essai.yml)

etape "8. Rôle « base » : second passage, rien ne doit changer"
(cd ansible && ansible-playbook -i ../tests/inventaire.essai.ini site.yml -e @../tests/coffre.essai.yml) | tee "$travail/second.txt"
grep -Eq 'poste-essai +: ok=[0-9]+ +changed=0 .*failed=0' "$travail/second.txt" || { echo "ÉCHEC : second passage non idempotent"; exit 1; }

etape "9. Refus sans coffre (secrets d'exemple)"
if (cd ansible && ansible-playbook -i ../tests/inventaire.essai.ini site.yml -e @coffre.exemple.yml >/dev/null 2>&1); then
  echo "ÉCHEC : le rôle a accepté les secrets d'exemple"; exit 1
else echo "Refus des secrets d'exemple : OK"; fi

etape "10. Vérifications à l'intérieur du poste"
docker cp tests/verifier-poste.sh poste-essai:/root/verifier-poste.sh
docker exec poste-essai bash /root/verifier-poste.sh

etape "11. Playbook logiciel : installer puis retirer un paquet"
(cd ansible && ansible-playbook -i ../tests/inventaire.essai.ini logiciel.yml -e cible=poste-essai -e '{"paquets": ["tree"]}')
docker exec poste-essai dpkg -s tree >/dev/null && echo "tree installé : OK"
(cd ansible && ansible-playbook -i ../tests/inventaire.essai.ini logiciel.yml -e cible=poste-essai -e '{"paquets": ["tree"]}' -e etat=absent)
! docker exec poste-essai dpkg -s tree >/dev/null 2>&1 && echo "tree retiré : OK"
if (cd ansible && ansible-playbook -i ../tests/inventaire.essai.ini logiciel.yml -e cible=poste-essai >/dev/null 2>&1); then
  echo "ÉCHEC : logiciel.yml a tourné sans paquet"; exit 1
else echo "Refus sans paquet : OK"; fi

if [ "${ESSAI_LDAP:-1}" = "1" ]; then
  etape "12. Connexion LDAPS, dossier personnel et mode hors ligne (annuaire d'essai)"
  docker cp tests/essai-ldap.sh poste-essai:/root/essai-ldap.sh
  docker exec poste-essai bash /root/essai-ldap.sh
fi

etape "12b. Règle de la clé de secours du rôle (ASCII imprimable, 8 caractères dont 2 chiffres, pas de saut de ligne final)"
tests/essai-regle-cle-secours.sh

etape "12c. PAM : une panne de SSSD ne bloque pas l'écran de connexion (utilisateur dynamique, compte local)"
tests/essai-pam-sss.sh

etape "12d. SSH : administrateurs seulement, mot de passe refusé sur les postes installés par la clé, jamais coupé ailleurs"
tests/essai-ssh.sh

etape "12e. Installation pas terminée : limite de 3 heures, message sur l'écran texte, GDM et LightDM"
tests/essai-installation-inachevee.sh

etape "12f. Téléchargements du rôle : une lenteur ou une erreur passagère n'arrête plus tout"
tests/essai-telechargements.sh

etape "17s. xfwm4 lancé et prêt avant le reste de la session XFCE : mort au démarrage reproduite, puis évitée"
tests/essai-demarrage-xfwm4.sh

etape "12g. Gestionnaire de fenêtres XFCE mort : relancé, 5 fois au plus"
tests/essai-garde-xfwm4.sh

etape "12i. Verrou de l'écran XFCE : un seul verrou, clavier pris, programmes tués, xfwm4 tué"
tests/essai-verrou.sh
tests/essai-veille.sh
tests/essai-demandes-verrou.sh
tests/essai-verrou-pam.sh

etape "13. Chiffrement : clé de secours, Clevis + Tang, suppression de la phrase d'installation"
tests/essai-chiffrement.sh

etape "14. installer-poste.sh sur un Ubuntu déjà installé (commande publique simulée)"
tests/essai-installateur.sh

etape "15. Variante LLDAP : vraie image LLDAP v0.6.4, LDAPS avec autorité interne"
tests/essai-lldap.sh

etape "16. Contrôles de l'annuaire : certificat absent ou autre, clé dans --ca, DER, mauvais mot de passe"
tests/essai-controles-annuaire.sh

etape "17. Applications ArtCraft : faux GitHub local (versions épinglées, refus, retrait)${ARTCRAFT_REEL:+, puis vraies versions épinglées}"
tests/essai-artcraft.sh

etape "17b. Mise à jour automatique signée : timer, refus non signé ou mauvaise clé, commit signé appliqué, retour en arrière, batterie, verrou"
tests/essai-pull.sh

etape "17b2. Polkit : refus réels pour un employé (règle piège et compte absent détectés)"
tests/essai-polkit-employe.sh

etape "17b3. Assistant de bienvenue : aucune écriture de root dans un dossier personnel (lien ~/.config piégé)"
tests/essai-bienvenue.sh

etape "17c. Sudoers : règles %admin neutralisées (sudo et sudo-rs), contrôle des groupes autorisés"
tests/essai-sudoers.sh

etape "17f. Écran de démarrage Plymouth sur un vrai noyau 26.04 (thème, Clevis, pilotes dans l'initramfs)"
tests/essai-plymouth.sh

etape "17g. Nom du PC automatique et nom sur le fond d'écran"
tests/essai-nom-poste.sh

etape "17h. Bureautique en français (vraie installation de LibreOffice)"
tests/essai-bureautique.sh

etape "17i. VPN : Tailscale depuis le dépôt signé, unités, options, droits, pas d'operator (sans vrai serveur)"
tests/essai-vpn.sh

etape "17j. Chrome seul (Firefox retiré et bloqué) et lecteur PDF par défaut, sous GNOME et XFCE"
tests/essai-navigateur.sh

etape "17q. Claude Desktop : dépôt officiel, clé épinglée, seul paquet, sans qemu, sans lancement automatique"
tests/essai-claude-bureau.sh
tests/essai-depots-tiers.sh

etape "17k. Installation sans réseau : pool local hors ligne, premier démarrage sans réseau, finalisation au premier réseau, Wi-Fi"
tests/essai-hors-ligne.sh
BUREAU_ESSAI=xfce tests/essai-hors-ligne.sh

etape "17l. installer-poste.sh sur Xubuntu 26.04 (XFCE, LightDM : réglages qui l'emportent sur lightdm.conf)"
BUREAU_ESSAI=xfce tests/essai-installateur.sh

etape "17n. Premier démarrage sans chiffrement (défaut), puis avec disque chiffré (anciennes clés, interrupteur)"
tests/essai-premier-demarrage.sh
tests/essai-premier-demarrage-chiffre.sh

etape "17p. Dossiers partagés : vrai serveur et vrai client Nextcloud, deux employés, coupure, disque plein"
tests/essai-nextcloud.sh

etape "17r. Bureau XFCE Full Clear : vraie session, fond, nom du PC, barre, dock, en 3:2 et 16:9"
tests/essai-bureau-xfce.sh

etape "17m. Ordre de démarrage : le premier démarrage ne bloque pas l'écran de connexion (Plymouth)"
tests/essai-ordre-demarrage.sh
tests/essai-corrections-avant.sh

etape "17d. Fond d'écran : choix du format selon l'écran (16:9, 16:10, 3:2)"
tests/essai-fond-ecran.sh

if [ -n "${IMAGE_UBUNTU_2404:-}" ]; then
  etape "18. installer-poste.sh sur Ubuntu 24.04"
  IMAGE_UBUNTU="$IMAGE_UBUNTU_2404" tests/essai-installateur.sh

  etape "19. installer-poste.sh sur Xubuntu 24.04 (XFCE, LightDM)"
  BUREAU_ESSAI=xfce IMAGE_UBUNTU="$IMAGE_UBUNTU_2404" tests/essai-installateur.sh

  etape "20. Contrôles de l'annuaire sur Ubuntu 24.04"
  IMAGE_UBUNTU="$IMAGE_UBUNTU_2404" tests/essai-controles-annuaire.sh

  etape "21. Applications ArtCraft sur Ubuntu 24.04"
  ARTCRAFT_REEL=0 IMAGE_UBUNTU="$IMAGE_UBUNTU_2404" tests/essai-artcraft.sh

  etape "22. Applications ArtCraft sur Xubuntu 24.04"
  ARTCRAFT_REEL=0 BUREAU_ESSAI=xfce IMAGE_UBUNTU="$IMAGE_UBUNTU_2404" tests/essai-artcraft.sh

  etape "23. Mise à jour automatique signée sur Ubuntu 24.04"
  IMAGE_UBUNTU="$IMAGE_UBUNTU_2404" tests/essai-pull.sh
fi

if [ -n "${POOL:-}" ] && docker image inspect "${IMAGE_XUBUNTU:-fullclear/xubuntu-desktop-iso:26.04.1}" >/dev/null 2>&1; then
  etape "25. LibreOffice sur le système de l'ISO Xubuntu, sans réseau : une seule version, formats Office par défaut"
  tests/essai-libreoffice.sh
fi

if [ -n "${ISO_UBUNTU:-}" ] || docker image inspect "${IMAGE_ISO:-fullclear/ubuntu-desktop-iso:26.04.1}" >/dev/null 2>&1; then
  etape "24. Hors ligne sur le vrai système de l'ISO Ubuntu Desktop (GNOME, GDM)"
  tests/essai-hors-ligne-ubuntu.sh
fi

if [ -n "${ISO_XUBUNTU:-}" ]; then
  etape "25. Installateur de l'ISO Xubuntu (simulation) : tout le disque de 64 Go utilisé"
  tests/essai-disque-xubuntu.sh

  etape "26. Vraie session XFCE sur le système de l'ISO Xubuntu : LightDM, VPN, annuaire, hors ligne, Nextcloud, RustDesk"
  tests/essai-xubuntu-iso.sh

  etape "27. Hors ligne sur le vrai système de l'ISO Xubuntu (XFCE, LightDM)"
  SAVEUR=xubuntu tests/essai-hors-ligne-ubuntu.sh
fi

printf '\nTous les essais ont réussi.\n'
