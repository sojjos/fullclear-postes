#!/usr/bin/env bash
# Vérifie, à l'intérieur du conteneur d'essai, ce que le rôle « base » a posé.
# Lancé par lancer-essais.sh. Sort en erreur au premier contrôle raté.
set -uo pipefail
# BUREAU=gnome (défaut) ou xfce : contrôles du bureau correspondants.
BUREAU="${BUREAU:-gnome}"
echecs=0
ok()   { echo "  OK    $1"; }
ko()   { echo "  ÉCHEC $1"; echecs=$((echecs + 1)); }
test_() { local nom="$1"; shift; if "$@" >/dev/null 2>&1; then ok "$nom"; else ko "$nom"; fi; }

id testeur >/dev/null 2>&1 || useradd -m -s /bin/bash testeur
if [ "${SANS_SSSD:-0}" = 1 ]; then echo "SSSD : sauté (mode sans serveur)"; else
echo "SSSD"
test_ "sssctl config-check sans remarque" sh -c 'sssctl config-check | grep -q "Issues identified by validators: 0"'
# Droits attendus selon l'utilisateur RÉEL de sssd : root:sssd 0640 s'il tourne sous « sssd » (26.04),
# root:root 0600 s'il tourne en root (24.04, sinon le fichier de conf.d est ignoré).
utilisateur_sssd() { u="$(ps -o user= -C sssd | head -1 | tr -d ' ')"; [ -n "$u" ] || u="$(systemctl show -p User --value sssd)"; echo "${u:-root}"; }
droits_sssd() {
  if [ "$(utilisateur_sssd)" = sssd ]; then [ "$(stat -c %U:%G:%a "$1")" = root:sssd:640 ]; else [ "$(stat -c %U:%G:%a "$1")" = root:root:600 ]; fi
}
test_ "sssd.conf root:sssd 0640 si sssd tourne sous sssd, sinon root:root 0600 (sssd : $(utilisateur_sssd))" droits_sssd /etc/sssd/sssd.conf
test_ "mot de passe de liaison protégé de la même façon" droits_sssd /etc/sssd/conf.d/90-liaison.conf
test_ "mot de passe de liaison illisible par un employé" sh -c '! runuser -u testeur -- cat /etc/sssd/conf.d/90-liaison.conf'
test_ "aucun fichier de conf.d ignoré par SSSD (sssctl config-check)" sh -c 'r="$(sssctl config-check 2>&1)"; ! echo "$r" | grep -q "did not pass access check" && echo "$r" | grep -Eq "^Used configuration snippet files: [1-9]" && echo "$r" | grep -q "/etc/sssd/conf.d/90-liaison.conf"'
test_ "pas de secret dans sssd.conf" sh -c '! grep -q ldap_default_authtok /etc/sssd/sssd.conf'
test_ "hors ligne 7 jours" grep -Eq '^offline_credentials_expiration = 7$' /etc/sssd/sssd.conf
test_ "cache des identifiants" grep -Eq '^cache_credentials = true$' /etc/sssd/sssd.conf
test_ "LDAPS avec certificat exigé" sh -c 'grep -q "^ldap_uri = ldaps://" /etc/sssd/sssd.conf && grep -q "^ldap_tls_reqcert = demand" /etc/sssd/sssd.conf'
test_ "nsswitch utilise sss" sh -c 'grep -Eq "^passwd:.*sss" /etc/nsswitch.conf && grep -Eq "^group:.*sss" /etc/nsswitch.conf'
test_ "PAM : pam_sss pour l'authentification" grep -q pam_sss.so /etc/pam.d/common-auth
test_ "PAM : mkhomedir à l'ouverture de session" grep -q pam_mkhomedir.so /etc/pam.d/common-session
test_ "service sssd actif" systemctl is-active sssd
fi

echo "Bureau ($BUREAU)"
id testeur >/dev/null 2>&1 || useradd -m -s /bin/bash testeur
en_testeur() { runuser -u testeur -- env HOME=/home/testeur "$@"; }
test_ "raccourci Odoo valide" desktop-file-validate /usr/share/applications/fullclear-odoo.desktop
test_ "raccourci Google Drive valide" desktop-file-validate /usr/share/applications/fullclear-google-drive.desktop
test_ "raccourci Assistant IA valide (chat.fullclear.be)" sh -c 'desktop-file-validate /usr/share/applications/fullclear-assistant-ia.desktop && grep -q "^Exec=xdg-open https://chat.fullclear.be$" /usr/share/applications/fullclear-assistant-ia.desktop'
if [ "$BUREAU" = gnome ]; then
  test_ "base dconf locale compilée" test -f /etc/dconf/db/local
  test_ "base dconf de l'écran de connexion compilée" test -f /etc/dconf/db/gdm
  id testeur >/dev/null 2>&1 || useradd -m -s /bin/bash testeur
  en_testeur() { runuser -u testeur -- env HOME=/home/testeur "$@"; }
  test_ "fond d'écran imposé" sh -c "[ \"\$(runuser -u testeur -- gsettings get org.gnome.desktop.background picture-uri)\" = \"'file:///usr/share/fullclear/images/fond-ecran.png'\" ]"
  test_ "fond d'écran verrouillé" sh -c '[ "$(runuser -u testeur -- gsettings writable org.gnome.desktop.background picture-uri)" = false ]'
  test_ "Alt+F2 désactivé et verrouillé" sh -c '[ "$(runuser -u testeur -- gsettings get org.gnome.desktop.lockdown disable-command-line)" = true ] && [ "$(runuser -u testeur -- gsettings writable org.gnome.desktop.lockdown disable-command-line)" = false ]'
  test_ "verrouillage d'écran imposé" sh -c '[ "$(runuser -u testeur -- gsettings writable org.gnome.desktop.screensaver lock-enabled)" = false ]'
  test_ "délai d'inactivité 600 s" sh -c '[ "$(runuser -u testeur -- gsettings get org.gnome.desktop.session idle-delay)" = "uint32 600" ]'
  test_ "raccourci Ctrl+Alt+T vidé (lu dans dconf)" sh -c "[ \"\$(DCONF_PROFILE=/etc/dconf/profile/user runuser -u testeur -- dconf read /org/gnome/settings-daemon/plugins/media-keys/terminal)\" = \"['']\" ]"
  test_ "favoris : Odoo, Google Drive et Assistant IA (lu dans dconf)" sh -c 'DCONF_PROFILE=/etc/dconf/profile/user runuser -u testeur -- dconf read /org/gnome/shell/favorite-apps | grep -q "fullclear-odoo.desktop.*fullclear-google-drive.desktop.*fullclear-assistant-ia.desktop"'
  test_ "verrous enregistrés (shell, media-keys)" sh -c 'dconf list-locks /org/gnome/ 2>/dev/null | grep -q favorite-apps || grep -q favorite-apps /etc/dconf/db/local.d/locks/00-fullclear'
  test_ "logo de l'écran de connexion" sh -c "[ \"\$(DCONF_PROFILE=/etc/dconf/profile/gdm dconf read /org/gnome/login-screen/logo)\" = \"'/usr/share/fullclear/images/logo-connexion.png'\" ]"
else
  lightdm_conf="$(lightdm --show-config 2>&1)"
  test_ "LightDM : saisie manuelle de l'identifiant" sh -c "printf '%s' \"\$1\" | grep -q 'greeter-show-manual-login=true'" _ "$lightdm_conf"
  test_ "LightDM : liste des comptes masquée" sh -c "printf '%s' \"\$1\" | grep -q 'greeter-hide-users=true'" _ "$lightdm_conf"
  test_ "LightDM : pas de session invité" sh -c "printf '%s' \"\$1\" | grep -q 'allow-guest=false'" _ "$lightdm_conf"
  test_ "LightDM : réglages lus depuis 50-fullclear.conf" sh -c "printf '%s' \"\$1\" | grep -q '/etc/lightdm/lightdm.conf.d/50-fullclear.conf'" _ "$lightdm_conf"
  test_ "greeter : fond Full Clear" grep -q "background=/usr/share/fullclear/images/fond-ecran.png" /usr/share/lightdm/lightdm-gtk-greeter.conf.d/90-fullclear.conf
  test_ "PAM LightDM : passe par common-session" grep -q "^@include common-session" /etc/pam.d/lightdm
  if [ "${SANS_SSSD:-0}" != 1 ]; then
    test_ "PAM LightDM : mkhomedir actif (dossier créé à la 1re connexion)" grep -q pam_mkhomedir.so /etc/pam.d/common-session
  fi
  xdg="$(sh -c 'DESKTOP_SESSION=xubuntu; unset XDG_CONFIG_DIRS; . /etc/X11/Xsession.d/60x11-common_xdg_path; . /etc/X11/Xsession.d/61fullclear-xdg; echo "$XDG_CONFIG_DIRS"')"
  test_ "XDG_CONFIG_DIRS : Full Clear en tête ($xdg)" sh -c "[ \"\${1%%:*}\" = /etc/xdg/xdg-fullclear ]" _ "$xdg"
  rm -rf /home/testeur/Bureau /home/testeur/Desktop /home/testeur/.config/xfce4 /tmp/fond-apres.txt
  en_testeur env XDG_CONFIG_DIRS="$xdg" dbus-run-session -- sh -c '
    xfconf-query -c xfce4-desktop -p /backdrop/screen0/monitor0/image-path -s /tmp/fond-perso.png
    /usr/local/bin/fullclear-session-xfce
    xfconf-query -c xfce4-desktop -p /backdrop/screen0/monitor0/image-path > /tmp/fond-apres.txt' >/dev/null 2>&1
  test_ "fond remis à chaque session (réglage personnel effacé)" grep -qx /usr/share/fullclear/images/fond-ecran.png /tmp/fond-apres.txt
  sur_bureau() { for d in /home/testeur/Bureau /home/testeur/Desktop; do [ -x "$d/$1" ] && [ "$(stat -c %U "$d/$1")" = testeur ] && return 0; done; return 1; }
  test_ "raccourci Odoo posé sur le bureau de l'employé, exécutable" sur_bureau fullclear-odoo.desktop
  test_ "raccourci Google Drive posé sur le bureau de l'employé, exécutable" sur_bureau fullclear-google-drive.desktop
  test_ "raccourci Assistant IA posé sur le bureau de l'employé, exécutable" sur_bureau fullclear-assistant-ia.desktop
  test_ "lancement automatique réservé à XFCE" grep -qx "OnlyShowIn=XFCE;" /etc/xdg/autostart/fullclear-session-xfce.desktop
  test_ "kiosque : enregistrement de session réservé à sudo" grep -qx "SaveSession=%sudo" /etc/xdg/xfce4/kiosk/kioskrc
  test_ "pas de dconf GNOME posé sous XFCE" test ! -e /etc/dconf/db/local.d/00-fullclear
fi

echo "Terminal"
if [ -e /usr/bin/xfce4-terminal ]; then
  test_ "xfce4-terminal réservé à root:sudo 0750" sh -c '[ "$(stat -c %U:%G:%a /usr/bin/xfce4-terminal)" = root:sudo:750 ]'
  test_ "un employé ne peut pas lancer xfce4-terminal" sh -c '! runuser -u testeur -- /usr/bin/xfce4-terminal --version'
fi
test_ "xterm réservé à root:sudo 0750" sh -c '[ "$(stat -c %U:%G:%a /usr/bin/xterm)" = root:sudo:750 ]'
test_ "un employé ne peut pas lancer xterm" sh -c '! runuser -u testeur -- /usr/bin/xterm -version'
test_ "restriction conservée par dpkg" sh -c 'dpkg-statoverride --list /usr/bin/xterm | grep -Eq "root sudo 0?750"'

echo "Mises à jour"
sortie="$(unattended-upgrade --dry-run --debug 2>&1)"
origines="$(printf '%s\n' "$sortie" | grep -i 'Allowed origins are' || true)"
echo "        $origines"
test_ "origine sécurité autorisée" sh -c "printf '%s' \"$origines\" | grep -q -- '-security'"
test_ "aucune origine hors sécurité (sauf Google Chrome)" sh -c "! printf '%s' \"$origines\" | sed 's/^.*are: //' | tr ',' '\\n' | grep -E '^ ?a=' | grep -v -e security -e 'a=stable' | grep -q ."
test_ "Google Chrome mis à jour automatiquement (o=Google LLC,a=stable)" sh -c "printf '%s' \"$origines\" | grep -q 'o=Google LLC,a=stable'"
test_ "mises à jour quotidiennes" grep -q 'Unattended-Upgrade "1"' /etc/apt/apt.conf.d/20auto-upgrades

echo "Google Chrome"
test_ "paquet google-chrome-stable installé" dpkg -s google-chrome-stable
test_ "Chrome se lance (--version)" sh -c 'google-chrome-stable --version | grep -q "Google Chrome"'
test_ "clé du dépôt : empreinte de Google" sh -c 'gpg --show-keys --with-colons /usr/share/keyrings/google-chrome.gpg 2>/dev/null | grep -q "^fpr:::::::::EB4C1BFD4F042F6DDDCCEC917721F63BD38B4796:"'
test_ "un seul dépôt Google (pas de doublon)" sh -c '[ "$(grep -rl "dl.google.com/linux/chrome" /etc/apt/sources.list /etc/apt/sources.list.d/ 2>/dev/null | wc -l)" = 1 ]'
test_ "apt connaît Chrome depuis le dépôt de Google" sh -c 'apt-cache policy google-chrome-stable | grep -q "dl.google.com/linux/chrome-stable"'

echo "Images Full Clear"
taille_png() { python3 -I -c 'import struct,sys; d=open(sys.argv[1],"rb").read(24); assert d[:8]==b"\x89PNG\r\n\x1a\n"; print("%dx%d" % struct.unpack(">II", d[16:24]))' "$1" 2>/dev/null; }
verif_png() { [ "$(taille_png "$1")" = "$2" ]; }
for f in fond-ecran-16x9:3840x2160 fond-ecran-16x10:2560x1600 fond-ecran-3x2:3000x2000 icone-odoo:256x256 icone-google-drive:256x256 icone-assistant-ia:256x256; do
  test_ "${f%%:*}.png : PNG ${f##*:}" verif_png "/usr/share/fullclear/images/${f%%:*}.png" "${f##*:}"
done
test_ "fond Full Clear installé (fond-ecran.png = version 16:9, 16:10 ou 3:2)" sh -c 'for v in 16x9 16x10 3x2; do cmp -s /usr/share/fullclear/images/fond-ecran.png /usr/share/fullclear/images/fond-ecran-$v.png && exit 0; done; exit 1'
test_ "ancien fond de l'écran verrouillé retiré" test ! -e /usr/share/fullclear/images/fond-verrouillage.png
test_ "logo de connexion présent (PNG)" sh -c 'head -c 4 /usr/share/fullclear/images/logo-connexion.png | grep -q PNG'
for d in /usr/share/applications/fullclear-odoo.desktop /usr/share/applications/fullclear-google-drive.desktop /usr/share/applications/fullclear-assistant-ia.desktop; do
  test_ "icône de $(basename $d .desktop) présente" sh -c "test -s \"\$(sed -n 's/^Icon=//p' $d)\""
done
FOND="'file:///usr/share/fullclear/images/fond-ecran.png'"
if [ "$BUREAU" = gnome ]; then
  test_ "GNOME : fond du bureau = fond Full Clear, verrouillé" sh -c "[ \"\$(runuser -u testeur -- gsettings get org.gnome.desktop.background picture-uri)\" = \"$FOND\" ] && [ \"\$(runuser -u testeur -- gsettings get org.gnome.desktop.background picture-uri-dark)\" = \"$FOND\" ] && [ \"\$(runuser -u testeur -- gsettings writable org.gnome.desktop.background picture-uri-dark)\" = false ]"
  test_ "GNOME : écran verrouillé = fond Full Clear, verrouillé" sh -c "[ \"\$(runuser -u testeur -- gsettings get org.gnome.desktop.screensaver picture-uri)\" = \"$FOND\" ] && [ \"\$(runuser -u testeur -- gsettings writable org.gnome.desktop.screensaver picture-uri)\" = false ]"
  test_ "GNOME : thème sombre par défaut" sh -c '[ "$(runuser -u testeur -- gsettings get org.gnome.desktop.interface color-scheme)" = "'"'prefer-dark'"'" ]'
  test_ "GDM : fond de l'écran de connexion = fond Full Clear, verrouillé" sh -c "[ \"\$(DCONF_PROFILE=/etc/dconf/profile/gdm dconf read /com/ubuntu/login-screen/background-picture-uri)\" = \"$FOND\" ] && grep -qx /com/ubuntu/login-screen/background-picture-uri /etc/dconf/db/gdm.d/locks/00-fullclear-connexion"
  test_ "GNOME : le fond configuré existe" sh -c 'test -s "$(runuser -u testeur -- gsettings get org.gnome.desktop.background picture-uri | tr -d "'"'"'" | sed "s|^file://||")"'
else
  test_ "XFCE : le fond configuré existe" sh -c 'test -s "$(sed -n "s/.*name=\"image-path\" type=\"string\" value=\"\([^\"]*\)\".*/\1/p" /etc/xdg/xdg-fullclear/xfce4/xfconf/xfce-perchannel-xml/xfce4-desktop.xml | head -1)"'
  test_ "XFCE : fond = fond Full Clear" grep -q 'name="image-path" type="string" value="/usr/share/fullclear/images/fond-ecran.png"' /etc/xdg/xdg-fullclear/xfce4/xfconf/xfce-perchannel-xml/xfce4-desktop.xml
  test_ "LightDM : fond du greeter = fond Full Clear, thème sombre" sh -c 'grep -qx "background=/usr/share/fullclear/images/fond-ecran.png" /usr/share/lightdm/lightdm-gtk-greeter.conf.d/90-fullclear.conf && grep -qx "theme-name=Greybird-dark" /usr/share/lightdm/lightdm-gtk-greeter.conf.d/90-fullclear.conf'
  test_ "XFCE : thème sombre posé à la première session" grep -q "Greybird-dark" /usr/local/bin/fullclear-session-xfce
  test_ "LightDM : le fond du greeter existe" sh -c 'test -s "$(sed -n "s/^background=//p" /usr/share/lightdm/lightdm-gtk-greeter.conf.d/90-fullclear.conf)"'
fi

echo "RustDesk"
test_ "paquet rustdesk installé" dpkg -s rustdesk
test_ "service rustdesk activé" systemctl is-enabled rustdesk
if [ -e /etc/fullclear/rustdesk-reglages.sha256 ]; then
  test_ "empreinte des réglages root 0600" sh -c '[ "$(stat -c %U:%a /etc/fullclear/rustdesk-reglages.sha256)" = root:600 ]'
else echo "  INFO  réglages RustDesk non appliqués (serveur RustDesk non fourni)"; fi

echo "Initramfs (chiffrement Clevis et Tang)"
noyau_recent="$(ls /lib/modules 2>/dev/null | sort -V | tail -1)"
if [ ! -f /etc/dracut.conf.d/90-fullclear-clevis.conf ]; then
  echo "  INFO  pas de chiffrement Clevis avec dracut sur ce poste : contrôle de l'initramfs sauté"
elif [ -z "$noyau_recent" ] || [ ! -e "/boot/initrd.img-$noyau_recent" ] || ! command -v lsinitrd >/dev/null; then
  echo "  INFO  pas de noyau ou pas d'initramfs (conteneur d'essai) : contrôle de l'initramfs sauté"
else
  liste_initrd="$(mktemp)"
  lsinitrd "/boot/initrd.img-$noyau_recent" > "$liste_initrd" 2>/dev/null || true
  for m in r8152 ax88179_178a asix cdc_ether cdc_ncm usbnet; do
    test_ "initramfs $noyau_recent : pilote USB-Ethernet $m" grep -qE "/$m\.ko" "$liste_initrd"
  done
  test_ "initramfs $noyau_recent : clevis-decrypt-tang et certificats" sh -c 'grep -q "usr/bin/clevis-decrypt-tang" "$1" && grep -q "etc/ssl/certs/ca-certificates.crt" "$1"' _ "$liste_initrd"
  rm -f "$liste_initrd"
fi

echo "Sudoers"
test_ "règle %admin neutralisée (un groupe « admin » de l'annuaire ne donne pas root)" sh -c '! grep -Eq "^[[:space:]]*%admin[[:space:]]" /etc/sudoers'
test_ "sudoers valide (visudo -c)" visudo -c

echo "Mise à jour automatique signée"
test_ "timer fullclear-ansible-pull activé" systemctl is-enabled fullclear-ansible-pull.timer
test_ "timer fullclear-ansible-pull actif" systemctl is-active fullclear-ansible-pull.timer
test_ "script installé" test -x /usr/local/sbin/fullclear-ansible-pull
test_ "liste des clés autorisées installée, sans clé privée" sh -c 'test -f /etc/fullclear/signataires-autorises && ! grep -q "PRIVATE KEY" /etc/fullclear/signataires-autorises'
test_ "choix de l'installation notés (/etc/fullclear/poste.yml)" test -f /etc/fullclear/poste.yml
if [ -r /var/lib/fullclear/dernier-passage ]; then
  r="$(sed -n 's/^resultat=//p' /var/lib/fullclear/dernier-passage)"
  echo "        dernier passage : $(tr '\n' ' ' < /var/lib/fullclear/dernier-passage)"
  case "$r" in
    ok|saute) ok "dernier passage : $r" ;;
    refus) echo "  INFO  dernier passage refusé (commit non signé ou aucune clé autorisée) : rien n'a été appliqué" ;;
    *) ko "dernier passage : ${r:-illisible}" ;;
  esac
else echo "  INFO  pas encore de passage automatique (5 minutes après le démarrage)"; fi

echo
if [ "$echecs" -eq 0 ]; then echo "Tous les contrôles du poste sont passés."; else echo "$echecs contrôle(s) en échec."; fi
exit "$echecs"
