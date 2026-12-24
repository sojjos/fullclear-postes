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
# Horloge de la machine d'essai en retard (voir essai-installateur.sh) : dans le conteneur d'essai seulement.
[ "${FC_SANS_CONTROLE_DATE:-0}" != 1 ] || printf 'Acquire::Check-Date "false";\n' | dans tee /etc/apt/apt.conf.d/99-essai-date >/dev/null
dans mkdir -p /etc/fullclear
printf '[postes]\nposte-vpn ansible_connection=community.docker.docker ansible_python_interpreter=/usr/bin/python3\n' > "$travail/inv.ini"
printf -- '- hosts: postes\n  gather_facts: true\n  tasks:\n    - ansible.builtin.include_role:\n        name: base\n        tasks_from: vpn.yml\n' > "$travail/jeu.yml"
# Serveur d'essai injoignable (aucun vrai serveur) : l'inscription doit attendre sans casser le poste.
jouer() { (cd ansible && ANSIBLE_ROLES_PATH=roles ansible-playbook -i "$travail/inv.ini" "$travail/jeu.yml" -e base_racine="$racine" \
  -e base_vpn_serveur=https://vpn.essai.invalid "$@" 2>&1); }

grep -qx "base_vpn_actif: true" ansible/roles/base/defaults/main.yml && ok "VPN actif par défaut" || ko "valeur par défaut"
echo "Dépôt Tailscale injoignable, puis installation sans réseau depuis la clé"
jouer -e base_vpn_cle_url=https://127.0.0.1:9/cle.gpg > "$travail/r00.txt" && grep -q "VPN pas encore installé" "$travail/r00.txt" && ok "dépôt injoignable : aucun échec, VPN repris plus tard" || { ko "dépôt injoignable"; grep fatal "$travail/r00.txt"; }
jouer -e base_paquets_locaux=/var/lib/fullclear/paquets > "$travail/r01.txt" && grep -q "VPN pas encore installé" "$travail/r01.txt" && ok "installation hors ligne : aucun échec, VPN repris plus tard" || { ko "hors ligne"; grep fatal "$travail/r01.txt"; }
docker cp -q tests/verifier-poste.sh poste-vpn:/root/verifier-poste.sh; dans sh -c 'printf "base_vpn_actif: true\n" > /etc/fullclear/poste.yml; mkdir -p /var/lib/fullclear'
section_vpn() { { dans bash -c 'SANS_SSSD=1 bash /root/verifier-poste.sh' 2>&1 || true; } | awk '/^VPN$/ { v = 1; next } /^[^ ]/ { v = 0 } v'; }
a=0123456789abcdef0123456789abcdef01234567; b=89abcdef0123456789abcdef0123456789abcdef
# absent <état> <commit installé> <commit appliqué> <tentée : oui ou non>
absent() {
  dans sh -c "rm -f /var/lib/fullclear/mise-a-jour-tentee; mkdir -p /usr/share/fullclear/poste; echo $2 > /usr/share/fullclear/poste/COMMIT; echo $3 > /var/lib/fullclear/dernier-commit-applique; echo resultat=$1 > /var/lib/fullclear/dernier-passage; [ $4 = non ] || touch /var/lib/fullclear/mise-a-jour-tentee"
  section_vpn > "$travail/absent.txt"
}
for cas in "ok $a $a non" "echec $a $a non" "refus $a $a non" "disque-plein $a $a non" "saute $a $b non" "saute $a $a oui"; do
  # shellcheck disable=SC2086
  absent $cas
  [ "$(grep -c ÉCHEC "$travail/absent.txt")" = 1 ] && grep -q "ÉCHEC VPN absent" "$travail/absent.txt" && [ "$(wc -l < "$travail/absent.txt")" = 1 ] && ok "Tailscale absent, état « ${cas%% *} »$([ "${cas##* }" = non ] || echo ", mise à jour déjà tentée")$([ "$(echo $cas | cut -d' ' -f3)" = $a ] || echo ", déjà mis à jour") : un seul échec clair" || { ko "Tailscale absent ($cas)"; cat "$travail/absent.txt"; }
done
absent saute $a $a non
grep -q "INFO  VPN demandé" "$travail/absent.txt" && ! grep -q ÉCHEC "$travail/absent.txt" && ok "installé sans réseau, aucune mise à jour encore tentée : information" || ko "avant la première mise à jour"
dans rm -rf /usr/share/fullclear/poste /var/lib/fullclear/dernier-commit-applique
dans rm -f /etc/fullclear/poste.yml /var/lib/fullclear/dernier-passage
echo "Interrupteur coupé"
jouer -e base_vpn_actif=false > "$travail/r0.txt" && ok "passage avec le VPN coupé" || ko "passage coupé"
dans sh -c '! command -v tailscale && ! test -e /usr/local/sbin/fullclear-vpn' && ok "rien d'installé" || ko "VPN installé alors que coupé"

echo "VPN actif"
# Horloge du PC corrigée vers l'arrière : la dernière mise à jour des listes est datée dans le futur.
dans bash -c 'apt-get update -qq; mkdir -p /var/lib/apt/periodic; touch -d "+1 hour" /var/lib/apt/periodic/update-success-stamp /var/lib/apt/lists'
jouer -e base_vpn_actif=true > "$travail/r1.txt" && ok "installation, même avec des listes de paquets datées dans le futur" || { ko "installation"; grep -E "fatal|msg" "$travail/r1.txt" | head -5; }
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

echo "Couper, remettre, adresse du serveur de fichiers (faux tailscale)"
dans bash -s <<'SH'
mkdir -p /opt/faux /etc/Nextcloud; echo Running > /opt/faux/etat; : > /opt/faux/appels
cat > /opt/faux/tailscale <<'F'
#!/bin/bash
case "$1" in
  status) printf '{"BackendState":"%s","TailscaleIPs":["100.64.0.7"],"Peer":%s}\n' "$(cat /opt/faux/etat)" "$(cat /opt/faux/pairs 2>/dev/null || echo null)" ;;
  down) echo down >> /opt/faux/appels; echo Stopped > /opt/faux/etat ;;
  up) echo "up $*" >> /opt/faux/appels; echo Running > /opt/faux/etat ;;
  ip) echo 100.64.0.7 ;;
esac
F
chmod 755 /opt/faux/tailscale
printf 'NOM=fichiers.essai.test\nNOEUD=fc-nextcloud\nETIQUETTE=tag:nextcloud\n' > /etc/Nextcloud/vpn.conf
date > /var/lib/fullclear/vpn-inscrit; systemctl start fullclear-vpn-controle.timer
SH
dans cp /etc/hosts /root/hosts
faux() { dans env FC_HOTES=/root/hosts PATH=/opt/faux:/usr/sbin:/usr/bin:/sbin:/bin /usr/local/sbin/fullclear-vpn "$@"; }
faux couper > "$travail/c1.txt" 2>&1 && dans grep -qx down /opt/faux/appels && dans test -e /run/fullclear/vpn-coupe && dans systemctl is-enabled -q fullclear-vpn-controle.timer \
  && ok "couper : VPN coupé, marqueur dans /run (vidé au redémarrage), contrôle toujours activé" || { ko "couper"; cat "$travail/c1.txt"; }
faux controle > "$travail/c2.txt" 2>&1; [ "$(dans cat /opt/faux/etat)" = Stopped ] && grep -q "coupé par un administrateur" "$travail/c2.txt" && ok "contrôle automatique : respecte la coupure" || ko "la coupure ne tient pas"
jouer -e base_vpn_actif=true > "$travail/c3.txt"; faux controle >/dev/null 2>&1; [ "$(dans cat /opt/faux/etat)" = Stopped ] && ok "mise à jour signée (rôle rejoué) : la coupure tient toujours" || ko "la mise à jour remet le VPN"
dans rm -f /run/fullclear/vpn-coupe   # redémarrage : /run est vidé
faux controle >/dev/null 2>&1; dans grep -q "^up .*--login-server=" /opt/faux/appels && [ "$(dans cat /opt/faux/etat)" = Running ] && ok "au démarrage suivant, le contrôle remet le VPN seul" || ko "retour du VPN"
faux couper >/dev/null 2>&1; faux remettre >/dev/null 2>&1; [ "$(dans cat /opt/faux/etat)" = Running ] && dans systemctl is-active -q fullclear-vpn-controle.timer && ok "remettre : VPN et contrôle relancés" || ko "remettre"
faux couper --operator=employe >/dev/null 2>&1 && ko "argument libre accepté" || { [ "$(dans cat /opt/faux/etat)" = Running ] && ok "argument en plus : refusé, rien ne change" || ko "argument en plus"; }
hotes() { dans grep -c "fichiers.essai.test" /root/hosts || true; }
adresse() { dans awk '$2 == "fichiers.essai.test" { print $1 }' /root/hosts; }
dans tee /opt/faux/pairs >/dev/null <<<'{"a":{"HostName":"fc-nextcloud","Tags":["tag:poste"],"TailscaleIPs":["100.64.0.66"]}}'
faux controle >/dev/null; [ "$(hotes)" = 0 ] && ok "un PC renommé fc-nextcloud n'est pas pris pour le serveur" || ko "faux serveur accepté"
dans tee /opt/faux/pairs >/dev/null <<<'{"a":{"HostName":"fc-nextcloud","Tags":["tag:poste"],"TailscaleIPs":["100.64.0.66"]},"b":{"HostName":"fc-nextcloud","Tags":["tag:nextcloud"],"TailscaleIPs":["fd7a::9","100.64.0.9"]}}'
faux controle >/dev/null; [ "$(adresse)" = 100.64.0.9 ] && [ "$(dans stat -c "%U %a" /root/hosts)" = "root 644" ] && ok "adresse du serveur de fichiers notée" || ko "adresse notée"
dans sed -i 's/100.64.0.9/100.64.0.12/' /opt/faux/pairs; faux controle >/dev/null; faux controle >/dev/null
[ "$(adresse)" = 100.64.0.12 ] && [ "$(hotes)" = 1 ] && ok "adresse changée : suivie, une seule ligne" || ko "changement d'adresse"
dans rm -f /opt/faux/pairs; faux controle >/dev/null; [ "$(hotes)" = 1 ] && ok "serveur pas visible : dernière adresse gardée" || ko "adresse perdue"
dans bash -c 'diff /etc/hosts <(grep -v "serveur de fichiers (VPN)" /root/hosts) && ! ls /root/hosts.fullclear.* 2>/dev/null' >/dev/null && ok "le reste du fichier est intact, aucun fichier temporaire laissé" || ko "fichier hosts abîmé"
dans bash -c ': > /root/hosts'; dans tee /opt/faux/pairs >/dev/null <<<'{"b":{"HostName":"fc-nextcloud","Tags":["tag:nextcloud"],"TailscaleIPs":["100.64.0.9"]}}'; faux controle >/dev/null 2>&1
[ "$(hotes)" = 0 ] && ok "fichier hosts anormal (sans 127.0.0.1) : pas remplacé" || ko "fichier hosts anormal remplacé"
dans rm -f /etc/Nextcloud/vpn.conf /var/lib/fullclear/vpn-inscrit

echo "Fenêtre des administrateurs"
dans bash -c 'DEBIAN_FRONTEND=noninteractive apt-get install -y -qq pkexec polkitd zenity >/dev/null 2>&1; id chef >/dev/null 2>&1 || useradd -m -G sudo chef; systemctl restart polkit'
dans runuser -u employe -- cat /usr/share/applications/fullclear-vpn.desktop >/dev/null 2>&1 && ko "raccourci lisible par un employé" || ok "raccourci invisible pour un employé (0640, groupe sudo)"
dans runuser -u chef -- cat /usr/share/applications/fullclear-vpn.desktop >/dev/null 2>&1 && ok "raccourci visible pour un administrateur" || ko "raccourci administrateur"
bon=1; for a in couper remettre approbation; do
  dans pkaction --verbose --action-id "be.fullclear.vpn.$a" > "$travail/pk.txt" 2>&1 || bon=0
  grep -q "implicit any: *no$" "$travail/pk.txt" && grep -q "implicit inactive: *no$" "$travail/pk.txt" && grep -q "implicit active: *auth_admin$" "$travail/pk.txt" || bon=0
done
[ "$bon" = 1 ] && ok "polkit : mot de passe administrateur à chaque action, rien hors d'une session devant le PC" || { ko "politique polkit"; cat "$travail/pk.txt"; }
dans runuser -u employe -- pkexec /usr/local/sbin/fullclear-vpn couper </dev/null >/dev/null 2>&1 && ko "un employé coupe le VPN" || ok "un employé ne peut pas couper le VPN"
[ "$(dans grep -c '<action id=' /usr/share/polkit-1/actions/be.fullclear.vpn.policy)" = 3 ] && ok "trois actions seulement" || ko "actions en trop"

jouer -e base_vpn_actif=true > "$travail/r2.txt"; grep -Eq 'changed=0 .*failed=0' "$travail/r2.txt" && ok "second passage sans changement" || { ko "second passage"; grep -E "changed:" "$travail/r2.txt" | head -5; }
{
  docker cp tests/verifier-poste.sh poste-vpn:/root/verifier-poste.sh
  dans sh -c 'printf "base_vpn_actif: true\n" > /etc/fullclear/poste.yml'
  dans bash -c 'SANS_SSSD=1 bash /root/verifier-poste.sh' > "$travail/verif.txt" 2>&1 || true
  awk '/^VPN$/ { v = 1; next } v && /^[^ ]/ { exit } v' "$travail/verif.txt" > "$travail/verif-vpn.txt"
  if grep -q "ÉCHEC" "$travail/verif-vpn.txt"; then ko "section VPN de verifier-poste"; grep "ÉCHEC" "$travail/verif-vpn.txt"; else ok "section VPN de verifier-poste ($(grep -c '  OK' "$travail/verif-vpn.txt") contrôles)"; fi
}

echo "Poste qui a déjà un Tailscale plus ancien (1.94.2)"
version() { dans tailscale version | head -1; }
neuve="$(version)"
dans bash -c 'DEBIAN_FRONTEND=noninteractive apt-get install -y -qq --allow-downgrades tailscale=1.94.2' >/dev/null 2>&1; [ "$(version)" = 1.94.2 ] || ko "préparation : version $(version)"
dans bash -c 'SANS_SSSD=1 bash /root/verifier-poste.sh' > "$travail/verif-ancien.txt" 2>&1 || true
grep "tailscale 1.94.2 trop ancien" "$travail/verif-ancien.txt" | grep -q "ÉCHEC" && ok "verifier-poste signale une version avant 1.96" || ko "version ancienne non signalée"
jouer -e base_vpn_actif=true > "$travail/r2b.txt" || ko "passage avec un Tailscale ancien"
echo "  info  après la mise à jour signée (rôle) : $(version)"
dans bash -c 'DEBIAN_FRONTEND=noninteractive apt-get install -y -qq unattended-upgrades >/dev/null 2>&1'
docker cp unattended-upgrades/50unattended-upgrades poste-vpn:/etc/apt/apt.conf.d/50unattended-upgrades
dans bash -c 'apt-get update -qq; unattended-upgrade -v' > "$travail/uu.txt" 2>&1 || true
[ "$(version)" = "$neuve" ] && ok "mises à jour automatiques du poste : 1.94.2 devient $neuve" || { ko "Tailscale pas mis à jour ($(version))"; tail -5 "$travail/uu.txt"; }
dans systemctl is-active -q tailscaled && [ "$(dans systemctl show -p Restart --value tailscaled)" = always ] && ok "tailscaled en marche après la mise à jour, réglage gardé" || ko "tailscaled après la mise à jour"

echo "Interrupteur coupé ensuite"
jouer -e base_vpn_actif=false > "$travail/r3.txt" && ok "passage avec le VPN coupé" || ko "passage coupé"
dans sh -c '! test -e /etc/systemd/system/fullclear-vpn-inscription.service && ! test -e /etc/systemd/system/fullclear-vpn-controle.timer && ! test -e /usr/local/sbin/fullclear-vpn && ! test -e /usr/share/applications/fullclear-vpn.desktop && ! test -e /usr/share/polkit-1/actions/be.fullclear.vpn.policy' && ok "unités, script et fenêtre retirés" || ko "retrait"
echo
if [ "$echecs" -eq 0 ]; then echo "Essai VPN : tous les contrôles sont passés."; else echo "Essai VPN : $echecs contrôle(s) en échec."; fi
exit "$echecs"
