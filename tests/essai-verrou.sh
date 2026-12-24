#!/usr/bin/env bash
# Essai du verrouillage de l'écran XFCE (xfce/fullclear-verrou, xsecurelock, xss-lock) : rôle complet du bureau, paquets de
# Xubuntu 26.04, /etc/X11/Xsession et startxfce4, écran virtuel lu en continu (tests/verrou-xfwm4.py).
#  1. session : un seul verrou en marche, xfce4-screensaver absent, délai de 10 minutes ;
#  2. menu et raccourci (xflock4), délai d'inactivité, veille (réponse de LockCommand) : même verrou ; aspect (capture) ;
#  3. mot de passe : mauvais refusé, bon accepté ; déverrouillage forcé (Unlock de logind, SIGTERM) sans effet ;
#  4. clavier déjà pris : menu de la barre, clic droit, fenêtre qui tient clavier et souris, plein écran ;
#  5. programmes tués : saisie, fond, xsecurelock (durée découverte), fullclear-verrou, xss-lock, surveillant ;
#  6. employé : « xset s off » remis, deuxième verrou impossible ;
#  7. xfwm4 tué écran verrouillé, aussi pendant la saisie : rien ne se voit ; bureau utilisable après le mot de passe.
# Non essayé ici : mise en veille (tests/essai-veille.sh), consoles Ctrl+Alt+F1 à F12, second écran, annuaire, carte graphique.
# À lancer depuis postes/poste. Variables : IMAGE_UBUNTU, CA_PROXY, CGROUP_HOTE, CAPTURES (dossier), GARDER=1 (garder le
# conteneur), PRET=1 (reprendre un conteneur gardé, sans rejouer le rôle).
set -euo pipefail
echecs=0
ok() { echo "  OK    $1"; }
ko() { echo "  ÉCHEC $1"; echecs=$((echecs + 1)); }
C=poste-xfce; travail="$(mktemp -d)"
trap 'rm -rf "$travail"; [ "${GARDER:-0}" = 1 ] || docker rm -f $C >/dev/null 2>&1 || true' EXIT
dans() { docker exec -i $C "$@"; }
if [ "${PRET:-0}" != 1 ]; then
  # Conteneur et rôle : comme essai-bureau-xfce.sh.
  eval "$(sed -n '/^docker build -q -t essai\/xubuntu-bureau/,/^role > "\$travail\/r1/p' tests/essai-bureau-xfce.sh)"
fi
dans bash -c 'command -v xdotool >/dev/null || { apt-get update -qq; DEBIAN_FRONTEND=noninteractive apt-get install -y -qq xdotool; }; echo employe:Essai-Verrou-1 | chpasswd' >/dev/null 2>&1
docker cp tests/verrou-xfwm4.py $C:/root/verrou-xfwm4.py >/dev/null
cat > "$travail/prendre.py" <<'P'
import ctypes, sys, time
x = ctypes.CDLL("libX11.so.6"); x.XOpenDisplay.restype = ctypes.c_void_p; d = ctypes.c_void_p(x.XOpenDisplay(None))
x.XDefaultRootWindow.restype = x.XCreateSimpleWindow.restype = ctypes.c_ulong
r = ctypes.c_ulong(x.XDefaultRootWindow(d)); w = ctypes.c_ulong(x.XCreateSimpleWindow(d, r, 0, 0, 300, 300, 0, ctypes.c_ulong(0), ctypes.c_ulong(0xFFFF00)))
x.XMapWindow(d, w); x.XSync(d, 0); time.sleep(1); c = r if sys.argv[1] == "racine" else w; z = ctypes.c_ulong(0)
print(x.XGrabKeyboard(d, c, 1, 1, 1, z), x.XGrabPointer(d, c, 1, 4, 1, 1, z, z, z), flush=True); x.XSync(d, 0); time.sleep(600)
P
cat > "$travail/fenetre.py" <<'P'
# Fenêtre témoin rose, gérée par xfwm4, qu'aucune touche ne ferme.
import ctypes, time
x = ctypes.CDLL("libX11.so.6"); x.XOpenDisplay.restype = ctypes.c_void_p; d = ctypes.c_void_p(x.XOpenDisplay(None))
x.XDefaultRootWindow.restype = x.XCreateSimpleWindow.restype = ctypes.c_ulong
w = ctypes.c_ulong(x.XCreateSimpleWindow(d, ctypes.c_ulong(x.XDefaultRootWindow(d)), 200, 200, 730, 550, 0, ctypes.c_ulong(0), ctypes.c_ulong(0xFF00FF)))
x.XStoreName(d, w, b"Temoin"); x.XMapWindow(d, w); x.XSync(d, 0)
while True: x.XSync(d, 0); time.sleep(1)
P
docker cp "$travail/fenetre.py" $C:/root/fenetre.py >/dev/null; dans chmod 644 /root/fenetre.py
docker cp "$travail/prendre.py" $C:/root/prendre.py >/dev/null; dans chmod 755 /root; dans chmod 644 /root/prendre.py

session() {
  dans bash -c 'pkill -u employe; pkill -x Xvfb; sleep 2; pkill -KILL -u employe; rm -f /tmp/.X5-lock /home/employe/.xsession-errors; journalctl --rotate; journalctl --vacuum-time=1s' >/dev/null 2>&1 || true
  docker exec -d $C Xvfb :5 -screen 0 1536x1024x24 -dpi 96 -fbdir /dev/shm; sleep 1
  docker exec -d $C runuser -u employe -- env HOME=/home/employe USER=employe LANG=fr_BE.UTF-8 DISPLAY=:5 DESKTOP_SESSION=xubuntu XDG_CURRENT_DESKTOP=XFCE XDG_SESSION_TYPE=x11 \
    XDG_CONFIG_DIRS=/etc/xdg/xdg-xubuntu:/etc/xdg XDG_RUNTIME_DIR="/run/user/$(dans id -u employe)" \
    bash -c 'cd; setxkbmap be 2>/dev/null; exec dbus-run-session -- bash -c "echo \$DBUS_SESSION_BUS_ADDRESS > ~/bus; exec /etc/X11/Xsession startxfce4"'
  attendre 60 dans pgrep -u employe -x xfdesktop || ko "session non ouverte"; attendre 30 etat ouvert || ko "surveillant du verrou absent"; attendre 15 dans pgrep -u employe -x xss-lock || ko "xss-lock absent"; sleep 6
}
attendre() { local n="$1"; shift; for _ in $(seq "$n"); do "$@" >/dev/null 2>&1 && return 0; sleep 1; done; return 1; }
ses() { dans runuser -u employe -- bash -c 'export HOME=/home/employe DISPLAY=:5 LANG=fr_BE.UTF-8 XDG_RUNTIME_DIR=/run/user/$(id -u) XDG_CURRENT_DESKTOP=XFCE DBUS_SESSION_BUS_ADDRESS="$(cat ~employe/bus)"; exec "$@"' _ "$@"; }
fond() { docker exec -d $C runuser -u employe -- bash -c 'export HOME=/home/employe DISPLAY=:5 LANG=fr_BE.UTF-8 XDG_RUNTIME_DIR=/run/user/$(id -u) XDG_CURRENT_DESKTOP=XFCE DBUS_SESSION_BUS_ADDRESS="$(cat ~employe/bus)"; exec "$@"' _ "$@"; }
etat() { [ "$(ses /usr/local/bin/fullclear-verrou etat)" = "$1" ]; }
couvert() { dans test -e "/run/user/$(dans id -u employe)/fullclear-verrou:5/actif" && [ "$(dans pgrep -u employe -c -x xsecurelock)" = 1 ]; }
touche() { dans env DISPLAY=:5 xdotool key "$1"; }
mdp() { touche shift; sleep 2; dans env DISPLAY=:5 xdotool type --delay 60 "$1"; touche Return; }
ouvrir() { mdp Essai-Verrou-1; attendre 15 etat ouvert; }
journal() { dans journalctl -t fullclear-verrou --no-pager -o cat 2>/dev/null; }
voir() { dans python3 -I /root/verrou-xfwm4.py voir; }
rose() { fond python3 -I /root/fenetre.py; sleep 4; voir | grep "rose=oui bureau=oui" >/dev/null || ko "fenêtre ou bureau invisible avant le verrou : $(voir)"; }
cache() { voir | grep "rose=non bureau=non" >/dev/null; }
photo() { [ -z "${CAPTURES:-}" ] || { dans bash -c 'DISPLAY=:5 import -window root png:-' > "$CAPTURES/$1.png"; }; }
suivre() { FC_RACINE="/proc/$(docker inspect -f "{{.State.Pid}}" $C)/root" FC_UID="$(dans id -u employe)" python3 -I tests/verrou-xfwm4.py suivre "$@"; }

# Lecture de l'écran valable : 4 000 images au moins en 4 s, jamais plus de 20 ms sans regarder.
valable() { awk -F'[= ]|ms' '{ for (i = 1; i < NF; i++) { if ($i == "images") n = $(i + 1); if ($i == "plus_long_trou") t = $(i + 1) } } END { exit !(n >= 4000 && t <= 20) }' <<< "$1"; }
duree_vue() { sed -n 's/.*autre_que_verrou=\([0-9.]*\)ms.*/\1/p' <<< "$1"; }

# Comme dans une session graphique locale (allow_active=yes) : sans elle, polkit refuse « block » à l'employé du conteneur.
dans tee /etc/polkit-1/rules.d/00-essai.rules >/dev/null <<'P'
polkit.addRule(function(action, subject) { if (action.id == "org.freedesktop.login1.inhibit-block-sleep" && subject.user == "employe") return polkit.Result.YES; });
P
dans chmod 644 /etc/polkit-1/rules.d/00-essai.rules; dans systemctl restart polkit; sleep 1
dans runuser -u employe -- systemd-inhibit --what=sleep --mode=block true || ko "témoin : règle d'essai sans effet"

echo "1. Session"
# Profil d'avant la mise à jour : affichage composé choisi, xfce4-screensaver retiré du lancement automatique, et une copie de
# notre lanceur de session coupée (réserve E1). Rien de tout cela ne doit couper le verrou.
dans bash -c 'rm -rf ~employe/.config ~employe/.cache; mkdir -p ~employe/.config/autostart ~employe/.config/xfce4/xfconf/xfce-perchannel-xml
  for f in fullclear-session-xfce xfce4-screensaver; do printf "[Desktop Entry]\nType=Application\nName=x\nExec=/bin/true\nHidden=true\n" > ~employe/.config/autostart/$f.desktop; done
  printf "<?xml version=\"1.0\" encoding=\"UTF-8\"?>\n<channel name=\"xfwm4\" version=\"1.0\">\n  <property name=\"general\" type=\"empty\">\n    <property name=\"use_compositing\" type=\"bool\" value=\"true\"/>\n  </property>\n</channel>\n" > ~employe/.config/xfce4/xfconf/xfce-perchannel-xml/xfwm4.xml
  chown -R employe: ~employe/.config'
session; [ "$(ses xfconf-query -c xfwm4 -p /general/use_compositing)" = false ] && ses xset q | grep -E "timeout: +600 " >/dev/null && dans pgrep -u employe -x xss-lock >/dev/null && ses xflock4 && couvert && ouvrir \
  && ok "ancien profil, lanceur coupé par l'employé (E1) : surveillant en marche, 10 minutes, verrou, affichage composé coupé" || ko "ancien profil"
dans rm -rf /home/employe/.config
session; rose
[ "$(dans pgrep -u employe -c -x xss-lock)" = 1 ] && ! dans pgrep -u employe -x xfce4-screensav >/dev/null && ok "xss-lock en marche, xfce4-screensaver absent : un seul verrou" || ko "verrous en marche"
ses xset q | grep -E "timeout: +600 " >/dev/null && ok "délai : 10 minutes" || ko "délai : $(ses xset q | grep timeout)"

echo "2. Déclenchements"
t="$(date +%s%N)"; ses xflock4 && couvert && cache && ok "menu et raccourci (xflock4) : écran couvert en $((($(date +%s%N) - t) / 1000000)) ms, puis la main rendue" || ko "xflock4 : $(voir)"
photo verrou-repos; touche shift; sleep 3; photo verrou-saisie
[ "$(dans pgrep -u employe -c -x xsecurelock)" = 1 ] && ses xflock4 && [ "$(dans pgrep -u employe -c -x xsecurelock)" = 1 ] && ok "deuxième demande : toujours un seul verrou" || ko "deux verrous"
ouvrir && voir | grep "rose=oui bureau=oui" >/dev/null && ok "bon mot de passe : bureau revenu" || ko "déverrouillage : $(voir)"
[ "$(ses xfconf-query -c xfce4-session -p /general/LockCommand)" = "/usr/local/bin/fullclear-verrou verrouiller" ] && ok "capot et veille (xfce4-power-manager) : même commande" || ko "LockCommand"
dans sed -i 's/^DELAI=600$/DELAI=25/' /usr/local/bin/fullclear-verrou; session; rose; ! couvert || ko "verrouillé trop tôt"
attendre 40 couvert && cache && ok "sans activité (délai ramené à 25 s pour l'essai) : verrouillé par xss-lock" || ko "inactivité : $(voir)"; ouvrir || ko "déverrouillage après inactivité"
dans sed -i 's/^DELAI=25$/DELAI=600/' /usr/local/bin/fullclear-verrou; session; rose

# Processeur très lent, deux demandes à la fois (gestionnaire d'énergie et xss-lock) : le bon mot de passe ouvre pour de bon.
docker update --cpus 0.5 $C >/dev/null; bons=0
for _ in $(seq 8); do
  fond /usr/local/bin/fullclear-verrou ecran auto; ses xflock4 || true; attendre 30 couvert || true; sleep 1; mdp Essai-Verrou-1
  if attendre 25 etat ouvert && sleep 6 && etat ouvert && ! couvert; then bons=$((bons + 1)); else mdp Essai-Verrou-1; attendre 25 etat ouvert || true; fi
done
docker update --cpus "$(nproc)" $C >/dev/null
[ "$bons" = 8 ] && [ "$(journal | grep -c "disparu")" = 0 ] && ok "8 fois sur 8 : ouvert une fois, jamais reverrouillé tout seul" || ko "reverrouillé tout seul : $bons bons sur 8 ; $(journal | grep "disparu" | tail -1)"

echo "3. Mot de passe"
ses xflock4; mdp Mauvais-1; sleep 4; couvert && cache && ok "mauvais mot de passe : refusé" || ko "mauvais mot de passe"
dans pkill -TERM -u employe -f "[f]ullclear-verrou ecran" || true; dans pkill -TERM -u employe -x xss-lock || true; sleep 3; attendre 5 couvert && cache && ok "déverrouillage forcé (SIGTERM, fin de xss-lock) : toujours verrouillé" || ko "déverrouillé sans mot de passe"
ouvrir && ok "bon mot de passe : ouvert" || ko "bon mot de passe refusé"

echo "4. Clavier déjà pris"
pris() {  # nom : verrou demandé, couvert en 10 s au plus, puis ouvert par le mot de passe
  local d=0; t="$(date +%s%N)"; ses xflock4 || d=1; local ms=$((($(date +%s%N) - t) / 1000000))
  if [ $d = 0 ] && couvert && cache; then ok "$1 : verrouillé en $ms ms"; else ko "$1 : pas verrouillé ($(voir) ; $(journal | tail -1))"; photo "echec-$(tr ' ' '-' <<< "$1")"; fi
  ouvrir || ko "$1 : déverrouillage"
}
fond xfce4-popup-whiskermenu; sleep 3; pris "menu de la barre ouvert"; touche Escape
dans env DISPLAY=:5 xdotool mousemove 1200 800 click 3; sleep 2; pris "menu du clic droit ouvert"; touche Escape
fond xfce4-popup-whiskermenu; sleep 3; dans env DISPLAY=:5 xwininfo -root -tree | grep -i whisker >/dev/null || true; touche Escape; sleep 1; voir | grep "rose=oui bureau=oui" >/dev/null && ok "après ces verrouillages : fenêtre, barre et dock intacts" || ko "bureau après la reprise du clavier : $(voir)"
fond python3 -I /root/prendre.py fenetre; sleep 3; pris "clavier et souris tenus par une fenêtre"; dans pkill -f "[p]rendre.py" || true; sleep 1
# Prise par la fenêtre racine (c'est aussi le cas de la capture d'écran par sélection) : le serveur X la rend.
fond python3 -I /root/prendre.py racine; sleep 3; pris "clavier et souris tenus par la racine"; dans pkill -f "[p]rendre.py" || true; sleep 1
dans bash -c 'command -v xfce4-screenshooter >/dev/null || DEBIAN_FRONTEND=noninteractive apt-get install -y -qq xfce4-screenshooter' >/dev/null 2>&1
fond xfce4-screenshooter -r; sleep 3; dans pgrep -u employe -f screenshooter >/dev/null || ko "capture non lancée"; pris "capture d'écran par sélection"; dans pkill -u employe -f screenshooter || true; sleep 1
ses setxkbmap -option grab:break_actions -option compose:ralt; ses xflock4; ! ses setxkbmap -query | grep "grab:" >/dev/null && ses setxkbmap -query | grep "compose:ralt" >/dev/null \
  && ok "option du clavier qui permettrait d'arrêter le verrou : retirée, les autres gardées" || ko "options : $(ses setxkbmap -query | tail -1)"
for k in ctrl+alt+KP_Divide ctrl+alt+KP_Multiply XF86Ungrab XF86ClearGrab ctrl+alt+BackSpace alt+Tab ctrl+alt+Delete Print; do touche "$k"; done
r="$(python3 -c 'import random; random.seed(7); print(" ".join(random.choice("a z e r 1 2 F1 F5 F12 Tab Up Left Super_L ctrl+c ctrl+alt+l alt+F4 shift+Insert Menu".split()) for _ in range(400)))')"
dans env DISPLAY=:5 xdotool key --delay 5 $r; touche Return; sleep 4; dans env DISPLAY=:5 xdotool type --delay 1 "$(head -c 3000 /dev/zero | tr '\0' x)"; touche Return; sleep 5
[ "$(journal | grep -c "verrou arrêté")" = 0 ] && couvert && cache && ok "touches au hasard (400), mot de passe de 3 000 caractères : verrou jamais arrêté" || ko "verrou arrêté au clavier : $(journal | tail -2)"
ouvrir || ko "déverrouillage après les touches au hasard"
# Vraiment impossible (essai : xsecurelock remplacé par un programme qui échoue).
dans mv /usr/bin/xsecurelock /opt/xsecurelock; dans bash -c 'printf "#!/bin/sh\nexit 1\n" > /usr/bin/xsecurelock; chmod 755 /usr/bin/xsecurelock'
r=0; ses xflock4 || r=1; [ "$r" = 1 ] && journal | grep "PAS verrouillé" >/dev/null && ! etat ouvert && ok "verrou impossible : la commande échoue (pas de veille), message affiché" || ko "verrou impossible (code $r)"; photo verrou-impossible
# La mise en veille elle-même : tests/essai-veille.sh. Ici : refus des demandes pendant les essais ratés, levé ensuite.
retenue() { dans systemd-inhibit --list --no-legend 2>/dev/null | grep "Full Clear" | grep -c "$1" || true; }
[ "$(retenue delay)" = 1 ] && [ "$(retenue block)" = 1 ] && ok "essais ratés : veille retenue, et nouvelles demandes refusées" || ko "veille non retenue : $(dans systemd-inhibit --list --no-legend 2>&1 | head -4)"
ses timeout 5 /usr/local/bin/fullclear-verrou ecran && ko "2e demande : rend la main écran ouvert" || ok "2e demande pendant les essais : attend"
dans bash -c 'mv /opt/xsecurelock /usr/bin/xsecurelock'; attendre 8 couvert && cache && ok "de nouveau possible : verrouillé aussitôt" || ko "pas verrouillé ensuite"; sleep 3; [ "$(retenue block)" = 0 ] && ok "écran couvert : demandes de veille de nouveau acceptées" || ko "veille encore refusée"; ouvrir || ko "déverrouillage"
# Réserve R8 : la veille n'est pas retenue pour toujours. Lanceur tué pendant que le verrou échoue, puis verrou posé.
dans mv /usr/bin/xsecurelock /opt/xsecurelock; dans bash -c 'printf "#!/bin/sh\nexit 1\n" > /usr/bin/xsecurelock; chmod 755 /usr/bin/xsecurelock'
ses xflock4 || true; [ "$(retenue block)" = 1 ] || ko "témoin : veille non refusée pendant les essais"
dans pkill -KILL -u employe -f "[f]ullclear-verrou ecran"; sleep 1; dans mv /opt/xsecurelock /usr/bin/xsecurelock; attendre 15 couvert || ko "verrou pas remis après la mort du lanceur"; sleep 5
[ "$(retenue block)" = 0 ] && couvert && ok "lanceur tué pendant les essais, puis verrou posé : demandes de veille de nouveau acceptées" || ko "veille encore refusée ($(retenue block))"
dans pkill -KILL -x Xvfb; sleep 30
[ "$(retenue sleep)" = 0 ] && ! dans pgrep -u employe -f "[f]ullclear-verrou ecran" >/dev/null && ok "serveur X tué écran verrouillé : 30 s après, ni lanceur ni veille retenue" || ko "après la mort de X : $(retenue sleep) retenue(s), $(dans pgrep -u employe -af "[f]ullclear-verrou" | tr '\n' ' ')"
session; rose; ses xflock4 && couvert && cache && ok "connexion suivante : normale, verrou normal" || ko "connexion suivante"; ouvrir || ko "déverrouillage après la mort de X"
# Dernier recours : personne devant l'écran, verrou impossible pendant 60 s (délai ramené à 6 s pour l'essai).
dans mv /usr/bin/xsecurelock /opt/xsecurelock; dans bash -c 'printf "#!/bin/sh\nexit 1\n" > /usr/bin/xsecurelock; chmod 755 /usr/bin/xsecurelock; cp /usr/local/bin/fullclear-verrou /root/fv; sed -i "s/limite=60/limite=6/; s/limite=45/limite=6/" /usr/local/bin/fullclear-verrou'
fond /usr/local/bin/fullclear-verrou ecran auto; sleep 25
dans pgrep -u employe -x xfce4-session >/dev/null && journal | grep "fermeture de la session non activée" >/dev/null && ok "dernier recours coupé (réglage par défaut) : session gardée, noté" || ko "dernier recours coupé : $(journal | tail -1)"
dans sed -i 's/^FERMER_SESSION=non/FERMER_SESSION=oui/' /etc/xdg/xdg-fullclear/verrou.conf; session
r=0; ses xflock4 || r=1; sleep 15; dans pgrep -u employe -x xfce4-session >/dev/null && ok "dernier recours activé, verrou demandé à la main (menu) : session gardée" || ko "session fermée après une demande à la main"
session; ses xflock4 || true; dans pgrep -u employe -x xfce4-session >/dev/null || ko "session fermée trop tôt"; fond /usr/local/bin/fullclear-verrou ecran auto; attendre 40 sh -c "! docker exec $C pgrep -u employe -x xfce4-session" && ok "demande à la main en cours, puis automatique (veille) : le dernier recours joue" || ko "demande à la main puis automatique : session gardée"
session; fond /usr/local/bin/fullclear-verrou ecran auto; attendre 40 sh -c "! docker exec $C pgrep -u employe -x xfce4-session" && journal | grep "session fermée" >/dev/null && ok "dernier recours activé, verrouillage automatique : session fermée" || ko "dernier recours activé : $(journal | tail -2)"
dans bash -c 'mv /opt/xsecurelock /usr/bin/xsecurelock; cp /root/fv /usr/local/bin/fullclear-verrou; sed -i "s/^FERMER_SESSION=oui/FERMER_SESSION=non/" /etc/xdg/xdg-fullclear/verrou.conf'; session; rose

echo "5. Programmes tués"
ses xflock4; touche shift; sleep 2
for p in auth_x11 authproto_pam saver_blank saver_multiplex; do
  dans pgrep -u employe -f "$p" >/dev/null && l=" (en marche)" || l=" (absent)"; r="$(suivre "$p")"
  grep "autre_que_verrou=0.0ms" <<< "$r" >/dev/null && valable "$r" && couvert && ok "$p tué$l : écran toujours couvert" || ko "$p tué$l : $r"
  touche shift; sleep 1
done
touche Escape; sleep 1; vues=0; pire=0; for i in 1 2 3 4 5; do r="$(suivre xsecurelock)"; echo "        xsecurelock tué, $i : $r"; attendre 5 couvert || ko "xsecurelock pas remis"
  v="$(duree_vue "$r")"; valable "$r" && awk -v v="$v" 'BEGIN { exit !(v > 0) }' && vues=$((vues + 1)); pire="$(awk -v a="$pire" -v b="$v" 'BEGIN { print (a > b ? a : b) }')"; done
[ "$vues" = 5 ] && awk -v p="$pire" 'BEGIN { exit !(p <= 1000) }' && ok "témoin : l'écran découvert est bien vu à chaque mort de xsecurelock ; $pire ms au plus" || ko "xsecurelock tué : vu $vues fois sur 5, $pire ms au plus"
cache && journal | grep "remis" >/dev/null && ok "xsecurelock tué 5 fois : remis à chaque fois, trace dans le journal" || ko "après xsecurelock tué"
dans pkill -KILL -u employe -f "[f]ullclear-verrou ecran"; dans pkill -KILL -u employe -x xsecurelock; sleep 1; attendre 10 couvert && cache && ok "xsecurelock et son lanceur tués ensemble : verrou remis par le surveillant" || ko "surveillant : $(voir)"
ouvrir || ko "déverrouillage après les programmes tués"
ses xflock4; dans pkill -KILL -u employe -f "[f]ullclear-verrou ecran"; sleep 4; couvert && cache && ! etat ouvert && ok "lanceur seul tué : écran couvert, état « verrouillé »" || ko "lanceur seul tué"
ouvrir || { attendre 5 couvert; ouvrir; } && ok "puis ouvert par le mot de passe (demandé deux fois au plus)" || ko "déverrouillage après le lanceur tué"
dans pkill -KILL -u employe -x xss-lock; attendre 5 dans pgrep -u employe -x xss-lock && ok "xss-lock tué : relancé" || ko "xss-lock absent"
dans pkill -KILL -u employe -f "[f]ullclear-verrou veiller"; sleep 3; etat ouvert && [ "$(dans pgrep -u employe -c -x xss-lock)" = 1 ] && [ "$(dans pgrep -u employe -c -f "[f]ullclear-verrou veiller")" = 1 ] && ok "surveillant tué : relancé, un seul xss-lock" || ko "surveillant tué"
ses xflock4; for x in "-f [f]ullclear-verrou" "-x xss-lock" "-x xsecurelock"; do dans pkill -KILL -u employe $x || true; done; sleep 2
etat inconnu && ok "tout tué d'un coup : l'état dit « inconnu », pas « verrouillé »" || ko "tout tué : état $(ses /usr/local/bin/fullclear-verrou etat)"
session; rose
aides() { dans ps -u employe -o args --no-headers | grep -cE "^(saver_|auth|pgrp_placeholde|sleep 86400|.pgrp_placeholde)" || true; }
ses xflock4; sleep 2; normal="$(aides)"; for i in 1 2 3; do dans pkill -KILL -u employe -x xsecurelock; sleep 3; attendre 8 couvert; done; n="$(aides)"; [ "$normal" -gt 0 ] && [ "$n" -le "$normal" ] && ok "restes d'un xsecurelock tué : retirés" || ko "restes d'un xsecurelock tué : $n au lieu de $normal"; ouvrir || ko "déverrouillage"
ses xflock4; sleep 1; a="$(dans bash -c 'cat /proc/$(pgrep -u employe -x xsecurelock)/oom_score')"; b="$(dans bash -c 'for p in $(pgrep -u employe -x "xfdesktop|xfce4-panel|Thunar"); do cat /proc/$p/oom_score; done | sort -n | head -1')"
[ "$((b - a))" -ge 100 ] && ok "mémoire pleine : note du verrou $a, bureau et barre $b ou plus" || ko "mémoire pleine : note $a, bureau $b"
ouvrir || ko "déverrouillage"; fond bash -c 'echo 200 > /proc/self/oom_score_adj; exec /usr/local/bin/fullclear-verrou ecran'; attendre 15 couvert || ko "lancement direct"
[ "$(dans bash -c 'cat /proc/$(pgrep -u employe -x xsecurelock)/oom_score_adj')" = 0 ] && ok "lancé directement par un programme de la session : note mémoire d'origine quand même" || ko "note du lancement direct"
# Vraie saturation : 1,5 Go pour le conteneur, 40 programmes de la session qui grossissent ensemble.
dans bash -c 'cat > /opt/remplir.py' <<'P'
import os, time
open("/proc/self/oom_score_adj", "w").write("200")   # comme tout programme de la session
for _ in range(40):
    if os.fork() == 0:
        t = []
        while True: t.append(bytearray(os.urandom(1 << 20))); time.sleep(0.01)
time.sleep(60)
P
dans chmod 644 /opt/remplir.py; x="$(dans pgrep -u employe -x xsecurelock)"; tues="$(docker exec $C bash -c 'awk "/^oom_kill /{print \$2}" /sys/fs/cgroup/memory.events 2>/dev/null || true')"
docker update --memory 1500m --memory-swap 1500m $C >/dev/null; fond python3 -I /opt/remplir.py; sleep 45; dans pkill -KILL -u employe -f "[r]emplir.py" || true; sleep 3
morts="$(dmesg 2>/dev/null | grep -c "Killed process.*python3" || true)"; docker update --memory 0 --memory-swap -1 $C >/dev/null 2>&1 || docker update --memory 14g --memory-swap 14g $C >/dev/null
[ "$(dans pgrep -u employe -x xsecurelock)" = "$x" ] && couvert && cache && [ "$morts" -gt 0 ] && ok "vraie saturation : $morts programmes supprimés par le noyau, verrou jamais arrêté" || ko "saturation ($morts supprimés, xsecurelock $x puis $(dans pgrep -u employe -x xsecurelock))"
ouvrir || ko "déverrouillage après la saturation"
# Processeur limité au quart de cette machine : un seul processeur pour tout le conteneur.
docker update --cpus "$(awk -v n="$(nproc)" 'BEGIN { print n / 4 }')" $C >/dev/null
dans env DISPLAY=:5 xdotool mousemove 1200 800 click 3; sleep 4; pris "processeur au quart, menu du clic droit ouvert"; touche Escape
ses xflock4; pire=0; vues=0; for i in 1 2 3; do r="$(suivre xsecurelock)"; echo "        processeur au quart, xsecurelock tué, $i : $r"; attendre 10 couvert || ko "pas remis"; v="$(duree_vue "$r")"; awk -v v="$v" 'BEGIN { exit !(v > 0) }' && vues=$((vues + 1)); pire="$(awk -v a="$pire" -v b="$v" 'BEGIN { print (a > b ? a : b) }')"; sleep 1; done
[ "$vues" = 3 ] && awk -v p="$pire" 'BEGIN { exit !(p <= 1000) }' && ok "processeur au quart, xsecurelock tué : découvert $pire ms au plus" || ko "processeur au quart : vu $vues fois, $pire ms"
docker update --cpus "$(nproc)" $C >/dev/null; ouvrir || ko "déverrouillage"

# Barre tuée écran verrouillé : xfce4-session la relance elle-même. Elle ne doit ni se voir, ni recevoir un clic ou une touche.
session; rose
menu_ouvert() { dans env DISPLAY=:5 bash -c 'for f in $(xwininfo -root -tree | grep -i "whiskermenu\|Whisker Menu" | grep -o "^ *0x[0-9a-f]*"); do xwininfo -id $f; done' 2>/dev/null | grep "Map State: IsViewable" >/dev/null; }
cliquer() { dans env DISPLAY=:5 xdotool mousemove 20 10 click 1; }
barre_pid() { dans pgrep -u employe -ox xfce4-panel || true; }
cliquer; sleep 2; menu_ouvert && ok "témoin : écran ouvert, un clic sur la barre ouvre le menu" || ko "témoin : le clic n'ouvre pas le menu"; touche Escape; sleep 1; ! menu_ouvert || ko "menu resté ouvert"
bons=0; relancees=0; clics=0
for i in $(seq 10); do
  case $i in 5 | 9) session; rose ;; esac   # xfce4-session ne relance un même programme que 5 fois par session
  ses xflock4; sleep 1; avant="$(barre_pid)"
  if [ $((i % 2)) = 0 ]; then touche shift; sleep 2.5; docker exec -d $C env DISPLAY=:5 xdotool type --delay 400 "essai de saisie pendant dix secondes"; fi
  FC_DUREE=12 suivre xfce4-panel > "$travail/barre.txt" & s=$!
  sleep 6; apres="$(barre_pid)"; [ -z "$apres" ] || [ "$apres" = "$avant" ] || relancees=$((relancees + 1))
  for _ in 1 2 3; do cliquer; sleep 0.7; ! menu_ouvert || clics=$((clics + 1)); done
  wait $s; r="$(cat "$travail/barre.txt")"
  if grep "^tues=1 .*autre_que_verrou=0.0ms" <<< "$r" >/dev/null && valable "$r" && couvert; then bons=$((bons + 1)); else echo "        $i : $r"; fi
  dans pkill -x xdotool || true; touche Escape; sleep 1; ouvrir || ko "déverrouillage"; sleep 3; ! menu_ouvert || clics=$((clics + 1))
done
[ "$relancees" = 10 ] && ok "témoin : barre bien relancée écran verrouillé, 10 fois sur 10" || ko "témoin : barre relancée $relancees fois sur 10 seulement"
[ "$bons" = 10 ] && ok "barre tuée puis relancée sous le verrou, 10 fois 12 s, une sur deux pendant la saisie : rien ne se voit" || ko "barre sous le verrou : $bons bons sur 10"
[ "$clics" = 0 ] && ok "aucun clic n'atteint la barre écran verrouillé" || ko "clic reçu par la barre : $clics fois"
voir | grep "rose=oui bureau=oui" >/dev/null && ok "ensuite : barre, dock et fenêtre visibles" || ko "bureau ensuite : $(voir)"

echo "6. Employé"
ses xset s off; sleep 3; ses xset q | grep -E "timeout: +600 " >/dev/null && ok "« xset s off » : délai de 10 minutes remis" || ko "délai coupé"

echo "7. xfwm4 tué écran verrouillé"
session; fond display -size 1536x1024 -immutable xc:'#FF00FF'; sleep 3; dans env DISPLAY=:5 xdotool key alt+F11; sleep 3   # plein écran
fond gdbus call --session --dest org.freedesktop.Notifications --object-path /org/freedesktop/Notifications --method org.freedesktop.Notifications.Notify essai 0 dialog-information "Essai" "Notification" "[]" "{}" 0; sleep 2
ses xflock4; sleep 1; cache || ko "plein écran et notification visibles"; r="$(suivre xfwm4)"; grep "autre_que_verrou=0.0ms" <<< "$r" >/dev/null && valable "$r" && ok "fenêtre plein écran et notification affichées : rien ne se voit" || ko "plein écran, notification : $r"; ouvrir || ko "déverrouillage"
session; rose
ses xflock4; touche shift; sleep 3; r="$(suivre xfwm4)"; grep "fin=non" <<< "$r" >/dev/null && cache && ok "pendant la saisie : écran toujours couvert ($r)" || ko "xfwm4 tué pendant la saisie : $r"
ouvrir && attendre 60 dans pgrep -u employe -x xfwm4 && sleep 25 || ko "xfwm4 pas revenu"
# Critère strict de la sécurité (réserve C1) : 10 morts, aucune image du bureau ni d'une fenêtre, même d'une milliseconde. xfwm4
# est remis à la main entre deux morts (personne ne le relance écran verrouillé). Le même essai avec xfce4-screensaver
# montrait autre chose que le verrou à chaque mort : tests/mesures/.
ses xflock4; sleep 1; bons=0
for i in $(seq "${ESSAIS_VERROU:-10}"); do
  dans pgrep -u employe -x xfwm4 >/dev/null || { fond env -u SESSION_MANAGER xfwm4; attendre 20 dans pgrep -u employe -x xfwm4; sleep 4; }
  if [ $((i % 2)) = 0 ]; then touche shift; sleep 2.5; else touche Escape; sleep 1; fi   # une fois sur deux, pendant la saisie
  # Chaque relance de xfwm4 descend la fenêtre témoin de 36 pixels : remise en place, et vérifiée, sinon elle sort de l'écran.
  dans env DISPLAY=:5 xdotool search --name '^Temoin$' windowmove 200 200 >/dev/null 2>&1 || true; sleep 0.3
  y="$(dans env DISPLAY=:5 xwininfo -name Temoin | sed -n 's/.*Absolute upper-left Y: *//p')"; [ "$y" -ge 0 ] && [ "$y" -lt 400 ] && enplace=$((${enplace:-0} + 1)) || echo "        $i : fenêtre à y=$y"
  r="$(suivre xfwm4)"; pire="$(sed -n 's/.*plus_long_trou=\([0-9.]*\)ms.*/\1/p' <<< "$r")"; trou="$(awk -v a="${trou:-0}" -v b="$pire" 'BEGIN { print (a > b ? a : b) }')"
  if grep "^tues=1 .*autre_que_verrou=0.0ms" <<< "$r" >/dev/null && valable "$r"; then bons=$((bons + 1)); else echo "        $i : $r"; fi
done
[ "$bons" = "${ESSAIS_VERROU:-10}" ] && couvert && ok "$bons morts sur $bons, une sur deux pendant la saisie : rien ne se voit (jamais plus de $trou ms sans regarder)" || ko "xfwm4 tué : $bons bons sur ${ESSAIS_VERROU:-10}"
[ "${enplace:-0}" = "${ESSAIS_VERROU:-10}" ] && ok "fenêtre témoin à sa place avant chaque mort" || ko "fenêtre témoin à sa place ${enplace:-0} fois seulement"
! dans pgrep -u employe -x xfwm4 >/dev/null && ok "xfwm4 pas relancé écran verrouillé" || ko "xfwm4 relancé"
ouvrir && attendre 40 dans pgrep -u employe -x xfwm4 && sleep 25 && voir | grep "rose=oui bureau=oui" >/dev/null && ok "après le mot de passe : xfwm4 relancé, barre, dock et fenêtre visibles" || ko "bureau après le verrou : $(voir) ; $(dans journalctl -t fullclear-xfwm4 --no-pager -o cat | tail -3)"
photo bureau-apres

echo
if [ "$echecs" -eq 0 ]; then echo "Essai verrou : tous les contrôles sont passés."; else echo "Essai verrou : $echecs contrôle(s) en échec."; fi
exit "$echecs"
