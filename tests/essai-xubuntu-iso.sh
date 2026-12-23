#!/usr/bin/env bash
# Vraie session XFCE sur le VRAI système de l'ISO officielle Xubuntu 26.04 (mêmes paquets, mêmes versions) : vrai LightDM,
# identifiant et mot de passe tapés au clavier, vraie barre XFCE, vrai agent polkit. Seul l'écran est virtuel (Xvfb).
#  1. rôle base complet, avec SSSD, VPN et dossiers partagés ;
#  2. compte « install » : fond, agent polkit, fenêtre « VPN Full Clear » et mot de passe administrateur ;
#  3. employée de l'annuaire d'essai : dossiers en français, trousseau, client Nextcloud dans la barre, vrai serveur d'essai ;
#  4. même employée hors ligne (annuaire et serveur de fichiers coupés), puis retour du serveur ;
#  5. RustDesk sous X11 : image, souris et clavier depuis un autre conteneur, puis écran de connexion.
# Non essayé ici : vrai serveur VPN (tailscale remplacé par un témoin), authentik (accord du navigateur joué par un script),
# serveur RustDesk (connexion directe), carte graphique, Wi-Fi, installateur (voir essai-disque-xubuntu.sh).
# À lancer en root depuis postes/poste, sans autre gros essai en même temps. Variables :
#   ISO_XUBUNTU    ISO officielle déjà vérifiée (SHA256SUMS signé), pour fabriquer l'image ; sinon l'image doit exister
#   IMAGE_XUBUNTU  nom de l'image (défaut fullclear/xubuntu-desktop-iso:26.04.1)
#   IMAGE_NEXTCLOUD, CA_PROXY, CGROUP_HOTE comme les autres essais ; CAPTURES : dossier où garder les captures d'écran
# Aucun vrai secret : mots de passe factices.
set -euo pipefail
racine="$PWD"; echecs=0
ok() { echo "  OK    $1"; }
ko() { echo "  ÉCHEC $1"; echecs=$((echecs + 1)); }
travail="$(mktemp -d)"; captures="${CAPTURES:-$travail}"; mkdir -p "$captures"
fin() {
  for m in "$travail/s" "$travail/l2" "$travail/l1"; do if mountpoint -q "$m"; then umount "$m" || true; fi; done
  [ "${GARDER:-0}" = 1 ] || docker rm -f poste-xub nc-xub rd-xub >/dev/null 2>&1 || true
  rm -rf --one-file-system "$travail"
}
trap fin EXIT
dans() { docker exec -i poste-xub "$@"; }
occ() { docker exec -u www-data -e OC_PASS="${MDP:-}" -e NC_PASS="${MDP:-}" nc-xub php occ "$@"; }
attendre() { local n="$1"; shift; for _ in $(seq "$n"); do "$@" >/dev/null 2>&1 && return 0; sleep 1; done; return 1; }
IMAGE_XUBUNTU="${IMAGE_XUBUNTU:-fullclear/xubuntu-desktop-iso:26.04.1}"
A=alice.martin@fullclear.be; ADMIN_MDP=Essai-Admin-Hors-Ligne-1; ALICE_MDP=Essai-Alice-1; RD_MDP=Essai-RustDesk-7; NOM=fichiers.essai.test
X="env DISPLAY=:0 XAUTHORITY=/var/run/lightdm/root/:0"

echo "0. Système de l'ISO Xubuntu"
if [ -n "${ISO_XUBUNTU:-}" ]; then
  mkdir -p "$travail"/{l1,l2,s}
  for c in minimal minimal.standard; do xorriso -osirrox on -indev "$ISO_XUBUNTU" -extract "/casper/$c.squashfs" "$travail/$c.squashfs" >/dev/null 2>&1; done
  mount -t squashfs -o loop,ro "$travail/minimal.squashfs" "$travail/l1"; mount -t squashfs -o loop,ro "$travail/minimal.standard.squashfs" "$travail/l2"
  mount -t overlay overlay -o "lowerdir=$travail/l2:$travail/l1" "$travail/s"
  tar -C "$travail/s" --xattrs --numeric-owner -cf - . | docker import -c 'CMD ["/sbin/init"]' -c 'STOPSIGNAL SIGRTMIN+3' - "$IMAGE_XUBUNTU" >/dev/null
  umount "$travail/s" "$travail/l2" "$travail/l1"; rm -f "$travail"/*.squashfs
fi
docker image inspect "$IMAGE_XUBUNTU" >/dev/null 2>&1 || { echo "image $IMAGE_XUBUNTU absente : donner ISO_XUBUNTU"; exit 2; }
docker image inspect fullclear/poste-essai >/dev/null 2>&1 || docker build -q -t fullclear/poste-essai -f tests/Dockerfile.poste-essai tests >/dev/null
docker network inspect essai-postes >/dev/null 2>&1 || docker network create essai-postes >/dev/null
docker rm -f poste-xub nc-xub rd-xub >/dev/null 2>&1 || true

# Serveur Nextcloud d'essai (comme essai-nextcloud.sh), préparé pendant le rôle.
openssl req -x509 -newkey rsa:2048 -nodes -days 3 -subj "/CN=CA essai" -addext "keyUsage=critical,keyCertSign,cRLSign" -keyout "$travail/ca.key" -out "$travail/ca.crt" 2>/dev/null
openssl req -newkey rsa:2048 -nodes -subj "/CN=$NOM" -keyout "$travail/s.key" -out "$travail/s.csr" 2>/dev/null
printf 'subjectAltName=DNS:%s\nauthorityKeyIdentifier=keyid\n' "$NOM" > "$travail/e"
openssl x509 -req -in "$travail/s.csr" -CA "$travail/ca.crt" -CAkey "$travail/ca.key" -CAcreateserial -days 3 -extfile "$travail/e" -out "$travail/s.crt" 2>/dev/null
docker run -d --name nc-xub --network essai-postes --network-alias "$NOM" -e SQLITE_DATABASE=nc -e NEXTCLOUD_ADMIN_USER=admin -e NEXTCLOUD_ADMIN_PASSWORD=Admin-Essai-Factice-1 \
  -e NEXTCLOUD_TRUSTED_DOMAINS="$NOM" -e OVERWRITEPROTOCOL=https "${IMAGE_NEXTCLOUD:-mirror.gcr.io/library/nextcloud:35.0.4-apache}" >/dev/null

docker run -d --name poste-xub --hostname fc-poste --network essai-postes --privileged --cgroupns=host -v "${CGROUP_HOTE:-/sys/fs/cgroup}:/sys/fs/cgroup:rw" \
  --tmpfs /run --tmpfs /run/lock "$IMAGE_XUBUNTU" >/dev/null
attendre 60 dans systemctl is-active lightdm || true
[ -z "${CA_PROXY:-}" ] || docker cp -q "$CA_PROXY" poste-xub:/usr/local/share/ca-certificates/proxy-essai.crt
docker cp -q "$travail/ca.crt" poste-xub:/usr/local/share/ca-certificates/essai-nc.crt
# Ce que fait l'installateur (langue, fuseau, compte « install »). Le fuseau posé ici évite aussi au rôle d'appeler
# « timedatectl set-timezone », qui reculerait l'horloge de la machine d'essai (sur un vrai PC, systemd l'empêche au démarrage).
# Les vrais serveurs ne sont jamais joignables, RustDesk compris (réglé avant son installation).
dans bash -s "$ADMIN_MDP" <<'SH'
rm -f /etc/apt/sources.list.d/cdrom.sources; update-ca-certificates >/dev/null 2>&1; ln -sf /usr/share/zoneinfo/Europe/Brussels /etc/localtime; echo Europe/Brussels > /etc/timezone
systemctl stop unattended-upgrades.service apt-daily.timer apt-daily-upgrade.timer 2>/dev/null
apt-get update -qq >/dev/null; DEBIAN_FRONTEND=noninteractive apt-get install -y -qq xvfb xdotool x11-apps language-pack-fr language-pack-gnome-fr >/dev/null 2>&1
echo LANG=fr_BE.UTF-8 > /etc/default/locale; mkdir -p /etc/fullclear /root/.config/rustdesk /opt/faux; chmod 700 /etc/fullclear
useradd -m -s /bin/bash -G adm,cdrom,dip,lpadmin,plugdev,sudo,users install; echo "install:$1" | chpasswd
echo "0.0.0.0 vpn.fullclear.be tang.fullclear.be fichiers.fullclear.be" >> /etc/hosts
printf '[options]\ncustom-rendezvous-server = "rustdesk.essai.invalid"\nrelay-server = "rustdesk.essai.invalid"\n' > /root/.config/rustdesk/RustDesk2.toml
cat > /usr/local/bin/essai-x <<'E'
#!/bin/bash
# Écran virtuel à la place de Xorg : numéro d'écran et autorisation donnés par LightDM.
ecran=:0; aut=(); while [ $# -gt 0 ]; do case "$1" in :[0-9]*) ecran="$1" ;; -auth) aut=(-auth "$2"); shift ;; esac; shift; done
exec Xvfb "$ecran" "${aut[@]}" -screen 0 1536x1024x24 -nolisten tcp
E
printf '#!/bin/sh\necho "$1" >> "$HOME/navigateur.txt"\n' > /usr/local/bin/xdg-open   # faux navigateur : note l'adresse
cat > /opt/faux/tailscale <<'E'
#!/bin/bash
case "$1" in
  status) printf '{"BackendState":"%s","TailscaleIPs":["100.64.0.7"],"Peer":null}\n' "$(cat /opt/faux/etat)" ;;
  down) echo down >> /opt/faux/appels; echo Stopped > /opt/faux/etat ;;
  up) echo up >> /opt/faux/appels; echo Running > /opt/faux/etat ;;
esac
E
chmod 755 /usr/local/bin/essai-x /usr/local/bin/xdg-open /opt/faux/tailscale; echo Running > /opt/faux/etat; : > /opt/faux/appels
printf '[LightDM]\nlogind-check-graphical=false\n[Seat:*]\nxserver-command=/usr/local/bin/essai-x\n' > /etc/lightdm/lightdm.conf.d/99-essai.conf
SH
docker cp -q tests/essai-ldap.sh poste-xub:/root/essai-ldap.sh
dans bash /root/essai-ldap.sh preparer > "$travail/ldap.txt" 2>&1 && ok "système de l'ISO : $(dans dpkg-query -W -f='${Package} ${Version}, ' lightdm xfce4-session xfdesktop4 mate-polkit)annuaire d'essai prêt" || { ko "annuaire d'essai"; tail -5 "$travail/ldap.txt"; }

echo "1. Rôle base sur Xubuntu"
printf '[postes]\nposte-xub ansible_connection=community.docker.docker ansible_python_interpreter=/usr/bin/python3\n' > "$travail/inv.ini"
# base_pull=false : la mise à jour signée remplacerait en plein essai le code essayé par la version publiée.
(cd ansible && ansible-playbook -i "$travail/inv.ini" site.yml -e @../tests/coffre.essai.yml -e base_pull=false -e base_nextcloud=true -e base_nextcloud_serveur="https://$NOM") > "$travail/role.txt" 2>&1 \
  && grep -q "Bureau : xfce (détecté)" "$travail/role.txt" && ok "rôle appliqué, bureau XFCE détecté" || { ko "rôle"; grep -E -A3 "fatal" "$travail/role.txt" | cut -c1-600 | head -8; }
dans grep -qx "SERVEUR=\"https://vpn.essai.invalid\"" /etc/fullclear/vpn.conf && dans systemctl is-enabled -q fullclear-vpn-inscription.service && dans systemctl is-active -q tailscaled fullclear-vpn-controle.timer \
  && ok "VPN installé et actif sans rien demander, inscription lancée au démarrage" || ko "VPN par défaut"
attendre 60 dans sh -c 'journalctl -u fullclear-vpn-inscription --no-pager -o cat | grep -q "inscription de .* auprès de https://vpn.essai.invalid"' && ok "inscription tentée auprès du serveur configuré" || ko "inscription"
dans bash -c 'mount --bind /opt/faux/tailscale /usr/bin/tailscale; date > /var/lib/fullclear/vpn-inscrit; systemctl daemon-reload'

# Session ouverte par LightDM : clavier, captures, commandes avec l'environnement de la session.
ecran_connexion() { dans bash -c "systemctl reset-failed lightdm; systemctl restart lightdm"; attendre 30 dans pgrep -f sbin/lightdm-gtk-greeter; sleep 5; }
taper() { dans $X xdotool type --delay 40 "$1"; }
touche() { dans $X xdotool key "$1"; }
connexion() { taper "$1"; touche Tab; sleep 3; taper "$2"; touche Return; }
ouverte() { attendre 40 dans pgrep -u "$1" -x xfdesktop && attendre 20 dans pgrep -u "$1" -f polkit-mate-authentication-agent-1; }
ses() { local u="$1"; shift; dans bash -c 'u="$1"; shift; p=$(pgrep -u "$u" -x xfce4-session | head -1); [ -n "$p" ] || exit 9; mapfile -d "" -t e < <(grep -zE "^(DISPLAY|XAUTHORITY|DBUS|XDG|LANG|HOME|PATH|USER|LOGNAME)" /proc/$p/environ)
  cd /; exec runuser -u "$u" -- env -i "${e[@]}" "$@"' _ "$u" "$@"; }
dans_la_barre() {  # compte, icône : la barre elle-même gère les icônes (pas ayatana-indicator-application) et montre celle-ci
  ses "$1" bash -c 'p=$(busctl --user call org.freedesktop.DBus / org.freedesktop.DBus GetConnectionUnixProcessID s org.kde.StatusNotifierWatcher | cut -d" " -f2)
    grep -qa libsystray.so "/proc/$p/cmdline" && xfconf-query -c xfce4-panel -lv | sed -n -E "s#^(/plugins/plugin-[0-9]*/known(-legacy)?-items) .*#\1#p" | while read -r g; do xfconf-query -c xfce4-panel -p "$g"; done | grep -qiE "$1"' _ "$2"
}
# La barre garde la liste des icônes déjà vues : on l'efface avant une connexion, pour ne compter que celles de cette session.
oublier_icones() { dans python3 -I - "$1/.config/xfce4/xfconf/xfce-perchannel-xml/xfce4-panel.xml" <<'PY'
import os, re, sys
f = sys.argv[1]
if os.path.exists(f):
    s = open(f, encoding="utf-8").read()
    n = re.sub(r'\s*<property name="known(-legacy)?-items" type="array">.*?</property>', "", s, flags=re.S)
    with open(f, "w", encoding="utf-8") as g: g.write(n)
PY
}
deconnexion() { ses "$1" xfce4-session-logout --logout --fast || true; attendre 40 dans sh -c "! pgrep -u $1 -x xfce4-session"; dans loginctl terminate-user "$1" 2>/dev/null || true; sleep 2; }
fenetre() { dans $X xdotool search --onlyvisible --name "$1"; }
capture() { dans $X xwd -root -silent | dans convert xwd:- png:- > "$captures/$1.png"; }
bouton_milieu() { dans $X bash -c 'eval "$(xdotool getwindowgeometry --shell "$(xdotool search --onlyvisible --name "VPN Full Clear" | tail -1)")"; xdotool mousemove $((X + WIDTH / 2)) $((Y + HEIGHT - 69)) click 1'; }
etat_vpn() { [ "$(dans cat /opt/faux/etat)" = "$1" ]; }

echo "2. Compte d'administration, fenêtre VPN"
ecran_connexion; capture connexion
connexion install "$ADMIN_MDP"; ouverte install && ok "connexion au clavier dans LightDM (identifiant tapé), session XFCE ouverte" || ko "connexion de install"
[ "$(ses install printenv XDG_SESSION_TYPE)" = x11 ] && ok "session en X11" || ko "type de session"
sleep 6; capture bureau
attendre 20 dans_la_barre install "^(nm-applet|réseau|network)$" && ok "icône Réseau (Wi-Fi) dans la barre" || ko "icône Réseau, compte install"
# Même zone (logo) sur l'écran de connexion et sur le bureau : le même fond doit y être.
ecart="$(docker cp -q "$captures/connexion.png" poste-xub:/root/a.png; docker cp -q "$captures/bureau.png" poste-xub:/root/b.png; dans bash -c 'cd /root; for i in a b; do convert $i.png -crop 420x280+1080+280 +repage $i.c.png; done; compare -metric RMSE a.c.png b.c.png null: 2>&1' | sed -n 's/.*(\([0-9.e-]*\)).*/\1/p' || true)"
awk -v e="${ecart:-1}" 'BEGIN { exit !(e < 0.05) }' && ok "bureau : fond Full Clear réellement affiché" || ko "bureau : fond affiché différent du fond Full Clear (écart ${ecart:-?})"
dans $X bash -c 'xdotool mousemove 12 12 click 1; sleep 3; xdotool type --delay 60 "vpn full"; sleep 2; xdotool key Return'
attendre 15 fenetre "VPN Full Clear" && ok "fenêtre « VPN Full Clear » ouverte par le menu XFCE" || ko "fenêtre VPN"
sleep 2; bouton_milieu; attendre 15 fenetre "S'authentifier" && ok "« Couper » : l'agent polkit de XFCE demande le mot de passe administrateur" || ko "demande du mot de passe"
capture mot-de-passe; sleep 1; taper mauvais-1; touche Return; sleep 5
etat_vpn Running && fenetre "S'authentifier" >/dev/null && ok "mauvais mot de passe : refusé, redemandé" || ko "mauvais mot de passe"
taper "$ADMIN_MDP"; touche Return; attendre 10 etat_vpn Stopped && ok "bon mot de passe : VPN coupé" || ko "couper"
attendre 10 fenetre "VPN Full Clear" || true; sleep 2; bouton_milieu; attendre 15 fenetre "S'authentifier" || true; sleep 1; taper "$ADMIN_MDP"; touche Return
attendre 10 etat_vpn Running && ok "« Remettre » : VPN remis" || ko "remettre"
deconnexion install

echo "3. Employée de l'annuaire"
attendre 200 docker exec nc-xub bash -c 'curl -fs localhost/status.php | grep -q "\"installed\":true"' || ko "serveur Nextcloud d'essai"
docker cp -q "$travail/s.crt" nc-xub:/etc/ssl/certs/s.crt; docker cp -q "$travail/s.key" nc-xub:/etc/ssl/private/s.key
[ -z "${CA_PROXY:-}" ] || { docker cp -q "$CA_PROXY" nc-xub:/root/p.crt; docker exec nc-xub bash -c 'cat /root/p.crt >> /var/www/html/resources/config/ca-bundle.crt'; }
docker exec nc-xub bash -c 'a2enmod ssl; a2ensite default-ssl; sed -i "s#ssl-cert-snakeoil.pem#s.crt#; s#ssl-cert-snakeoil.key#s.key#" /etc/apache2/sites-available/default-ssl.conf; apache2ctl graceful' >/dev/null 2>&1
MDP=Essai-alice-Factice-9 occ user:add --password-from-env --group employes alice >/dev/null
occ app:install groupfolders >/dev/null; id="$(occ groupfolders:create "Commun Full Clear")"; occ groupfolders:group "$id" employes write share delete >/dev/null
dans systemctl restart sssd; ecran_connexion; connexion "$A" "$ALICE_MDP"; ouverte "$A" && ok "$A : connexion par l'annuaire dans LightDM" || { ko "connexion par l'annuaire"; capture echec-annuaire; }
[ "$(ses "$A" xdg-user-dir DESKTOP)" = /home/alice/Bureau ] && [ "$(ses "$A" xdg-user-dir DOCUMENTS)" = /home/alice/Documents ] && dans test -d /home/alice/Bureau -a -d /home/alice/Documents && ok "Bureau et Documents créés, en français" || ko "dossiers de la session"
dans runuser -u "$A" -- cat /usr/share/applications/fullclear-vpn.desktop >/dev/null 2>&1 && ko "fenêtre VPN visible par une employée" || ok "fenêtre VPN absente du menu d'une employée"
verrouille() { ses "$A" busctl --user --timeout=10 get-property org.freedesktop.secrets /org/freedesktop/secrets/collection/login org.freedesktop.Secret.Collection Locked 2>&1; }
[ "$(verrouille)" = "b false" ] && ok "trousseau créé et ouvert par LightDM" || ko "trousseau ($(verrouille))"
attendre 60 dans grep -q "^https://$NOM/login/v2/flow/" /home/alice/navigateur.txt && ok "dossiers partagés : lancés seuls, le navigateur s'ouvre sur la page de connexion" || ko "lanceur Nextcloud"
ses "$A" bash -c 'echo ancien > ~/Documents/ancien.txt'
jeton="$(MDP=Essai-alice-Factice-9 occ user:auth-tokens:add --password-from-env alice | tail -1)"
cat > "$travail/accorder.py" <<'PY'
import base64, html, http.cookiejar, json, re, sys, urllib.parse, urllib.request
o = urllib.request.build_opener(urllib.request.HTTPCookieProcessor(http.cookiejar.CookieJar()))
t = o.open(open("/home/alice/navigateur.txt").read().split()[-1]).read().decode()
e = json.loads(base64.b64decode(re.search(r'id="initial-state-core-loginFlowAuth" value="([^"]*)', t)[1]))
rt = html.unescape(re.search(r'data-requesttoken="([^"]*)', t)[1])
o.open(e["appTokenUrl"], urllib.parse.urlencode({"stateToken": e["stateToken"], "user": "alice", "password": sys.argv[1], "requesttoken": rt}).encode())
PY
dans python3 -I - "$jeton" < "$travail/accorder.py" || ko "accord joué"
attendre 90 dans grep -q 'targetPath=/Bureau' /home/alice/.config/Nextcloud/nextcloud.cfg && attendre 90 docker exec nc-xub test -s /var/www/html/data/alice/files/Documents/ancien.txt \
  && dans test -d "/home/alice/Commun Full Clear" && ok "Documents, Bureau et « Commun Full Clear » reliés, fichier envoyé" || { ko "dossiers reliés"; capture echec-nextcloud; }
attendre 30 dans_la_barre "$A" Nextcloud && ok "icône Nextcloud dans la barre XFCE" || ko "icône Nextcloud"
attendre 10 dans_la_barre "$A" "^(nm-applet|réseau|network)$" && ok "icône Réseau (Wi-Fi) dans la barre XFCE" || ko "icône Réseau"
sleep 3; capture nextcloud; deconnexion "$A"

echo "4. Hors ligne"
docker stop -t 2 nc-xub >/dev/null; dans bash -c 'systemctl stop slapd; systemctl restart sssd; rm -f /home/alice/navigateur.txt'
ecran_connexion; connexion "$A" mauvais-9; sleep 8; dans pgrep -u "$A" -x xfce4-session >/dev/null && ko "mauvais mot de passe accepté hors ligne" || ok "mauvais mot de passe : refusé hors ligne"
taper "$ALICE_MDP"; touche Return; ouverte "$A" && dans sssctl domain-status fullclear -o | grep -q Offline && ok "annuaire coupé : session ouverte avec le mot de passe habituel" || { ko "connexion hors ligne"; capture echec-hors-ligne; }
[ "$(verrouille)" = "b false" ] && ok "trousseau ouvert hors ligne" || ko "trousseau hors ligne ($(verrouille))"
attendre 40 dans pgrep -u "$A" -x nextcloud || ko "client Nextcloud hors ligne"
sleep 15; [ -z "$(dans $X bash -c 'xdotool search --onlyvisible --name ".+" getwindowname %@' | grep -v -x -e Bureau -e Desktop -e wrapper-2.0 -e 'xfce4-.*' -e Xfwm4 -e xfwm4 || true)" ] && ok "aucune fenêtre parasite" || { ko "fenêtre hors ligne"; capture echec-fenetre; }
ses "$A" bash -c 'echo hl > ~/Documents/hors-ligne.txt'; docker start nc-xub >/dev/null
attendre 150 docker exec nc-xub test -s /var/www/html/data/alice/files/Documents/hors-ligne.txt && dans test ! -e /home/alice/navigateur.txt && ok "retour du serveur : fichier envoyé, connexion gardée (rien à refaire dans le navigateur)" || ko "reprise après coupure"

echo "5. RustDesk sous X11"
dans bash -c "rustdesk --option direct-server Y; rustdesk --option verification-method use-permanent-password; rustdesk --password $RD_MDP" >/dev/null 2>&1 || ko "réglage de RustDesk"
docker run -d --name rd-xub --network essai-postes fullclear/poste-essai sleep infinity >/dev/null
dans sh -c 'cat /var/cache/fullclear/rustdesk-*.deb' | docker exec -i rd-xub tee /root/r.deb >/dev/null
rd() { docker exec -i rd-xub env DISPLAY=:9 "$@"; }
rd bash -s >/dev/null 2>&1 <<'SH' || ko "poste de contrôle RustDesk"
apt-get update -qq; DEBIAN_FRONTEND=noninteractive apt-get install -y -qq xvfb openbox xdotool x11-apps imagemagick dbus-x11 /root/r.deb
mkdir -p /root/.config/rustdesk; printf '[options]\ncustom-rendezvous-server = "rustdesk.essai.invalid"\n' > /root/.config/rustdesk/RustDesk2.toml
(setsid Xvfb :9 -screen 0 1400x900x24 >/dev/null 2>&1 &); sleep 2; (setsid openbox >/dev/null 2>&1 &)
SH
ip="$(docker inspect -f '{{range .NetworkSettings.Networks}}{{.IPAddress}}{{end}}' poste-xub)"
voir() { rd pkill rustdesk || true; docker exec -d rd-xub env DISPLAY=:9 HOME=/root dbus-run-session rustdesk --connect "$ip:21118" --password "$RD_MDP"; attendre 40 rd xdotool search --onlyvisible --name "$ip"; sleep 10; }
# Couleurs repères : (part de pixels proches de la couleur) dans l'image reçue.
part() { rd bash -c "xwd -root -silent | convert xwd:- -fuzz 8% -fill white -opaque '$1' -fill black +opaque white -format '%[fx:int(mean*1000)]' info:-"; }
attendre 20 dans sh -c 'ss -ltn | grep -q :21118' || ko "RustDesk n'écoute pas"
docker exec -d poste-xub bash -c "p=\$(pgrep -u $A -x xfce4-session); mapfile -d '' -t e < <(grep -zE '^(DISPLAY|XAUTHORITY|DBUS|XDG|HOME)' /proc/\$p/environ); cd /; runuser -u $A -- env -i PATH=/usr/bin:/bin \"\${e[@]}\" bash -c 'convert -size 700x420 xc:#12AB34 ~/.cache/repere.png; display ~/.cache/repere.png & sleep 3; zenity --entry --title=Repere --text=Texte > ~/.cache/tape.txt'"
attendre 20 fenetre Repere || ko "fenêtre repère"
voir; rd bash -c 'xwd -root -silent | convert xwd:- png:-' > "$captures/rustdesk.png"
vu="$(part '#12AB34')"; [ "${vu:-0}" -ge 40 ] && ok "écran XFCE vu à distance (repère de couleur reçu)" || ko "image RustDesk (repère : ${vu:-0} pour mille)"
dans $X xdotool mousemove 5 5; rd xdotool mousemove 500 700; sleep 1; rd xdotool mousemove 520 720; sleep 2
[ "$(dans $X xdotool getmouselocation | cut -d' ' -f1)" != "x:5" ] && ok "souris à distance" || ko "souris à distance"
dans $X bash -c 'xdotool windowactivate --sync "$(xdotool search --onlyvisible --name Repere | tail -1)"' || true
sleep 1; rd xdotool type --delay 80 bonjour; rd xdotool key Return; attendre 10 dans grep -qx bonjour /home/alice/.cache/tape.txt && ok "clavier à distance" || ko "clavier à distance ($(dans cat /home/alice/.cache/tape.txt || true))"
deconnexion "$A"; attendre 60 dans pgrep -u lightdm -f "rustdesk --server" || true; attendre 30 dans sh -c 'ss -ltn | grep -q :21118' || true
voir; rd bash -c 'xwd -root -silent | convert xwd:- png:-' > "$captures/rustdesk-connexion.png"
vu="$(part '#970B13')"; [ "${vu:-0}" -ge 3 ] && ok "écran de connexion LightDM vu à distance (rouge Full Clear)" || ko "RustDesk sur l'écran de connexion (${vu:-0} pour mille)"

echo "6. Icônes de la barre, connexions de suite"
N=carole.dupont@fullclear.be; dans systemctl start slapd; rang=0
# compte:maison:mot de passe:réseau ; carole n'a encore jamais ouvert de session sur ce poste.
for c in "$N:carole:Essai-Carole-1:oui" "$A:alice:$ALICE_MDP:oui" "install:install:$ADMIN_MDP:oui" "$A:alice:$ALICE_MDP:non" "$A:alice:$ALICE_MDP:oui" \
         "install:install:$ADMIN_MDP:oui" "$N:carole:Essai-Carole-1:oui" "$A:alice:$ALICE_MDP:non" "install:install:$ADMIN_MDP:oui" "$A:alice:$ALICE_MDP:oui"; do
  IFS=: read -r compte maison mdp reseau <<< "$c"; rang=$((rang + 1)); neuf=""; dans test -d "/home/$maison" || neuf=" (première fois)"
  if [ "$reseau" = non ]; then docker stop -t 2 nc-xub >/dev/null; dans systemctl stop slapd; else docker start nc-xub >/dev/null; dans systemctl start slapd; fi 2>/dev/null
  dans bash -c "systemctl reset-failed sssd lightdm; systemctl restart sssd" 2>/dev/null || ko "SSSD ne redémarre pas"; oublier_icones "/home/$maison"; ecran_connexion 2>/dev/null; connexion "$compte" "$mdp"; manque=""
  ouverte "$compte" || manque=" session"
  attendre 30 dans_la_barre "$compte" "^(nm-applet|réseau|network)$" || manque="$manque réseau"
  attendre 20 dans_la_barre "$compte" rustdesk || manque="$manque RustDesk"
  [ "$compte" = install ] || attendre 60 dans_la_barre "$compte" "^nextcloud$" || manque="$manque Nextcloud"
  sleep 1; capture "barre-$rang"
  [ -z "$manque" ] && ok "connexion $rang, $maison$neuf, $([ "$reseau" = oui ] && echo "en ligne" || echo "hors ligne") : toutes les icônes" || ko "connexion $rang, $maison$neuf : manque$manque"
  deconnexion "$compte"
done

dans sh -c 'journalctl --no-pager -o cat | grep -E "(vpn|tang|fichiers)\.fullclear\.be" | grep -vq "ansible"' && ko "un vrai serveur Full Clear a été visé" || ok "aucun vrai serveur Full Clear visé"

echo
if [ "$echecs" -eq 0 ]; then echo "Essai Xubuntu (session XFCE réelle) : tous les contrôles sont passés."; else echo "Essai Xubuntu (session XFCE réelle) : $echecs contrôle(s) en échec."; fi
exit "$echecs"
