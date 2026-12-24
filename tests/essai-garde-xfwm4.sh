#!/usr/bin/env bash
# Essai du gardien de xfwm4 (xfce/fullclear-garde-xfwm4) dans une vraie session XFCE (paquets de Xubuntu 26.04, écran virtuel) :
#  1. témoin sans gardien : xfwm4 mort à son premier lancement n'est pas relancé (défaut vu le 23/12/2026) ;
#  2. même chose avec le gardien : xfwm4 relancé, barre affichée, trace dans le journal ;
#  3. xfwm4 tué en pleine session : il revient ;
#  4. remplacement voulu (openbox --replace) : pas gêné ;
#  5. xfwm4 qui meurt toujours : 5 relances au plus, puis abandon noté ;
#  6. écran verrouillé, xfwm4 tué : pas de relance avant le déverrouillage, la fenêtre ouverte ne se voit jamais, mot de
#     passe toujours demandé ; état du verrou illisible : pas de relance ;
#  7. xfwm4 qui meurt tard (20 s, après l'attente de 8 s de xfce4-session, comme sur un PC très lent) : relancé à la
#     première session d'un compte neuf, et pour un compte déjà configuré ;
#  8. barre et dock restés cachés après une relance (vu par D le 23/12/2026) : barre relancée une fois, revue à l'image ;
#     xfwm4 lent (70 s sans être prêt) : noté, jamais tué ;
#  9. fin de session : le gardien s'arrête ; hors de XFCE : il ne fait rien.
# À lancer depuis postes/poste. Variables : IMAGE_UBUNTU, CGROUP_HOTE.
# TOURS_BARRE (3) : passages du cas 8 ; GARDIEN=<commit> : cas 8 seulement, avec ce gardien (témoin : a29f486f échoue).
set -euo pipefail
echecs=0
ok() { echo "  OK    $1"; }
ko() { echo "  ÉCHEC $1"; echecs=$((echecs + 1)); }
trap '[ "${GARDER:-0}" = 1 ] || docker rm -f poste-garde >/dev/null 2>&1 || true' EXIT
dans() { docker exec -i poste-garde "$@"; }
docker build -q -t essai/xubuntu-bureau --build-arg IMAGE="${IMAGE_UBUNTU:-public.ecr.aws/ubuntu/ubuntu:26.04}" \
  --build-arg PAQUETS="$(tr '\n' ' ' < tests/paquets-xubuntu.txt)" -f tests/Dockerfile.poste-essai tests >/dev/null
docker rm -f poste-garde >/dev/null 2>&1 || true
docker run -d --name poste-garde --privileged --cgroupns=host --shm-size=512m -v "${CGROUP_HOTE:-/sys/fs/cgroup}:/sys/fs/cgroup:rw" \
  --tmpfs /run --tmpfs /run/lock essai/xubuntu-bureau >/dev/null
sleep 4
dans bash -c 'systemctl stop lightdm; systemctl mask lightdm; useradd -m -s /bin/bash employe; install -d -m 700 -o employe -g employe /run/user/$(id -u employe)
  mkdir -p /opt/vrai; mv /usr/bin/xfwm4 /opt/vrai/xfwm4' >/dev/null 2>&1
# Faux xfwm4 : note chaque lancement et meurt les /opt/morts premières fois ; ensuite, le vrai.
dans bash -c 'cat > /usr/bin/xfwm4; chmod 755 /usr/bin/xfwm4' <<'E2'
#!/bin/sh
echo x >> /tmp/lancements
[ "$(wc -l < /tmp/lancements)" -gt "$(cat /opt/morts)" ] || { sleep "$(cat /opt/delai 2>/dev/null || echo 0)"; exit 1; }
exec /opt/vrai/xfwm4 "$@"
E2
docker cp xfce/fullclear-garde-xfwm4 poste-garde:/usr/local/bin/fullclear-garde-xfwm4 >/dev/null
[ -z "${GARDIEN:-}" ] || git show "$GARDIEN:./xfce/fullclear-garde-xfwm4" | dans tee /usr/local/bin/fullclear-garde-xfwm4 >/dev/null
docker cp xfce/fullclear-sonde-xfwm4 poste-garde:/usr/local/bin/fullclear-sonde-xfwm4 >/dev/null
docker cp xfce/fullclear-session-xfce poste-garde:/usr/local/bin/fullclear-session-xfce >/dev/null
docker cp xfce/fullclear-session-xfce.desktop poste-garde:/etc/xdg/autostart/fullclear-session-xfce.desktop >/dev/null
session() {  # nombre de morts de xfwm4 au lancement ; « garder » : compte déjà configuré (sinon compte neuf)
  dans bash -c 'pkill -u employe; pkill -x Xvfb; sleep 2; rm -f /tmp/.X5-lock /tmp/lancements; [ "$2" = garder ] || rm -rf /home/employe/.cache /home/employe/.config /home/employe/.local; echo "$1" > /opt/morts' _ "$1" "${2:-}" >/dev/null 2>&1 || true
  docker exec -d poste-garde Xvfb :5 -screen 0 1536x1024x24; sleep 1
  docker exec -d poste-garde runuser -u employe -- env HOME=/home/employe USER=employe LANG=C.UTF-8 DISPLAY=:5 DESKTOP_SESSION=xubuntu XDG_CURRENT_DESKTOP=XFCE XDG_SESSION_TYPE=x11 \
    FC_PAS=2 FC_ATTENTE=2 FC_ATTENTE_BARRE=6 XDG_RUNTIME_DIR="/run/user/$(dans id -u employe)" bash -c 'cd; exec dbus-run-session -- bash -c "echo \$DBUS_SESSION_BUS_ADDRESS > ~/bus; exec startxfce4" > ~/session.log 2>&1'
  for _ in $(seq 60); do dans pgrep -u employe -x xfdesktop >/dev/null && break; sleep 1; done
}
attendre() { local n="$1"; shift; for _ in $(seq "$n"); do "$@" >/dev/null 2>&1 && return 0; sleep 1; done; return 1; }
vivant() { dans pgrep -u employe -x xfwm4 >/dev/null; }
barre() { dans runuser -u employe -- env DISPLAY=:5 bash -c 'for f in $(xprop -root _NET_CLIENT_LIST | grep -o "0x[0-9a-f]*"); do xprop -id "$f" WM_CLASS; done' 2>/dev/null | grep -i xfce4-panel >/dev/null; }
lancements() { dans cat /tmp/lancements 2>/dev/null | wc -l; }
journal() { dans journalctl -t fullclear-xfwm4 --no-pager -o cat 2>/dev/null; }
gardien() { dans pgrep -u employe -f "[f]ullclear-garde-xfwm4" >/dev/null; }

if [ -z "${GARDIEN:-}" ]; then
echo "1. Témoin, sans gardien"
dans chmod 644 /usr/local/bin/fullclear-garde-xfwm4; session 1; sleep 25
! vivant && ok "xfwm4 mort au démarrage : pas relancé par la session (défaut reproduit, $(lancements) lancement)" || ko "témoin : xfwm4 relancé sans gardien, l'essai ne prouve rien"
barre && ko "témoin : barre gérée sans xfwm4" || ok "barre non gérée"

echo "2. Mort au démarrage, avec le gardien"
dans chmod 755 /usr/local/bin/fullclear-garde-xfwm4; session 1
attendre 60 vivant && ok "xfwm4 relancé" || ko "xfwm4 absent"
attendre 20 barre && ok "barre affichée et gérée" || ko "barre absente"
journal | grep "relance 1 sur 5" >/dev/null && ok "trace dans le journal" || ko "journal : $(journal)"

echo "3. xfwm4 tué en pleine session"
dans pkill -KILL -u employe -x xfwm4; sleep 1
attendre 60 vivant && attendre 20 barre && ok "revenu, barre gérée" || ko "pas revenu"

echo "4. Remplacement voulu"
session 0; attendre 30 vivant || ko "xfwm4 absent"; avant="$(lancements)"
dans bash -c 'command -v openbox >/dev/null || { apt-get update -qq; DEBIAN_FRONTEND=noninteractive apt-get install -y -qq openbox; }' >/dev/null 2>&1
docker exec -d poste-garde runuser -u employe -- env HOME=/home/employe DISPLAY=:5 openbox --replace; sleep 25
dans pgrep -u employe -x openbox >/dev/null && ! vivant && gardien && [ "$(lancements)" = "$avant" ] && ok "openbox garde la place, aucune relance" || ko "openbox gêné (lancements : $avant puis $(lancements))"

echo "5. Borne"
dans journalctl --rotate >/dev/null 2>&1; dans journalctl --vacuum-time=1s >/dev/null 2>&1; session 1000
attendre 120 sh -c 'docker exec poste-garde journalctl -t fullclear-xfwm4 --no-pager -o cat | grep -q abandon' && ok "abandon noté dans le journal" || ko "pas d'abandon : $(journal)"
n="$(journal | grep -c "xfwm4 absent : relance")"; [ "$n" = 5 ] && ok "5 relances, pas une de plus" || ko "$n relances"
a="$(lancements)"; sleep 20; [ "$(lancements)" = "$a" ] && ! gardien && ok "plus rien ensuite, gardien arrêté" || ko "relances après l'abandon"

echo "6. Écran verrouillé"
dans bash -c 'command -v xdotool >/dev/null || DEBIAN_FRONTEND=noninteractive apt-get install -y -qq xdotool; echo employe:Essai-Verrou-1 | chpasswd' >/dev/null 2>&1
en_session() { dans runuser -u employe -- bash -c 'export HOME=/home/employe DISPLAY=:5 DBUS_SESSION_BUS_ADDRESS="$(cat ~employe/bus)"; exec "$@"' _ "$@"; }
verrou() { en_session timeout 10 xfce4-screensaver-command --query 2>&1 | grep "is active" >/dev/null; }
roses() { dans bash -c 'DISPLAY=:5 import -window root png:- | convert - -fill black +opaque "#FF00FF" -fill white -opaque "#FF00FF" -format "%[fx:int(w*h*mean)]" info:' 2>/dev/null || echo -1; }
relances() { journal | grep -c "absent : relance" || true; }
guetter() {  # nombre de captures : la plus grande surface rose vue, et le nombre de captures lues
  local max=0 n lues=0; for _ in $(seq "$1"); do n="$(roses)"; [ "$n" -lt 0 ] || lues=$((lues + 1)); [ "$n" -le "$max" ] || max="$n"; done; echo "$max $lues"; }
dans journalctl --rotate >/dev/null 2>&1; dans journalctl --vacuum-time=1s >/dev/null 2>&1; session 0; attendre 40 vivant; attendre 40 gardien; sleep 18
docker exec -d poste-garde runuser -u employe -- env HOME=/home/employe DISPLAY=:5 xterm -bg '#FF00FF' -fg '#FF00FF' -geometry 120x40+200+200; sleep 5
[ "$(roses)" -gt 50000 ] && ok "témoin : fenêtre ouverte, vue à l'écran" || ko "témoin : fenêtre invisible"
en_session timeout 10 xfce4-screensaver-command --lock >/dev/null 2>&1 || true
attendre 20 verrou && [ "$(roses)" = 0 ] && ok "écran verrouillé, fenêtre cachée" || ko "verrouillage"
# xfce4-session relance lui-même, une fois et tout de suite, un xfwm4 qui a vécu : programme caché 3 s, pour essayer le
# gardien seul. Sans cela (Xubuntu d'origine, sans gardien aussi), ce xfwm4 relancé montre le bureau par-dessus le verrou.
tuer_sans_session() { dans mv /opt/vrai/xfwm4 /opt/vrai/cache; dans pkill -KILL -u employe -x xfwm4; sleep 3; dans mv /opt/vrai/cache /opt/vrai/xfwm4; }
tuer_sans_session
read -r max lues <<< "$(guetter 60)"
[ "$max" = 0 ] && [ "$lues" -ge 50 ] && ok "$lues captures de suite : la fenêtre ne se voit jamais" || ko "fenêtre vue par-dessus le verrou ($max points, $lues captures)"
! vivant && [ "$(relances)" = 0 ] && journal | grep "après le déverrouillage" >/dev/null && ok "aucune relance ni essai compté tant que l'écran est verrouillé" || ko "relance écran verrouillé ($(relances))"
dans env DISPLAY=:5 xdotool mousemove 700 500 key shift; attendre 20 dans pgrep -u employe -f xfce4-screensaver-dialog && ok "mot de passe demandé" || ko "pas de question"
sleep 3; dans env DISPLAY=:5 xdotool type --delay 60 Mauvais-1; dans env DISPLAY=:5 xdotool key Return; read -r max lues <<< "$(guetter 15)"
verrou && [ "$max" = 0 ] && ! vivant && ok "mauvais mot de passe : toujours verrouillé, fenêtre cachée" || ko "mauvais mot de passe ($max points)"
dans env DISPLAY=:5 xdotool key shift; sleep 3; dans env DISPLAY=:5 xdotool type --delay 60 Essai-Verrou-1; dans env DISPLAY=:5 xdotool key Return
attendre 30 sh -c '! docker exec poste-garde pgrep -u employe -f xfce4-screensaver-dialog' && ! verrou && ok "bon mot de passe : déverrouillé" || ko "déverrouillage"
attendre 40 vivant && [ "$(relances)" = 1 ] && ok "xfwm4 relancé après le déverrouillage, un seul essai compté" || ko "relance après déverrouillage ($(relances))"
# Réserve D2 : ce xfwm4 vient du gardien. Deuxième mort, écran verrouillé : personne ne le relance, xfce4-session non plus.
sleep 10; en_session timeout 10 xfce4-screensaver-command --lock >/dev/null 2>&1 || true; attendre 20 verrou || ko "second verrouillage"
dans pkill -KILL -u employe -x xfwm4; read -r max lues <<< "$(guetter 40)"
! vivant && [ "$max" = 0 ] && [ "$(relances)" = 1 ] && ok "deuxième mort écran verrouillé : aucune relance" || ko "deuxième mort ($max points, $(relances) relances)"
dans env DISPLAY=:5 xdotool mousemove 700 500 key shift; sleep 4; dans env DISPLAY=:5 xdotool type --delay 60 Essai-Verrou-1; dans env DISPLAY=:5 xdotool key Return
attendre 60 vivant && attendre 30 barre && [ "$(relances)" = 2 ] && ok "déverrouillé : relancé, barre gérée" || ko "après le second déverrouillage ($(relances))"
debut="$(date +%s)"; dans pkill -KILL -u employe -x xfwm4; attendre 60 vivant && attendre 60 sh -c 'docker exec poste-garde journalctl -t fullclear-xfwm4 --no-pager -o cat | grep -q "relance 3)"' && attendre 30 barre
duree=$(($(date +%s) - debut)); maxi=0; for _ in $(seq 15); do n="$(dans pgrep -c -u employe -x xfwm4 || true)"; [ "$n" -le "$maxi" ] || maxi="$n"; sleep 1; done
[ "$maxi" = 1 ] && [ "$(relances)" = 3 ] && barre && ok "mort en session ouverte : un seul xfwm4 ensuite, prêt et barre gérée en $duree s" || ko "$maxi xfwm4 à la fois, $(relances) relances"
sleep 5; dans pkill -KILL -u employe -x xfce4-screensav; dans mv /usr/bin/xfce4-screensaver /usr/bin/xfce4-screensaver.absent
tuer_sans_session; sleep 25
! vivant && [ "$(relances)" = 3 ] && ok "état du verrou illisible : pas de relance" || ko "relance sans connaître l'état du verrou"
dans mv /usr/bin/xfce4-screensaver.absent /usr/bin/xfce4-screensaver

echo "7. Mort tardive : compte neuf, compte déjà configuré"
dans bash -c 'echo 20 > /opt/delai'
for cas in neuf garder; do
  [ "$cas" = neuf ] && nom="compte neuf, première session" || nom="compte déjà configuré"
  if [ "$cas" = garder ]; then dans test -d /home/employe/.config/xfce4 || ko "configuration du compte absente"; fi
  dans journalctl --rotate >/dev/null 2>&1; dans journalctl --vacuum-time=1s >/dev/null 2>&1; session 1 "$cas"
  attendre 30 gardien && ok "$nom : gardien actif" || ko "$nom : gardien absent"
  attendre 90 sh -c 'docker exec poste-garde journalctl -t fullclear-xfwm4 --no-pager -o cat | grep -q "revenu et prêt"' && vivant && attendre 20 barre && [ "$(relances)" = 1 ] \
    && ok "$nom : xfwm4 relancé une fois, barre gérée" || ko "$nom : $(journal)"
done
dans rm -f /opt/delai

fi

echo "8. Barre cachée après une relance ; xfwm4 lent"
visibles() { dans runuser -u employe -- env DISPLAY=:5 bash -c 'for f in $(xwininfo -root -tree | grep "\"xfce4-panel\" \"Xfce4-panel\"" | grep -v " 10x10+" | grep -o "0x[0-9a-f]*"); do xwininfo -id $f; done' 2>/dev/null | grep -c "Map State: IsViewable" || true; }
image() { dans bash -c 'DISPLAY=:5 import -window root png:- | convert - -crop 400x20+0+0 +repage -scale 40x2! txt:- | md5sum' 2>/dev/null; }
# Combien de barres au plus en même temps ? Relevé en continu pendant chaque relance.
dans bash -c 'cat > /opt/compter.sh' <<'E3'
# Sans « xfce4-panel -q » : c'est l'ordre de fermeture, pas une barre. Détail de chaque croisement dans /tmp/croisements.
echo 0 > /tmp/barres; : > /tmp/croisements; m=0
for _ in $(seq 1500); do
  l="$(pgrep -u employe -x xfce4-panel | while read -r p; do tr '\0' ' ' < /proc/$p/cmdline 2>/dev/null; echo; done | grep -vE -- ' (-q|--quit) ?$|^$')"; n="$(grep -c . <<< "$l")"
  [ "$n" -le 1 ] || echo "$l" >> /tmp/croisements; [ "$n" -le "$m" ] || { m="$n"; echo "$m" > /tmp/barres; }; sleep 0.04
done
E3
for tour in $(seq "${TOURS_BARRE:-3}"); do
dans journalctl --rotate >/dev/null 2>&1; dans journalctl --vacuum-time=1s >/dev/null 2>&1; session 0; attendre 40 vivant; sleep 20
n="$(visibles)"; avant="$(image)"; [ "$n" = 2 ] && ! journal | grep "relance de la barre" >/dev/null && ok "session normale : 2 barres visibles, aucune relance de la barre" || ko "session normale ($n barres) : $(journal)"
dans mv /opt/vrai/xfwm4 /opt/vrai/cache; dans pkill -KILL -u employe -x xfwm4; sleep 1
dans runuser -u employe -- env DISPLAY=:5 bash -c 'for f in $(xwininfo -root -tree | grep "\"xfce4-panel\" \"Xfce4-panel\"" | grep -v " 10x10+" | grep -o "0x[0-9a-f]*"); do xdotool windowunmap $f; done'
docker exec -d poste-garde bash /opt/compter.sh; sleep 2; [ -n "$avant" ] && [ "$(visibles)" = 0 ] && [ "$(image)" != "$avant" ] && ok "témoin : barre et dock cachés, absents de l'image" || ko "témoin : barre encore visible"
dans mv /opt/vrai/cache /opt/vrai/xfwm4
attendre 60 sh -c 'docker exec poste-garde journalctl -t fullclear-xfwm4 --no-pager -o cat | grep -q "relance de la barre (1 sur 5)"' || true; for _ in $(seq 40); do [ "$(visibles)" != 2 ] || break; sleep 1; done; sleep 12
[ "$(visibles)" = 2 ] && [ "$(image)" = "$avant" ] && [ "$(journal | grep -c "relance de la barre")" = 1 ] && ok "barre relancée une seule fois, visible à l'image comme avant" || ko "barre ($(visibles) visibles) : $(journal)"
[ "$(dans cat /tmp/barres)" = 1 ] && [ "$(dans pgrep -u employe -xc xfce4-panel || true)" = 1 ] && ok "passage $tour : jamais deux barres à la fois, une à la fin" || ko "passage $tour : $(dans cat /tmp/barres) barre(s) au plus ($(dans sort -u /tmp/croisements | tr '\n' ';')), $(dans pgrep -u employe -xc xfce4-panel || true) à la fin"
dans pkill -f /opt/compter.sh || true
done
[ -z "${GARDIEN:-}" ] || exit "$echecs"

echo "   Barre arrêtée, écran verrouillé"
dans bash -c 'printf "#!/bin/sh\n[ ! -e /opt/verrou-apres ] || pgrep -u employe -x xfce4-panel >/dev/null || { echo verrouille; exit; }\n[ -e /opt/ferme ] && echo verrouille || echo ouvert\n" > /usr/local/bin/fullclear-verrou; chmod 755 /usr/local/bin/fullclear-verrou'
panneaux() { dans pgrep -u employe -xc xfce4-panel || true; }
dans pkill -KILL -u employe -x xfce4-panel; sleep 2; [ "$(panneaux)" = 0 ] && ok "pas relancée par xfce4-session : le gardien seul s'en charge" || ko "barre relancée par xfce4-session"
for _ in $(seq 40); do [ "$(visibles)" != 2 ] || break; sleep 1; done; sleep 8; [ "$(visibles)" = 2 ] && [ "$(panneaux)" = 1 ] && ok "barre tuée en pleine session : revenue, une seule" || ko "barre tuée : $(visibles) visibles, $(panneaux) en marche : $(journal | tail -2)"
dans touch /opt/ferme; dans pkill -KILL -u employe -x xfce4-panel; sleep 25; [ "$(panneaux)" = 0 ] && ok "barre morte écran verrouillé : rien n'est lancé en 25 s" || ko "barre lancée écran verrouillé"
dans rm /opt/ferme; for _ in $(seq 40); do [ "$(visibles)" != 2 ] || break; sleep 1; done; [ "$(visibles)" = 2 ] && ok "écran ouvert : barre revenue" || ko "barre pas revenue après le verrou : $(journal | tail -2)"
# Verrou posé entre la fermeture de l'ancienne barre et le lancement de la nouvelle.
dans touch /opt/verrou-apres
dans runuser -u employe -- env DISPLAY=:5 bash -c 'for f in $(xwininfo -root -tree | grep "\"xfce4-panel\" \"Xfce4-panel\"" | grep -v " 10x10+" | grep -o "0x[0-9a-f]*"); do xdotool windowunmap $f; done'; dans pkill -KILL -u employe -x xfwm4
for _ in $(seq 60); do [ "$(panneaux)" != 0 ] || break; sleep 1; done; [ "$(panneaux)" = 0 ] || ko "témoin : ancienne barre pas fermée"
sleep 20; [ "$(panneaux)" = 0 ] && ok "verrou posé pendant la relance : la nouvelle barre attend" || ko "barre lancée pendant le verrouillage"
dans rm /opt/verrou-apres; for _ in $(seq 40); do [ "$(visibles)" != 2 ] || break; sleep 1; done; [ "$(visibles)" = 2 ] && [ "$(panneaux)" = 1 ] && ok "puis revenue après le mot de passe, une seule" || ko "barre pas revenue : $(journal | tail -2)"
dans rm -f /usr/local/bin/fullclear-verrou
# Barre qui meurt toujours : 5 relances au plus.
dans journalctl --rotate >/dev/null 2>&1; dans journalctl --vacuum-time=1s >/dev/null 2>&1; session 0; for _ in $(seq 60); do [ "$(visibles)" != 2 ] || break; sleep 1; done; sleep 10
dans bash -c 'mv /usr/bin/xfce4-panel /opt/panneau; printf "#!/bin/sh\nexit 1\n" > /usr/bin/xfce4-panel; chmod 755 /usr/bin/xfce4-panel; pkill -KILL -u employe -x xfce4-panel'
sleep 110; [ "$(journal | grep -c "relance de la barre (")" = 5 ] && journal | grep "abandon" >/dev/null && ok "barre qui meurt toujours : 5 relances, puis abandon noté" || ko "borne de la barre : $(journal | tail -3)"
dans mv /opt/panneau /usr/bin/xfce4-panel
dans bash -c 'cp /usr/bin/xfwm4 /root/faux; printf "#!/bin/sh\necho x >> /tmp/lancements\nsleep 110\nexec /opt/vrai/xfwm4 \"\$@\"\n" > /usr/bin/xfwm4'
dans journalctl --rotate >/dev/null 2>&1; dans journalctl --vacuum-time=1s >/dev/null 2>&1; session 0
attendre 120 sh -c 'docker exec poste-garde journalctl -t fullclear-xfwm4 --no-pager -o cat | grep -q "vivant mais pas prêt"' && attendre 90 barre && sleep 12 && [ "$(lancements)" = 1 ] && [ "$(relances)" = 0 ] && [ "$(visibles)" = 2 ] \
  && ok "xfwm4 lent : noté, jamais tué ni doublé, barre visible à la fin" || ko "xfwm4 lent ($(lancements) lancements) : $(journal)"
dans cp /root/faux /usr/bin/xfwm4

echo "9. Fin de session, autre bureau"
session 0; attendre 40 gardien && ok "un gardien dans la session" || ko "pas de gardien"
dans pkill -u employe -x xfce4-session || true
attendre 20 sh -c '! docker exec poste-garde pgrep -u employe -f "[f]ullclear-garde-xfwm4"' && ok "arrêté avec la session" || ko "gardien resté"
dans bash -c 'exec 9>"/run/user/$(id -u employe)/fullclear-garde-xfwm4:5"; flock 9; sleep 12' & sleep 1
session 0; attendre 40 vivant; sleep 15; dans pkill -KILL -u employe -x xfwm4; attendre 60 vivant && gardien && ok "reconnexion rapide : le nouveau gardien attend la fin de l'ancien" || ko "reconnexion rapide"
dans runuser -u employe -- env DISPLAY=:5 XDG_CURRENT_DESKTOP=ubuntu:GNOME timeout 5 /usr/local/bin/fullclear-garde-xfwm4 && ok "sous GNOME : rien" || ko "actif sous GNOME"

echo
if [ "$echecs" -eq 0 ]; then echo "Essai gardien de xfwm4 : tous les contrôles sont passés."; else echo "Essai gardien de xfwm4 : $echecs contrôle(s) en échec."; fi
exit "$echecs"
