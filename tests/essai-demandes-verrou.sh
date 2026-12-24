#!/usr/bin/env bash
# Essai des demandes de verrou qui se croisent avec le mot de passe (xfce/fullclear-verrou, xfce/ecran-couvert) :
#  1. le juge de « l'écran est couvert » : oui seulement pour un xsecurelock vivant du même utilisateur ;
#  2. un lanceur en retard ne reverrouille pas après le mot de passe ;
#  3. une demande faite juste après le bon mot de passe n'est pas perdue ;
#  4. une veille demandée avant ou pendant le mot de passe n'est jamais perdue : la saisie est annulée jusqu'à la veille ;
#  5. juge muet, en erreur ou illisible : « pas couvert », la veille attend, rien n'est bloqué ;
#  6. heure de couverture dans le futur, laissée par un redémarrage (L1) : le verrou se pose quand même ;
#  7. dossier de session plein, ou état écrit trop tard (L2, L3) : le bon mot de passe ouvre, une seule fois ;
#  8. demande faite pendant que xsecurelock finit (L4) : pas perdue.
# TEMOIN=<commit> : cas 2 à 4 et 6 à 8 avec le verrou de ce commit, sans changer les contrôles. a29f486f doit échouer aux cas 2
# et 3 ; 0adf82d9 aux cas 6, 7 et 8.
# À lancer depuis postes/poste. Variables : celles d'essai-verrou.sh (PRET=1, GARDER=1...).
set -euo pipefail
echecs=0
ok() { echo "  OK    $1"; }
ko() { echo "  ÉCHEC $1"; echecs=$((echecs + 1)); }
C=poste-xfce; travail="$(mktemp -d)"
trap 'rm -rf "$travail"; [ "${GARDER:-0}" = 1 ] || docker rm -f $C >/dev/null 2>&1 || true' EXIT
dans() { docker exec -i $C "$@"; }
# Conteneur, outils et fausse veille : ceux d'essai-veille.sh.
eval "$(sed -n '/^eval "\$(sed -n/,/^remettre()/p' tests/essai-veille.sh)"
V=/usr/local/bin/fullclear-verrou; J=/usr/local/lib/fullclear/ecran-couvert; D="/run/user/$(dans id -u employe)/fullclear-verrou:5"
if [ -n "${TEMOIN:-}" ]; then
  mkdir "$travail/ancien"; for f in fullclear-verrou fullclear-veille; do git show "$TEMOIN:./xfce/$f" > "$travail/ancien/$f"; done; poser "$travail/ancien"; echo "Témoin : verrou de $TEMOIN"
fi
sans_xsecurelock() { ! dans pgrep -u employe -x xsecurelock >/dev/null; }
propre() { dans cat $V > "$travail/propre"; }                                   # à remettre après un ralentissement
remise() { dans tee $V < "$travail/propre" >/dev/null; }
propre

if [ -z "${TEMOIN:-}" ]; then
  echo "1. Le juge"
  session; ses $J "$D" >/dev/null && ko "écran ouvert : dit couvert" || ok "écran ouvert : pas couvert"
  ses xflock4; [ "$(ses $J "$D")" = couvert ] && ok "écran couvert : couvert" || ko "écran couvert : pas vu"
  # --help, --version ou un argument inconnu feraient sortir xsecurelock avec le code 0, qui veut dire « mot de passe accepté ».
  [ "$(dans bash -c 'tr "\0" "\n" < /proc/$(pgrep -u employe -x xsecurelock)/cmdline | sed -n 2p')" = "--" ] && ok "xsecurelock lancé sans aucun argument à lui" || ko "arguments de xsecurelock"
  # Faux xsecurelock : un bash copié sous ce nom.
  dans bash -c 'cp /bin/bash /opt/xsecurelock-faux; mkdir -p /opt/faux; cp /bin/bash /opt/faux/xsecurelock; chmod -R a+rx /opt/faux; for x in vide lettres root autre mort meme; do mkdir -p /tmp/j/$x; done; chmod -R 777 /tmp/j
    : > /tmp/j/vide/actif; echo 12a > /tmp/j/lettres/actif; echo 999999 > /tmp/j/mort/actif; pgrep -u employe -x xfdesktop > /tmp/j/autre/actif'
  docker exec -d $C /opt/faux/xsecurelock -c 'echo $$ > /tmp/j/root/actif; sleep 60; :'; fond /opt/faux/xsecurelock -c 'echo $$ > /tmp/j/meme/actif; sleep 60; :'; sleep 1
  [ "$(ses $J /tmp/j/meme)" = couvert ] && ok "témoin : le faux xsecurelock du même utilisateur est bien reconnu" || ko "témoin du faux xsecurelock"
  for x in vide lettres root autre mort absent; do ! ses $J /tmp/j/$x >/dev/null && ok "« $x » : pas couvert" || ko "« $x » : dit couvert"; done
  # Format actuel : lien vers /proc/<numéro>.
  for x in root meme; do dans bash -c "mkdir -p /tmp/k/$x; ln -sfn /proc/\$(cat /tmp/j/$x/actif) /tmp/k/$x/actif"; done; dans bash -c 'mkdir -p /tmp/k/autre /tmp/k/mort; ln -sfn /proc/$(pgrep -u employe -x xfdesktop) /tmp/k/autre/actif; ln -sfn /proc/999999 /tmp/k/mort/actif; chmod -R a+rX /tmp/k'
  [ "$(ses $J /tmp/k/meme)" = couvert ] && ok "témoin : lien vers un xsecurelock du même utilisateur reconnu" || ko "témoin du lien"
  for x in root autre mort; do ! ses $J /tmp/k/$x >/dev/null && ok "lien « $x » : pas couvert" || ko "lien « $x » : dit couvert"; done
  dans pkill -f /opt/faux/xsecurelock || true; sleep 1
  # Mise à jour pendant que l'écran est verrouillé : numéro laissé dans un fichier par l'ancien verrou.
  dans test -L "$D/actif" || ko "« actif » n'est pas un lien"; n="$(dans pgrep -u employe -x xsecurelock)"; ses bash -c "rm $D/actif; echo $n > $D/actif"
  ses xflock4 && [ "$(ses $J "$D")" = couvert ] && [ "$(dans pgrep -u employe -x xsecurelock)" = "$n" ] && ok "ancien format écran verrouillé : couvert, un seul verrou" || ko "ancien format"
  ouvrir || ko "déverrouillage"
  ! ses $J "$D" >/dev/null && ok "après le mot de passe : pas couvert" || ko "après le mot de passe : dit couvert"
fi

echo "2. Lanceur en retard"
session
for mode in auto veille ""; do
  dans sed -i '/^ecran() {/a [ "${1:-}" != "'"$mode"'" ] || [ -z "${RETARD:-}" ] || sleep 8' $V
  fond env RETARD=1 $V ecran $mode; sleep 0.5; ses xflock4 || ko "verrou"; ouvrir || ko "déverrouillage"
  sleep 9; etat ouvert && ! couvert && ok "lanceur « ${mode:-menu} » parti avant, réveillé après le mot de passe : pas reverrouillé" || { ko "lanceur « ${mode:-menu} » : reverrouillé"; ouvrir || true; }
  remise
done

echo "3. Demande juste après le bon mot de passe"
# La fin du verrou est ralentie de 4 s, entre le mot de passe accepté et l'effacement de « actif ».
dans sed -i 's#^  rm -f "$d/demande" "$d/actif"$#  [ ! -e /opt/fin-lente ] || sleep 4 8>\&-; rm -f "$d/demande" "$d/actif"#' $V; [ "$(dans grep -c fin-lente $V)" -ge 1 ] || ko "ralentissement non posé"
session; dans touch /opt/fin-lente
for q in "xflock4" "$V ecran auto" "$V ecran veille"; do
  ses xflock4; mdp Essai-Verrou-1; attendre 10 sans_xsecurelock || ko "mot de passe"
  case "$q" in xflock4) r=0; ses xflock4 || r=1 ;; *) fond $q; r=0 ;; esac
  attendre 12 sh -c "docker exec $C pgrep -u employe -x xsecurelock" && couvert && [ $r = 0 ] && ok "« ${q##*/} » : de nouveau verrouillé" || ko "« ${q##*/} » : demande perdue, écran ouvert (code $r)"
  ! couvert || { ouvrir; sleep 5; } || true; attendre 15 etat ouvert || true; sleep 2
done
dans rm -f /opt/fin-lente; remise

echo "4. Veille demandée avant et pendant le mot de passe"
session; rose
for quand in avant pendant; do
  # Un autre programme (root) retient la veille 14 s : elle est encore en préparation quand le mot de passe est donné.
  ses xflock4; sleep 1; docker exec -d $C systemd-inhibit --what=sleep --mode=delay --who=essai --why=essai sleep 14; sleep 0.5; a="$(sommeils)"; t="$(date +%s.%N)"
  if [ $quand = avant ]; then dans systemctl suspend; sleep 1; mdp Essai-Verrou-1
  else touche shift; sleep 2; dans env DISPLAY=:5 xdotool type --delay 60 "Essai-Ver"; dans systemctl suspend; dans env DISPLAY=:5 xdotool type --delay 60 "rou-1"; touche Return; fi
  ouvert_vu=non; for _ in $(seq 60); do sans_xsecurelock && { ouvert_vu=oui; break; }; sleep 0.1; done
  r="$(juger "$a" "$t" 40)"; bon "$r" && { [ $ouvert_vu = non ] || [ -n "${TEMOIN:-}" ]; } && ok "veille demandée $quand le mot de passe : écran jamais ouvert avant la veille, endormi couvert en ${r#bon } s" || ko "veille demandée $quand : $r (ouvert entre-temps : $ouvert_vu)"
  remettre "$quand"; sleep 3
done

echo "6. Heure dans le futur"
dans bash -c "ln -sfn 99999999999 $D/couvert_le; chown -h employe $D/couvert_le"; r=0; ses xflock4 || r=1
[ $r = 0 ] && couvert && ok "menu : verrouillé quand même" || ko "menu : pas verrouillé"; ! couvert || ouvrir || ko "déverrouillage"
dans bash -c "ln -sfn 99999999999 $D/couvert_le; chown -h employe $D/couvert_le"; fond $V ecran auto; attendre 6 couvert && ok "inactivité : verrouillé quand même" || ko "inactivité : pas verrouillé"; ! couvert || ouvrir || ko "déverrouillage"
dans bash -c "ln -sfn 99999999999 $D/couvert_le; chown -h employe $D/couvert_le"; session; [ "$(dans readlink "$D/couvert_le")" != 99999999999 ] && ok "nouvelle session : ancienne heure effacée" || ko "ancienne heure gardée"
dans bash -c "echo 99999999999 > /tmp/le; chown employe /tmp/le; mv -fT /tmp/le $D/couvert_le"; r=0; ses xflock4 || r=1; [ $r = 0 ] && couvert && ok "heure du futur, ancien format : verrouillé quand même" || ko "ancien format : pas verrouillé"; ! couvert || ouvrir || ko "déverrouillage"
dans rm -f "$D/couvert_le"; session   # sinon l'ancien verrou ne se pose plus du tout dans les cas suivants

echo "7. État impossible à écrire, ou écrit trop tard"
relances() { journal | grep -c "arrêté sans mot de passe" || true; }
dans bash -c 'u=$(id -u employe); mountpoint -q /run/user/$u || mount -t tmpfs -o size=2m,mode=700,uid=$u,gid=$u tmpfs /run/user/$u'; session
dans bash -c "dd if=/dev/zero of=/run/user/\$(id -u employe)/plein bs=4k 2>/dev/null; true"; [ "$(dans df --output=avail "$D" | tail -1 | tr -d ' ')" = 0 ] || ko "témoin : disque de session pas plein"
fond $V ecran auto; sleep 4; dans pgrep -u employe -x xsecurelock >/dev/null || ko "disque plein : xsecurelock pas lancé"
voir | grep "bureau=non" >/dev/null && ok "disque de session plein : écran couvert quand même" || ko "disque plein : $(voir)"
mdp Essai-Verrou-1; attendre 10 sans_xsecurelock; ouvertes=0; for _ in $(seq 20); do ! sans_xsecurelock || ouvertes=$((ouvertes + 1)); sleep 0.3; done
[ "$ouvertes" = 20 ] && ok "disque plein : le bon mot de passe ouvre, et l'écran reste ouvert" || ko "disque plein : reverrouillé après le bon mot de passe (ouvert $ouvertes fois sur 20)"
dans pkill -KILL -u employe -f "[f]ullclear-verrou ecran" || true; dans pkill -KILL -u employe -x xsecurelock || true
dans pkill -u employe || true; dans pkill -x Xvfb || true; sleep 3; dans bash -c 'umount -l /run/user/$(id -u employe)'; session
# Inscription ralentie de 14 s : plus lente que l'ouverture.
dans sed -i "s/^inscrire='/inscrire='sleep 14; /" $V; ses xflock4 >/dev/null 2>&1 & sleep 1.5; ! sans_xsecurelock || ko "témoin : verrou pas posé"; mdp Essai-Verrou-1; ouvertes=0; sleep 1; for _ in $(seq 30); do ! sans_xsecurelock || ouvertes=$((ouvertes + 1)); sleep 0.3; done; wait
[ "$ouvertes" = 30 ] && ok "état écrit trop tard : reste ouvert après le bon mot de passe" || ko "état écrit trop tard : reverrouillé (ouvert $ouvertes fois sur 30)"
remise; dans pkill -KILL -u employe -x xsecurelock || true; session
if [ -z "${TEMOIN:-}" ]; then
  dans bash -c "sed -n \"/^inscrire='/,/'\\$/p\" $V > /tmp/i.sh; echo 'rm -rf /tmp/i; mkdir /tmp/i; /bin/sh -c \"\$inscrire\" _ /tmp/i; ls /tmp/i | wc -l' >> /tmp/i.sh"
  [ "$(dans bash /tmp/i.sh)" = 0 ] && ok "inscription lancée par un autre que xsecurelock : rien d'écrit" || ko "inscription acceptée d'un autre programme"
fi

echo "8. Demande pendant que xsecurelock finit"
# Le juge dit encore « couvert » pendant 0,25 s après la demande, comme un xsecurelock qui finit ; la fin du verrou est ralentie.
dans cp $J /opt/vrai-juge; printf '#!/bin/sh\n[ ! -e /opt/encore ] || { echo couvert; exit 0; }\nexec /opt/vrai-juge "$@"\n' | dans tee $J >/dev/null
dans sed -i 's#^  rm -f "$d/demande" "$d/actif"$#  sleep 4 8>\&-; rm -f "$d/demande" "$d/actif"#' $V; session
for q in "$V ecran auto" "xflock4"; do
  ses xflock4; mdp Essai-Verrou-1; attendre 10 sans_xsecurelock || ko "mot de passe"
  ses bash -c "touch /tmp/encore-ok; (setsid $q >/dev/null 2>&1 &)" & dans bash -c 'touch /opt/encore; for _ in $(seq 100); do [ ! -e /tmp/encore-ok ] || break; sleep 0.02; done; sleep 0.25; rm -f /opt/encore /tmp/encore-ok'; wait
  attendre 12 couvert && ok "« ${q##*/} » : de nouveau verrouillé" || ko "« ${q##*/} » : demande perdue"
  ! couvert || { ouvrir; sleep 5; } || true; attendre 15 etat ouvert || true; sleep 2
done
dans cp /opt/vrai-juge $J; remise; session; rose
[ -z "${TEMOIN:-}" ] || exit "$echecs"

echo "5. Juge en panne"
for panne in "sleep 30" "exit 1" "echo oui" "echo couvert; exit 1"; do
  ses xflock4; sleep 1; dans cat $J > "$travail/juge"; printf '#!/bin/sh\n%s\n' "$panne" | dans tee $J >/dev/null
  a="$(sommeils)"; t="$(date +%s.%N)"; dans systemctl suspend; sleep 9
  [ "$(sommeils)" = "$a" ] && retenue && ok "juge « $panne » : veille retenue, écran pourtant couvert" || ko "juge « $panne » : endormi ou retenue rendue"
  dans tee $J < "$travail/juge" >/dev/null; r="$(juger "$a" "$t" 15)"; bon "$r" && ok "juge réparé : endormi couvert, boucle jamais bloquée" || ko "juge réparé : $r"
  remettre "juge"; sleep 2
done
# Juge muet en permanence, avant, pendant et après la veille : « inconnu » ne rend jamais la retenue, ne lance pas de deuxième pose
# tant qu'un verrou vit, et n'empêche pas de reposer un verrou absent.
poses() { dans pgrep -u employe -fc '^/bin/bash /usr/local/bin/fullclear-verrou ecran' || true; }
dans cat $J > "$travail/juge"; printf '#!/bin/sh\nexec sleep 30\n' | dans tee $J >/dev/null
dits="$(journal | grep -c "écran couvert, retenue rendue" || true)"
a="$(sommeils)"; t="$(date +%s.%N)"; dans systemctl suspend; sleep 60; [ "$(sommeils)" = "$a" ] && retenue && ok "juge muet : retenue toujours tenue 60 s après l'annonce" || ko "juge muet : retenue rendue"
r="$(juger "$a" "$t" 100)"; bon "$r" && plus "${r#bon }" 115 && ok "juge muet : endormi seulement au délai de logind, écran couvert en vrai (${r#bon } s)" || ko "juge muet : $r"
attendre 10 eveille; attendre 15 retenue && ok "juge muet, réveil : retenue reprise" || ko "juge muet, réveil : pas de retenue"; sleep 12
[ "$(poses)" = 1 ] && [ "$(dans pgrep -u employe -xc xsecurelock)" = 1 ] && ok "juge muet après le réveil : une seule pose" || ko "juge muet après le réveil : $(poses) poses"
[ "$(journal | grep -c "écran couvert, retenue rendue" || true)" = "$dits" ] && ok "juge muet : jamais dit « couvert »" || ko "juge muet : dit couvert"
dans pkill -KILL -u employe -f '^/bin/bash /usr/local/bin/fullclear-verrou ecran' || true; dans pkill -KILL -u employe -x xsecurelock || true
sleep 1; attendre 15 sh -c "docker exec $C pgrep -u employe -x xsecurelock" && sleep 2 && cache && ok "juge muet, verrou disparu : reposé" || ko "juge muet : verrou absent pas reposé"
dans tee $J < "$travail/juge" >/dev/null; dans pkill -KILL -u employe -x sleep || true; attendre 40 couvert || true; ouvrir || { sleep 5; ouvrir; } || ko "déverrouillage"; attendre 10 etat ouvert || true
[ "$(dans pgrep -u employe -xc ecran-couvert || true)" = 0 ] && ok "aucun juge laissé en marche" || ko "juges laissés"

echo
if [ "$echecs" -eq 0 ]; then echo "Essai demandes : tous les contrôles sont passés."; else echo "Essai demandes : $echecs contrôle(s) en échec."; fi
exit "$echecs"
