#!/usr/bin/env bash
# Essai du mot de passe du verrou XFCE (fullclear-verrou, xsecurelock) avec SSSD et l'annuaire d'essai (essai-ldap.sh) :
#  1. mauvais, vide et très long refusés, bon accepté ; mot de passe d'une autre personne refusé ; 10 erreurs de suite ;
#  2. annuaire arrêté : bon mot de passe accepté (cache), mauvais refusé ; SSSD arrêté : refusé, puis accepté au retour ;
#  3. clavier belge : vraies touches, avec accents et signes ;
#  4. hors ligne, après 5 erreurs : même le bon mot de passe est refusé un moment (réglage de SSSD, à dire aux employés).
# Écrit à partir de l'essai de l'équipe serveur, qui l'a fait avec un vrai authentik (compte désactivé, retiré du groupe).
# Limite connue : xsecurelock ignore un refus de la phase « compte » de PAM. Un compte expiré, mais dont le mot de passe reste
# bon, peut donc rouvrir SA session déjà ouverte : pour couper un accès, désactiver le compte et fermer la session.
# À lancer depuis postes/poste. Variables : IMAGE_UBUNTU, CA_PROXY, CGROUP_HOTE.
set -euo pipefail
echecs=0; C=poste-pam
ok() { echo "  OK    $1"; }
ko() { echo "  ÉCHEC $1"; echecs=$((echecs + 1)); }
travail="$(mktemp -d)"; trap 'rm -rf "$travail"; [ "${GARDER:-0}" = 1 ] || docker rm -f $C >/dev/null 2>&1 || true' EXIT
dans() { docker exec -i "$C" "$@"; }
docker build -q -t fullclear/poste-essai-pam --build-arg IMAGE="${IMAGE_UBUNTU:-public.ecr.aws/ubuntu/ubuntu:26.04}" \
  --build-arg PAQUETS="xsecurelock xvfb xdotool xinput x11-xkb-utils x11-utils x11-xserver-utils fonts-ubuntu pamtester locales" -f tests/Dockerfile.poste-essai tests >/dev/null
docker rm -f "$C" >/dev/null 2>&1 || true
docker run -d --name "$C" --hostname fc-poste --privileged --cgroupns=host -v "${CGROUP_HOTE:-/sys/fs/cgroup}:/sys/fs/cgroup:rw" --tmpfs /run --tmpfs /run/lock fullclear/poste-essai-pam >/dev/null
sleep 4
if [ -n "${CA_PROXY:-}" ]; then docker cp "$CA_PROXY" "$C":/usr/local/share/ca-certificates/proxy-essai.crt >/dev/null; dans update-ca-certificates >/dev/null 2>&1; fi
docker cp tests/essai-ldap.sh "$C":/root/essai-ldap.sh >/dev/null
dans bash /root/essai-ldap.sh preparer > "$travail/ldap.txt" 2>&1 && ok "annuaire d'essai prêt" || { ko "annuaire d'essai"; tail -5 "$travail/ldap.txt"; }
printf '[postes]\nposte-pam ansible_connection=community.docker.docker ansible_python_interpreter=/usr/bin/python3\n' > "$travail/inv.ini"
(cd ansible && ansible-playbook -i "$travail/inv.ini" site.yml -e @../tests/coffre.essai.yml -e base_nom_poste_auto=false -e base_vpn_actif=false -e base_chrome=false -e base_claude_bureau=false \
  -e base_logiciels_artcraft=false -e base_logiciels_bureautique=false -e base_rustdesk=false -e base_pull=false) > "$travail/role.txt" 2>&1 && ok "rôle appliqué, SSSD lié" || { ko "rôle"; grep -E -A2 "fatal" "$travail/role.txt" | cut -c1-400 | head -6; }
docker cp xfce/fullclear-verrou "$C":/usr/local/bin/fullclear-verrou >/dev/null
dans bash -c 'locale-gen fr_BE.UTF-8' >/dev/null 2>&1 || true

A=alice.martin@fullclear.be; MA=Essai-Alice-1
x() { docker exec -e DISPLAY=:9 "$C" "$@"; }
# -noreset : sans lui, l'écran virtuel oublie la disposition du clavier dès que son dernier programme se ferme.
docker exec -d "$C" Xvfb :9 -ac -noreset -screen 0 1024x768x24; sleep 3
for i in $(x xinput list | sed -n 's/.*keyboard.*id=\([0-9]*\).*/\1/p'); do x setxkbmap -device "$i" be 2>/dev/null || true; done
x setxkbmap be; x setxkbmap -query | grep "layout: *be" >/dev/null || ko "clavier belge absent"
dans pamtester common-auth "$A" authenticate <<< "$MA" >/dev/null 2>&1 && dans bash -c "install -d -o '$A' /home/alice" && ok "compte de l'annuaire connu, mot de passe gardé pour le hors ligne" || ko "pamtester"
present() { dans pgrep -x xsecurelock >/dev/null; }
nettoyer() { for n in "-f [f]ullclear-verrou" "-x xsecurelock"; do dans pkill -KILL $n || true; done; sleep 1; dans bash -c 'rm -rf /home/alice/.cache/fullclear-verrou*'; }
verrouiller() {
  nettoyer; docker exec -d -e DISPLAY=:9 -e LANG=fr_BE.UTF-8 "$C" runuser -u "$A" -- bash -c 'cd /; export HOME=/home/alice; unset XDG_RUNTIME_DIR; mkdir -p ~/.cache; exec /usr/local/bin/fullclear-verrou ecran'
  for _ in 1 2 3 4 5 6 7 8; do sleep 1; if present; then break; fi; done; sleep 1; present || { ko "le verrou ne démarre pas"; return 0; }
  x xdotool key Shift_L; sleep 2
}
essayer() {  # mot de passe, secondes : 0 si le verrou s'est ouvert
  [ -z "$1" ] || x xdotool type --delay 40 -- "$1"; x xdotool key Return
  for _ in $(seq "${2:-9}"); do sleep 1; if ! present; then return 0; fi; done; return 1
}
ouvre() { essayer "$1" "${3:-20}" && ok "$2" || ko "$2"; }
reste() { ! essayer "$1" "${3:-9}" && ok "$2" || ko "$2 : DÉVERROUILLÉ"; }

echo "1. Avec l'annuaire"
verrouiller; reste Mauvais-1 "mauvais mot de passe refusé"; reste "" "mot de passe vide refusé"; reste "$(printf 'x%.0s' $(seq 600))" "600 caractères refusés" 12
reste Essai-Carole-1 "mot de passe d'une autre personne refusé"; ouvre "$MA" "bon mot de passe accepté"
verrouiller; n=0; for i in $(seq 10); do if essayer "faux-$i" 5; then n=$i; break; fi; done; [ "$n" = 0 ] && ok "10 erreurs de suite : toujours verrouillé" || ko "ouvert à l'erreur $n"
ouvre "$MA" "puis bon mot de passe accepté"

echo "2. Sans l'annuaire"
dans systemctl stop slapd; dans sss_cache -E 2>/dev/null || true; verrouiller
reste Mauvais-1 "annuaire arrêté : mauvais refusé" 15; ouvre "$MA" "annuaire arrêté : bon accepté (cache)" 40
verrouiller; dans systemctl stop sssd; reste "$MA" "SSSD arrêté : refusé" 15; dans systemctl start sssd; sleep 6; ouvre "$MA" "SSSD revenu : accepté" 40
echo "2 bis. Saisies annulées par une mise en veille, hors ligne (fullclear-veille)"
# Même geste que fullclear-veille : programmes de saisie tués, au milieu de la frappe ou pendant la vérification. Huit fois, plus que
# les 5 erreurs qui bloquent (partie 3) : aucune ne doit compter comme un mot de passe faux.
# Vérification ralentie de 3 s après la saisie : elle est vraiment en cours quand elle est annulée.
dans bash -c 'cp /etc/pam.d/common-auth /root/common-auth; printf "#!/bin/sh\nsleep 3\n" > /opt/lent.sh; chmod 755 /opt/lent.sh; echo "auth optional pam_exec.so quiet /opt/lent.sh" >> /etc/pam.d/common-auth'
verrouiller; for i in 1 2 3 4 5 6 7 8; do
  if [ $((i % 2)) = 0 ]; then x xdotool type --delay 40 -- "${MA%???}"; else x xdotool type --delay 40 -- "$MA"; x xdotool key Return; sleep 1; fi
  dans pkill -KILL -x 'auth_x11|authproto_pam' || ko "témoin : aucune saisie en cours à annuler"; sleep 1.5; present || ko "ouvert par une saisie annulée"; x xdotool key Shift_L; sleep 2
done
ouvre "$MA" "8 saisies annulées hors ligne : bon mot de passe accepté du premier coup" 20
dans cp /root/common-auth /etc/pam.d/common-auth

echo "3. Cinq erreurs hors ligne"
verrouiller; for i in 1 2 3 4 5; do essayer "faux-$i" 6 && ko "ouvert hors ligne avec un faux mot de passe" || true; done
reste "$MA" "hors ligne après 5 erreurs : même le bon mot de passe est refusé un moment (à dire aux employés)" 10
nettoyer; dans systemctl start slapd; dans systemctl restart sssd; sleep 5

echo "4. Clavier belge, vraies touches"
dans bash -c 'useradd -m -s /bin/bash belge; echo "belge:Clé-Eté§ùà2026" | chpasswd'
nettoyer; docker exec -d -e DISPLAY=:9 -e LANG=fr_BE.UTF-8 "$C" runuser -u belge -- bash -c 'cd /; export HOME=/home/belge; unset XDG_RUNTIME_DIR; mkdir -p ~/.cache; exec /usr/local/bin/fullclear-verrou ecran'; sleep 5
present || ko "verrou du compte local"; x xdotool key Shift_L; sleep 2
# Codes des touches (pas les signes) : seule façon de prouver la disposition. « Clé-Eté§ùà2026 ».
x xdotool key --delay 80 shift+54 46 11 21 shift+26 28 11 15 48 19 shift+11 shift+19 shift+11 shift+15 Return
for _ in $(seq 12); do sleep 1; if ! present; then break; fi; done
! present && ok "accents, § et chiffres tapés au clavier belge : accepté" || ko "clavier belge : refusé"

echo
if [ "$echecs" -eq 0 ]; then echo "Essai du mot de passe du verrou : tous les contrôles sont passés."; else echo "Essai du mot de passe du verrou : $echecs contrôle(s) en échec."; fi
exit "$echecs"
