#!/usr/bin/env bash
# Essai de l'installation SANS RÉSEAU (ISO HORS_LIGNE=oui), dans des conteneurs Ubuntu 26.04 avec systemd :
#  1. autoinstall.yaml : geoip coupé, repli offline-install, aucun paquet à télécharger, commande hors ligne ;
#  2. pool local (outils/preparer-paquets.sh), puis hors-ligne/preparer-cible.sh avec le conteneur COUPÉ du réseau :
#     Ansible, curl, git, Clevis installés depuis le pool seul ; règle polkit, menu Wi-Fi, finalisation posés ;
#     rien n'est fait sur une ISO sans HORS_LIGNE ;
#  3. premier démarrage sans réseau : reporté seul, sans rien bloquer ; finalisation en attente du réseau ; compte
#     « install » utilisable hors ligne ;
#  4. (ESSAI_FINALISATION=1, long) retour du réseau : rôle base complet, état « termine », service désactivé ;
#  5. règle polkit (écrans de connexion et groupe sudo seulement) et menu fullclear-wifi (faux nmcli).
# Non essayé ici : le vrai installateur (subiquity), le vrai Wi-Fi, GDM et LightDM, l'initramfs.
# À lancer depuis postes/poste. Variables : IMAGE_UBUNTU, CA_PROXY, CGROUP_HOTE.
set -euo pipefail
racine="$PWD"
echecs=0
ok() { echo "  OK    $1"; }
ko() { echo "  ÉCHEC $1"; echecs=$((echecs + 1)); }
travail="$(mktemp -d)"
trap 'rm -rf "$travail"; [ "${GARDER:-0}" = 1 ] || docker rm -f poste-hl tang-hl >/dev/null 2>&1 || true' EXIT
dans() { docker exec -i poste-hl "$@"; }
IMAGE_BASE="${IMAGE_UBUNTU:-public.ecr.aws/ubuntu/ubuntu:26.04}"
image="fullclear/poste-essai"
docker build -q -t "$image" --build-arg IMAGE="$IMAGE_BASE" -f tests/Dockerfile.poste-essai tests >/dev/null
PHRASE="fullclear-installation-temporaire"
SECOURS="essai-cle-secours-hors-ligne-0123456789"
ADMIN_MDP="Essai-Admin-Hors-Ligne-1"
CLE="ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIEssaiEssaiEssaiEssaiEssaiEssaiEssaiEssai1 essai@poste"

echo "1. autoinstall.yaml"
python3 -I - autoinstall.yaml <<'PY' && ok "geoip coupé, repli offline-install, aucune section packages, commande hors ligne" || ko "autoinstall.yaml"
import sys, yaml
a = yaml.safe_load(open(sys.argv[1]))["autoinstall"]
assert a["apt"]["geoip"] is False, "geoip"
assert a["apt"]["fallback"] == "offline-install", "fallback"
assert "packages" not in a, "packages"
assert any("hors-ligne/preparer-cible.sh" in c for c in a["late-commands"]), "late-command"
PY

echo "2. Pool local et préparation du système installé, sans réseau"
docker network inspect essai-postes >/dev/null 2>&1 || docker network create essai-postes >/dev/null
docker rm -f poste-hl tang-hl >/dev/null 2>&1 || true
for c in tang-hl poste-hl; do
  docker run -d --name "$c" --network essai-postes --privileged --cgroupns=host \
    -v "${CGROUP_HOTE:-/sys/fs/cgroup}:/sys/fs/cgroup:rw" --tmpfs /run --tmpfs /run/lock "$image" >/dev/null
done
sleep 4
for c in tang-hl poste-hl; do
  if [ -n "${CA_PROXY:-}" ]; then docker cp "$CA_PROXY" "$c":/usr/local/share/ca-certificates/proxy-essai.crt; fi
  docker exec "$c" bash -c 'update-ca-certificates >/dev/null 2>&1; apt-get update -qq >/dev/null 2>&1'
done
# Pool : fabriqué comme par preparer-iso.sh (conteneur ubuntu:26.04, réseau ouvert).
mkdir -p "$travail/cdrom/fullclear"
docker cp outils/preparer-paquets.sh poste-hl:/root/preparer-paquets.sh
if dans bash /root/preparer-paquets.sh /root/pool > "$travail/pool.txt" 2>&1; then ok "$(tail -1 "$travail/pool.txt")"; else ko "pool"; tail -5 "$travail/pool.txt"; fi
docker cp poste-hl:/root/pool "$travail/cdrom/fullclear/paquets"
rsync -a --exclude tests/ --exclude .git "$racine/" "$travail/cdrom/fullclear/poste/"
docker exec tang-hl bash -c '
  DEBIAN_FRONTEND=noninteractive apt-get install -y -qq tang jose nginx >/dev/null 2>&1; systemctl enable --now tangd.socket >/dev/null 2>&1
  cd /root && openssl req -x509 -newkey rsa:2048 -nodes -days 2 -subj "/CN=Autorite essai" -keyout ca.key -out ca.crt 2>/dev/null
  openssl req -newkey rsa:2048 -nodes -subj "/CN=tang-hl" -keyout s.key -out s.csr 2>/dev/null
  printf "subjectAltName=DNS:tang-hl\n" > e.cnf
  openssl x509 -req -in s.csr -CA ca.crt -CAkey ca.key -CAcreateserial -days 2 -extfile e.cnf -out s.crt 2>/dev/null
  printf "server { listen 443 ssl; ssl_certificate /root/s.crt; ssl_certificate_key /root/s.key; location / { proxy_pass http://127.0.0.1:80; } }\n" > /etc/nginx/sites-enabled/default
  systemctl restart nginx'
thp="$(docker exec tang-hl tang-show-keys 80 | head -1)"
[ -n "$thp" ] && ok "Tang prêt (empreinte $thp)" || ko "Tang prêt"
docker cp tang-hl:/root/ca.crt "$travail/ca-tang.crt" && docker cp "$travail/ca-tang.crt" poste-hl:/usr/local/share/ca-certificates/ca-tang.crt
dans bash -c 'update-ca-certificates >/dev/null 2>&1; apt-get install -y -qq util-linux >/dev/null 2>&1; echo "127.0.0.1 postes.fullclear.be" >> /etc/hosts'
printf 'TANG_URL="https://tang-hl"\nTANG_HOTE="tang-hl"\nTANG_THP="%s"\nHORS_LIGNE="oui"\n' "$thp" > "$travail/cdrom/fullclear/poste/premier-demarrage/tang.conf"
echo 0123456789abcdef0123456789abcdef01234567 > "$travail/cdrom/fullclear/poste/COMMIT"
docker cp "$travail/cdrom" poste-hl:/cdrom
for p in ansible-core curl git clevis clevis-luks jose cryptsetup; do
  dans dpkg -s "$p" >/dev/null 2>&1 && ko "$p déjà présent avant l'essai (l'essai ne prouverait rien)"
done

echo "   Coupure du réseau"
docker network disconnect essai-postes poste-hl
dans bash -c 'ip route show default 2>/dev/null | grep -q .' && ko "le conteneur a encore une route par défaut" || ok "conteneur sans route par défaut"
# ISO sans HORS_LIGNE : rien n'est fait.
sed 's/^HORS_LIGNE=.*/HORS_LIGNE="non"/' "$travail/cdrom/fullclear/poste/premier-demarrage/tang.conf" > "$travail/tang-non.conf"
dans bash -c 'mkdir -p /root/cdrom-non/fullclear && cp -r /cdrom/fullclear/poste /root/cdrom-non/fullclear/ && mkdir -p /root/cible-non'
docker cp "$travail/tang-non.conf" poste-hl:/root/cdrom-non/fullclear/poste/premier-demarrage/tang.conf
dans env FC_SOURCE=/root/cdrom-non/fullclear FC_CIBLE=/root/cible-non FC_EN_CIBLE=env sh /root/cdrom-non/fullclear/poste/hors-ligne/preparer-cible.sh > "$travail/non.txt" 2>&1 \
  && [ -z "$(dans ls -A /root/cible-non)" ] && ok "ISO sans HORS_LIGNE : rien n'est fait" || { ko "ISO sans HORS_LIGNE"; cat "$travail/non.txt"; }
# Comme autoinstall.yaml : dossier copié, service du premier démarrage installé et activé, puis preparer-cible.sh.
dans bash -c 'mkdir -p /usr/share/fullclear /etc/fullclear && cp -r /cdrom/fullclear/poste /usr/share/fullclear/poste && chmod 700 /etc/fullclear
  cp /cdrom/fullclear/poste/premier-demarrage/fullclear-premier-demarrage.service /etc/systemd/system/
  touch /etc/fullclear/premier-demarrage; systemctl enable fullclear-premier-demarrage.service >/dev/null 2>&1'
debut=$(date +%s)
if dans env FC_CIBLE=/ FC_EN_CIBLE=env sh /cdrom/fullclear/poste/hors-ligne/preparer-cible.sh > "$travail/cible.txt" 2>&1; then
  ok "preparer-cible.sh sans réseau en $(( $(date +%s) - debut )) s"
else ko "preparer-cible.sh"; tail -15 "$travail/cible.txt"; fi
for p in ansible-core curl git clevis clevis-luks clevis-dracut jose cryptsetup; do
  dans dpkg -s "$p" >/dev/null 2>&1 || ko "$p non installé depuis le pool"
done
ok "Ansible, curl, git, Clevis, jose, cryptsetup installés depuis le pool seul"
dans test ! -e /var/cache/fullclear-paquets && ok "copie du pool retirée du système" || ko "copie du pool restée"
dans grep -rqs fullclear-paquets /etc/apt/sources.list /etc/apt/sources.list.d && ko "pool laissé dans les sources apt" || ok "aucune source apt « trusted » laissée sur le poste"
for f in /etc/polkit-1/rules.d/50-fullclear-wifi-connexion.rules /usr/local/sbin/fullclear-wifi /usr/local/sbin/fullclear-finalisation \
         /etc/systemd/system/fullclear-finalisation.service /etc/fullclear/hors-ligne; do
  dans test -e "$f" || ko "$f absent"
done
dans systemctl is-enabled fullclear-wifi-console.service >/dev/null 2>&1 && ok "règle polkit, menu Wi-Fi (console 6 activée), finalisation posés" || ko "console Wi-Fi activée"
dans grep -q network-online /etc/systemd/system/fullclear-premier-demarrage.service && ko "premier démarrage attend encore le réseau" || ok "premier démarrage sans attente de network-online"
for u in fullclear-finalisation.service fullclear-wifi-console.service; do
  dans systemd-analyze verify "/etc/systemd/system/$u" > "$travail/v.txt" 2>&1 || true
  grep -v -e "not found" -e "plymouth" "$travail/v.txt" | grep -q . && ko "$u : $(head -2 "$travail/v.txt")" || ok "$u : unité valide"
done

echo "3. Premier démarrage sans réseau : ne bloque rien"
# Compte d'installation « install » créé par l'installateur (FC_INSTALL_MDP), avec les groupes de subiquity.
dans bash -c "for g in adm cdrom dip lpadmin plugdev sudo users; do getent group \$g >/dev/null || groupadd -r \$g; done
  useradd -m -s /bin/bash -G adm,cdrom,dip,lpadmin,plugdev,sudo,users install && echo 'install:$ADMIN_MDP' | chpasswd"
debut=$(date +%s)
dans script -qec "bash /usr/share/fullclear/poste/premier-demarrage/premier-demarrage.sh" /dev/null < /dev/null > "$travail/pd.txt" 2>&1 || true
duree=$(( $(date +%s) - debut ))
grep -q "premier démarrage reporté" "$travail/pd.txt" && [ "$duree" -le 40 ] && ok "premier démarrage reporté seul en $duree s (écran de connexion ensuite)" || { ko "premier démarrage sans réseau ($duree s)"; tail -5 "$travail/pd.txt"; }
dans test -e /etc/fullclear/premier-demarrage && ok "premier démarrage gardé pour plus tard (câble)" || ko "drapeau du premier démarrage"
dans systemctl is-enabled fullclear-finalisation.service >/dev/null 2>&1 && ok "finalisation activée" || ko "finalisation activée"
dans systemctl start --no-block fullclear-finalisation.service; sleep 8
dans grep -q '^resultat=attente' /var/lib/fullclear/finalisation/etat && ok "finalisation en attente du réseau (état lisible)" || ko "état d'attente ($(dans cat /var/lib/fullclear/finalisation/etat 2>&1 | tr '\n' ' '))"
dans runuser -u nobody -- /usr/local/sbin/fullclear-finalisation etat > "$travail/etat.txt" 2>&1 && grep -q "installation  à faire" "$travail/etat.txt" \
  && ok "fullclear-finalisation etat lisible sans droits" || { ko "commande d'état"; cat "$travail/etat.txt"; }
{ sleep 3; printf '%s\n' "$ADMIN_MDP"; } | dans runuser -u nobody -- script -qec "su install -c 'id -un'" /dev/null > "$travail/su.txt" 2>&1 || true
grep -q 'install' "$travail/su.txt" && ! grep -q "Authentication failure" "$travail/su.txt" && ok "compte install utilisable hors ligne" || { ko "connexion install hors ligne"; cat "$travail/su.txt"; }
dans systemctl stop fullclear-finalisation.service

if [ "${ESSAI_FINALISATION:-0}" = 1 ]; then
  echo "4. Premier réseau : rôle base complet (long)"
  dans bash -c 'mkdir -p /etc/systemd/system/fullclear-finalisation.service.d && printf "[Service]\nEnvironment=FC_PAUSE_RESEAU=3 FC_PAUSE_ECHEC=15 FC_ESSAIS_MISE_A_JOUR=1\nEnvironment=\"FC_OPTIONS_ESSAI=--sans-artcraft --sans-bureautique\"\n" > /etc/systemd/system/fullclear-finalisation.service.d/essai.conf; systemctl daemon-reload'
  docker network connect essai-postes poste-hl
  dans systemctl start --no-block fullclear-finalisation.service
  for _ in $(seq 180); do dans test -e /var/lib/fullclear/finalisation/termine && break; sleep 5; done
  dans test -e /var/lib/fullclear/finalisation/termine && ok "finalisation terminée" || { ko "finalisation"; dans cat /var/lib/fullclear/finalisation/historique; }
  dans systemctl is-enabled fullclear-finalisation.service >/dev/null 2>&1 && ko "service désactivé" || ok "service désactivé"
  dans getent passwd fcadmin >/dev/null && ko "fcadmin créé sans mot de passe" || ok "aucun compte fcadmin créé"
fi

echo "5. Wi-Fi"
docker network connect essai-postes poste-hl 2>/dev/null || true
dans bash -c 'DEBIAN_FRONTEND=noninteractive apt-get install -y -qq --no-install-recommends network-manager >/dev/null 2>&1
  for u in gdm-greeter-2 lightdm marie; do id "$u" >/dev/null 2>&1 || useradd -r -M "$u"; done; systemctl restart polkit 2>/dev/null || true'
for u in gdm-greeter-2 lightdm install marie; do
  pid="$(dans bash -c "runuser -u $u -- sleep 60 >/dev/null 2>&1 & sleep 1; pgrep -u $u -n sleep")"
  if dans pkcheck --action-id org.freedesktop.NetworkManager.settings.modify.system --process "$pid" >/dev/null 2>&1; then r=oui; else r=non; fi
  if dans pkcheck --action-id org.freedesktop.NetworkManager.sleep-wake --process "$pid" >/dev/null 2>&1; then r2=oui; else r2=non; fi
  case "$u" in
    marie) [ "$r" = non ] && ok "$u (employé hors écran de connexion) : pas de connexion système" || ko "$u autorisé" ;;
    *) [ "$r" = oui ] && [ "$r2" = non ] && ok "$u : connexion Wi-Fi système autorisée, rien d'autre" || ko "$u : modify.system=$r sleep-wake=$r2" ;;
  esac
done
cat > "$travail/faux-nmcli" <<'EOF'
#!/bin/bash
echo "$*" >> /root/nmcli.log
case "$*" in
  "-t -f STATE general") echo disconnected ;;
  *"device wifi list"*) printf 'Bureau\\:FC:82:WPA2\nInvites:40:\nBureau\\:FC:30:WPA2\n' ;;
esac
EOF
docker cp "$travail/faux-nmcli" poste-hl:/root/faux-nmcli && dans chmod 755 /root/faux-nmcli
printf '1\nq\n' | dans env FC_NMCLI=/root/faux-nmcli /usr/local/sbin/fullclear-wifi > "$travail/wifi.txt" 2>&1 || true
grep -q "1. Bureau:FC" "$travail/wifi.txt" && grep -q "2. Invites" "$travail/wifi.txt" && ok "menu Wi-Fi : réseaux listés une fois chacun (nom avec « : »)" || { ko "liste Wi-Fi"; cat "$travail/wifi.txt"; }
dans grep -qx -- "--ask device wifi connect Bureau:FC" /root/nmcli.log && ok "connexion par nmcli --ask (mot de passe jamais en argument)" || { ko "appel nmcli"; dans cat /root/nmcli.log; }
dans runuser -u nobody -- /usr/local/sbin/fullclear-wifi >/dev/null 2>&1 && ko "fullclear-wifi accepté sans root" || ok "fullclear-wifi refusé sans root"

echo
if [ "$echecs" -eq 0 ]; then echo "Essai hors ligne : tous les contrôles sont passés."; else echo "Essai hors ligne : $echecs contrôle(s) en échec."; fi
exit "$echecs"
