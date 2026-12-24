#!/usr/bin/env bash
# Essai hors ligne de la saveur Ubuntu Desktop 26.04 (GNOME, GDM), sur le VRAI système de l'ISO officielle :
# la couche minimal.squashfs (source par défaut d'autoinstall, « Ubuntu Desktop (minimized) ») devient une image Docker,
# aux versions de l'ISO (GNOME, GDM, snapd, firefox de transition), sans mise à jour.
#  1. préparation du système installé SANS RÉSEAU (hors-ligne/preparer-cible.sh, pool local seul) ;
#  2. premier démarrage SANS RÉSEAU : rôle base complet depuis le pool, bureau GNOME détecté ;
#  3. habillage Full Clear de GNOME et de GDM lu comme le lisent la session et l'écran de connexion (dconf) ;
#  4. Wi-Fi depuis l'écran de connexion : polkit et NetworkManager réels de l'ISO, comptes gdm et gdm-greeter ;
#  5. verifier-poste (bureau gnome).
# Non essayé ici : l'affichage réel de GDM et de GNOME Shell, le vrai Wi-Fi, l'installateur (subiquity), l'initramfs.
# SAVEUR=xubuntu : même essai sur le système de l'ISO Xubuntu 26.04 (XFCE, LightDM). L'image vient de essai-xubuntu-iso.sh
# (IMAGE_ISO, défaut fullclear/xubuntu-desktop-iso:26.04.1) ; l'affichage réel et les connexions sont essayés là-bas.
# À lancer depuis postes/poste. Variables :
#   ISO_UBUNTU     ISO ubuntu-26.04.x-desktop-amd64.iso déjà vérifiée (SHA256SUMS signé), pour fabriquer l'image ;
#                  sans elle, l'image IMAGE_ISO doit déjà exister
#   IMAGE_ISO      nom de l'image (défaut fullclear/ubuntu-desktop-iso:26.04.1)
#   POOL           pool déjà fabriqué par outils/preparer-paquets.sh (dossier « paquets ») ; sinon il est fabriqué
#   CA_PROXY, CGROUP_HOTE comme les autres essais
set -euo pipefail
racine="$PWD"
echecs=0
ok() { echo "  OK    $1"; }
ko() { echo "  ÉCHEC $1"; echecs=$((echecs + 1)); }
travail="$(mktemp -d)"
trap 'rm -rf "$travail"; [ "${GARDER:-0}" = 1 ] || docker rm -f poste-hlu >/dev/null 2>&1 || true' EXIT
dans() { docker exec -i poste-hlu "$@"; }
SAVEUR="${SAVEUR:-ubuntu}"
case "$SAVEUR" in
  ubuntu) bureau=gnome; ecran=gdm3; session=gnome-shell ;;
  xubuntu) bureau=xfce; ecran=lightdm; session=xfce4-session; ISO_UBUNTU="" ;;
  *) echo "SAVEUR vaut ubuntu ou xubuntu"; exit 2 ;;
esac
IMAGE_ISO="${IMAGE_ISO:-fullclear/$SAVEUR-desktop-iso:26.04.1}"
ADMIN_MDP="Essai-Admin-Hors-Ligne-1"

echo "0. Système de l'ISO ($SAVEUR)"
if [ -n "${ISO_UBUNTU:-}" ]; then
  command -v sqfs2tar >/dev/null || { echo "sqfs2tar manquant (paquet squashfs-tools-ng)"; exit 2; }
  xorriso -osirrox on -indev "$ISO_UBUNTU" -extract /casper/minimal.squashfs "$travail/minimal.squashfs" >/dev/null 2>&1
  sqfs2tar "$travail/minimal.squashfs" 2>/dev/null | docker import -c 'CMD ["/sbin/init"]' -c 'STOPSIGNAL SIGRTMIN+3' - "$IMAGE_ISO" >/dev/null
  rm -f "$travail/minimal.squashfs"
fi
docker image inspect "$IMAGE_ISO" >/dev/null 2>&1 || { echo "image $IMAGE_ISO absente : donner ISO_UBUNTU (xubuntu : lancer d'abord essai-xubuntu-iso.sh)"; exit 2; }
docker run --rm "$IMAGE_ISO" dpkg-query -W -f='${Package} ${Version}\n' "$ecran" "$session" snapd > "$travail/versions.txt"
grep -q "^$ecran " "$travail/versions.txt" && grep -q "^$session " "$travail/versions.txt" \
  && ok "système de l'ISO : $(tr '\n' ',' < "$travail/versions.txt" | sed 's/,$//; s/,/, /g')" || ko "image sans $session ni $ecran"

mkdir -p "$travail/cdrom/fullclear"
if [ -n "${POOL:-}" ]; then
  cp -a "$POOL" "$travail/cdrom/fullclear/paquets"
else
  docker run --rm -v "$racine:/depot:ro" -v "$travail/cdrom/fullclear:/sortie" ${CA_PROXY:+-v "$CA_PROXY:/usr/local/share/ca-certificates/proxy-essai.crt:ro"} \
    "${IMAGE_UBUNTU:-public.ecr.aws/ubuntu/ubuntu:26.04}" bash -c 'apt-get update -qq >/dev/null && apt-get install -y -qq ca-certificates >/dev/null 2>&1; update-ca-certificates >/dev/null 2>&1
      bash /depot/outils/preparer-paquets.sh /sortie/paquets' > "$travail/pool.txt" 2>&1 || { ko "pool"; tail -5 "$travail/pool.txt"; exit 1; }
fi
ok "pool local : $(find "$travail/cdrom/fullclear/paquets" -name '*.deb' | wc -l) paquets"
rsync -a --exclude tests/ --exclude .git "$racine/" "$travail/cdrom/fullclear/poste/"
printf 'TANG_URL="https://tang.invalid"\nTANG_HOTE="tang.invalid"\nTANG_THP="essai"\nHORS_LIGNE="oui"\n' > "$travail/cdrom/fullclear/poste/premier-demarrage/tang.conf"
echo 0123456789abcdef0123456789abcdef01234567 > "$travail/cdrom/fullclear/poste/COMMIT"

echo "1. Système installé, préparé SANS RÉSEAU"
docker rm -f poste-hlu >/dev/null 2>&1 || true
docker run -d --name poste-hlu --network none --hostname fc-poste --privileged --cgroupns=host \
  -v "${CGROUP_HOTE:-/sys/fs/cgroup}:/sys/fs/cgroup:rw" --tmpfs /run --tmpfs /run/lock "$IMAGE_ISO" >/dev/null
sleep 8
dans bash -c 'ip route show default 2>/dev/null | grep -q .' && ko "le conteneur a une route par défaut" || ok "conteneur sans réseau (aucune route)"
docker cp "$travail/cdrom" poste-hlu:/cdrom
# Comme autoinstall.yaml : dossier copié, service du premier démarrage posé, puis preparer-cible.sh.
dans bash -c 'mkdir -p /usr/share/fullclear /etc/fullclear && cp -r /cdrom/fullclear/poste /usr/share/fullclear/poste && chmod 700 /etc/fullclear
  cp /cdrom/fullclear/poste/premier-demarrage/fullclear-premier-demarrage.service /etc/systemd/system/
  touch /etc/fullclear/premier-demarrage; systemctl enable fullclear-premier-demarrage.service >/dev/null 2>&1'
debut=$(date +%s)
if dans env FC_CIBLE=/ FC_EN_CIBLE=env sh /cdrom/fullclear/poste/hors-ligne/preparer-cible.sh > "$travail/cible.txt" 2>&1; then
  ok "preparer-cible.sh sans réseau en $(( $(date +%s) - debut )) s"
else ko "preparer-cible.sh"; tail -15 "$travail/cible.txt"; fi
dans dpkg -s ansible-core >/dev/null 2>&1 && ok "Ansible installé depuis le pool, sur le système de l'ISO" || ko "Ansible absent"

echo "2. Premier démarrage SANS RÉSEAU : rôle complet depuis le pool"
dans bash -c "for g in adm cdrom dip lpadmin plugdev sudo users; do getent group \$g >/dev/null || groupadd -r \$g; done
  useradd -m -s /bin/bash -G adm,cdrom,dip,lpadmin,plugdev,sudo,users install && echo 'install:$ADMIN_MDP' | chpasswd"
# Dossiers partagés et VPN demandés : le client vient du pool ; Tailscale (à télécharger) ne doit pas faire échouer.
dans bash -c 'mkdir -p /etc/fullclear; printf "base_vpn_actif: true\nbase_nextcloud: true\nbase_vpn_serveur: https://vpn.essai.invalid\n" > /etc/fullclear/options.yml'
debut=$(date +%s)
# Horloge du PC corrigée vers l'arrière avant le premier démarrage : listes de paquets datées dans le futur.
dans sh -c 'mkdir -p /var/lib/apt/periodic; touch -d "+3 hours" /var/lib/apt/periodic/update-success-stamp /var/lib/apt/lists'
dans script -qec "bash /usr/share/fullclear/poste/premier-demarrage/premier-demarrage.sh" /dev/null < /dev/null > "$travail/pd.txt" 2>&1 || true
duree=$(( $(date +%s) - debut ))
if grep -q "Logiciels installés." "$travail/pd.txt"; then ok "rôle complet appliqué sans réseau en $duree s"
else ko "rôle hors ligne ($duree s)"; tail -8 "$travail/pd.txt"; dans grep -E "fatal|ARRÊT|FAILED" /var/log/fullclear-installation.log | head -8; fi
# premier-demarrage.sh, puis installer-poste.sh (qui tient le verrou), puis le rôle : personne ne s'attend soi-même.
dans flock -n /run/fullclear/installation.lock true && [ -z "$(dans journalctl -u fullclear-role -o cat --no-pager -q 2>/dev/null)" ] \
  && ok "verrou d'installation pris une seule fois (installateur), libre ensuite" || ko "verrou d'installation"
dans grep -q "Bureau : $bureau (détecté)" /var/log/fullclear-installation.log && ok "bureau $bureau détecté" || ko "bureau $bureau non détecté"
for p in google-chrome-stable libreoffice-writer libreoffice-l10n-fr rustdesk pdfcraft wordcraft imagemagick unattended-upgrades $([ "$bureau" = xfce ] || echo dconf-cli); do
  dans dpkg -s "$p" >/dev/null 2>&1 || ko "$p non installé"
done
ok "Chrome, LibreOffice FR, RustDesk, ArtCraft, réglages : installés sur le système de l'ISO, sans réseau"
nc=(nextcloud-desktop); [ "$bureau" = xfce ] || nc+=(nautilus-nextcloud)
dans dpkg -s "${nc[@]}" >/dev/null 2>&1 && dans test -x /usr/local/bin/fullclear-nextcloud && ! dans sh -c 'command -v tailscale' >/dev/null \
  && ok "dossiers partagés installés sans réseau (${nc[*]}) ; VPN laissé à la première mise à jour" || ko "dossiers partagés hors ligne"
dans dpkg -s firefox >/dev/null 2>&1 && ko "firefox (paquet de transition de l'ISO) encore là" || ok "firefox de l'ISO retiré"
dans apt-get -s -o Debug::NoLocking=1 check > "$travail/check.txt" 2>&1 && ok "apt : aucune dépendance cassée après l'installation hors ligne" || { ko "dépendances cassées"; tail -5 "$travail/check.txt"; }
dans bash -c 'dpkg -l | grep -E "^(iU|iF|rc )" | grep -v "^rc" | head -3' > "$travail/etats.txt" || true
[ -s "$travail/etats.txt" ] && { ko "paquets mal configurés"; cat "$travail/etats.txt"; } || ok "aucun paquet à moitié installé"

if [ "$bureau" = gnome ]; then
echo "3. Habillage Full Clear de GNOME et de GDM (lu par dconf)"
dans test -s /usr/share/fullclear/images/fond-ecran.png && ok "fond Full Clear installé" || ko "fond Full Clear"
dans grep -q "^v2 fc-" /usr/share/fullclear/images/fond-ecran.empreinte 2>/dev/null && ok "nom du PC sur le fond ($(dans cut -d' ' -f2 /usr/share/fullclear/images/fond-ecran.empreinte))" || ko "nom du PC sur le fond"
lire_gdm() { dans runuser -u gdm -- env DCONF_PROFILE=gdm dconf read "$1" 2>/dev/null; }
lire_session() { dans runuser -u install -- env HOME=/home/install DCONF_PROFILE=user dconf read "$1" 2>/dev/null; }
[ "$(lire_gdm /org/gnome/login-screen/logo)" = "'/usr/share/fullclear/images/logo-connexion.png'" ] && ok "GDM : logo Full Clear" || ko "GDM logo ($(lire_gdm /org/gnome/login-screen/logo))"
[ "$(lire_gdm /org/gnome/login-screen/disable-user-list)" = true ] && ok "GDM : pas de liste des comptes" || ko "GDM liste des comptes"
[ "$(lire_gdm /com/ubuntu/login-screen/background-picture-uri)" = "'file:///usr/share/fullclear/images/fond-ecran.png'" ] && ok "GDM : fond Full Clear" || ko "GDM fond ($(lire_gdm /com/ubuntu/login-screen/background-picture-uri))"
dans test -e /usr/share/glib-2.0/schemas/com.ubuntu.login-screen.gschema.xml && ok "réglage du fond GDM connu de l'ISO (com.ubuntu.login-screen)" || ko "schéma com.ubuntu.login-screen absent de l'ISO"
lire_session /org/gnome/desktop/background/picture-uri | grep -q "fullclear/images/fond-ecran.png" && ok "session : fond Full Clear" || ko "session fond ($(lire_session /org/gnome/desktop/background/picture-uri))"
lire_session /org/gnome/shell/favorite-apps | grep -q "^\['google-chrome.desktop'" && ok "session : Chrome en tête des favoris" || ko "favoris ($(lire_session /org/gnome/shell/favorite-apps))"
for f in google-chrome fullclear-odoo fullclear-gmail fullclear-google-agenda; do
  dans test -f "/usr/share/applications/$f.desktop" || ko "favori $f sans raccourci"
done
fi

echo "4. Wi-Fi depuis l'écran de connexion (polkit et NetworkManager de l'ISO)"
dans test -f /usr/share/polkit-1/actions/org.freedesktop.NetworkManager.policy && ok "NetworkManager présent sur l'ISO" || ko "NetworkManager absent"
dans bash -c 'id gdm-greeter-2 >/dev/null 2>&1 || useradd -r -M gdm-greeter-2; id marie >/dev/null 2>&1 || useradd -m marie; systemctl restart polkit 2>/dev/null || true; sleep 2'
comptes=(gdm gdm-greeter-2); [ "$bureau" = gnome ] || comptes=(lightdm)
for u in "${comptes[@]}" install marie; do
  pid="$(dans bash -c "setsid runuser -u $u -- sleep 60 >/dev/null 2>&1 < /dev/null & sleep 1; pgrep -u $u -n sleep")"
  r=non; dans pkcheck --action-id org.freedesktop.NetworkManager.settings.modify.system --process "$pid" >/dev/null 2>&1 && r=oui
  s=non; dans pkcheck --action-id org.freedesktop.NetworkManager.wifi.scan --process "$pid" >/dev/null 2>&1 && s=oui
  r2=non; dans pkcheck --action-id org.freedesktop.NetworkManager.sleep-wake --process "$pid" >/dev/null 2>&1 && r2=oui
  case "$u" in
    marie) [ "$r" = non ] && ok "$u (employé) : pas de connexion Wi-Fi système" || ko "$u autorisé" ;;
    *) [ "$r" = oui ] && [ "$s" = oui ] && [ "$r2" = non ] && ok "$u : recherche et connexion Wi-Fi système autorisées, rien d'autre" || ko "$u : modify.system=$r scan=$s sleep-wake=$r2" ;;
  esac
done
dans systemctl is-enabled NetworkManager >/dev/null 2>&1 && ok "NetworkManager activé au démarrage" || ko "NetworkManager non activé"
dans test -x /etc/NetworkManager/dispatcher.d/90-fullclear-wifi-systeme && ok "Wi-Fi de session rendu système (dispatcher posé)" || ko "dispatcher Wi-Fi absent"

echo "5. verifier-poste (bureau $bureau)"
docker cp tests/verifier-poste.sh poste-hlu:/root/verifier-poste.sh
dans bash -c 'id testeur >/dev/null 2>&1 || useradd -m testeur; BUREAU='"$bureau"' SANS_SSSD=1 bash /root/verifier-poste.sh' > "$travail/verif.txt" 2>&1 || true
if grep -q "ÉCHEC" "$travail/verif.txt"; then ko "verifier-poste"; grep "ÉCHEC" "$travail/verif.txt"
else ok "verifier-poste complet sur le système de l'ISO : $(grep -c '  OK' "$travail/verif.txt") contrôles, aucun échec"; fi

echo
if [ "$echecs" -eq 0 ]; then echo "Essai hors ligne $SAVEUR ($bureau) : tous les contrôles sont passés."; else echo "Essai hors ligne $SAVEUR ($bureau) : $echecs contrôle(s) en échec."; fi
exit "$echecs"
