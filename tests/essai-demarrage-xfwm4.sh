#!/usr/bin/env bash
# Essai du lancement de xfwm4 AVANT la session XFCE (xfce/fullclear-demarrer-xfwm4, 97fullclear-xfwm4, xfce4-session.xml), avec
# les paquets de Xubuntu 26.04, /etc/X11/Xsession et startxfce4, sur un écran virtuel :
#  1. témoin, session d'origine : xfwm4 ralenti (30 s au plus) pendant qu'il examine les fenêtres, meurt (BadWindow), pas de barre ;
#  2. même xfwm4 ralenti, avec le remède : vivant, un seul lancement, barre et bureau lancés seulement après lui ;
#  3. xfwm4 normal (PC rapide) : un seul lancement, prêt et session lancée en quelques secondes, aucune attente de 8 s ;
#  4. xfwm4 qui meurt, puis qui se fige, au lancement : relancé avant le reste ;
#  5. jamais prêt : la session continue après la limite, un seul xfwm4 à la fois ; xprop absent : xfwm4 lancé quand même ;
#  6. compte ancien avec une session enregistrée (qui contient xfwm4) : le nôtre garde la place ;
#  7. xfwm4 tué écran verrouillé : plus de relance par xfce4-session, la fenêtre ouverte n'est pas vue sur les captures (un éclair
#     plus court qu'une capture n'est pas exclu) ;
#  8. hors de XFCE : rien ; déconnexion : la session se ferme.
# Le ralentissement passe par une petite bibliothèque préchargée : xfwm4 attend (24 s au plus) que d'autres fenêtres arrivent,
# puis 6 s entre leur liste et leur examen, serveur X non réservé. Elle élargit l'instant où xfwm4 meurt ; elle ne remplace pas
# l'essai en machine virtuelle.
# À lancer depuis postes/poste. Variables : IMAGE_UBUNTU, CGROUP_HOTE, CA_PROXY.
set -euo pipefail
echecs=0
ok() { echo "  OK    $1"; }
ko() { echo "  ÉCHEC $1"; echecs=$((echecs + 1)); }
C=poste-demarrage
trap '[ "${GARDER:-0}" = 1 ] || docker rm -f $C >/dev/null 2>&1 || true' EXIT
dans() { docker exec -i $C "$@"; }
docker build -q -t essai/xubuntu-bureau --build-arg IMAGE="${IMAGE_UBUNTU:-public.ecr.aws/ubuntu/ubuntu:26.04}" \
  --build-arg PAQUETS="$(tr '\n' ' ' < tests/paquets-xubuntu.txt)" -f tests/Dockerfile.poste-essai tests >/dev/null
docker rm -f $C >/dev/null 2>&1 || true
docker run -d --name $C --privileged --cgroupns=host --shm-size=512m -v "${CGROUP_HOTE:-/sys/fs/cgroup}:/sys/fs/cgroup:rw" \
  ${CA_PROXY:+-v "$CA_PROXY:/usr/local/share/ca-certificates/proxy-essai.crt:ro"} --tmpfs /run --tmpfs /run/lock essai/xubuntu-bureau >/dev/null
sleep 4
dans bash -c 'update-ca-certificates; systemctl stop lightdm; systemctl mask lightdm; useradd -m -s /bin/bash employe; echo employe:Essai-Verrou-1 | chpasswd
  install -d -m 700 -o employe -g employe /run/user/$(id -u employe)
  apt-get update -qq; DEBIAN_FRONTEND=noninteractive apt-get install -y -qq gcc libc6-dev xdotool; mkdir -p /opt/vrai; mv /usr/bin/xfwm4 /opt/vrai/xfwm4' >/dev/null 2>&1 || true
dans bash -c 'cat > /opt/lent.c && gcc -shared -fPIC -o /opt/lent.so /opt/lent.c -ldl' <<'E2'
#define _GNU_SOURCE
#include <dlfcn.h>
#include <stdlib.h>
#include <unistd.h>
typedef unsigned long W;
typedef int (*arbre)(void *, W, W *, W *, W **, unsigned int *);
static int appels = 0;
int XGrabServer(void *d) { return 1; }
int XUngrabServer(void *d) { return 1; }
/* clientFrameAll (xfwm4, client.c), qui suit la prise du focus : attendre que d'autres programmes en ouvrent, puis laisser le temps à certaines de se fermer. */
int XSetInputFocus(void *d, W w, int r, W t) { int c = ((int (*)(void *, W, int, W))dlsym(RTLD_NEXT, "XSetInputFocus"))(d, w, r, t); if (!appels) appels = 1; return c; }
int XQueryTree(void *d, W w, W *r, W *p, W **e, unsigned int *n) {
  int lent = getenv("FC_LENT") && appels == 1; if (lent) appels = 2;
  for (int i = 0; lent && i < 480 && access("/tmp/breves", F_OK); i++) usleep(50000);
  int c = ((arbre)dlsym(RTLD_NEXT, "XQueryTree"))(d, w, r, p, e, n);
  if (lent) sleep(6);
  return c;
}
E2
# Faux xfwm4 : note chaque lancement ; /opt/morts : meurt les N premières fois ; /opt/fige : se fige les N premières fois.
dans bash -c 'cat > /usr/bin/xfwm4; chmod 755 /usr/bin/xfwm4' <<'E2'
#!/bin/sh
echo "$(cut -d" " -f1 /proc/uptime) $*" >> /tmp/lancements; n="$(wc -l < /tmp/lancements)"
[ "$n" -gt "$(cat /opt/morts)" ] || { sleep 1; exit 1; }
[ "$n" -gt "$(cat /opt/fige)" ] || while :; do sleep 1000; done
if [ "$(cat /opt/lent)" != 0 ]; then export FC_LENT=1 LD_PRELOAD=/opt/lent.so; fi
exec /opt/vrai/xfwm4 "$@"
E2
# Lancé avec la barre : ouvre et ferme de petites fenêtres pendant 40 s, comme le font barre, icônes et messages.
dans bash -c 'cat > /usr/local/bin/fenetres-breves; chmod 755 /usr/local/bin/fenetres-breves
  mv /usr/bin/xfce4-panel /opt/vrai/xfce4-panel
  printf "#!/bin/sh\n/usr/local/bin/fenetres-breves &\nexec /opt/vrai/xfce4-panel \"\$@\"\n" > /usr/bin/xfce4-panel; chmod 755 /usr/bin/xfce4-panel' <<'E2'
#!/usr/bin/python3 -I
import ctypes, sys, time
if open("/opt/lent").read().strip() == "0": sys.exit()
x = ctypes.CDLL("libX11.so.6"); x.XOpenDisplay.restype = ctypes.c_void_p; d = ctypes.c_void_p(x.XOpenDisplay(None))
x.XDefaultRootWindow.restype = x.XCreateSimpleWindow.restype = ctypes.c_ulong; f = []
for _ in range(80):
    f.append(x.XCreateSimpleWindow(d, ctypes.c_ulong(x.XDefaultRootWindow(d)), 0, 0, 9, 9, 0, ctypes.c_ulong(0), ctypes.c_ulong(0)))
    if len(f) > 4: x.XDestroyWindow(d, ctypes.c_ulong(f.pop(0)))
    x.XSync(d, 0); time.sleep(0.5)
    if len(f) == 4: open("/tmp/breves", "w").close()
E2
poser() { docker cp -q "$1" "$C:$2" >/dev/null; dans chown root:root "$2"; }
dans mkdir -p /etc/xdg/xdg-fullclear/xfce4/xfconf/xfce-perchannel-xml /usr/local/lib/fullclear/xfwm4-seul
P=/etc/xdg/xdg-fullclear/xfce4/xfconf/xfce-perchannel-xml
poser xfce/61fullclear-xdg /etc/X11/Xsession.d/61fullclear-xdg
poser xfce/xfwm4.xml $P/xfwm4.xml; poser xfce/xfce4-screensaver.xml $P/xfce4-screensaver.xml
poser xfce/fullclear-session-xfce /usr/local/bin/fullclear-session-xfce
poser xfce/fullclear-session-xfce.desktop /etc/xdg/autostart/fullclear-session-xfce.desktop
remede() {
  poser xfce/fullclear-demarrer-xfwm4 /usr/local/bin/fullclear-demarrer-xfwm4; poser xfce/fullclear-garde-xfwm4 /usr/local/bin/fullclear-garde-xfwm4
  poser xfce/fullclear-sonde-xfwm4 /usr/local/bin/fullclear-sonde-xfwm4
  poser xfce/xfwm4-seul/xfwm4 /usr/local/lib/fullclear/xfwm4-seul/xfwm4
  poser xfce/97fullclear-xfwm4 /etc/X11/Xsession.d/97fullclear-xfwm4; poser xfce/xfce4-session.xml $P/xfce4-session.xml
}
session() {  # morts, figés, ralenti (0 ou 1) ; « garder » : compte déjà configuré ; puis variables d'environnement
  local m="$1" f="$2" l="$3" g="${4:-}"; shift 3; [ $# = 0 ] || shift
  dans bash -c 'pkill -u employe; pkill -x Xvfb; sleep 2; pkill -KILL -u employe; rm -f /tmp/.X5-lock /tmp/lancements /tmp/breves /home/employe/.xsession-errors; journalctl --rotate; journalctl --vacuum-time=1s
    [ "$4" = garder ] || rm -rf /home/employe/.cache /home/employe/.config /home/employe/.local; echo "$1" > /opt/morts; echo "$2" > /opt/fige; echo "$3" > /opt/lent; touch /tmp/lancements; chmod 666 /tmp/lancements' \
    _ "$m" "$f" "$l" "$g" >/dev/null 2>&1 || true
  docker exec -d $C Xvfb :5 -screen 0 1536x1024x24; sleep 1; debut="$(dans cut -d' ' -f1 /proc/uptime)"
  docker exec -d $C bash -c 'rm -f /tmp/vus; touch /tmp/vus; for _ in $(seq 600); do for n in xfwm4 xfce4-session xfce4-panel xfdesktop; do
      grep -q "^$n " /tmp/vus || ! pgrep -u employe -x "$n" >/dev/null || echo "$n $(cut -d" " -f1 /proc/uptime)" >> /tmp/vus; done; [ "$(wc -l < /tmp/vus)" -lt 4 ] || break; sleep 0.1; done'
  docker exec -d $C runuser -u employe -- env HOME=/home/employe USER=employe LANG=C.UTF-8 DISPLAY=:5 DESKTOP_SESSION=xubuntu XDG_CURRENT_DESKTOP=XFCE XDG_SESSION_TYPE=x11 \
    XDG_CONFIG_DIRS=/etc/xdg/xdg-xubuntu:/etc/xdg XDG_RUNTIME_DIR="/run/user/$(dans id -u employe)" "$@" \
    bash -c 'cd; exec dbus-run-session -- bash -c "echo \$DBUS_SESSION_BUS_ADDRESS > ~/bus; exec /etc/X11/Xsession startxfce4"'
}
attendre() { local n="$1"; shift; for _ in $(seq "$n"); do "$@" >/dev/null 2>&1 && return 0; sleep 1; done; return 1; }
processus() { dans pgrep -u employe -x "$1" >/dev/null; }
vivant() { dans pgrep -u employe -x xfwm4 >/dev/null; }
barre() { dans runuser -u employe -- env DISPLAY=:5 bash -c 'for f in $(xprop -root _NET_CLIENT_LIST | grep -o "0x[0-9a-f]*"); do xprop -id "$f" WM_CLASS; done' 2>/dev/null | grep -i xfce4-panel >/dev/null; }
lancements() { dans cat /tmp/lancements 2>/dev/null | wc -l; }
journal() { dans journalctl -t fullclear-xfwm4 --no-pager -o cat 2>/dev/null; }
erreurs() { dans cat /home/employe/.xsession-errors 2>/dev/null; }
# Première fois où un programme est vu, en secondes depuis le début de l'essai (son numéro de processus ne suffit pas :
# Xsession devient startxfce4 puis xfce4-session sans en changer).
ne() { dans awk -v n="$1" -v d="$debut" '$1 == n { printf "%.1f", $2 - d; ok = 1; exit } END { if (!ok) print 999 }' /tmp/vus 2>/dev/null || echo 999; }
apres() { awk -v a="$1" -v b="$2" 'BEGIN { exit !(a >= b) }'; }

echo "1. Témoin, session d'origine, xfwm4 ralenti"
dans test -s /opt/lent.so && dans test -x /opt/vrai/xfwm4 || ko "bibliothèque de ralentissement absente"
session 0 0 1; attendre 40 processus xfdesktop || ko "témoin : session non lancée"; sleep 20
! vivant && erreurs | grep -q "BadWindow" && ! barre && ok "xfwm4 mort (BadWindow), barre non gérée : défaut reproduit" || ko "témoin : défaut non reproduit, l'essai ne prouve rien (vivant : $(vivant && echo oui || echo non))"

echo "2. Remède, même xfwm4 ralenti"
remede; session 0 0 1; attendre 80 processus xfdesktop || ko "session non lancée"; attendre 20 barre || true
vivant && [ "$(lancements)" = 1 ] && ! erreurs | grep -q BadWindow && ok "xfwm4 vivant, un seul lancement, pas de BadWindow" || ko "xfwm4 ($(lancements) lancements) : $(journal)"
barre && ok "barre affichée et gérée" || ko "barre absente"
w="$(ne xfwm4)"; s="$(ne xfce4-session)"; p="$(ne xfce4-panel)"
apres "$p" "$s" && apres "$s" "$(awk -v w="$w" 'BEGIN { print w + 29 }')" && [ "$p" != 999 ] && ok "ordre : xfwm4 à $w s, session à $s s, barre à $p s" || ko "ordre : xfwm4 $w, session $s, barre $p"

echo "3. PC rapide"
session 0 0 0; attendre 40 processus xfdesktop || true; attendre 20 barre || true
w="$(ne xfwm4)"; s="$(ne xfce4-session)"; p="$(ne xfce4-panel)"; b="$(ne xfdesktop)"
vivant && [ "$(lancements)" = 1 ] && barre && ok "un seul xfwm4, barre gérée" || ko "$(lancements) lancements"
awk -v w="$w" -v s="$s" -v b="$b" 'BEGIN { exit !(s - w < 4 && b - s < 8) }' && ok "aucune attente inutile : xfwm4 $w s, session $s s, barre $p s, bureau $b s" || ko "lent : xfwm4 $w s, session $s s, barre $p s, bureau $b s"
[ -z "$(journal)" ] && ok "rien dans le journal quand tout va bien" || ko "journal : $(journal)"

echo "4. xfwm4 mort, puis figé, au lancement"
session 1 0 0; attendre 40 processus xfdesktop || true; attendre 20 barre
barre && [ "$(lancements)" = 2 ] && journal | grep -q "mort avant d'être prêt" && ok "mort : relancé avant la session" || ko "mort : $(lancements) lancements, $(journal)"
session 0 1 0 "" FC_FIGE_XFWM4=5; attendre 60 processus xfdesktop || true; attendre 20 barre
barre && [ "$(lancements)" = 2 ] && [ "$(dans pgrep -u employe -c -x xfwm4)" = 1 ] && journal | grep -q "figé" && ok "figé : arrêté et relancé, un seul xfwm4 vivant" || ko "figé : $(lancements) lancements, $(journal)"

echo "5. Jamais prêt"
session 0 99 0 "" FC_LIMITE_XFWM4=10 FC_FIGE_XFWM4=60; attendre 40 processus xfdesktop && ok "la session s'ouvre quand même après la limite" || ko "session bloquée"
journal | grep -q "la session continue" && ok "trace dans le journal" || ko "journal : $(journal)"
sleep 15; [ "$(dans pgrep -u employe -c -x xfwm4)" = 1 ] && [ "$(lancements)" = 1 ] && ok "un seul xfwm4 : le gardien n'en lance pas un second" || ko "$(lancements) lancements"

dans mv /usr/bin/xprop /opt/vrai/xprop; session 0 0 0; attendre 40 processus xfdesktop || true; sleep 3; n="$(lancements)"; dans mv /opt/vrai/xprop /usr/bin/xprop
vivant && [ "$n" = 1 ] && attendre 20 barre && journal | grep -q "xprop absent" && ok "sans xprop : xfwm4 lancé quand même, avant la session, avec une trace" || ko "sans xprop : $n lancements, $(journal)"

echo "6. Compte ancien, session enregistrée"
en_session() { dans runuser -u employe -- bash -c 'export HOME=/home/employe DISPLAY=:5 DBUS_SESSION_BUS_ADDRESS="$(cat ~employe/bus)"; exec "$@"' _ "$@"; }
dans mv /etc/X11/Xsession.d/97fullclear-xfwm4 /root/; dans mv $P/xfce4-session.xml /root/
session 0 0 0; attendre 40 processus xfdesktop; attendre 20 barre; sleep 3
en_session dbus-send --session --print-reply --dest=org.xfce.SessionManager /org/xfce/SessionManager org.xfce.Session.Manager.Checkpoint string:Default >/dev/null 2>&1 || true
attendre 20 dans sh -c 'grep -q xfwm4 /home/employe/.cache/sessions/xfce4-session-*' && ok "session enregistrée d'origine : contient xfwm4" || ko "session non enregistrée"
dans mv /root/97fullclear-xfwm4 /etc/X11/Xsession.d/; dans mv /root/xfce4-session.xml $P/
session 0 0 0 garder; attendre 40 vivant; premier="$(dans pgrep -u employe -o -x xfwm4)"; attendre 40 processus xfdesktop || true; attendre 20 barre; sleep 12
[ "$(dans pgrep -u employe -x xfwm4 | tr '\n' ' ')" = "$premier " ] && [ "$(lancements)" = 1 ] && barre && ok "notre xfwm4 garde la place, barre gérée" || ko "xfwm4 : $premier puis $(dans pgrep -u employe -x xfwm4 | tr '\n' ' ') ; $(lancements) lancements"
p="$(ne xfce4-panel)"; awk -v p="$p" 'BEGIN { exit !(p < 15) }' && ok "pas d'attente en plus (barre à $p s)" || ko "barre à $p s"

echo "7. xfwm4 tué écran verrouillé"
verrou() { en_session timeout 10 xfce4-screensaver-command --query 2>&1 | grep "is active" >/dev/null; }
roses() { dans bash -c 'DISPLAY=:5 import -window root png:- | convert - -fill black +opaque "#FF00FF" -fill white -opaque "#FF00FF" -format "%[fx:int(w*h*mean)]" info:' 2>/dev/null || echo -1; }
session 0 0 0; attendre 40 processus xfdesktop; attendre 40 barre; sleep 18
docker exec -d $C runuser -u employe -- env HOME=/home/employe DISPLAY=:5 xterm -bg '#FF00FF' -fg '#FF00FF' -geometry 120x40+200+200; sleep 5
[ "$(roses)" -gt 50000 ] && ok "témoin : fenêtre ouverte, vue à l'écran" || ko "témoin : fenêtre invisible"
en_session timeout 10 xfce4-screensaver-command --lock >/dev/null 2>&1 || true; attendre 20 verrou || ko "verrouillage"
dans pkill -KILL -u employe -x xfwm4; max=0; lues=0
for _ in $(seq 40); do n="$(roses)"; [ "$n" -lt 0 ] || lues=$((lues + 1)); [ "$n" -le "$max" ] || max="$n"; done
[ "$max" = 0 ] && [ "$lues" -ge 35 ] && ! vivant && [ "$(lancements)" = 1 ] && ok "fenêtre pas vue sur ces $lues captures, xfwm4 pas relancé" || ko "fenêtre vue ($max points, $lues captures) ou relance ($(lancements) lancements)"
dans env DISPLAY=:5 xdotool mousemove 700 500 key shift; attendre 20 dans pgrep -u employe -f xfce4-screensaver-dialog || ko "mot de passe non demandé"
sleep 3; dans env DISPLAY=:5 xdotool type --delay 60 Essai-Verrou-1; dans env DISPLAY=:5 xdotool key Return
attendre 60 vivant && attendre 20 barre && ok "déverrouillé : le gardien relance xfwm4, barre gérée" || ko "après le déverrouillage : $(journal)"

echo "8. Autre bureau, déconnexion"
dans rm -f /tmp/lancements; dans runuser -u employe -- env DISPLAY=:5 XDG_CURRENT_DESKTOP=ubuntu:GNOME STARTUP=gnome-session sh -c '. /etc/X11/Xsession.d/97fullclear-xfwm4'; [ "$(lancements)" = 0 ] && ok "sous GNOME : rien" || ko "actif sous GNOME"
session 0 0 0; attendre 40 processus xfdesktop; attendre 20 barre
en_session timeout 10 dbus-send --session --print-reply --dest=org.xfce.SessionManager /org/xfce/SessionManager org.xfce.Session.Manager.Logout boolean:false boolean:false >/dev/null 2>&1 || true
attendre 30 sh -c "! docker exec $C pgrep -u employe -x xfce4-session" && ok "déconnexion : session fermée" || ko "session restée ouverte"
dans pkill -x Xvfb; attendre 15 sh -c "! docker exec $C pgrep -u employe -x xfwm4" && ok "xfwm4 s'arrête avec l'écran" || ko "xfwm4 resté"

echo
if [ "$echecs" -eq 0 ]; then echo "Essai démarrage de xfwm4 : tous les contrôles sont passés."; else echo "Essai démarrage de xfwm4 : $echecs contrôle(s) en échec."; fi
exit "$echecs"
