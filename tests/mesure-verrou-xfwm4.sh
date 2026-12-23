#!/usr/bin/env bash
# Mesure pour la réserve C1 : xfwm4 tué N fois écran verrouillé, plusieurs fenêtres ouvertes, écran lu en continu.
# Après essai-bureau-xfce.sh avec GARDER=1 (conteneur poste-xfce, rôle appliqué), depuis postes/poste :
#   bash tests/mesure-verrou-xfwm4.sh [N, défaut 50] > tests/mesures/<fichier>.txt
# VERROU=xfce (défaut) ou xsecurelock (paquet installé dans le conteneur s'il manque).
set -euo pipefail
N="${1:-50}"; VERROU="${VERROU:-xfce}"; travail="$(mktemp -d)"; trap 'rm -rf "$travail"' EXIT
dans() { docker exec -i poste-xfce "$@"; }
eval "$(sed -n '/^session() {/,/^}/p; /^en_session() /p' tests/essai-bureau-xfce.sh)"
actif() { if [ "$VERROU" = xfce ]; then en_session timeout 10 xfce4-screensaver-command --query 2>&1 | grep "is active" >/dev/null; else dans pgrep -u employe -x xsecurelock >/dev/null; fi; }
dans bash -c 'command -v xdotool >/dev/null || DEBIAN_FRONTEND=noninteractive apt-get install -y -qq xdotool; echo employe:Essai-Verrou-1 | chpasswd' >/dev/null 2>&1
[ "$VERROU" = xfce ] || dans bash -c 'apt-get update -qq; DEBIAN_FRONTEND=noninteractive apt-get install -y -qq xsecurelock' >/dev/null 2>&1
docker cp tests/verrou-xfwm4.py poste-xfce:/root/verrou-xfwm4.py >/dev/null
fen() { docker exec -d poste-xfce runuser -u employe -- bash -c 'export HOME=/home/employe DISPLAY=:5 DBUS_SESSION_BUS_ADDRESS="$(cat ~employe/bus)"; exec "$@"' _ "$@"; }
echo "Mesure du verrou ($VERROU), $(date -u +%Y-%m-%d) ; xfwm4 $(dans dpkg-query -W -f='${Version}' xfwm4), affichage composé : $(dans grep -o 'use_compositing.*value="[a-z]*"' /etc/xdg/xdg-fullclear/xfce4/xfconf/xfce-perchannel-xml/xfwm4.xml | grep -o '"[a-z]*"$')"
n=0; mdp=0; sessions=0; vides=0
while [ "$n" -lt "$N" ] && [ "$vides" -lt 3 ]; do
  session 1536x1024; sessions=$((sessions + 1))
  fen display -geometry +200+200 -size 730x550 xc:'#FF00FF'; fen display -geometry +900+300 -size 500x500 xc:'#00FF00'; fen thunar; fen mousepad; sleep 8
  dans python3 -I /root/verrou-xfwm4.py voir | grep "rose=oui" >/dev/null || echo "  attention : fenêtre rose cachée par une autre avant le verrou"
  if [ "$VERROU" = xfce ]; then en_session timeout 10 xfce4-screensaver-command --lock >/dev/null 2>&1 || true; else fen xsecurelock; fi
  for _ in $(seq 20); do actif && break; sleep 1; done; sleep 3; avant=$n
  for _ in 1 2 3 4 5; do
    [ "$n" -lt "$N" ] || break
    r="$(dans python3 -I /root/verrou-xfwm4.py tuer)"; case "$r" in *relance=aucune) break ;; esac
    n=$((n + 1)); echo "$n : $r" | tee -a "$travail/m.txt"
  done
  [ "$n" -gt "$avant" ] || vides=$((vides + 1))
  dans env DISPLAY=:5 xdotool mousemove 700 500 key shift; sleep 4; dans env DISPLAY=:5 xdotool type --delay 60 Mauvais-1; dans env DISPLAY=:5 xdotool key Return; sleep 5
  if actif; then mdp=$((mdp + 1)); fi
done
echo; echo "Résumé : $n morts de xfwm4 en $sessions sessions"
awk -F'autre_que_verrou=' '{ split($2, a, "ms"); v = a[1] + 0; if (v > 0) c++; if (v > m) m = v; s += v } END { printf "  quelque chose d'"'"'autre que le verrou s'"'"'affiche : %d fois sur %d ; durée la plus longue %.1f ms ; moyenne %.1f ms\n", c, NR, m, s / NR }' "$travail/m.txt"
echo "  fenêtre témoin (rose) reconnue : $(grep -c 'rose=oui' "$travail/m.txt" || true) ; barre ou dock vus : $(grep -c 'bureau=oui' "$travail/m.txt" || true) ; encore visible à la fin : $(grep -c 'fin=oui' "$travail/m.txt" || true)"
echo "  verrou toujours là après un mauvais mot de passe : $mdp sessions sur $sessions"
