#!/usr/bin/env bash
# Essai des contrôles de l'annuaire (rôle base) par installer-poste.sh en fichiers locaux, sur 5 cas :
# certificat absent, autre certificat servi, fichier --ca avec clé privée, mauvais mot de passe (fichier DER),
# puis tout bon (fichier DER). Vérifie aussi qu'aucun mot de passe n'apparaît dans la sortie ni le journal.
# Annuaire : OpenLDAP d'essai (essai-ldap.sh preparer) sur postes.fullclear.be:636, avec sa propre autorité.
# À lancer depuis postes/poste. Variables : IMAGE_UBUNTU, CA_PROXY, CGROUP_HOTE.
set -euo pipefail
racine="$PWD"
echecs=0
ok() { echo "  OK    $1"; }
ko() { echo "  ÉCHEC $1"; echecs=$((echecs + 1)); }
travail="$(mktemp -d)"
trap 'rm -rf "$travail"; [ "${GARDER:-0}" = 1 ] || docker rm -f poste-controles >/dev/null 2>&1 || true' EXIT
dans() { docker exec -i poste-controles "$@"; }
LIAISON="essai-liaison-factice"
FAUX="essai-faux-mdp-factice"
CLE="ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIEssaiEssaiEssaiEssaiEssaiEssaiEssaiEssai1 essai@poste"

image_poste=fullclear/poste-essai
if [ -n "${IMAGE_UBUNTU:-}" ]; then
  image_poste=fullclear/poste-essai-variante-gnome
  docker build -q -t "$image_poste" --build-arg IMAGE="$IMAGE_UBUNTU" -f tests/Dockerfile.poste-essai tests >/dev/null
fi
docker rm -f poste-controles >/dev/null 2>&1 || true
docker run -d --name poste-controles --privileged --cgroupns=host \
  -v "${CGROUP_HOTE:-/sys/fs/cgroup}:/sys/fs/cgroup:rw" --tmpfs /run --tmpfs /run/lock "$image_poste" >/dev/null
sleep 4
if [ -n "${CA_PROXY:-}" ]; then
  docker cp "$CA_PROXY" poste-controles:/usr/local/share/ca-certificates/proxy-essai.crt
  dans update-ca-certificates >/dev/null 2>&1
fi
docker cp tests/essai-ldap.sh poste-controles:/root/essai-ldap.sh
docker cp "$racine" poste-controles:/root/poste
echo "Annuaire d'essai et fichiers d'autorité"
dans bash /root/essai-ldap.sh preparer > "$travail/prep.txt" 2>&1 || { ko "annuaire d'essai"; tail "$travail/prep.txt"; exit 1; }
dans bash -c '
  # L'"'"'autorité de l'"'"'annuaire n'"'"'est plus dans le magasin : seul --ca peut l'"'"'apporter.
  mv /usr/local/share/ca-certificates/essai-ldap.crt /root/ca.pem && update-ca-certificates --fresh >/dev/null 2>&1
  openssl x509 -in /root/ca.pem -outform DER -out /root/ca.der
  cat /root/ca.pem /etc/ldap/essai/ca.key > /root/ca-avec-cle.pem
  openssl req -x509 -newkey rsa:2048 -nodes -days 2 -subj "/CN=Autre autorite" -keyout /dev/null -out /root/autre-ca.pem 2>/dev/null'
ok "fichiers prêts : ca.pem, ca.der, ca-avec-cle.pem, autre-ca.pem"

n=0
lancer() {  # $1 réponses, $2 options
  n=$((n + 1))
  printf '%b' "$1" | dans script -qec "sudo bash /root/poste/installer-poste.sh --sans-artcraft --sans-bureautique $2" /dev/null > "$travail/sortie-$n.txt" 2>&1 || true
}
sortie() { cat "$travail/sortie-$n.txt"; }

echo "Cas 1 : certificat absent (pas de --ca)"
lancer "$LIAISON\n\nEssai-Admin-Factice-1\nEssai-Admin-Factice-1\n$CLE\n" ""
sortie | grep -q "Certificat de l'annuaire NON RECONNU" && ok "message : certificat non reconnu" || { ko "certificat non reconnu"; sortie | grep -E "fatal|msg|ARRÊT" | head -5; }
sortie | grep -q "installé=aucun" && ok "empreinte servie affichée, aucune installée" || ko "empreintes affichées"

echo "Cas 2 : autre certificat (--ca d'une autre autorité)"
lancer "$LIAISON\n\n$CLE\n" "--ca /root/autre-ca.pem"
sortie | grep -q "Certificat de l'annuaire NON RECONNU" && ok "message : certificat non reconnu" || { ko "certificat non reconnu"; sortie | grep -E "fatal|msg|ARRÊT" | head -5; }
empreintes="$(sortie | grep -o 'servi=[^ ]* installé=[^ .]*' | head -1)"
servi="${empreintes#servi=}"; servi="${servi%% *}"; installe="${empreintes##*installé=}"
[ -n "$servi" ] && [ -n "$installe" ] && [ "$servi" != "$installe" ] && ok "empreintes différentes affichées" || ko "empreintes différentes ($empreintes)"

echo "Cas 3 : fichier --ca contenant une clé privée"
lancer "$LIAISON\n\n$CLE\n" "--ca /root/ca-avec-cle.pem"
sortie | grep -q "contient une clé privée" && ok "refus : clé privée" || { ko "refus clé privée"; sortie | grep -E "fatal|msg|ARRÊT" | head -5; }
dans bash -c '! grep -rq "PRIVATE KEY" /usr/local/share/ca-certificates /etc/ssl/certs/ca-certificates.crt' && ok "la clé n'est pas entrée dans le magasin" || ko "clé dans le magasin"

echo "Cas 4 : fichier DER, mauvais mot de passe de liaison"
lancer "$FAUX\n\n$CLE\n" "--ca /root/ca.der"
sortie | grep -q "Liaison REFUSÉE" && ok "message : liaison refusée (certificat reconnu)" || { ko "liaison refusée"; sortie | grep -E "fatal|msg|ARRÊT" | head -5; }
dans bash -c '[ "$(openssl x509 -in /usr/local/share/ca-certificates/fullclear-annuaire.crt -noout -fingerprint -sha256)" = "$(openssl x509 -in /root/ca.pem -noout -fingerprint -sha256)" ]' \
  && ok "fichier DER converti en PEM dans le magasin" || ko "conversion DER"

echo "Cas 5 : fichier DER, bon mot de passe"
lancer "$LIAISON\n\n$CLE\n" "--ca /root/ca.der"
if grep -Eq "localhost +: ok=[0-9]+ .*failed=0" "$travail/sortie-$n.txt"; then ok "rôle appliqué"; else ko "rôle appliqué"; sortie | grep -E "fatal|msg|ARRÊT" | head -5; fi
dans bash -c 'systemctl reset-failed sssd; systemctl restart sssd; sleep 3; getent passwd alice.martin@fullclear.be' | grep -q '^alice.martin@fullclear.be:' && ok "SSSD : alice.martin@fullclear.be vue par le système" || ko "SSSD : alice vue"

echo "Secrets"
# Seulement à partir de la première ligne du script : avant, le terminal d'essai renvoie l'écho des réponses
# tapées d'avance (un humain tape après la question, quand la saisie est déjà masquée).
fuite=0
for f in "$travail"/sortie-*.txt; do sed -n '/== 1. Système/,$p' "$f" | grep -qF -e "$LIAISON" -e "$FAUX" && fuite=1; done
if [ "$fuite" = 1 ]; then ko "aucun mot de passe dans la sortie"; else ok "aucun mot de passe dans la sortie d'Ansible ni de l'installateur"; fi
if dans grep -qF -e "$LIAISON" -e "$FAUX" /var/log/fullclear-installation.log; then ko "aucun mot de passe dans le journal"; else ok "aucun mot de passe dans le journal"; fi
echo "Script de diagnostic (mauvais mot de passe saisi)"
printf '%s\nalice.martin@fullclear.be\n' "$FAUX" | dans script -qec "bash /root/poste/outils/diagnostic-annuaire.sh" /dev/null > "$travail/diag.txt" 2>&1 || true
grep -q "TLS accepté" "$travail/diag.txt" && grep -q "Liaison REFUSÉE" "$travail/diag.txt" && ok "diagnostic : TLS accepté, liaison refusée" || { ko "diagnostic"; tail -20 "$travail/diag.txt"; }
grep -q "getent trouve alice.martin@fullclear.be" "$travail/diag.txt" && ok "diagnostic : employé précis trouvé" || { ko "diagnostic employé"; grep -A2 "Un employé" "$travail/diag.txt"; }

echo
if [ "$echecs" -eq 0 ]; then echo "Essai contrôles annuaire : tous les contrôles sont passés."; else echo "Essai contrôles annuaire : $echecs contrôle(s) en échec."; fi
exit "$echecs"
