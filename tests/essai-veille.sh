#!/usr/bin/env bash
# Essai de la mise en veille sous XFCE (xfce/fullclear-veille) : le PC ne s'endort jamais écran ouvert.
# Vrai logind, vrai « systemctl suspend », vraies annonces ; seul le sommeil est simulé : à la place du noyau, un programme lit
# l'écran à l'instant où le PC s'endormirait (c'est le juge de chaque essai), attend, puis réussit ou échoue.
# Conteneur et outils : ceux de tests/essai-verrou.sh. Non essayé ici : vraie veille, capot, machine lente (vraie machine).
# À lancer depuis postes/poste. Variables : celles d'essai-verrou.sh (PRET=1, GARDER=1...) ; TOURS (2) et DELAIS (0 1 2 3 5 10) : course élargie ;
# TEMOIN=<commit> : seulement la course élargie, avec le verrou de ce commit (3df744c0 doit échouer).
set -euo pipefail
echecs=0
ok() { echo "  OK    $1"; }
ko() { echo "  ÉCHEC $1"; echecs=$((echecs + 1)); }
C=poste-xfce; travail="$(mktemp -d)"
trap 'rm -rf "$travail"; [ "${GARDER:-0}" = 1 ] || docker rm -f $C >/dev/null 2>&1 || true' EXIT
dans() { docker exec -i $C "$@"; }
eval "$(sed -n '/^if \[ "\${PRET:-0}" != 1 \]/,/^suivre()/p' tests/essai-verrou.sh)"
poser() {  # dossier des fichiers du verrou
  local f; for f in fullclear-verrou fullclear-veille; do [ ! -e "$1/$f" ] || { dans tee /usr/local/bin/$f < "$1/$f" >/dev/null; dans chmod 755 /usr/local/bin/$f; }; done
  [ ! -e "$1/ecran-couvert" ] || { dans tee /usr/local/lib/fullclear/ecran-couvert < "$1/ecran-couvert" >/dev/null; dans chmod 755 /usr/local/lib/fullclear/ecran-couvert; }
}
poser xfce

# Fausse veille. /sys/power est couvert par un dossier ordinaire : rien n'est demandé au noyau.
dans bash -c 'mkdir -p /opt/power /etc/systemd/system/systemd-suspend.service.d; echo "freeze mem" > /opt/power/state; echo "s2idle [deep]" > /opt/power/mem_sleep
  mountpoint -q /sys/power || mount --bind /opt/power /sys/power
  printf "[Service]\nExecStart=\nExecStart=/bin/bash /opt/dormir.sh\n" > /etc/systemd/system/systemd-suspend.service.d/essai.conf; chmod 644 /etc/systemd/system/systemd-suspend.service.d/essai.conf
  cat > /opt/dormir.sh; echo 1 > /opt/duree; echo 0 > /opt/code; systemctl daemon-reload; systemctl restart systemd-logind' <<'P'
t="$(date +%s.%N)"
echo "$t $(python3 -I /root/verrou-xfwm4.py voir | tr ' ' ',') $(stat -c %.Y /run/user/*/fullclear-verrou:5/actif 2>/dev/null || echo 0)" >> /opt/sommeils
# /opt/geler : programmes de l'employé figés pendant le sommeil, comme dans une vraie veille.
[ ! -e /opt/geler ] || pkill -STOP -u employe; sleep "$(cat /opt/duree)"; [ ! -e /opt/geler ] || pkill -CONT -u employe; exit "$(cat /opt/code)"
P
[ "$(dans busctl call org.freedesktop.login1 /org/freedesktop/login1 org.freedesktop.login1.Manager CanSuspend)" = 's "yes"' ] || { ko "veille simulée impossible"; exit 1; }

preparation() { dans busctl get-property org.freedesktop.login1 /org/freedesktop/login1 org.freedesktop.login1.Manager PreparingForSleep | grep -c true || true; }
eveille() { [ "$(preparation)" = 0 ]; }
retenues() { dans systemd-inhibit --list --no-legend 2>/dev/null | grep "Full Clear" | grep -c delay || true; }
retenue() { [ "$(retenues)" = 1 ]; }
sommeils() { dans bash -c 'cat /opt/sommeils 2>/dev/null | wc -l'; }
plus() { awk -v a="$1" -v b="$2" 'BEGIN { exit !(a >= b) }'; }
# Demande la veille, attend l'endormissement, rend « bon <durée> » si l'écran était couvert à cet instant, sinon « OUVERT ... ».
dormir() {  # secondes au plus
  local avant t l; avant="$(sommeils)"; t="$(date +%s.%N)"; dans systemctl suspend >/dev/null 2>&1 || true
  juger "$avant" "$t" "${1:-70}"
}
juger() {
  local avant="$1" t="$2" l; attendre "$3" sh -c "[ \"\$(docker exec $C sh -c 'cat /opt/sommeils | wc -l')\" -gt $avant ]" || { echo "PAS DE VEILLE"; return 0; }
  l="$(dans sed -n "$((avant + 1))p" /opt/sommeils)"; read -r fin vue couvert_a <<< "$l"
  if grep "rose=non,bureau=non" <<< "$vue" >/dev/null; then awk -v f="$fin" -v t="$t" 'BEGIN { printf "bon %.1f\n", f - t }'
  else awk -v f="$fin" -v t="$t" -v v="$vue" 'BEGIN { printf "OUVERT %.1f %s\n", f - t, v }'; fi
}
bon() { [[ "$1" = bon* ]]; }
remettre() { attendre 30 eveille; attendre 20 couvert || true; ouvrir || { sleep 5; ouvrir; } || ko "déverrouillage ($1)"; }

# Fenêtre de la session qui note l'heure de chaque touche reçue : une fois l'écran couvert, elle ne doit plus rien recevoir.
dans bash -c 'cat > /root/ecoute.py; chmod 644 /root/ecoute.py' <<'P'
import ctypes, time
x = ctypes.CDLL("libX11.so.6"); x.XOpenDisplay.restype = ctypes.c_void_p; d = ctypes.c_void_p(x.XOpenDisplay(None))
x.XDefaultRootWindow.restype = x.XCreateSimpleWindow.restype = ctypes.c_ulong
w = ctypes.c_ulong(x.XCreateSimpleWindow(d, ctypes.c_ulong(x.XDefaultRootWindow(d)), 950, 250, 300, 300, 0, ctypes.c_ulong(0), ctypes.c_ulong(0xFF00FF)))
x.XStoreName(d, w, b"Ecoute"); x.XSelectInput(d, w, ctypes.c_long(1)); x.XMapWindow(d, w); x.XSync(d, 0); e = ctypes.create_string_buffer(256); f = open("/tmp/touches", "w", buffering=1)
while True:
    x.XNextEvent(d, e); f.write("%.3f\n" % time.time())
P
recues() { dans bash -c "awk -v a=$1 '\$1 > a' /tmp/touches 2>/dev/null | wc -l"; }

# Sans xss-lock, dont la ligne de commande contient aussi « fullclear-verrou ecran ».
lanceurs() { dans pgrep -u employe -fc '^/bin/bash /usr/local/bin/fullclear-verrou ecran' || true; }
course() {  # verrou très lent à démarrer (10 s) ; veille demandée pendant qu'il démarre, avec et sans clavier tenu
  local a c i r n=0 bons=0 pire=0
  dans sed -i '/^ecran() {/a sleep 10' /usr/local/bin/fullclear-verrou; session; rose; [ "${SABOTAGE:-}" = sourd ] || fond python3 -I /root/ecoute.py; sleep 3
  local t fuites=0 sourdes=0 deux=0
  for i in $(seq "${TOURS:-2}"); do for a in ${DELAIS:-0 1 2 3 5 10}; do for c in sans avec; do
    # Témoin : écran ouvert, la fenêtre reçoit bien les touches. Puis frappe continue, de la demande au réveil.
    local entendu=0 e; for e in 1 2 3; do   # trois tentatives : la fenêtre n'a parfois pas encore repris la main
      dans env DISPLAY=:5 xdotool search --name "^Ecoute$" windowfocus --sync >/dev/null || true; t="$(date +%s.%N)"; touche a; touche a; sleep 0.5
      [ "$(recues "$t")" -lt 2 ] || { entendu=1; break; }; sleep 1
    done; [ $entendu = 1 ] || sourdes=$((sourdes + 1))
    [ $c = sans ] || { fond python3 -I /root/prendre.py racine; sleep 3; }
    docker exec -d $C env DISPLAY=:5 xdotool type --delay 50 "$(printf 'a%.0s' $(seq 1500))"; ses xset s activate; sleep $a; r="$(dormir 70)"; n=$((n + 1))
    sleep 2; t="$(dans sh -c 'stat -c %.Y /run/user/*/fullclear-verrou:5/actif 2>/dev/null || echo 0')"; dans pkill -x xdotool || true; dans env DISPLAY=:5 xdotool keyup a; touche Escape; sleep 1
    [ "$t" = 0 ] || t="$(recues "$(awk -v t="$t" 'BEGIN { printf "%.3f", t + 0.1 }')")"; [ "$t" = 0 ] || { fuites=$((fuites + 1)); echo "        $t touche(s) reçue(s) par la session écran couvert"; }
    if bon "$r"; then bons=$((bons + 1)); r="${r#bon }"; plus "$pire" "$r" || pire="$r"; else echo "        demande $a s après l'inactivité, $c clavier tenu : $r"; fi
    dans pkill -f "[p]rendre.py" || true; [ -z "${TEMOIN:-}" ] || { attendre 40 couvert || true; }; remettre "course"
    # Un lanceur parti avant le mot de passe, et retardé ici de 10 s exprès, peut reverrouiller après lui (sans danger : fermé
    # une fois de trop). Compté et rouvert, une fois au plus par lanceur en attente ; plus, ou écran encore fermé : échec.
    local attente k=0; attente="$(lanceurs)"
    for e in 1 2 3 4; do
      for _ in $(seq 60); do [ "$(lanceurs)" != 0 ] || ! etat ouvert || break; ! couvert || break; sleep 0.5; done
      if couvert; then k=$((k + 1)); ouvrir || ko "déverrouillage n° $((k + 1))"; else break; fi
    done
    deux=$((deux + k)); [ "$k" -le "$attente" ] || ko "reverrouillé $k fois pour $attente lanceur(s) en attente"
    sleep 2; { etat ouvert && [ "$(lanceurs)" = 0 ]; } || ko "passage suivant : écran fermé ou lanceur encore là"
  done; done; done
  dans sed -i '/^sleep 10$/d' /usr/local/bin/fullclear-verrou
  resultat="$bons sur $n, $pire s au plus entre la demande et le sommeil ; touches arrivées dans la session écran couvert : $fuites fois (témoin sourd : $sourdes fois) ; reverrouillé après le mot de passe : $deux fois"; [ "$bons" = "$n" ] && [ "$fuites" = 0 ] && [ "$sourdes" = 0 ]
}

if [ -n "${TEMOIN:-}" ]; then
  echo "Témoin : verrou de $TEMOIN"
  mkdir "$travail/ancien"; git show "$TEMOIN:./xfce/fullclear-verrou" > "$travail/ancien/fullclear-verrou"; poser "$travail/ancien"
  course && ko "témoin : aucun échec avec l'ancien verrou ($resultat), la course ne prouve rien" || ok "témoin : l'ancien verrou s'endort écran ouvert ($resultat)"
  poser xfce; exit "$echecs"
fi

echo "1. Retenue"
dans bash -c 'pkill -KILL -u employe; pkill -KILL -x Xvfb; sleep 1' >/dev/null 2>&1 || true; retenue && ko "témoin : retenue d'une ancienne session"
( session ) & s=$!; premier=""; bureau=""   # la retenue est-elle là avant le bureau ?
for _ in $(seq 300); do
  [ -n "$premier" ] || ! retenue || premier="$(date +%s.%N)"
  [ -n "$bureau" ] || ! dans pgrep -u employe -x "xfdesktop|xfce4-panel" >/dev/null || bureau="$(date +%s.%N)"
  [ -z "$premier" ] || [ -z "$bureau" ] || break; sleep 0.05
done; wait $s
ecart="$(awk -v a="${premier:-0}" -v b="${bureau:-0}" 'BEGIN { printf "%.1f", a - b }')"   # retenue OBTENUE, vue dans la liste de logind
[ -n "$premier" ] && [ -n "$bureau" ] && plus 5 "$ecart" && ok "ouverture de session : retenue obtenue $ecart s après le bureau (négatif : avant ; 5 s au plus)" || ko "ouverture : retenue ${premier:-jamais}, bureau ${bureau:-jamais}, écart $ecart s"
rose; retenue && ok "écran ouvert, rien de demandé : retenue tenue" || ko "écran ouvert : $(retenues) retenue(s)"
ses xflock4; sleep 2; couvert && retenue && ok "écran couvert, rien de demandé : retenue toujours tenue" || ko "écran couvert : $(retenues) retenue(s)"
porteurs() { dans bash -c 'for f in /proc/[0-9]*/fd/*; do case "$(readlink "$f")" in /run/systemd/inhibit/*) p=${f#/proc/}; p=${p%%/*}; [ "$(stat -c %U /proc/$p)" != employe ] || cat /proc/$p/comm ;; esac; done | sort | uniq -c | tr -s " " | tr "\n" ";"' 2>/dev/null; }
[ "$(porteurs)" = " 1 fullclear-veill;" ] && ok "descripteur tenu par un seul programme, aucun enfant n'en hérite" || ko "descripteur : $(porteurs)"
r="$(dormir 20)"; bon "$r" && plus 2 "${r#bon }" && ok "écran déjà couvert : endormi en ${r#bon } s" || ko "écran déjà couvert : $r"
attendre 10 eveille; attendre 2 retenue && ok "réveil : retenue reprise en 2 s au plus" || ko "réveil : $(retenues) retenue(s)"; remettre "réveil"; retenue && ok "mot de passe donné : retenue toujours tenue" || ko "après le mot de passe"

echo "2. Veille demandée écran ouvert"
r="$(dormir)"; bon "$r" && ok "l'annonce verrouille elle-même : endormi couvert en ${r#bon } s" || ko "écran ouvert : $r"; remettre "écran ouvert"
dans pkill -KILL -u employe -x xss-lock; r="$(dormir)"; bon "$r" && ok "xss-lock tué : ${r#bon } s" || ko "xss-lock tué : $r"; remettre "xss-lock tué"; attendre 5 dans pgrep -u employe -x xss-lock || ko "xss-lock absent"
dans pkill -STOP -u employe -x xss-lock; r="$(dormir)"; bon "$r" && ok "xss-lock occupé (figé) : ${r#bon } s" || ko "xss-lock figé : $r"; dans pkill -CONT -u employe -x xss-lock; remettre "xss-lock figé"
fond python3 -I /root/prendre.py racine; sleep 3; r="$(dormir)"; bon "$r" && ok "clavier et souris tenus (capture d'écran) : ${r#bon } s" || ko "clavier tenu : $r"; dans pkill -f "[p]rendre.py" || true; remettre "clavier tenu"
# Essai déjà en cours et coincé : l'annonce lui fait rendre le clavier tout de suite. xsecurelock est lancé seul, sans le nôtre.
fond python3 -I /root/prendre.py racine; sleep 3
dans bash -c 'sed -i.sauf "s/^liberer() {/liberer() { return 1; }\nancien_liberer() {/" /usr/local/bin/fullclear-verrou'
fond /usr/local/bin/fullclear-verrou ecran auto; sleep 4; couvert && ko "témoin : clavier tenu, écran couvert quand même"
r="$(dormir)"; bon "$r" && plus 8 "${r#bon }" && ok "essai en cours et bloqué : débloqué par l'annonce, ${r#bon } s" || ko "essai bloqué : $r"
dans mv /usr/local/bin/fullclear-verrou.sauf /usr/local/bin/fullclear-verrou; dans pkill -f "[p]rendre.py" || true; remettre "essai bloqué"
! ses setxkbmap -query | grep "grab:" >/dev/null && ok "option « grab: » du clavier retirée ensuite" || ko "option « grab: » laissée"
a="$(sommeils)"; t="$(date +%s.%N)"; fond /usr/local/bin/fullclear-verrou ecran auto; ses xset s activate; dans systemctl suspend || true; dans systemctl suspend >/dev/null 2>&1 || true
r="$(juger "$a" "$t" 70)"; bon "$r" && [ "$(dans pgrep -u employe -c -x xsecurelock)" = 1 ] && ok "inactivité et deux demandes de veille ensemble : un seul verrou, ${r#bon } s" || ko "demandes ensemble : $r, $(dans pgrep -u employe -c -x xsecurelock) xsecurelock"
remettre "demandes ensemble"; sleep 6; etat ouvert && ok "ouvert une fois, pas reverrouillé" || ko "reverrouillé tout seul"

echo "3. Juste après le mot de passe"
for d in 0 0.5 1; do for v in "" " et inactivité"; do
  ses xflock4; sleep 1; mdp Essai-Verrou-1; sleep $d; [ -z "$v" ] || ses xset s activate; r="$(dormir)"
  bon "$r" && ok "veille$v $d s après le mot de passe : ${r#bon } s" || ko "veille$v $d s après le mot de passe : $r"; remettre "après le mot de passe"
done; done

echo "3 bis. Mot de passe tapé, puis veille aussitôt, vérification lente (Z2)"
# Vérification ralentie de 3 s, après la saisie (annuaire lent) : elle est en cours quand le PC s'endort, et finirait au réveil.
dans bash -c 'cp /etc/pam.d/common-auth /opt/common-auth; printf "#!/bin/sh\nsleep 3\n" > /opt/lent.sh; chmod 755 /opt/lent.sh; echo "auth optional pam_exec.so quiet /opt/lent.sh" >> /etc/pam.d/common-auth; touch /opt/geler; echo 2 > /opt/duree'
ses xflock4; t="$(date +%s)"; mdp Essai-Verrou-1; attendre 10 etat ouvert && [ $(($(date +%s) - t)) -ge 5 ] && ok "témoin : sans veille, ce mot de passe ouvre, en 3 s de plus" || ko "témoin de la vérification lente"
for d in 0 0.5 1.5; do
  ses xflock4; sleep 1; mdp Essai-Verrou-1; sleep $d; r="$(dormir 30)"; attendre 15 eveille || ko "pas réveillé"
  n=0; for _ in $(seq 40); do ! dans pgrep -u employe -x xsecurelock >/dev/null || ! couvert || n=$((n + 1)); sleep 0.15; done
  bon "$r" && [ $n = 40 ] && cache && ok "veille $d s après le mot de passe : au réveil, écran fermé sans nouvelle saisie (${r#bon } s)" || ko "veille $d s après le mot de passe : $r, couvert $n fois sur 40 au réveil"
  ! couvert || { mdp Essai-Verrou-1; attendre 15 etat ouvert; } || ko "nouvelle saisie après le réveil"; sleep 2; etat ouvert || ko "reverrouillé après la nouvelle saisie"
done
# Veille ratée après l'annonce, puis veille refusée (jamais annoncée) : la saisie marche tout de suite, du premier coup.
dans bash -c 'echo 1 > /opt/code; echo 0 > /opt/duree'
for i in 1 2 3; do
  ses xflock4; sleep 1; r="$(dormir 30)"; attendre 10 eveille || ko "veille ratée : encore en préparation"; mdp Essai-Verrou-1
  attendre 8 etat ouvert && sleep 2 && etat ouvert && ok "veille ratée $i : mot de passe tapé aussitôt, accepté du premier coup" || { ko "veille ratée $i : mot de passe refusé"; mdp Essai-Verrou-1; attendre 8 etat ouvert || true; }
done
dans bash -c 'echo 0 > /opt/code; echo 2 > /opt/duree'
docker exec -d $C systemd-inhibit --what=sleep --mode=block --who=essai --why=essai sleep 25; sleep 1; ses xflock4; a="$(sommeils)"
dans runuser -u employe -- systemctl suspend >/dev/null 2>&1 && ko "témoin : veille pas refusée" || true; mdp Essai-Verrou-1
attendre 8 etat ouvert && [ "$(sommeils)" = "$a" ] && ok "veille refusée par un autre programme : mot de passe accepté du premier coup" || ko "veille refusée : mot de passe refusé"
bloquants() { dans systemd-inhibit --list --no-legend 2>/dev/null | grep -c "^essai .*block" || true; }
[ "$(bloquants)" = 1 ] || ko "témoin : programme qui refuse la veille déjà fini"; dans pkill -f "why=essai sleep 25" || true; sleep 1; [ "$(bloquants)" = 0 ] || ko "veille encore refusée pour la suite"
dans bash -c 'cp /opt/common-auth /etc/pam.d/common-auth; rm -f /opt/geler; echo 1 > /opt/duree'

echo "4. Veilles qui se suivent, veille ratée, logind relancé"
r="$(dormir)"; attendre 10 eveille; r2="$(dormir)"; bon "$r" && bon "$r2" && ok "deux veilles de suite sans déverrouiller : ${r#bon } s puis ${r2#bon } s" || ko "deux veilles : $r, $r2"; remettre "deux veilles"; r="$(dormir)"; bon "$r" && ok "puis une troisième, écran ouvert : ${r#bon } s" || ko "troisième : $r"; remettre "troisième"
dans bash -c 'echo 1 > /opt/code'; r="$(dormir)"; attendre 10 eveille; attendre 2 retenue && bon "$r" && ok "veille ratée : écran couvert, retenue reprise en 2 s au plus" || ko "veille ratée : $r, $(retenues) retenue(s)"
dans bash -c 'echo 0 > /opt/code'; remettre "veille ratée"; r="$(dormir)"; bon "$r" && ok "puis veille normale : ${r#bon } s" || ko "après une veille ratée : $r"; remettre "après une veille ratée"
# V1 : lancer le verrou devient impossible pendant l'annonce, 5 s : le programme de veille survit à l'erreur.
a="$(sommeils)"; t="$(date +%s.%N)"; dans chmod 000 /usr/local/bin/fullclear-verrou; dans systemctl suspend; sleep 5; [ "$(sommeils)" = "$a" ] || ko "endormi pendant l'erreur"; dans chmod 755 /usr/local/bin/fullclear-verrou
r="$(juger "$a" "$t" 70)"; journal | grep "veille, erreur : PermissionError" >/dev/null || ko "témoin : pas d'erreur dans le journal"; attendre 10 eveille; attendre 3 retenue && bon "$r" && ok "verrou impossible à lancer pendant 5 s : écrit au journal, endormi couvert en ${r#bon } s, retenue reprise" || ko "erreur pendant l'annonce : $r, $(retenues) retenue(s)"
remettre "erreur pendant l'annonce"
dans systemctl restart systemd-logind; sleep 2; retenue && r="$(dormir)" && bon "$r" && ok "logind relancé : retenue là en 2 s, puis veille : ${r#bon } s" || ko "logind relancé : $(retenues) retenue(s), ${r:-}"; remettre "logind relancé"
# V2 : connexion à D-Bus coupée. Celle de ce programme seulement : relancer D-Bus en entier ferme toute la session XFCE.
p="$(dans pgrep -u employe -x fullclear-veill)"; t="$(date +%s%N)"; dans python3 -I - "$p" <<'P' || ko "témoin : connexion non trouvée"
import ctypes, os, socket, sys
p = int(sys.argv[1]); pid = os.pidfd_open(p); n = 0
for f in os.listdir("/proc/%d/fd" % p):
    if not os.readlink("/proc/%d/fd/%s" % (p, f)).startswith("socket:"): continue
    s = socket.socket(fileno=ctypes.CDLL(None).syscall(438, pid, int(f), 0))   # pidfd_getfd
    if "system_bus_socket" in str(s.getpeername()): s.shutdown(socket.SHUT_RDWR); n += 1
sys.exit(n != 1)
P
autre() { local q; q="$(dans pgrep -u employe -x fullclear-veill)"; [ -n "$q" ] && [ "$q" != "$p" ]; }
attendre 5 autre && attendre 5 retenue && d=$((($(date +%s%N) - t) / 1000000)) && r="$(dormir)" && bon "$r" && ok "connexion à D-Bus coupée : retenue revenue en $d ms, puis veille : ${r#bon } s" || ko "connexion coupée : $(retenues) retenue(s), ${r:-} ; $(journal | tail -2)"; remettre "connexion coupée"
# V3 : paquet absent, écrit au journal.
dans python3 -I - < <(sed 's/from gi.repository import Gio, GLib/import absent_expres/; s/time.sleep(10)/pass/' xfce/fullclear-veille) || true; journal | grep "programme de veille impossible" >/dev/null && ok "bibliothèque absente : écrit au journal" || ko "bibliothèque absente : rien au journal"

echo "5. Programmes tués"
dans pkill -KILL -u employe -x fullclear-veill; t="$(date +%s%N)"; attendre 5 retenue; retenue && ok "programme de veille tué : retenue reprise en $((($(date +%s%N) - t) / 1000000)) ms (limite connue : aucune retenue pendant ce temps)" || ko "programme de veille pas relancé"
dans pkill -KILL -u employe -f "[f]ullclear-verrou veiller"; retenue && sleep 1 && r="$(dormir)" && bon "$r" && ok "surveillant tué avant la veille : retenue gardée, ${r#bon } s" || ko "surveillant tué avant : ${r:-}"; remettre "surveillant tué avant"
dans sed -i '/^ecran() {/a sleep 6' /usr/local/bin/fullclear-verrou
for p in "-f [f]ullclear-verrou.veiller" "-x fullclear-veill" "-f [f]ullclear-verrou.ecran"; do
  a="$(sommeils)"; t="$(date +%s.%N)"; dans systemctl suspend; sleep 1; dans pkill -KILL -u employe $p || true; r="$(juger "$a" "$t" 70)"
  if [ "$p" = "-x fullclear-veill" ]; then   # limite connue : plus de retenue, et logind en refuse une autre pendant une veille
    echo "        programme de veille tué pendant l'annonce : $r"; attendre 30 couvert && ok "programme de veille tué pendant l'annonce : le PC peut s'endormir écran ouvert (limite connue), verrou remis au réveil" || ko "veille tuée pendant : écran ouvert ensuite"
  else bon "$r" && ok "${p#* } tué pendant l'annonce : ${r#bon } s" || ko "${p#* } tué pendant l'annonce : $r"; fi
  remettre "tué pendant ($p)"; attendre 5 retenue || ko "retenue absente ensuite"
done
dans sed -i '/^sleep 6$/d' /usr/local/bin/fullclear-verrou
ses xflock4; dans pkill -KILL -u employe -f "[f]ullclear-verrou ecran"; sleep 1; r="$(dormir 20)"; bon "$r" && plus 2 "${r#bon }" && ok "lanceur tué, écran encore couvert : endormi en ${r#bon } s" || ko "lanceur tué : $r"
attendre 10 eveille; ouvrir || { attendre 5 couvert; ouvrir; } || ko "déverrouillage après le lanceur tué"; attendre 10 etat ouvert || true

echo "6. Verrou impossible, puis de nouveau possible"
dans bash -c 'mv /usr/bin/xsecurelock /opt/xsecurelock; printf "#!/bin/sh\nexit 1\n" > /usr/bin/xsecurelock; chmod 755 /usr/bin/xsecurelock; echo 5 > /opt/duree'
r="$(dormir 150)"; dans mv /opt/xsecurelock /usr/bin/xsecurelock; [[ "$r" = OUVERT* ]] && ok "verrou impossible : le PC s'endort quand même au bout du délai de logind (limite connue) : ${r#OUVERT }" || ko "verrou impossible : $r"
attendre 30 eveille; attendre 15 couvert && retenue && ok "au réveil : verrouillé aussitôt, retenue reprise" || ko "au réveil : $(retenues) retenue(s), $(journal | tail -2)"
dans bash -c 'echo 1 > /opt/duree'; remettre "verrou impossible"

echo "6 bis. Dossier de session plein, veille, réveil, mot de passe (L6)"
# Numéros de tous les xsecurelock vus : un par verrou posé.
dans bash -c 'cat > /opt/verrous.sh' <<'P'
: > /tmp/verrous; for _ in $(seq 6000); do pgrep -u employe -x xsecurelock >> /tmp/verrous; sleep 0.05; done
P
plein() { dans bash -c 'u=$(id -u employe); mountpoint -q /run/user/$u || mount -t tmpfs -o size=2m,mode=700,uid=$u,gid=$u tmpfs /run/user/$u'; session
  dans bash -c "dd if=/dev/zero of=/run/user/\$(id -u employe)/plein bs=4k 2>/dev/null; true"; [ "$(dans bash -c 'df --output=avail /run/user/$(id -u employe) | tail -1' | tr -d ' ')" = 0 ] || ko "témoin : dossier pas plein"; }
pas_de_verrou() { ! dans pgrep -u employe -x xsecurelock >/dev/null; }
# $1 : nom ; $2 : verrous attendus au plus ; $3 : « avant » = écran déjà verrouillé par l'inactivité avant la veille.
reveil_plein() {
  local n=0 mots=0 ouvert=0; docker exec -d $C bash /opt/verrous.sh
  [ "${3:-}" != avant ] || { fond /usr/local/bin/fullclear-verrou ecran auto; sleep 3; }
  r="$(dormir 150)"; bon "$r" || ko "$1 : $r"; attendre 20 eveille || ko "$1 : pas réveillé"; sleep 2
  for mots in $(seq 6); do pas_de_verrou && sleep 1.5 && pas_de_verrou && break; mdp Essai-Verrou-1; sleep 1.5; done
  for _ in $(seq 20); do ! pas_de_verrou || ouvert=$((ouvert + 1)); sleep 0.4; done
  dans pkill -f /opt/verrous.sh || true; n="$(dans bash -c 'sort -u /tmp/verrous | wc -l')"
  [ "$n" -ge 1 ] && [ "$n" -le "$2" ] && [ "$ouvert" = 20 ] && ok "$1 : endormi couvert, $n verrou(s), session rendue et restée ouverte" || ko "$1 : $n verrou(s) pour $2 au plus, ouvert $ouvert fois sur 20 ensuite"
  dans pkill -KILL -u employe -f "[f]ullclear-verrou ecran" || true; dans pkill -KILL -u employe -x xsecurelock || true
}
session; rose; reveil_plein "dossier normal" 1
plein; rose; reveil_plein "dossier plein" 1
plein; rose; reveil_plein "dossier plein, écran déjà verrouillé avant la veille" 2 avant
dans bash -c 'pkill -u employe; pkill -x Xvfb; sleep 3; umount -l /run/user/$(id -u employe)' || true
echo "6 ter. Dossier plein : clavier laissé tranquille après le réveil (L7)"
# Chaque pose de l'option qui permet d'arrêter le verrou au clavier est notée (setxkbmap enveloppé).
dans bash -c '[ -e /opt/vrai-setxkbmap ] || { cp /usr/bin/setxkbmap /opt/vrai-setxkbmap; printf "#!/bin/sh\ncase \"\$*\" in *grab:break_actions*) date +%%s.%%N >> /tmp/options ;; esac\nexec /opt/vrai-setxkbmap \"\$@\"\n" > /usr/bin/setxkbmap; }; touch /tmp/options; chmod 666 /tmp/options'
# PC lent au réveil (vu par D) : un pgrep demandé par fullclear-veille met 3 s. pkill, lien vers pgrep, reste intact.
dans bash -c '[ -e /opt/vrai-pgrep ] || { cp /usr/bin/pgrep /opt/vrai-pgrep; cp --remove-destination /opt/vrai-pgrep /usr/bin/pkill; printf "#!/bin/sh\n[ \"\$(cat /proc/\$PPID/comm 2>/dev/null)\" != fullclear-veill ] || sleep 3\nexec /opt/vrai-pgrep \"\$@\"\n" > /opt/pgrep-lent; chmod 755 /opt/pgrep-lent; cp --remove-destination /opt/pgrep-lent /usr/bin/pgrep; }'
refus() { dans journalctl -t authproto_pam --no-pager -o cat 2>/dev/null | grep -c "authentication failure\|password check failed" || true; }
duree_vue() { sed -n 's/.*autre_que_verrou=\([0-9.]*\)ms.*/\1/p' <<< "$1"; }
options_depuis() { dans awk -v a="$1" '$1 > a' /tmp/options | wc -l; }
lent() { touche shift; sleep 2; dans env DISPLAY=:5 xdotool type --delay 400 Essai-Verrou-1; touche Return; }   # 6 s : plus que l'écart entre deux reprises
plein; dans env DISPLAY=:5 xdotool mousemove 1200 850 click 3; sleep 2; r="$(dormir 150)"; attendre 20 eveille || ko "pas réveillé"; [ "$(options_depuis 0)" -ge 1 ] || ko "témoin : aucune reprise du clavier notée"
bon "$r" && cache && ok "menu ouvert au moment de la veille : endormi couvert en ${r#bon } s" || ko "menu ouvert : $r"; touche Escape; lent; attendre 8 pas_de_verrou || { lent; attendre 8 pas_de_verrou; } || ko "déverrouillage"; touche Escape
for avant in non oui; do
  plein; [ $avant = non ] || { fond /usr/local/bin/fullclear-verrou ecran auto; sleep 3; }
  r="$(dormir 150)"; attendre 20 eveille || ko "pas réveillé"; t="$(date +%s.%N)"; sleep 60; n="$(options_depuis "$t")"
  bon "$r" && cache && [ "$n" -le 1 ] && ok "verrou posé avant la veille : $avant ; $n reprise(s) du clavier en 60 s après le réveil" || ko "verrou avant la veille : $avant ; $n reprises en 60 s, $r"
  r="$(suivre xsecurelock)"; v="$(duree_vue "$r")"; sleep 3; dans pgrep -u employe -x xsecurelock >/dev/null && cache && awk -v v="$v" 'BEGIN { exit !(v > 0 && v <= 1000) }' && ok "xsecurelock tué ensuite : remis, découvert $v ms" || ko "xsecurelock tué après le réveil : $r"
done
plein; bons=0; avant_refus="$(refus)"; docker exec -d $C bash /opt/verrous.sh; for i in $(seq "${TOURS_PLEIN:-10}"); do
  r="$(dormir 150)"; attendre 20 eveille || true; sleep 1; lent
  if bon "$r" && attendre 6 pas_de_verrou && sleep 2 && pas_de_verrou; then bons=$((bons + 1)); else echo "        passage $i : mot de passe refusé la première fois ($r)"; for _ in 1 2 3 4 5; do pas_de_verrou && sleep 2 && pas_de_verrou && break; mdp Essai-Verrou-1; sleep 3; done; fi
done
dans pkill -f /opt/verrous.sh || true; n="$(dans bash -c 'sort -u /tmp/verrous | wc -l')"; q=$(($(refus) - avant_refus)); m="$bons fois sur ${TOURS_PLEIN:-10} ; $q refus PAM, $n verrous pour ${TOURS_PLEIN:-10} veilles"
[ $bons = "${TOURS_PLEIN:-10}" ] && [ $q = 0 ] && [ "$n" = "${TOURS_PLEIN:-10}" ] && ok "bon mot de passe tapé lentement, accepté du premier coup : $m" || ko "bon mot de passe accepté du premier coup : $m"
dans bash -c 'cp /opt/vrai-pgrep /usr/bin/pgrep; rm -f /opt/vrai-pgrep; cp /opt/vrai-setxkbmap /usr/bin/setxkbmap; rm -f /opt/vrai-setxkbmap; pkill -u employe; pkill -x Xvfb; sleep 3; umount -l /run/user/$(id -u employe)' || true

# Mot de passe accepté juste AVANT le réveil, fin de xsecurelock pas encore lue par son lanceur (figé ici exprès) : la pose est
# oubliée et l'écran reverrouillé. Gardée, son code 0 aurait laissé l'écran ouvert au réveil (Z1).
session; rose; dans bash -c 'echo 9 > /opt/duree'; a="$(sommeils)"; dans systemctl suspend; attendre 20 sh -c "[ \"\$(docker exec $C sh -c 'cat /opt/sommeils | wc -l')\" -gt $a ]" || ko "pas endormi"
x="$(dans pgrep -u employe -x xsecurelock)"; p="$(dans ps -o ppid= -p "$x" | tr -d ' ')"; dans kill -STOP "$p"; dans pkill -STOP -u employe -x fullclear-veill   # sinon il annule la saisie
mdp Essai-Verrou-1; sleep 1
[ "$(dans ps -o stat= -p "$x" | cut -c1)" = Z ] && [ "$(preparation)" = 1 ] || ko "témoin : xsecurelock pas fini sans être lu, ou déjà réveillé"
attendre 15 eveille || ko "pas réveillé"; dans pkill -CONT -u employe -x fullclear-veill; sleep 1.5; dans kill -CONT "$p"; sleep 4
couvert && cache && ok "xsecurelock fini mais pas lu au réveil : pose oubliée, écran reverrouillé" || ko "xsecurelock fini mais pas lu : écran ouvert au réveil"
dans bash -c 'echo 1 > /opt/duree'; ! couvert || ouvrir || ko "déverrouillage"
# PC très lent au réveil (Z4) : le juge met 1,5 s à répondre, et xsecurelock ne lit qu'après son contrôle le « oui » d'un mot de passe
# donné AVANT le réveil. Ce n'est pas une saisie d'après le réveil : écran reverrouillé. Vérification ralentie : le temps de figer.
for d in 2.6 4.6; do   # lu pendant la réponse du juge, puis bien après
session; rose; dans bash -c 'cp /etc/pam.d/common-auth /opt/common-auth; echo "auth optional pam_exec.so quiet /opt/lent.sh" >> /etc/pam.d/common-auth; echo 14 > /opt/duree'; a="$(sommeils)"; dans systemctl suspend; attendre 20 sh -c "[ \"\$(docker exec $C sh -c 'cat /opt/sommeils | wc -l')\" -gt $a ]" || ko "pas endormi"
x="$(dans pgrep -u employe -x xsecurelock)"; dans pkill -STOP -u employe -x fullclear-veill; mdp Essai-Verrou-1; sleep 0.5; dans kill -STOP "$x"; sleep 4
dans ps -u employe -o stat=,comm= | grep "^Z.*auth_x11" >/dev/null && [ "$(preparation)" = 1 ] || ko "témoin : mot de passe pas accepté pendant la veille, ou xsecurelock l'a déjà lu"
J=/usr/local/lib/fullclear/ecran-couvert; dans cat $J > "$travail/juge"; dans tee /opt/vrai-juge < "$travail/juge" >/dev/null; dans chmod 755 /opt/vrai-juge
printf '#!/bin/sh\nr="$(/opt/vrai-juge "$@")"; c=$?; sleep 1.5; echo "$r"; exit $c\n' | dans tee $J >/dev/null
attendre 20 eveille || ko "pas réveillé"; dans pkill -CONT -u employe -x fullclear-veill; sleep $d; dans kill -CONT "$x"; sleep 12
dans tee $J < "$travail/juge" >/dev/null; sleep 2; couvert && cache && ok "juge lent, ancien mot de passe lu $d s après le réveil : écran reverrouillé" || ko "juge lent, ancien mot de passe lu $d s après : écran ouvert au réveil"
dans bash -c 'echo 1 > /opt/duree; cp /opt/common-auth /etc/pam.d/common-auth'; ! couvert || ouvrir || ko "déverrouillage"
done
# Juge qui répond toujours « non » au réveil (Z5 ; dossier qui n'accepte plus aucun fichier) : une saisie d'APRÈS le réveil n'est pas
# prise pour une ancienne. Dix bons mots de passe, un seul verrou à chaque fois. PC lent imité : xsecurelock est
# figé pendant le contrôle du mot de passe et ne lit la fin de la saisie que 0,3 s après.
dans tee /opt/lire-tard.sh >/dev/null <<'P'
x="$(pgrep -u employe -x xsecurelock)"; kill -STOP "$x"
for _ in $(seq 500); do if ps -u employe -o stat=,comm= | grep "^Z.*auth_x11" >/dev/null; then echo retenu; break; fi; sleep 0.02; done
sleep 0.3; kill -CONT "$x"
P
dans bash -c 'printf "#!/bin/sh\nsleep 2\n" > /opt/lent2.sh; chmod 755 /opt/lent2.sh; cp /etc/pam.d/common-auth /opt/common-auth; echo "auth optional pam_exec.so quiet /opt/lent2.sh" >> /etc/pam.d/common-auth'
session; rose; dans bash -c 'echo 4 > /opt/duree'; bons=0; retenus=0; dans cat $J > "$travail/juge"
for i in $(seq 10); do
  a="$(sommeils)"; dans systemctl suspend; attendre 40 sh -c "[ \"\$(docker exec $C sh -c 'cat /opt/sommeils | wc -l')\" -gt $a ]" || ko "pas endormi"
  printf '#!/bin/sh\nexit 1\n' | dans tee $J >/dev/null; attendre 20 eveille || ko "pas réveillé"; sleep 3; mdp Essai-Verrou-1; dans bash /opt/lire-tard.sh > "$travail/tard"; grep -q retenu "$travail/tard" && retenus=$((retenus + 1))
  if attendre 10 pas_de_verrou && sleep 3 && pas_de_verrou; then bons=$((bons + 1)); fi
  dans tee $J < "$travail/juge" >/dev/null; for _ in 1 2 3; do sleep 2; pas_de_verrou && break; mdp Essai-Verrou-1; done; sleep 2
done
dans bash -c 'echo 1 > /opt/duree; cp /opt/common-auth /etc/pam.d/common-auth'; [ $retenus = 10 ] || ko "témoin : lecture retardée $retenus fois sur 10"
[ $bons = 10 ] && ok "juge toujours « non » : bon mot de passe après le réveil, session rendue 10 fois sur 10" || ko "juge toujours « non » : reverrouillé après le bon mot de passe, $((10 - bons)) fois sur 10"
# Une pose oubliée est arrêtée (SIGTERM). Ici, elle attend derrière un autre verrou, rendu au bout de 0,5 s ; arrêt envoyé à 18
# instants, avant, pendant et après, puis 40 fois écran couvert :
# si xsecurelock est parti, il reste, le même, et l'écran reste couvert.
session; rose; avant=0; couvrantes=0; perdues=0
dans bash -c 'cat > /opt/arreter.sh; chmod 755 /opt/arreter.sh' <<'P'
flock "$XDG_RUNTIME_DIR/fullclear-verrou:5/verrou" sleep 0.5 & sleep 0.05
setsid /usr/local/bin/fullclear-verrou ecran veille </dev/null >/dev/null 2>&1 & p=$!; sleep "$1"; a="$(pgrep -u "$(id -u)" -x xsecurelock)"; kill -TERM $p 2>/dev/null
sleep 1.5; b="$(pgrep -u "$(id -u)" -x xsecurelock)"; [ -z "$b" ] || for _ in $(seq 40); do kill -TERM $p 2>/dev/null; sleep 0.02; done
sleep 0.5; c="$(pgrep -u "$(id -u)" -x xsecurelock)"; echo "${a:-0} ${b:-0} ${c:-0} $(/usr/local/lib/fullclear/ecran-couvert "$XDG_RUNTIME_DIR/fullclear-verrou:5" || echo ouvert)"
P
for d in 0.1 0.3 0.4 0.44 0.46 0.48 0.5 0.52 0.54 0.56 0.58 0.6 0.62 0.65 0.7 0.8 1 1.3; do
  read -r a b c j <<< "$(ses bash /opt/arreter.sh $d)"
  if [ "$b" = 0 ] && [ "$a" = 0 ]; then avant=$((avant + 1)); [ "$j" = ouvert ] || ko "arrêt à $d s : état incohérent"
  elif [ "$b" = "$c" ] && { [ "$a" = 0 ] || [ "$a" = "$b" ]; } && [ "$j" = couvert ] && cache; then couvrantes=$((couvrantes + 1)); ouvrir || ko "déverrouillage"
  else perdues=$((perdues + 1)); echo "        arrêt à $d s : $a $b $c $j"; ouvrir || true; fi
done
[ $perdues = 0 ] && [ $avant -ge 1 ] && [ $couvrantes -ge 3 ] && ok "pose arrêtée : $avant fois avant de poser (rien n'est lancé), $couvrantes fois pendant ou après : écran toujours couvert, même xsecurelock" || ko "pose arrêtée : $perdues écran(s) découvert(s), $avant avant, $couvrantes pendant ou après"

echo "7. logind muet, fin de session"
dans bash -c 'systemctl mask --runtime systemd-logind; systemctl stop systemd-logind' >/dev/null 2>&1; t="$(date +%s)"; session; ok "logind absent : session ouverte quand même ($(($(date +%s) - t)) s)"
dans bash -c 'systemctl unmask --runtime systemd-logind; systemctl start systemd-logind' >/dev/null 2>&1; attendre 5 retenue && ok "logind revenu : retenue obtenue en 5 s au plus" || ko "logind revenu : $(retenues) retenue(s)"
dans pkill -KILL -x Xvfb; sleep 30; [ "$(retenues)" = 0 ] && ! dans pgrep -u employe -x fullclear-veill >/dev/null && ok "serveur X mort : 0 retenue après 30 s" || ko "X mort : $(retenues) retenue(s)"
session; ses timeout 15 xfce4-session-logout --logout --fast >/dev/null 2>&1 || true; sleep 30; [ "$(retenues)" = 0 ] && ok "fin de session normale : 0 retenue après 30 s" || ko "fin de session : $(retenues) retenue(s)"

echo "8. Course élargie (verrou ralenti de 10 s, demande à 0, 1, 2, 3, 5 et 10 s)"
course && ok "$resultat, toujours écran couvert" || ko "$resultat"

echo
if [ "$echecs" -eq 0 ]; then echo "Essai veille : tous les contrôles sont passés."; else echo "Essai veille : $echecs contrôle(s) en échec."; fi
exit "$echecs"
