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
#   ARTCRAFT_REEL=1  ajoute à l'étape 17 l'installation des vraies releases ArtCraft depuis GitHub (environ 724 Mo)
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

etape "5. Image de la clé (ISO factice, ESSAI=1)"
mkdir -p "$travail/iso" && echo factice > "$travail/iso/LISEZMOI.txt"
xorriso -as mkisofs -quiet -o "$travail/source.iso" "$travail/iso"
if ESSAI=0 outils/preparer-iso.sh "$travail/source.iso" "$travail/sortie.iso" >/dev/null 2>&1; then
  echo "ÉCHEC : le script a accepté le mot de passe d'exemple"; exit 1
else echo "Refus du mot de passe d'exemple : OK"; fi
ESSAI=1 outils/preparer-iso.sh "$travail/source.iso" "$travail/sortie.iso" >/dev/null
xorriso -indev "$travail/sortie.iso" -find / -type f 2>/dev/null | sort > "$travail/contenu.txt"
for f in "'/autoinstall.yaml'" "'/fullclear/rustdesk/rustdesk.deb'" "'/fullclear/raccourcis/fullclear-odoo.desktop'" \
         "'/fullclear/dconf/db/local.d/00-fullclear'" "'/fullclear/unattended-upgrades/50unattended-upgrades'"; do
  grep -qx "$f" "$travail/contenu.txt" || { echo "ÉCHEC : $f absent de l'ISO"; exit 1; }
done
echo "Contenu de l'ISO : OK ($(wc -l < "$travail/contenu.txt") fichiers)"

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

etape "13. Chiffrement : clé de secours, Clevis + Tang, suppression de la phrase d'installation"
tests/essai-chiffrement.sh

etape "14. installer-poste.sh sur un Ubuntu déjà installé (commande publique simulée)"
tests/essai-installateur.sh

etape "15. Variante LLDAP : vraie image LLDAP v0.6.4, LDAPS avec autorité interne"
tests/essai-lldap.sh

etape "16. Contrôles de l'annuaire : certificat absent ou autre, clé dans --ca, DER, mauvais mot de passe"
tests/essai-controles-annuaire.sh

etape "17. Applications ArtCraft : faux GitHub local (installation, mises à jour, refus, retrait)${ARTCRAFT_REEL:+, puis vraies releases}"
tests/essai-artcraft.sh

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
fi

printf '\nTous les essais ont réussi.\n'
