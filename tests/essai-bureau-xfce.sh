#!/usr/bin/env bash
# Essai du bureau XFCE Full Clear (tasks/bureau-xfce.yml, xfce/) : vrais paquets de Xubuntu 26.04, vraie session XFCE dans
# un écran virtuel, en 3:2 (Surface) et en 16:9. Contrôles sur l'image de l'écran : fond Full Clear, nom du PC visible en
# bas à droite, barre du haut, dock ; et sur les réglages : défauts posés une fois, choix de l'employé gardés.
# CAPTURES=<dossier> garde les images. À lancer depuis postes/poste. Variables : IMAGE_UBUNTU, CA_PROXY, CGROUP_HOTE.
set -euo pipefail
echecs=0
ok() { echo "  OK    $1"; }
ko() { echo "  ÉCHEC $1"; echecs=$((echecs + 1)); }
travail="$(mktemp -d)"
trap 'rm -rf "$travail"; [ "${GARDER:-0}" = 1 ] || docker rm -f poste-xfce >/dev/null 2>&1 || true' EXIT
dans() { docker exec -i poste-xfce "$@"; }
docker build -q -t essai/xubuntu-bureau --build-arg IMAGE="${IMAGE_UBUNTU:-public.ecr.aws/ubuntu/ubuntu:26.04}" \
  --build-arg PAQUETS="$(tr '\n' ' ' < tests/paquets-xubuntu.txt)" \
  -f tests/Dockerfile.poste-essai tests >/dev/null
docker rm -f poste-xfce >/dev/null 2>&1 || true
docker run -d --name poste-xfce --hostname fc-surface-01 --privileged --cgroupns=host --shm-size=512m -v "${CGROUP_HOTE:-/sys/fs/cgroup}:/sys/fs/cgroup:rw" \
  --tmpfs /run --tmpfs /run/lock essai/xubuntu-bureau >/dev/null
sleep 4
if [ -n "${CA_PROXY:-}" ]; then dans mkdir -p /usr/local/share/ca-certificates; docker cp "$CA_PROXY" poste-xfce:/usr/local/share/ca-certificates/proxy-essai.crt; dans update-ca-certificates >/dev/null 2>&1; fi
dans bash -c 'systemctl stop lightdm; systemctl mask lightdm; useradd -m -s /bin/bash employe; install -d -m 700 -o employe -g employe /run/user/$(id -u employe)' >/dev/null 2>&1

echo "Rôle"
printf '[postes]\nfc-surface-01 ansible_host=poste-xfce ansible_connection=community.docker.docker ansible_python_interpreter=/usr/bin/python3\n' > "$travail/inv.ini"
role() { (cd ansible && ansible-playbook -i "$travail/inv.ini" site.yml -e @../tests/coffre.essai.yml -e base_nom_poste_auto=false -e base_sssd=false -e base_vpn_actif=false -e base_chrome=false \
  -e base_claude_bureau=false -e base_logiciels_artcraft=false -e base_logiciels_bureautique=false -e base_rustdesk=false -e base_pull=false "$@"); }
role > "$travail/r1.txt" 2>&1 && ok "rôle appliqué (bureau détecté : XFCE)" || { ko "rôle"; grep -E "fatal|msg" "$travail/r1.txt" | head -5; }
role > "$travail/r2.txt" 2>&1; grep -Eq 'changed=0 .*failed=0' "$travail/r2.txt" && ok "second passage sans changement" || { ko "second passage"; grep -B3 "^changed:" "$travail/r2.txt" | grep TASK | head -5; }

session() {  # LxH
  dans bash -c 'pkill -u employe; pkill -x Xvfb; sleep 1; rm -f /tmp/.X5-lock' >/dev/null 2>&1 || true
  docker exec -d poste-xfce Xvfb :5 -screen 0 "${1}x24" -dpi 96; sleep 1
  docker exec -d poste-xfce runuser -u employe -- env HOME=/home/employe USER=employe LANG=fr_BE.UTF-8 DISPLAY=:5 DESKTOP_SESSION=xubuntu XDG_CURRENT_DESKTOP=XFCE XDG_SESSION_TYPE=x11 XDG_RUNTIME_DIR="/run/user/$(dans id -u employe)" \
    bash -c 'cd; . /etc/X11/Xsession.d/60x11-common_xdg_path; . /etc/X11/Xsession.d/61fullclear-xdg; exec dbus-run-session -- bash -c "echo \$DBUS_SESSION_BUS_ADDRESS > ~/bus; exec startxfce4" > ~/session.log 2>&1'
  for _ in $(seq 40); do dans pgrep -u employe -x xfdesktop >/dev/null && dans pgrep -u employe -f libdocklike >/dev/null && break; sleep 1; done; sleep 9
}
photo() { dans bash -c 'DISPLAY=:5 import -window root /root/ecran.png; cat /root/ecran.png' > "$travail/$1.png"; [ -z "${CAPTURES:-}" ] || cp "$travail/$1.png" "$CAPTURES/"; docker cp "$travail/$1.png" poste-xfce:/root/ecran.png >/dev/null; }
couleur() { dans convert /root/ecran.png -format "%[hex:u.p{$1,$2}]" info: | cut -c1-6; }
clairs() { dans convert /root/ecran.png -crop "$1" +repage -colorspace Gray -threshold 55% -format '%[fx:int(mean*w*h)]' info:; }   # pixels clairs d'une zone
reglage() { dans runuser -u employe -- bash -c 'export HOME=/home/employe DISPLAY=:5 DBUS_SESSION_BUS_ADDRESS="$(cat ~employe/bus)"; exec xfconf-query "$@"' _ "$@"; }

for e in 1536x1024 1920x1080; do
  echo "Écran $e"; l="${e%x*}"; h="${e#*x}"
  dans rm -rf /home/employe/.config /home/employe/.cache; session "$e"; photo "bureau-$e"
  [ "$(couleur $((l / 3)) 6)" = 011633 ] && ok "barre du haut, couleur Full Clear" || ko "barre du haut ($(couleur $((l / 3)) 6))"
  [ "$(couleur 3 $((h * 3 / 4)))" = 011633 ] && ok "dock à gauche" || ko "dock ($(couleur 3 $((h * 3 / 4))))"
  n="$(clairs "$((l / 4))x$((h / 6))+$((l * 3 / 4))+$((h * 5 / 6))")"; [ "$n" -gt 60 ] && ok "nom du PC visible en bas à droite ($n points clairs)" || ko "nom du PC invisible ($n points clairs)"
  n="$(clairs "$((l / 2))x$((h / 2))+$((l / 2))+$((h / 6))")"; [ "$n" -gt 3000 ] && ok "logo Full Clear sur le fond" || ko "fond Full Clear absent ($n)"
done
[ "$(reglage -c xsettings -p /Net/ThemeName)" = Yaru-blue-dark ] && [ "$(reglage -c xsettings -p /Net/IconThemeName)" = Yaru-blue-dark ] && ok "thème et icônes Yaru" || ko "thème"

manque=""; for f in xfdesktop xfce4-panel xfce4-whiskermenu-plugin xfce4-screensaver lightdm-gtk-greeter thunar xfce4-session; do dans test -s "/usr/share/locale/fr/LC_MESSAGES/$f.mo" || dans test -s "/usr/share/locale-langpack/fr/LC_MESSAGES/$f.mo" || manque="$manque $f"; done
[ -z "$manque" ] && ok "traductions françaises présentes : bureau, barre, menu, verrou, écran de connexion" || ko "traductions absentes :$manque"
echo "Icônes de la barre (Wi-Fi, Nextcloud)"
en_session() { dans runuser -u employe -- bash -c 'export HOME=/home/employe DISPLAY=:5 LANG=C.UTF-8 DBUS_SESSION_BUS_ADDRESS="$(cat ~employe/bus)"; exec "$@"' _ "$@"; }
gerant() {  # programme qui gère les icônes de la session
  local p; p="$(en_session gdbus call --session --dest org.freedesktop.DBus --object-path /org/freedesktop/DBus --method org.freedesktop.DBus.GetConnectionUnixProcessID org.kde.StatusNotifierWatcher 2>/dev/null | tr -dc '0-9 ' | awk '{ print $NF }')"
  [ -n "$p" ] && dans sh -c "tr '\\0' ' ' < /proc/$p/cmdline" || echo aucun
}
icones() { en_session gdbus call --session --dest org.kde.StatusNotifierWatcher --object-path /StatusNotifierWatcher --method org.freedesktop.DBus.Properties.Get org.kde.StatusNotifierWatcher RegisteredStatusNotifierItems 2>/dev/null || true; }
masque=/etc/xdg/xdg-fullclear/autostart/ayatana-indicator-application.desktop
dans mv "$masque" /root/masque; session 1536x1024
dans pgrep -u employe -f ayatana-indicator-application >/dev/null && ok "témoin : sans notre fichier, le programme concurrent démarre bien" || ko "témoin : programme concurrent absent, l'essai ne prouve rien"
dans mv /root/masque "$masque"; bon=0
for _ in 1 2 3 4; do
  session 1536x1024
  if ! dans pgrep -u employe -f ayatana-indicator-application >/dev/null && gerant | grep xfce4 >/dev/null && icones | grep nm_applet >/dev/null; then bon=$((bon + 1)); else echo "        gérant : $(gerant) ; icônes : $(icones)"; fi
done
[ "$bon" = 4 ] && ok "4 connexions de suite : la barre gère seule les icônes, réseau présent" || ko "icônes de la barre ($bon connexions sur 4)"

echo "Choix de l'employé"
reglage -c xfce4-panel -p /panels/panel-2/size -s 40; reglage -c xsettings -p /Net/ThemeName -n -t string -s Yaru; sleep 3
session 1536x1024
[ "$(reglage -c xfce4-panel -p /panels/panel-2/size)" = 40 ] && [ "$(reglage -c xsettings -p /Net/ThemeName)" = Yaru ] && ok "taille du dock et thème choisis par l'employé gardés à la session suivante" || ko "choix de l'employé perdus"
for r in /lock/enabled /lock/sleep-activation /lock/saver-activation/enabled /saver/enabled; do reglage -c xfce4-screensaver -p $r -n -t bool -s false >/dev/null 2>&1 || true; done
en_session timeout 10 xfce4-screensaver-command --lock >/dev/null 2>&1 || true
sleep 5; tient=1; for r in /lock/enabled /lock/sleep-activation /lock/saver-activation/enabled /saver/enabled; do [ "$(reglage -c xfce4-screensaver -p $r)" = true ] || tient=0; done
[ "$tient" = 1 ] && en_session xfce4-screensaver-command --query 2>&1 | grep "is active" >/dev/null && ok "verrouillage de l'écran : l'employé ne peut pas le couper, l'écran se verrouille" || ko "verrouillage de l'écran (réglages tenus : $tient)"
dans bash -c 'mkdir -p ~employe/.config/autostart; sed "s/^\(Hidden=\).*//" /etc/xdg/autostart/xfce4-screensaver.desktop > ~employe/.config/autostart/xfce4-screensaver.desktop; echo Hidden=true >> ~employe/.config/autostart/xfce4-screensaver.desktop; chown -R employe: ~employe/.config/autostart'
session 1536x1024; avant="$(dans pgrep -u employe -x xfce4-screensav || true)"; sleep 14
[ -z "$avant" ] && dans pgrep -u employe -x xfce4-screensav >/dev/null && ok "économiseur retiré du lancement automatique par l'employé : relancé quand même" || ko "relance de l'économiseur (avant : « $avant »)"
dans bash -c 'test "$(readlink /usr/share/xfce4/backdrops/xubuntu-wallpaper.png)" = /usr/share/fullclear/images/fond-ecran.png && DEBIAN_FRONTEND=noninteractive apt-get install -y -qq --reinstall xubuntu-wallpapers >/dev/null 2>&1; test "$(readlink /usr/share/xfce4/backdrops/xubuntu-wallpaper.png)" = /usr/share/fullclear/images/fond-ecran.png' && ok "fond gardé après une mise à jour du paquet de Xubuntu" || ko "fond remplacé par la mise à jour du paquet"

echo "verifier-poste (bureau xfce)"
docker cp tests/verifier-poste.sh poste-xfce:/root/verifier-poste.sh >/dev/null
dans bash -c 'id testeur >/dev/null 2>&1 || useradd -m testeur; BUREAU=xfce SANS_SSSD=1 bash /root/verifier-poste.sh' > "$travail/verif.txt" 2>&1 || true
[ "$(grep -c "  OK .*\(XFCE\|LightDM\|greeter\)" "$travail/verif.txt")" -ge 8 ] && ! grep -q "ÉCHEC.*\(XFCE\|LightDM\|greeter\|fond\)" "$travail/verif.txt" && ok "contrôles du bureau, du fond et de l'écran de connexion" || { ko "verifier-poste"; grep "ÉCHEC" "$travail/verif.txt" | head; }

echo
if [ "$echecs" -eq 0 ]; then echo "Essai bureau XFCE : tous les contrôles sont passés."; else echo "Essai bureau XFCE : $echecs contrôle(s) en échec."; fi
exit "$echecs"
