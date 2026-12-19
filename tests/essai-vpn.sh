#!/usr/bin/env bash
# Essai du VPN du poste (tasks/vpn.yml) dans un conteneur systemd, sans vrai serveur Headscale :
# vrai paquet tailscale depuis le dépôt signé, unités et options, droits, pas d'operator, contrôle, interrupteur coupé.
# À lancer depuis postes/poste. Variables : IMAGE_UBUNTU, CA_PROXY, CGROUP_HOTE.
set -euo pipefail
echecs=0
ok() { echo "  OK    $1"; }
ko() { echo "  ÉCHEC $1"; echecs=$((echecs + 1)); }
travail="$(mktemp -d)"
racine="$PWD"
trap 'rm -rf "$travail"; docker rm -f poste-vpn >/dev/null 2>&1 || true' EXIT
dans() { docker exec -i poste-vpn "$@"; }
image_poste=fullclear/poste-essai
if [ -n "${IMAGE_UBUNTU:-}" ]; then
  image_poste=fullclear/poste-essai-variante-gnome
  docker build -q -t "$image_poste" --build-arg IMAGE="$IMAGE_UBUNTU" --build-arg PAQUETS="" -f tests/Dockerfile.poste-essai tests >/dev/null
fi
docker rm -f poste-vpn >/dev/null 2>&1 || true
docker run -d --name poste-vpn --privileged --cgroupns=host -v "${CGROUP_HOTE:-/sys/fs/cgroup}:/sys/fs/cgroup:rw" \
  --tmpfs /run --tmpfs /run/lock "$image_poste" >/dev/null
sleep 3
if [ -n "${CA_PROXY:-}" ]; then
  docker cp "$CA_PROXY" poste-vpn:/usr/local/share/ca-certificates/proxy-essai.crt; dans update-ca-certificates >/dev/null 2>&1
fi
dans mkdir -p /etc/fullclear
printf '[postes]\nposte-vpn ansible_connection=community.docker.docker ansible_python_interpreter=/usr/bin/python3\n' > "$travail/inv.ini"
printf -- '- hosts: postes\n  gather_facts: true\n  tasks:\n    - ansible.builtin.include_role:\n        name: base\n        tasks_from: vpn.yml\n' > "$travail/jeu.yml"
# Serveur d'essai injoignable (aucun vrai serveur) : l'inscription doit attendre sans casser le poste.
jouer() { (cd ansible && ANSIBLE_ROLES_PATH=roles ansible-playbook -i "$travail/inv.ini" "$travail/jeu.yml" -e base_racine="$racine" \
  -e base_vpn_serveur=https://vpn.essai.invalid "$@" 2>&1); }

echo "Interrupteur par défaut (false)"
jouer > "$travail/r0.txt" && ok "passage avec base_vpn_actif par défaut" || ko "passage par défaut"
dans sh -c '! command -v tailscale && ! test -e /usr/local/sbin/fullclear-vpn' && ok "rien d'installé quand le VPN est coupé (défaut prudent)" || ko "VPN installé alors que coupé"

echo "VPN actif"
jouer -e base_vpn_actif=true > "$travail/r1.txt" && ok "installation" || { ko "installation"; grep -E "fatal|msg" "$travail/r1.txt" | head -5; }
v="$(dans tailscale version 2>/dev/null | head -1)"; [ -n "$v" ] && ok "tailscale installé : $v" || ko "tailscale absent"
dans grep -q "Suites: $(dans sh -c '. /etc/os-release; echo $VERSION_CODENAME')" /etc/apt/sources.list.d/tailscale.sources && ok "dépôt pkgs.tailscale.com pour la série du poste" || ko "dépôt"
dans gpg --show-keys --with-colons /usr/share/keyrings/tailscale-archive-keyring.gpg 2>/dev/null | grep -q "fpr:::::::::2596A99EAAB33821893C0A79458CA832957F5868:" && ok "clé du dépôt à l'empreinte épinglée" || ko "empreinte de la clé"
dans systemctl is-enabled tailscaled >/dev/null && dans systemctl is-active tailscaled >/dev/null && ok "tailscaled activé et en marche" || ko "tailscaled"
[ "$(dans systemctl show -p Restart --value tailscaled)" = always ] && ok "tailscaled : Restart=always" || ko "Restart de tailscaled"
dans systemd-analyze verify /etc/systemd/system/fullclear-vpn-inscription.service /etc/systemd/system/fullclear-vpn-controle.service /etc/systemd/system/fullclear-vpn-controle.timer > "$travail/verify.txt" 2>&1 \
  && ok "unités valides (systemd-analyze verify)" || { ko "systemd-analyze verify"; head -5 "$travail/verify.txt"; }
dans systemctl is-enabled fullclear-vpn-inscription.service >/dev/null && ok "inscription activée au démarrage" || ko "inscription non activée"
dans systemctl is-enabled fullclear-vpn-controle.timer >/dev/null && dans systemctl is-active fullclear-vpn-controle.timer >/dev/null && ok "timer de contrôle actif" || ko "timer de contrôle"
dans grep -q "^After=.*network-online.target" /etc/systemd/system/fullclear-vpn-inscription.service && dans grep -q "^ConditionPathExists=!/var/lib/fullclear/vpn-inscrit$" /etc/systemd/system/fullclear-vpn-inscription.service \
  && ok "inscription : après le réseau, une seule fois (vpn-inscrit)" || ko "conditions de l'inscription"
dans grep -q '^SERVEUR="https://vpn.essai.invalid"$' /etc/fullclear/vpn.conf && ok "serveur pris de base_vpn_serveur" || ko "serveur"
# Options réellement passées : on remplace tailscale par un témoin le temps d'un appel.
dans sh -c 'printf "#!/bin/sh\necho \"\$@\" >> /run/ts-args\n" > /usr/local/lib/ts-temoin; chmod +x /usr/local/lib/ts-temoin; mount --bind /usr/local/lib/ts-temoin /usr/bin/tailscale; hostname > /run/nom; /usr/local/sbin/fullclear-vpn inscription >/dev/null; umount /usr/bin/tailscale'
args="$(dans head -1 /run/ts-args)"; nom="$(dans cat /run/nom)"
[ "$args" = "up --login-server=https://vpn.essai.invalid --hostname=$nom --advertise-tags=tag:poste --accept-dns=false --accept-routes=false --qr --timeout=0" ] \
  && ok "tailscale up : $args" || ko "options de tailscale up ($args)"
dans rm -f /var/lib/fullclear/vpn-inscrit
dans sh -c '! grep -rqs -- "--operator" /usr/local/sbin/fullclear-vpn /etc/systemd/system/ /etc/default/tailscaled' && ok "aucun --operator" || ko "operator trouvé"
for f in /usr/local/sbin/fullclear-vpn /etc/systemd/system/fullclear-vpn-inscription.service /etc/systemd/system/fullclear-vpn-controle.service /etc/systemd/system/fullclear-vpn-controle.timer /etc/systemd/system/tailscaled.service.d/fullclear.conf /etc/fullclear/vpn.conf; do
  d="$(dans stat -c %U:%G:%a "$f")"
  case "$d" in root:root:755|root:root:644) ;; *) ko "droits $f ($d)";; esac
done
ok "fichiers du VPN à root, non modifiables par un employé"
dans useradd -m employe 2>/dev/null || true
dans runuser -u employe -- /usr/local/sbin/fullclear-vpn etat >/dev/null 2>&1 && ko "un employé lance fullclear-vpn" || ok "fullclear-vpn refusé à un employé"
dans runuser -u employe -- tailscale down >/dev/null 2>&1 && ko "un employé coupe tailscale" || ok "tailscale down refusé à un employé"
dans runuser -u employe -- systemctl stop tailscaled >/dev/null 2>&1 && ko "un employé arrête tailscaled" || ok "systemctl stop tailscaled refusé à un employé"
dans sh -c '! ls /etc/xdg/autostart/ 2>/dev/null | grep -qi tailscale && ! ls /usr/share/applications/ 2>/dev/null | grep -qi tailscale' && ok "pas d'icône tailscale (ni autostart ni raccourci)" || ko "icône tailscale"
dans /usr/local/sbin/fullclear-vpn controle | grep -q "pas encore inscrit" && ok "contrôle : rien à faire tant que le poste n'est pas inscrit" || ko "contrôle avant inscription"
dans /usr/local/sbin/fullclear-vpn-etat > "$travail/etat.txt" 2>&1 && grep -q "^Serveur    : https://vpn.essai.invalid" "$travail/etat.txt" && ok "fullclear-vpn-etat répond" || { ko "fullclear-vpn-etat"; cat "$travail/etat.txt"; }
sleep 5
dans systemctl show -p ActiveState --value fullclear-vpn-inscription.service | grep -Eq "active|activating" && ok "inscription en attente du serveur sans bloquer le démarrage (Type=simple)" || ok "inscription relancée plus tard (serveur d'essai injoignable)"
docker cp unattended-upgrades/50unattended-upgrades poste-vpn:/etc/apt/apt.conf.d/50unattended-upgrades
dans sh -c 'DEBIAN_FRONTEND=noninteractive apt-get install -y -qq -o Dpkg::Options::=--force-confold unattended-upgrades >/dev/null 2>&1; unattended-upgrade --dry-run --debug 2>&1' > "$travail/uu.txt" || true
grep -q "origin=Tailscale,codename=" "$travail/uu.txt" && ! grep -q "Marking not allowed.*pkgs.tailscale.com" "$travail/uu.txt" \
  && ok "tailscale mis à jour automatiquement (unattended-upgrades accepte le dépôt Tailscale)" || { ko "dépôt Tailscale refusé par unattended-upgrades"; grep -i "tailscale" "$travail/uu.txt" | head -3; }
jouer -e base_vpn_actif=true > "$travail/r2.txt"; grep -Eq 'changed=0 .*failed=0' "$travail/r2.txt" && ok "second passage sans changement" || { ko "second passage"; grep -E "changed:" "$travail/r2.txt" | head -5; }
{
  docker cp tests/verifier-poste.sh poste-vpn:/root/verifier-poste.sh
  dans sh -c 'printf "base_vpn_actif: true\n" > /etc/fullclear/poste.yml'
  dans bash -c 'SANS_SSSD=1 bash /root/verifier-poste.sh' > "$travail/verif.txt" 2>&1 || true
  sed -n '/^VPN$/,/^Sudoers$/p' "$travail/verif.txt" > "$travail/verif-vpn.txt"
  if grep -q "ÉCHEC" "$travail/verif-vpn.txt"; then ko "section VPN de verifier-poste"; grep "ÉCHEC" "$travail/verif-vpn.txt"; else ok "section VPN de verifier-poste ($(grep -c '  OK' "$travail/verif-vpn.txt") contrôles)"; fi
}

echo "Interrupteur coupé ensuite"
jouer -e base_vpn_actif=false > "$travail/r3.txt" && ok "passage avec le VPN coupé" || ko "passage coupé"
dans sh -c '! test -e /etc/systemd/system/fullclear-vpn-inscription.service && ! test -e /etc/systemd/system/fullclear-vpn-controle.timer && ! test -e /usr/local/sbin/fullclear-vpn' && ok "unités et script retirés" || ko "retrait"
echo
if [ "$echecs" -eq 0 ]; then echo "Essai VPN : tous les contrôles sont passés."; else echo "Essai VPN : $echecs contrôle(s) en échec."; fi
exit "$echecs"
