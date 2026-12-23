#!/usr/bin/env bash
# Essai du message « Installation pas terminée », dans un conteneur Ubuntu 26.04 avec systemd, GDM et LightDM :
#  1. vraie unité du premier démarrage, script bloqué, limite ramenée à 5 s : message pour GDM (lu par dconf avec le profil
#     de l'écran de connexion, avant et après les réglages du rôle) et pour LightDM ;
#  2. démarrage suivant réussi : message retiré partout ; logiciels de la clé non installés sans dépassement : message ;
#  3. affichage réel de lightdm-gtk-greeter sur un écran virtuel (capture dans SORTIE_CAPTURE si donné).
# Non essayé ici : l'affichage réel de GDM. À lancer depuis postes/poste. Variables : IMAGE_UBUNTU, CGROUP_HOTE.
set -euo pipefail
echecs=0
ok() { echo "  OK    $1"; }
ko() { echo "  ÉCHEC $1"; echecs=$((echecs + 1)); }
trap 'docker rm -f poste-inacheve >/dev/null 2>&1 || true' EXIT
dans() { docker exec -i poste-inacheve "$@"; }
docker build -q -t fullclear/poste-essai-inacheve --build-arg IMAGE="${IMAGE_UBUNTU:-public.ecr.aws/ubuntu/ubuntu:26.04}" \
  --build-arg PAQUETS="gdm3 dconf-cli lightdm lightdm-gtk-greeter xvfb imagemagick fonts-ubuntu dbus-x11" -f tests/Dockerfile.poste-essai tests >/dev/null
docker rm -f poste-inacheve >/dev/null 2>&1 || true
docker run -d --name poste-inacheve --network none --privileged --cgroupns=host -v "${CGROUP_HOTE:-/sys/fs/cgroup}:/sys/fs/cgroup:rw" \
  --tmpfs /run --tmpfs /run/lock fullclear/poste-essai-inacheve >/dev/null
sleep 4
dans mkdir -p /usr/share/fullclear/poste /etc/fullclear /var/lib/fullclear/finalisation
docker cp premier-demarrage poste-inacheve:/usr/share/fullclear/poste/ >/dev/null
docker cp dconf poste-inacheve:/usr/share/fullclear/poste/ >/dev/null
docker cp images poste-inacheve:/usr/share/fullclear/poste/ >/dev/null
docker cp lightdm poste-inacheve:/usr/share/fullclear/poste/ >/dev/null
docker cp premier-demarrage/fullclear-premier-demarrage.service poste-inacheve:/etc/systemd/system/ >/dev/null
T="Installation pas terminée : redémarrer le PC, le laisser branché, ne pas le remettre à un employé."
[ "$(sed -n 's/^COURT="\(.*\)"$/\1/p' premier-demarrage/installation-inachevee.sh | tr -d "\n" | wc -c)" -le 49 ] && ok "texte court : 49 octets au plus (limite de LightDM)" || ko "texte court trop long"
G=/usr/share/lightdm/lightdm-gtk-greeter.conf.d/99-fullclear-installation-inachevee.conf
marque=/var/lib/fullclear/installation-inachevee
gdm() { dans env HOME=/tmp/gdm XDG_CONFIG_HOME=/tmp/gdm DCONF_PROFILE=gdm dconf read "/org/gnome/login-screen/$1" 2>/dev/null; }
lancer() {  # commande du premier démarrage, délai
  dans bash -c "mkdir -p /etc/systemd/system/fullclear-premier-demarrage.service.d; touch /etc/fullclear/premier-demarrage
    printf '[Service]\nExecStart=\nExecStart=%s\nTimeoutStartSec=%s\nStandardInput=null\nStandardOutput=journal\nStandardError=journal\nTTYPath=\n' '$1' '$2' > /etc/systemd/system/fullclear-premier-demarrage.service.d/essai.conf
    systemctl daemon-reload; systemctl reset-failed fullclear-premier-demarrage 2>/dev/null; systemctl start fullclear-premier-demarrage" >/dev/null 2>&1 || true
}
message() { dans grep -q "$1" "$marque" && dans grep -qxF "clock-format=Installation pas terminée : redémarrer le PC" "$G" && dans grep -qxF "background=/usr/share/fullclear/poste/images/installation-inachevee.png" "$G" && [ "$(gdm banner-message-enable)" = true ] && [ "$(gdm banner-message-text)" = "'$T'" ]; }
aucun() { dans test ! -e "$marque" && dans test ! -e "$G" && dans test ! -e /etc/dconf/db/gdm.d/90-fullclear-installation-inachevee && ! gdm banner-message-text | grep -q "pas terminée"; }

grep -qx "TimeoutStartSec=3h" premier-demarrage/fullclear-premier-demarrage.service && ok "limite du premier démarrage : 3 heures" || ko "limite du premier démarrage"
echo "1. Limite atteinte"
lancer "/bin/sleep infinity" 5s
message "limite de temps atteinte" && ok "avant le rôle : message pour GDM et LightDM" || { ko "message avant le rôle ($(gdm banner-message-text))"; dans cat "$marque" "$G"; }
dans journalctl -u fullclear-premier-demarrage --no-pager | grep -q "Redémarrer le PC, le laisser branché" && ok "message sur l'écran du premier démarrage" || ko "message sur l'écran texte"
dans bash -c 'cp /usr/share/fullclear/poste/dconf/db/gdm.d/00-fullclear-connexion /etc/dconf/db/gdm.d/; mkdir -p /etc/dconf/db/gdm.d/locks; cp /usr/share/fullclear/poste/dconf/db/gdm.d/locks/* /etc/dconf/db/gdm.d/locks/; cp /usr/share/fullclear/poste/dconf/profile/gdm /etc/dconf/profile/gdm
  cp /usr/share/fullclear/poste/lightdm/90-fullclear-greeter.conf /usr/share/lightdm/lightdm-gtk-greeter.conf.d/90-fullclear.conf; dconf update'
lancer "/bin/sleep infinity" 5s
message "limite de temps atteinte" && ok "avec les réglages du rôle (bannière verrouillée) : le message passe devant" || ko "message avec les réglages du rôle ($(gdm banner-message-text))"

echo "2. Affichage réel de LightDM"
dans bash -s <<'SH' >/dev/null 2>&1 || true
systemctl stop gdm3 lightdm
printf '#!/bin/bash\naut=(); e=:0; while [ $# -gt 0 ]; do case "$1" in :*) e="$1" ;; -auth) aut=(-auth "$2"); shift ;; esac; shift; done\nexec Xvfb "$e" "${aut[@]}" -screen 0 1536x1024x24 -nolisten tcp\n' > /usr/local/bin/essai-x; chmod 755 /usr/local/bin/essai-x
printf '[LightDM]\nlogind-check-graphical=false\n[Seat:*]\nxserver-command=/usr/local/bin/essai-x\ngreeter-session=lightdm-gtk-greeter\n' > /etc/lightdm/lightdm.conf.d/99-essai.conf
# Langue du poste : l'écran de connexion la reçoit de systemd (LANG=fr_BE.UTF-8) ; sans UTF-8, un texte accentué ne s'affiche pas.
(setsid env LANG=C.UTF-8 lightdm >/root/lightdm.log 2>&1 &); for _ in $(seq 30); do pgrep -f sbin/lightdm-gtk-greeter && break; sleep 1; done; sleep 6
DISPLAY=:0 XAUTHORITY=/var/run/lightdm/root/:0 import -window root /root/ecran.png
SH
dans test -s /root/ecran.png && ok "écran de connexion LightDM affiché" || { ko "LightDM"; dans tail -5 /root/lightdm.log; }
# Le texte se voit : points clairs au milieu de la barre du haut (vide sans lui).
clairs="$(dans convert /root/ecran.png -crop 900x24+300+0 -colorspace Gray -threshold 60% -format '%[fx:int(w*h*mean)]' info: 2>/dev/null || echo 0)"
[ "${clairs:-0}" -gt 800 ] && ok "message affiché dans la barre de LightDM ($clairs points clairs)" || ko "message absent de la barre de LightDM ($clairs points clairs)"
rouge="$(dans convert /root/ecran.png -fill black +opaque '#970B13' -fill white -opaque '#970B13' -format '%[fx:int(w*h*mean)]' info: 2>/dev/null || echo 0)"
[ "${rouge:-0}" -gt 100000 ] && ok "consigne complète affichée en fond de LightDM" || ko "image de la consigne absente ($rouge)"
[ -z "${SORTIE_CAPTURE:-}" ] || docker cp poste-inacheve:/root/ecran.png "$SORTIE_CAPTURE" >/dev/null

echo "3. Démarrages suivants"
lancer /bin/true 60s
aucun && ok "premier démarrage réussi : message retiré partout" || ko "message resté"
[ "$(gdm banner-message-text)" = "'Poste Full Clear. Connectez-vous avec votre adresse mail prenom.nom@fullclear.be.'" ] && ok "bannière habituelle de GDM revenue" || ko "bannière ($(gdm banner-message-text))"
dans bash -c 'mkdir -p /var/lib/fullclear/paquets; echo x > /var/lib/fullclear/paquets/Packages'
lancer /bin/true 60s
message "logiciels de la clé non installés" && ok "logiciels de la clé non installés, sans dépassement : message aussi" || ko "logiciels non installés"
dans bash -c 'touch /var/lib/fullclear/finalisation/installation.ok'
lancer /bin/true 60s
aucun && ok "logiciels installés : aucun message" || ko "message resté après installation.ok"
# Coupure juste après la liaison à l'annuaire : premier-demarrage.sh a déjà retiré son drapeau, tout est installé.
dans sh -c 'printf "#!/bin/sh\nrm -f /etc/fullclear/premier-demarrage\nexec sleep infinity\n" > /root/finie.sh; chmod 755 /root/finie.sh'
lancer /root/finie.sh 5s
dans test ! -e /etc/fullclear/premier-demarrage && dans journalctl -u fullclear-premier-demarrage --no-pager | tail -5 | grep -q "timeout" && aucun \
  && ok "coupé après la fin de l'installation (drapeau retiré) : aucun message" || ko "message à tort après la fin de l'installation"

echo
if [ "$echecs" -eq 0 ]; then echo "Essai installation inachevée : tous les contrôles sont passés."; else echo "Essai installation inachevée : $echecs contrôle(s) en échec."; fi
exit "$echecs"
