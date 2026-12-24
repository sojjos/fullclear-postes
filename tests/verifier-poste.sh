#!/usr/bin/env bash
# Vérifie, à l'intérieur du conteneur d'essai, ce que le rôle « base » a posé.
# Lancé par lancer-essais.sh. Sort en erreur au premier contrôle raté.
set -uo pipefail
# Textes des commandes en anglais, comme les contrôles les cherchent : un vrai poste est en français (faux échecs sinon).
export LC_ALL=C
# BUREAU=gnome (défaut) ou xfce : contrôles du bureau correspondants.
BUREAU="${BUREAU:-gnome}"
echecs=0
ok()   { echo "  OK    $1"; }
ko()   { echo "  ÉCHEC $1"; echecs=$((echecs + 1)); }
test_() { local nom="$1"; shift; if "$@" >/dev/null 2>&1; then ok "$nom"; else ko "$nom"; fi; }

# Clé d'un dépôt : empreinte de la clé PRINCIPALE (première ligne « fpr: »), et une seule clé principale.
cle_principale() { local c; c="$(gpg --show-keys --with-colons "$1" 2>/dev/null)"; [ "$(grep -m1 '^fpr:' <<< "$c")" = "fpr:::::::::$2:" ] && [ "$(grep -c '^pub:' <<< "$c")" = 1 ]; }

# Choix du poste, lu comme le fait la mise à jour signée (poste-pull.yml) : options.yml, puis poste.yml, puis la valeur par
# défaut du rôle. poste.yml n'est écrit qu'à l'installation : une ligne absente (choix ajouté depuis) ne veut pas dire « non ».
# Usage : choix <variable> <valeur par défaut, celle de defaults/main.yml (contrôlé par essai-navigateur.sh)>.
choix() {
  local v; v="$(cat /etc/fullclear/options.yml /etc/fullclear/poste.yml 2>/dev/null | sed -n "s/^$1: *\([a-z]*\) *$/\1/p" | head -1)"
  [ -n "$v" ] || [ ! -f /etc/fullclear/poste.yml ] || v="$2"   # pas de poste.yml du tout : signalé plus bas
  [ "$v" = true ]
}

# Compte sans droits pour les contrôles « employé », retiré à la fin s'il a été créé ici (vrai PC compris).
if ! id testeur >/dev/null 2>&1; then
  useradd -m -s /bin/bash testeur
  trap 'pkill -KILL -u testeur 2>/dev/null; userdel -r testeur >/dev/null 2>&1' EXIT
fi
if [ "${SANS_SSSD:-0}" = 1 ]; then echo "SSSD : sauté (mode sans serveur)"
  # Pas de liaison : SSSD volontairement désactivé, jamais en échec au démarrage.
  if [ ! -e /etc/sssd/conf.d/90-liaison.conf ]; then
    test_ "SSSD volontairement désactivé (pas de liaison), jamais en échec" sh -c '! systemctl is-enabled -q sssd 2>/dev/null && ! systemctl is-failed -q sssd 2>/dev/null'
  fi
else
echo "SSSD"
test_ "SSSD démarre seulement après la liaison, relancé après une panne" sh -c 'f=/etc/systemd/system/sssd.service.d/90-fullclear.conf; grep -qx "ConditionPathExists=/etc/sssd/conf.d/90-liaison.conf" "$f" && grep -qx "Restart=on-failure" "$f" && [ "$(systemctl show -p Restart --value sssd)" = on-failure ]'
test_ "SSSD jamais en échec" sh -c '! systemctl is-failed -q sssd'
test_ "sssctl config-check sans remarque" sh -c 'sssctl config-check | grep -q "Issues identified by validators: 0"'
# Droits attendus selon l'utilisateur RÉEL de sssd : root:sssd 0640 s'il tourne sous « sssd » (26.04),
# root:root 0600 s'il tourne en root (24.04, sinon le fichier de conf.d est ignoré).
utilisateur_sssd() { u="$(ps -o user= -C sssd | head -1 | tr -d ' ')"; [ -n "$u" ] || u="$(systemctl show -p User --value sssd)"; echo "${u:-root}"; }
droits_sssd() {
  if [ "$(utilisateur_sssd)" = sssd ]; then [ "$(stat -c %U:%G:%a "$1")" = root:sssd:640 ]; else [ "$(stat -c %U:%G:%a "$1")" = root:root:600 ]; fi
}
test_ "sssd.conf root:sssd 0640 si sssd tourne sous sssd, sinon root:root 0600 (sssd : $(utilisateur_sssd))" droits_sssd /etc/sssd/sssd.conf
test_ "mot de passe de liaison protégé de la même façon" droits_sssd /etc/sssd/conf.d/90-liaison.conf
test_ "sockets d'activation de SSSD masqués (pas de « Failed to listen on sssd-nss.socket »)" sh -c 'for u in sssd-nss.socket sssd-pam.socket; do [ "$(systemctl is-enabled "$u" 2>/dev/null)" = masked ] || exit 1; done'
test_ "SSSD actif" systemctl is-active sssd
test_ "PAM : une panne de SSSD ne bloque pas un compte hors annuaire (une seule ligne, system_err et authinfo_unavail ignorés)" sh -c '[ "$(grep -cE "^account[[:space:]].*pam_sss\.so" /etc/pam.d/common-account)" = 1 ] && l="$(grep -E "^account[[:space:]].*pam_sss\.so" /etc/pam.d/common-account)"; [ -n "$l" ] && printf "%s" "$l" | grep -q "system_err=ignore" && printf "%s" "$l" | grep -q "authinfo_unavail=ignore" && printf "%s" "$l" | grep -q "default=bad"'
test_ "aucun socket SSSD en échec" sh -c '! systemctl --failed --no-legend 2>/dev/null | grep -q "sssd-.*\.socket"'
test_ "mot de passe de liaison illisible par un employé" sh -c '! runuser -u testeur -- cat /etc/sssd/conf.d/90-liaison.conf'
test_ "aucun fichier de conf.d ignoré par SSSD (sssctl config-check)" sh -c 'r="$(sssctl config-check 2>&1)"; ! echo "$r" | grep -q "did not pass access check" && echo "$r" | grep -Eq "^Used configuration snippet files: [1-9]" && echo "$r" | grep -q "/etc/sssd/conf.d/90-liaison.conf"'
test_ "pas de secret dans sssd.conf" sh -c '! grep -q ldap_default_authtok /etc/sssd/sssd.conf'
test_ "hors ligne 30 jours" grep -Eq '^offline_credentials_expiration = 30$' /etc/sssd/sssd.conf
test_ "cache des identifiants" grep -Eq '^cache_credentials = true$' /etc/sssd/sssd.conf
test_ "LDAPS avec certificat exigé" sh -c 'grep -q "^ldap_uri = ldaps://" /etc/sssd/sssd.conf && grep -q "^ldap_tls_reqcert = demand" /etc/sssd/sssd.conf'
test_ "nsswitch utilise sss" sh -c 'grep -Eq "^passwd:.*sss" /etc/nsswitch.conf && grep -Eq "^group:.*sss" /etc/nsswitch.conf'
test_ "PAM : pam_sss pour l'authentification" grep -q pam_sss.so /etc/pam.d/common-auth
test_ "PAM : mkhomedir à l'ouverture de session" grep -q pam_mkhomedir.so /etc/pam.d/common-session
test_ "service sssd actif" systemctl is-active sssd
fi

echo "Écran de connexion et premier démarrage"
# Une panne de SSSD ne bloque jamais l'écran de connexion (compte dynamique gdm-greeter, comptes locaux).
if grep -qE "^account[[:space:]].*pam_sss\.so" /etc/pam.d/common-account 2>/dev/null; then
  test_ "PAM gardé : UNE seule ligne account de pam_sss, avec system_err et authinfo_unavail ignorés" sh -c '[ "$(grep -cE "^account[[:space:]].*pam_sss\.so" /etc/pam.d/common-account)" = 1 ] && l="$(grep -E "^account[[:space:]].*pam_sss\.so" /etc/pam.d/common-account)" && printf "%s" "$l" | grep -q "system_err=ignore" && printf "%s" "$l" | grep -q "authinfo_unavail=ignore" && printf "%s" "$l" | grep -q "default=bad"'
else
  ok "PAM : pas de pam_sss (poste sans annuaire), rien ne dépend de SSSD"
fi
# Sauf la mise à jour signée : un refus (commit non signé, aucune clé) la met volontairement en échec ; son état est
# contrôlé plus bas (dernier passage).
test_ "verrous Full Clear inaccessibles aux employés (/run/fullclear 0700 root, verrous 0600)" sh -c '[ ! -e /run/fullclear ] || { [ "$(stat -c %U:%a /run/fullclear)" = root:700 ] && for f in /run/fullclear/*.lock; do [ -e "$f" ] || continue; [ "$(stat -c %U:%a "$f")" = root:600 ] || exit 1; done; }; ! ls /run/fullclear-*.lock >/dev/null 2>&1'
test_ "aucun service Full Clear en échec (hors refus de la mise à jour signée)" sh -c '! systemctl --failed --no-legend --plain 2>/dev/null | grep "fullclear" | grep -vq "fullclear-ansible-pull"'
test_ "premier démarrage : jamais d'attente sans fin avant l'écran de connexion" sh -c 'f=/etc/systemd/system/fullclear-premier-demarrage.service; [ ! -e "$f" ] || { t="$(systemctl show -p TimeoutStartUSec --value fullclear-premier-demarrage)"; [ -n "$t" ] && [ "$t" != infinity ]; }'
test_ "installation terminée (pas de message « Installation pas terminée »)" sh -c '[ ! -e /var/lib/fullclear/installation-inachevee ] && { [ ! -s /var/lib/fullclear/paquets/Packages ] || [ -e /var/lib/fullclear/finalisation/installation.ok ]; }'
if [ -e /etc/default/grub.d/91-fullclear-sans-ecran-demarrage.cfg ]; then
  echo "  INFO  plymouth a planté un jour : démarrage sans écran graphique ($(sed -n 2p /etc/default/grub.d/91-fullclear-sans-ecran-demarrage.cfg))"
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
  if choix base_artcraft_par_defaut true; then
    test_ "favoris : WordCraft, GridCraft, DeckCraft et PdfCraft à la place de Writer" sh -c 'f="$(DCONF_PROFILE=/etc/dconf/profile/user runuser -u testeur -- dconf read /org/gnome/shell/favorite-apps)"; echo "$f" | grep -q "ai.storyteller.wordcraft.desktop.*gridcraft.*deckcraft.*pdfcraft" && ! echo "$f" | grep -q libreoffice-writer'
  fi
  if choix base_claude_bureau true; then
    test_ "favoris : Claude" sh -c 'DCONF_PROFILE=/etc/dconf/profile/user runuser -u testeur -- dconf read /org/gnome/shell/favorite-apps | grep -q "com.anthropic.Claude.desktop"'
  fi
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
  # Valeur appliquée dans une session, même si l'employé essaie de la changer.
  test_ "XFCE : affichage composé coupé et verrouillé (sinon le bureau peut se voir par-dessus le verrou)" sh -c '[ "$(runuser -u testeur -- env HOME=/home/testeur XDG_CONFIG_DIRS="$1" dbus-run-session -- sh -c "xfconf-query -c xfwm4 -p /general/use_compositing -n -t bool -s true >/dev/null 2>&1; xfconf-query -c xfwm4 -p /general/use_compositing" 2>/dev/null)" = false ]' _ "$xdg"
  test_ "xprop présent (paquet x11-utils)" sh -c 'command -v xprop >/dev/null && dpkg -s x11-utils | grep -q "^Status: install ok installed"'
  test_ "xfwm4 : lancement avant la session installé" sh -c 'for f in /usr/local/bin/fullclear-demarrer-xfwm4 /usr/local/bin/fullclear-sonde-xfwm4 /usr/local/lib/fullclear/xfwm4-seul/xfwm4; do [ -x "$f" ] && [ "$(stat -c %U:%G:%a "$f")" = root:root:755 ] || exit 1; done; grep -q "/usr/local/bin/fullclear-demarrer-xfwm4" /etc/X11/Xsession.d/97fullclear-xfwm4'
  test_ "xfce4-session ne lance pas un second xfwm4 (réglage lu par un compte neuf)" sh -c 'r="$(runuser -u testeur -- env HOME=/home/testeur XDG_CONFIG_DIRS="$1" dbus-run-session -- sh -c "for i in 0 1 2 3; do xfconf-query -c xfce4-session -p /sessions/Failsafe/Client\${i}_Command; done; xfconf-query -c xfce4-session -p /sessions/Failsafe/Count" 2>/dev/null)"; echo "$r" | grep -q xfce4-panel && echo "$r" | grep -q xfdesktop && ! echo "$r" | grep -q xfwm4 && [ "$(echo "$r" | tail -1)" = 4 ]' _ "$(XDG_CONFIG_DIRS=/etc/xdg/xdg-xubuntu:/etc/xdg; . /etc/X11/Xsession.d/61fullclear-xdg; echo "$XDG_CONFIG_DIRS")"
  test_ "gardien de xfwm4 installé et lancé avec la session" sh -c 'test -x /usr/local/bin/fullclear-garde-xfwm4 && grep -q "/usr/local/bin/fullclear-garde-xfwm4 " /usr/local/bin/fullclear-session-xfce'
  test_ "kiosque : enregistrement de session réservé à sudo" grep -qx "SaveSession=%sudo" /etc/xdg/xfce4/kiosk/kioskrc
  test_ "pas de dconf GNOME posé sous XFCE" test ! -e /etc/dconf/db/local.d/00-fullclear
fi

echo "Terminal"
# Chaque terminal présent (même liste que base_terminaux) : réservé au groupe sudo, et la restriction gardée par dpkg.
# Ubuntu Desktop 26.04 n'a que Ptyxis (pas de xterm) ; le conteneur d'essai a xterm.
n_terminaux=0
for t in /usr/bin/xterm /usr/bin/gnome-terminal /usr/bin/gnome-terminal.real /usr/bin/ptyxis /usr/bin/xfce4-terminal; do
  [ -e "$t" ] || continue
  n_terminaux=$((n_terminaux + 1)); n="$(basename "$t")"
  test_ "$n réservé à root:sudo 0750" sh -c '[ "$(stat -c %U:%G:%a "$1")" = root:sudo:750 ]' _ "$t"
  test_ "un employé ne peut pas lancer $n" sh -c '! runuser -u testeur -- "$1" --version' _ "$t"
  test_ "$n : restriction conservée par dpkg" sh -c 'dpkg-statoverride --list "$1" | grep -Eq "root sudo 0?750"' _ "$t"
done
test_ "au moins un terminal trouvé et contrôlé ($n_terminaux)" test "$n_terminaux" -ge 1

echo "Mises à jour"
sortie="$(unattended-upgrade --dry-run --debug 2>&1)"
origines="$(printf '%s\n' "$sortie" | grep -i 'Allowed origins are' || true)"
echo "        $origines"
test_ "origine sécurité autorisée" sh -c "printf '%s' \"$origines\" | grep -q -- '-security'"
test_ "aucune origine hors sécurité (sauf Google Chrome)" sh -c "! printf '%s' \"$origines\" | sed 's/^.*are: //' | tr ',' '\\n' | grep -E '^ ?a=' | grep -v -e security -e 'a=stable' | grep -q ."
test_ "Google Chrome mis à jour automatiquement (o=Google LLC,a=stable)" sh -c "printf '%s' \"$origines\" | grep -q 'o=Google LLC,a=stable'"
test_ "Tailscale (VPN) mis à jour automatiquement s'il est installé (origin=Tailscale, série du poste)" sh -c "printf '%s' \"$origines\" | grep -q 'origin=Tailscale,codename='"
test_ "mises à jour quotidiennes" grep -q 'Unattended-Upgrade "1"' /etc/apt/apt.conf.d/20auto-upgrades

echo "Dépôts tiers"
# Un dépôt qui ne répond pas est mis en pause le temps d'un passage seulement (depots-tiers.yml) : en pause ici, le passage
# est en cours ou a été coupé. La date de dernière lecture est notée par le rôle : au-delà de 7 jours, le logiciel n'a plus de
# mises à jour. Poste installé sans réseau et pas encore finalisé : rien n'a encore pu être lu.
for d in "Chrome google-chrome chrome" "Claude fullclear-claude-desktop claude" "Tailscale tailscale tailscale"; do
  read -r nom f d <<< "$d"; f="/etc/apt/sources.list.d/$f.sources"; d="/var/lib/fullclear/depots-tiers/$d"
  [ -e "$f" ] || continue
  if grep -qx "Enabled: no" "$f"; then ko "source de $nom en pause : passage en cours, ou coupé net (remise au prochain passage)"; continue; fi
  if [ -e "$d" ]; then
    jours=$(( ($(date +%s) - $(stat -c %Y "$d")) / 86400 ))
    if [ "$jours" -le 7 ]; then ok "dépôt de $nom lu il y a $jours jour(s)"; else ko "dépôt de $nom pas lu depuis $jours jours : plus de mises à jour de $nom"; fi
  elif [ -e /etc/fullclear/hors-ligne ] && [ ! -e /var/lib/fullclear/finalisation/termine ] && [ ! -e /var/lib/fullclear/mise-a-jour-tentee ]; then
    echo "  INFO  dépôt de $nom pas encore lu : poste installé sans réseau, pas encore finalisé"
  else ko "dépôt de $nom jamais lu : pas de mises à jour de $nom"; fi
done

echo "Google Chrome"
test_ "paquet google-chrome-stable installé" dpkg -s google-chrome-stable
test_ "Chrome se lance (--version)" sh -c 'google-chrome-stable --version | grep -q "Google Chrome"'
test_ "clé du dépôt : empreinte de Google" cle_principale /usr/share/keyrings/google-chrome.gpg EB4C1BFD4F042F6DDDCCEC917721F63BD38B4796
test_ "un seul dépôt Google (pas de doublon)" sh -c '[ "$(grep -rl "dl.google.com/linux/chrome" /etc/apt/sources.list /etc/apt/sources.list.d/ 2>/dev/null | wc -l)" = 1 ]'
# Poste installé hors ligne et pas encore finalisé : apt n'a encore jamais lu le dépôt de Google (pas de réseau).
if [ -e /etc/fullclear/hors-ligne ] && [ ! -e /var/lib/fullclear/finalisation/termine ] && ! ls /var/lib/apt/lists/*dl.google.com* >/dev/null 2>&1; then
  echo "  INFO  poste hors ligne pas encore finalisé : dépôt de Google lu au premier réseau"
else
test_ "apt connaît Chrome depuis le dépôt de Google" sh -c 'apt-cache policy google-chrome-stable | grep -q "dl.google.com/linux/chrome-stable"'
fi

echo "Images Full Clear"
taille_png() { python3 -I -c 'import struct,sys; d=open(sys.argv[1],"rb").read(24); assert d[:8]==b"\x89PNG\r\n\x1a\n"; print("%dx%d" % struct.unpack(">II", d[16:24]))' "$1" 2>/dev/null; }
verif_png() { [ "$(taille_png "$1")" = "$2" ]; }
for f in fond-ecran-16x9:3840x2160 fond-ecran-16x10:2560x1600 fond-ecran-3x2:3000x2000 icone-odoo:256x256 icone-google-drive:256x256 icone-assistant-ia:256x256; do
  test_ "${f%%:*}.png : PNG ${f##*:}" verif_png "/usr/share/fullclear/images/${f%%:*}.png" "${f##*:}"
done
if [ -s /usr/share/fullclear/images/fond-ecran.empreinte ]; then
  # Fond avec le nom du PC : empreinte au nom actuel, même taille que la version officielle du format noté.
  fond_format="$(cut -d' ' -f3 /usr/share/fullclear/images/fond-ecran.empreinte)"
  test_ "fond Full Clear installé avec le nom du PC ($(cut -d' ' -f2,3 /usr/share/fullclear/images/fond-ecran.empreinte))" \
    sh -c '[ "$(cut -d" " -f2 /usr/share/fullclear/images/fond-ecran.empreinte)" = "$(hostname)" ] && python3 -I -c "
import struct, sys
t = lambda f: struct.unpack(\">II\", open(f, \"rb\").read(24)[16:24])
sys.exit(t(sys.argv[1]) != t(sys.argv[2]))" /usr/share/fullclear/images/fond-ecran.png /usr/share/fullclear/images/fond-ecran-$1.png' _ "$fond_format"
else
  test_ "fond Full Clear installé (fond-ecran.png = version 16:9, 16:10 ou 3:2)" sh -c 'for v in 16x9 16x10 3x2; do cmp -s /usr/share/fullclear/images/fond-ecran.png /usr/share/fullclear/images/fond-ecran-$v.png && exit 0; done; exit 1'
fi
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
  test_ "LightDM : fond du greeter = fond Full Clear, thème sombre" sh -c 'grep -qx "background=/usr/share/fullclear/images/fond-ecran.png" /usr/share/lightdm/lightdm-gtk-greeter.conf.d/90-fullclear.conf && grep -qx "theme-name=Yaru-blue-dark" /usr/share/lightdm/lightdm-gtk-greeter.conf.d/90-fullclear.conf'
  # XFCE 4.20 affiche l'image par défaut de Xubuntu sur tout écran sans réglage à son nom : c'est elle qui compte.
  test_ "XFCE : image par défaut de Xubuntu remplacée par le fond Full Clear" sh -c '[ "$(readlink -f /usr/share/xfce4/backdrops/xubuntu-wallpaper.png)" = /usr/share/fullclear/images/fond-ecran.png ] && dpkg-divert --list /usr/share/xfce4/backdrops/xubuntu-wallpaper.png | grep -q .'
  # L'employé essaie de couper chaque réglage du verrouillage ; la valeur imposée doit rester.
  en_testeur env XDG_CONFIG_DIRS="$xdg" dbus-run-session -- sh -c '
    v() { xfconf-query -c "$1" -p "$2" -n -t "$3" -s "$4" 2>/dev/null; echo "$2 $(xfconf-query -c "$1" -p "$2")"; }
    for p in /lock/enabled /lock/sleep-activation /lock/saver-activation/enabled /saver/enabled /saver/idle-activation/enabled; do v xfce4-screensaver $p bool false; done
    v xfce4-screensaver /saver/idle-activation/delay int 120; v xfce4-screensaver /lock/saver-activation/delay int 60
    v xfce4-power-manager /xfce4-power-manager/lock-screen-suspend-hibernate bool false
    v xfce4-power-manager /xfce4-power-manager/presentation-mode bool true
    v xfce4-power-manager /xfce4-power-manager/lid-action-on-battery uint 4; v xfce4-power-manager /xfce4-power-manager/lid-action-on-ac uint 4' > /tmp/verrou.txt 2>/dev/null
  test_ "XFCE : verrouillage de l'écran imposé (10 min, veille), l'employé ne peut pas le couper" sh -c '[ "$(grep -c " true$" /tmp/verrou.txt)" = 6 ] && grep -qx "/saver/idle-activation/delay 10" /tmp/verrou.txt && grep -qx "/lock/saver-activation/delay 0" /tmp/verrou.txt'
  test_ "XFCE : verrou de l'écran (xsecurelock, xss-lock) installé, fichiers à root, 10 minutes" sh -c 'command -v xsecurelock xss-lock && [ "$(stat -c %U:%G:%a /usr/local/bin/fullclear-verrou)" = root:root:755 ] && grep -qx "DELAI=600" /usr/local/bin/fullclear-verrou && grep -q "/usr/local/bin/fullclear-verrou surveiller " /etc/X11/Xsession.d/98fullclear-verrou'
  test_ "XFCE : programme qui retient la veille jusqu'à l'écran couvert, à root, et le verrou ne lui fait pas concurrence" sh -c '[ "$(stat -c %U:%G:%a /usr/local/bin/fullclear-veille /usr/local/lib/fullclear/ecran-couvert | sort -u)" = root:root:755 ] && /usr/bin/python3 -I -c "from gi.repository import Gio, GLib" && grep -q "xss-lock --ignore-sleep" /usr/local/bin/fullclear-verrou && ! grep -qE "transfer-sleep-lock|mode=delay" /usr/local/bin/fullclear-verrou'
  test_ "XFCE : un écran branché n'est jamais activé tout seul, réglage verrouillé" sh -c 'f=/etc/xdg/xdg-fullclear/xfce4/xfconf/xfce-perchannel-xml/displays.xml; for p in Notify AutoEnableProfiles; do grep -q "name=\"$p\" type=\"int\" value=\"0\" locked=\"\*\"" $f || exit 1; done'
  # Valeur retenue par systemd, tous fichiers lus dans l'ordre (un autre paquet en fixe une aussi), puis celle en service.
  test_ "XFCE : la mise en veille attend le verrou, 120 secondes au plus" sh -c '[ "$(systemd-analyze cat-config systemd/logind.conf | sed -n "s/^InhibitDelayMaxSec=//p" | tail -1)" = 120 ]'
  veille="$(busctl get-property org.freedesktop.login1 /org/freedesktop/login1 org.freedesktop.login1.Manager InhibitDelayMaxUSec 2>/dev/null | cut -d" " -f2)"
  [ -z "$veille" ] || [ "$veille" = 120000000 ] || echo "  INFO  délai de veille en service : $((veille / 1000000)) s ; redémarrer le PC pour appliquer les 120 s"
  test_ "XFCE : menu, raccourci, capot et veille passent par ce verrou, l'employé ne peut pas le changer" sh -c '[ "$(runuser -u testeur -- env HOME=/home/testeur XDG_CONFIG_DIRS="$1" dbus-run-session -- sh -c "xfconf-query -c xfce4-session -p /general/LockCommand -n -t string -s /bin/true >/dev/null 2>&1; xfconf-query -c xfce4-session -p /general/LockCommand" 2>/dev/null)" = "/usr/local/bin/fullclear-verrou verrouiller" ]' _ "$xdg"
  test_ "XFCE : un seul verrou (xfce4-screensaver ne démarre plus avec la session)" grep -qx "Hidden=true" /etc/xdg/xdg-fullclear/autostart/xfce4-screensaver.desktop
  test_ "XFCE : verrou sans longueur du mot de passe, sans identifiant de l'employé, sans changement d'utilisateur" sh -c 'grep -q "XSECURELOCK_SHOW_USERNAME=0" /usr/local/bin/fullclear-verrou && grep -q "XSECURELOCK_PASSWORD_PROMPT=cursor" /usr/local/bin/fullclear-verrou && ! grep -q "SWITCH_USER_COMMAND" /usr/local/bin/fullclear-verrou'
  test_ "XFCE : pas de mode présentation, capot fermé = veille (batterie) ou écran verrouillé (secteur), imposés" sh -c 'p=/xfce4-power-manager; grep -qx "$p/presentation-mode false" /tmp/verrou.txt && grep -qx "$p/lid-action-on-battery 1" /tmp/verrou.txt && grep -qx "$p/lid-action-on-ac 3" /tmp/verrou.txt'
  test_ "XFCE : thème, icônes et police d'Ubuntu, installés" sh -c 'f=/etc/xdg/xdg-fullclear/xfce4/xfconf/xfce-perchannel-xml/xsettings.xml; grep -q "ThemeName.*Yaru-blue-dark" $f && grep -q "IconThemeName.*Yaru-blue-dark" $f && test -d /usr/share/themes/Yaru-blue-dark/gtk-3.0 && test -d /usr/share/icons/Yaru-blue-dark && test -d /usr/share/themes/Yaru-dark/xfwm4 && test -n "$(find /usr/share/fonts -name "Ubuntu*.ttf" -print -quit)"'
  test_ "XFCE : barre du haut et dock à gauche par défaut, module du dock installé" sh -c 'f=/etc/xdg/xdg-fullclear/xfce4/panel/default.xml; python3 -I -c "import sys, xml.etree.ElementTree as e; e.parse(sys.argv[1])" $f && grep -q "\"docklike\"" $f && ls /usr/lib/*/xfce4/panel/plugins/libdocklike.so'
  manquants="$(sed -n 's/^pinned=//p' /etc/xdg/xdg-fullclear/xfce4/panel/docklike.rc | tr ';' '\n' | while read -r f; do [ -z "$f" ] || [ -f "$f" ] || printf '%s ' "$(basename "$f" .desktop)"; done)"
  [ -z "$manquants" ] && ok "XFCE : tous les favoris du dock sont installés" || echo "  INFO  favoris du dock pas encore installés : $manquants"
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

echo "Bureautique"
if choix base_logiciels_bureautique true; then
  for p in libreoffice-writer libreoffice-calc libreoffice-impress libreoffice-l10n-fr hunspell-fr fonts-crosextra-carlito language-pack-fr; do
    test_ "$p installé" sh -c "dpkg-query -W -f='\${Status}' $p | grep -q 'install ok installed'"
  done
  test_ "LibreOffice : tous les paquets à la même version" sh -c '[ "$(dpkg-query -W -f="\${db:Status-Status} \${source:Package} \${source:Version}\n" | grep "^installed libreoffice " | sort -u | wc -l)" = 1 ]'
  if choix base_libreoffice_formats_office true; then
    test_ "LibreOffice : docx, xlsx et pptx par défaut, sans question, bienvenue ni astuce" python3 -I -c 'import sys, xml.dom.minidom as x; t = x.parse(sys.argv[1]).toxml(); sys.exit(not all(v in t for v in ("MS Word 2007 XML", "Calc MS Excel 2007 XML", "Impress MS PowerPoint 2007 XML", "WarnAlienFormat", "ShowTipOfTheDay", "FirstRun")))' /usr/lib/libreoffice/share/registry/fullclear.xcd
  fi
else echo "  INFO  bureautique non demandée sur ce poste (base_logiciels_bureautique)"; fi

echo "Navigateur, PDF et raccourcis web"
for r in odoo google-drive gmail google-agenda google-meet google-docs google-sheets google-maps assistant-ia; do
  f=/usr/share/applications/fullclear-$r.desktop
  test_ "raccourci $r présent et valide, icône Full Clear installée" sh -c 'desktop-file-validate "$1" && i="$(sed -n "s/^Icon=//p" "$1")" && [ -s "$i" ]' _ "$f"
done
# Défaut lu comme le lit le bureau : XDG_CONFIG_DIRS de la session (XFCE : xdg-fullclear d'abord).
dirs_xdg=/etc/xdg; [ -d /etc/xdg/xdg-fullclear ] && dirs_xdg=/etc/xdg/xdg-fullclear:/etc/xdg
defaut() { runuser -u testeur -- env HOME=/home/testeur XDG_CONFIG_DIRS="$dirs_xdg" XDG_CURRENT_DESKTOP="$([ "$BUREAU" = xfce ] && echo XFCE || echo GNOME)" xdg-mime query default "$1" 2>/dev/null; }
if choix base_navigateur_chrome_seul true && [ -f /usr/share/applications/google-chrome.desktop ]; then
  test_ "Firefox absent (ni deb ni snap)" sh -c '! dpkg-query -W -f="\${Status}" firefox 2>/dev/null | grep -q "install ok installed" && ! { command -v snap >/dev/null && snap list firefox >/dev/null 2>&1; }'
  test_ "Firefox bloqué par apt (priorité -1)" sh -c 'apt-cache policy firefox 2>/dev/null | grep -q "Candidate: (none)" || ! apt-cache show firefox >/dev/null 2>&1'
  for t in x-scheme-handler/http x-scheme-handler/https text/html; do
    test_ "Chrome par défaut pour $t ($(defaut "$t"))" test "$(defaut "$t")" = google-chrome.desktop
  done
  if [ -d /etc/xdg/xdg-fullclear ]; then test_ "XFCE : Chrome dans les applications préférées" grep -qx "WebBrowser=google-chrome" /etc/xdg/xdg-fullclear/xfce4/helpers.rc; fi
else echo "  INFO  Chrome seul non demandé ou Chrome absent (base_navigateur_chrome_seul, base_chrome)"; fi
# Bureautique : l'application ArtCraft qui déclare VRAIMENT le format dans son .desktop (base_artcraft_par_defaut),
# sinon LibreOffice (base_bureautique_par_defaut) ; LibreOffice toujours proposé dans « Ouvrir avec ».
artcraft_pour() {  # premier ArtCraft installé, dans l'ordre du rôle, qui déclare le type $1
  case "$1" in *spreadsheetml.sheet|*sheet.macroEnabled.12|*sheet.binary.macroEnabled.12)
    choix base_artcraft_tableurs false || return 0 ;; esac
  for a in wordcraft gridcraft deckcraft pdfcraft photocraft lightcraft vectorcraft figcraft designcraft cadcraft; do
    f="/usr/share/applications/ai.storyteller.$a.desktop"
    [ -f "$f" ] && grep -m1 '^MimeType=' "$f" | tr ';=' '\n\n' | grep -qxF "$1" && { echo "ai.storyteller.$a.desktop"; return; }
  done
}
artcraft_defaut=0; choix base_artcraft_par_defaut true && artcraft_defaut=1
lo_defaut=0; choix base_bureautique_par_defaut true && lo_defaut=1
for c in "application/vnd.openxmlformats-officedocument.wordprocessingml.document writer" "application/vnd.oasis.opendocument.text writer" \
         "application/vnd.openxmlformats-officedocument.spreadsheetml.sheet calc" "application/vnd.oasis.opendocument.spreadsheet calc" \
         "application/vnd.openxmlformats-officedocument.presentationml.presentation impress" "application/vnd.oasis.opendocument.presentation impress"; do
  read -r type_lo appli_lo <<< "$c"
  attendu=""
  [ "$artcraft_defaut" = 1 ] && attendu="$(artcraft_pour "$type_lo")"
  [ -z "$attendu" ] && [ "$lo_defaut" = 1 ] && [ -f "/usr/share/applications/libreoffice-$appli_lo.desktop" ] && attendu="libreoffice-$appli_lo.desktop"
  if [ -z "$attendu" ]; then echo "  INFO  ${type_lo##*/} : aucun défaut imposé"; continue; fi
  test_ "${type_lo##*/} s'ouvre avec ${attendu%.desktop} ($(defaut "$type_lo"))" test "$(defaut "$type_lo")" = "$attendu"
  if [ -f "/usr/share/applications/libreoffice-$appli_lo.desktop" ]; then
    test_ "LibreOffice ($appli_lo) proposé dans « Ouvrir avec » pour ${type_lo##*/}" grep -qxF "$type_lo=libreoffice-$appli_lo.desktop;" "${dirs_xdg%%:*}/mimeapps.list"
  fi
done
if [ -f /usr/share/applications/ai.storyteller.pdfcraft.desktop ]; then pdf_attendu=ai.storyteller.pdfcraft.desktop
else pdf_attendu="$(for d in org.gnome.Papers.desktop org.gnome.Evince.desktop atril.desktop; do [ -f /usr/share/applications/$d ] && { echo $d; break; }; done)"; fi
if [ -n "$pdf_attendu" ]; then
  test_ "lecteur PDF par défaut : $pdf_attendu ($(defaut application/pdf))" test "$(defaut application/pdf)" = "$pdf_attendu"
else echo "  INFO  aucun lecteur PDF installé"; fi

echo "Claude Desktop"
if choix base_claude_bureau true; then
  test_ "claude-desktop installé" sh -c 'dpkg-query -W -f="\${Status}" claude-desktop | grep -q "install ok installed"'
  test_ "clé du dépôt Claude à l'empreinte épinglée" cle_principale /usr/share/keyrings/fullclear-claude-desktop.gpg 31DDDE24DDFAB679F42D7BD2BAA929FF1A7ECACE
  test_ "dépôt Claude limité au seul paquet claude-desktop (épinglage -1 pour le reste)" sh -c 'grep -A2 "^Package: \*" /etc/apt/preferences.d/fullclear-claude-desktop | grep -q "Pin-Priority: -1"'
  test_ "un seul dépôt Claude déclaré" sh -c '[ "$(grep -rl downloads.claude.ai /etc/apt/sources.list /etc/apt/sources.list.d 2>/dev/null | wc -l)" = 1 ]'
  test_ "ni qemu-system-x86, ni ovmf, ni virtiofsd" sh -c '! dpkg -s qemu-system-x86 >/dev/null 2>&1 && ! dpkg -s ovmf >/dev/null 2>&1 && ! dpkg -s virtiofsd >/dev/null 2>&1'
  test_ "trousseau et bac à sable (gnome-keyring, bubblewrap)" sh -c 'dpkg -s gnome-keyring >/dev/null 2>&1 && dpkg -s bubblewrap >/dev/null 2>&1'
  test_ "réglages d'entreprise de Claude (root 0644, extensions signées, pas de MCP local de développement)" sh -c '[ "$(stat -c %U:%G:%a /etc/claude-desktop/managed-settings.json)" = root:root:644 ] && [ "$(stat -c %U:%a /etc/claude-desktop)" = root:755 ] && python3 -I -c "import json,sys; d=json.load(open(sys.argv[1])); sys.exit(not (d.get(\"isDesktopExtensionSignatureRequired\") is True and d.get(\"isLocalDevMcpEnabled\") is False))" /etc/claude-desktop/managed-settings.json'
  test_ "pas de lancement automatique de Claude" sh -c '! ls /etc/xdg/autostart/ 2>/dev/null | grep -qi claude'
else echo "  INFO  Claude Desktop non demandé sur ce poste (base_claude_bureau)"; fi

echo "Nom du PC"
if [ -s /etc/fullclear/nom-poste ]; then
  test_ "nom du PC = nom fixé ($(cat /etc/fullclear/nom-poste))" sh -c '[ "$(hostname)" = "$(tr -d "[:space:]" < /etc/fullclear/nom-poste)" ] && [ "$(tr -d "[:space:]" < /etc/hostname)" = "$(hostname)" ]'
  test_ "/etc/hosts : 127.0.1.1 au nom du PC" grep -qE "^127\.0\.1\.1[[:space:]]+$(hostname)$" /etc/hosts
else echo "  INFO  pas de nom fixé (base_nom_poste_auto coupé ou nom d'inventaire)"; fi
politique_nom=/usr/share/polkit-1/actions/org.freedesktop.hostname1.policy
if [ -r "$politique_nom" ]; then
  test_ "changer le nom du PC demande un administrateur (polkit : pas de « yes », aucune règle sur le nom permanent)" sh -c 'python3 -I -c "
import sys, xml.etree.ElementTree as ET
a = [x for x in ET.parse(sys.argv[1]).getroot().iter(\"action\") if x.get(\"id\") == \"org.freedesktop.hostname1.set-static-hostname\"][0]
d = a.find(\"defaults\")
sys.exit(any((d.findtext(k) or \"\").strip() == \"yes\" for k in (\"allow_any\", \"allow_inactive\", \"allow_active\")))" "$1" && ! grep -rls "hostname1.set-static-hostname" /etc/polkit-1/rules.d /usr/share/polkit-1/rules.d 2>/dev/null \
  | grep -vxE "/usr/share/polkit-1/rules.d/(gnome-control-center|com\.ubuntu\.desktop)\.rules" | grep -q .' _ "$politique_nom"
  # Règles d'origine d'Ubuntu Desktop relues : gnome-control-center.rules et com.ubuntu.desktop.rules accordent le nom
  # du PC au seul groupe sudo (session locale active). Toute autre règle qui le cite est refusée.
  test_ "règles d'origine sur le nom du PC : groupe sudo seulement" python3 -I -c '
import pathlib, re, sys
for f in ("/usr/share/polkit-1/rules.d/gnome-control-center.rules", "/usr/share/polkit-1/rules.d/com.ubuntu.desktop.rules"):
    p = pathlib.Path(f)
    if not p.exists() or "hostname1" not in p.read_text(errors="replace"):
        continue
    # Chaque règle (bloc polkit.addRule) qui parle du nom du PC ne doit citer que le groupe sudo, jamais un compte.
    for bloc in p.read_text(errors="replace").split("polkit.addRule(")[1:]:
        if "hostname1" not in bloc:
            continue
        groupes = set(re.findall(r"isInGroup\s*\(\s*[\x22\x27]([^\x22\x27]+)[\x22\x27]\s*\)", bloc))
        if groupes != {"sudo"} or "subject.user" in bloc:
            sys.exit("%s : %s" % (f, sorted(groupes)))
'
fi

echo "Écran de démarrage"
if [ "$(readlink -f /usr/share/plymouth/themes/default.plymouth 2>/dev/null)" != /usr/share/plymouth/themes/fullclear/fullclear.plymouth ]; then
  echo "  INFO  écran de démarrage Full Clear non activé (base_plymouth_fullclear) : thème d'Ubuntu"
else
  ok "thème de démarrage par défaut : fullclear"
  test_ "logo du thème présent" test -s /usr/share/plymouth/themes/fullclear/watermark.png
  noyau_recent="$(ls /lib/modules 2>/dev/null | sort -V | tail -1)"
  if [ -n "$noyau_recent" ] && [ -e "/boot/initrd.img-$noyau_recent" ] && command -v lsinitrd >/dev/null; then
    liste_initrd="$(mktemp)"; lsinitrd "/boot/initrd.img-$noyau_recent" > "$liste_initrd" 2>/dev/null || true
    test_ "initramfs $noyau_recent : thème Full Clear et logo" sh -c 'grep -q "usr/share/plymouth/themes/fullclear/fullclear.plymouth" "$1" && grep -q "usr/share/plymouth/themes/fullclear/watermark.png" "$1"' _ "$liste_initrd"
    rm -f "$liste_initrd"
  else echo "  INFO  pas de noyau ou pas d'initramfs : contrôle de l'initramfs sauté"; fi
fi

echo "Dossiers partagés"
if [ -e /etc/xdg/autostart/fullclear-nextcloud.desktop ]; then
  test_ "client Nextcloud installé" command -v nextcloud
  test_ "lanceur et réglages à root, non modifiables par un employé" sh -c 'for f in /usr/local/bin/fullclear-nextcloud /etc/xdg/autostart/fullclear-nextcloud.desktop /etc/Nextcloud/fullclear.conf /etc/Nextcloud/Nextcloud.conf; do [ "$(stat -c %U:%G "$f")" = root:root ] && [ $(( 0$(stat -c %a "$f") & 022 )) -eq 0 ] || exit 1; done'
  test_ "serveur en HTTPS" grep -q "^SERVEUR=\"https://" /etc/Nextcloud/fullclear.conf
  test_ "place gardée libre sur le disque" grep -Eq "^LIBRE_GO=[1-9]" /etc/Nextcloud/fullclear.conf
  test_ "trousseau de session (jeton jamais en clair)" sh -c 'dpkg -s gnome-keyring libpam-gnome-keyring'
else echo "  INFO  dossiers partagés non activés (base_nextcloud et base_vpn_actif)"; fi

zram_max="$(sed -n 's/^host-memory-limit = //p' /etc/systemd/zram-generator.conf 2>/dev/null)"
memoire="$(awk '/^MemTotal:/ { print int($2 / 1024) }' /proc/meminfo)"
if [ -n "$zram_max" ] && [ "$memoire" -le "$zram_max" ]; then
  test_ "petit PC ($memoire Mo) : zram installé" test -x /usr/lib/systemd/system-generators/zram-generator
  if grep -q "^/dev/zram0 " /proc/swaps; then ok "zram en service"; else echo "  INFO  zram pas encore en service (après le prochain démarrage)"; fi
fi

echo "VPN"
vpn_voulu() { choix base_vpn_actif true; }
# Poste installé sans réseau et aucune mise à jour signée encore tentée : normal. Sinon, un Tailscale absent est toujours un
# échec, quel que soit le dernier état (un passage sauté efface « ok »). dernier-commit-applique est déjà rempli à
# l'installation : il ne prouve une mise à jour que s'il a changé depuis ; « mise-a-jour-tentee » est posé par le passage.
jamais_mis_a_jour() {
  local installe applique
  installe="$(head -1 /usr/share/fullclear/poste/COMMIT 2>/dev/null)"; applique="$(head -1 /var/lib/fullclear/dernier-commit-applique 2>/dev/null)"
  [ -n "$installe" ] && [ ! -e /var/lib/fullclear/mise-a-jour-tentee ] && { [ -z "$applique" ] || [ "$applique" = "$installe" ]; } || return 1
  case "$(sed -n 's/^resultat=//p' /var/lib/fullclear/dernier-passage 2>/dev/null)" in ""|saute) ;; *) return 1 ;; esac
}
if vpn_voulu && ! command -v tailscale >/dev/null && jamais_mis_a_jour; then
  echo "  INFO  VPN demandé : installé par la première mise à jour signée (poste installé sans réseau)"
elif vpn_voulu && ! command -v tailscale >/dev/null; then
  ko "VPN absent : Tailscale pas installé (téléchargement impossible au dernier passage ?), repris à la prochaine mise à jour signée"
elif vpn_voulu; then
  test_ "clé du dépôt Tailscale à l'empreinte épinglée" cle_principale /usr/share/keyrings/tailscale-archive-keyring.gpg 2596A99EAAB33821893C0A79458CA832957F5868
  test_ "tailscale installé depuis le dépôt signé (clé épinglée)" sh -c 'command -v tailscale && [ -s /usr/share/keyrings/tailscale-archive-keyring.gpg ] && grep -q "Signed-By: /usr/share/keyrings/tailscale-archive-keyring.gpg" /etc/apt/sources.list.d/tailscale.sources'
  # Avant 1.96, Tailscale perd les adresses directes d'un serveur réinscrit (constaté sur notre serveur de fichiers).
  v="$(tailscale version 2>/dev/null | head -1)"
  if [ "$(printf '%s\n1.96\n' "${v:-0}" | sort -V | head -1)" = 1.96 ]; then ok "tailscale $v (1.96 ou plus récent)"
  else ko "tailscale ${v:-illisible} trop ancien (avant 1.96) : sudo apt-get update && sudo apt-get install --only-upgrade tailscale"; fi
  test_ "tailscaled activé et relancé toujours (Restart=always)" sh -c 'systemctl is-enabled tailscaled && [ "$(systemctl show -p Restart --value tailscaled)" = always ]'
  for f in /usr/local/sbin/fullclear-vpn /etc/systemd/system/fullclear-vpn-inscription.service /etc/systemd/system/fullclear-vpn-controle.service /etc/systemd/system/fullclear-vpn-controle.timer /etc/fullclear/vpn.conf; do
    test_ "$f à root, non modifiable par un employé" sh -c '[ "$(stat -c %U:%G "$1")" = root:root ] && [ $(( 0$(stat -c %a "$1") & 022 )) -eq 0 ]' _ "$f"
  done
  test_ "inscription unique au démarrage (activée, condition vpn-inscrit)" sh -c 'systemctl is-enabled fullclear-vpn-inscription.service && grep -q "^ConditionPathExists=!/var/lib/fullclear/vpn-inscrit$" /etc/systemd/system/fullclear-vpn-inscription.service'
  test_ "fenêtre VPN : raccourci réservé au groupe sudo" sh -c '[ "$(stat -c "%U %G %a" /usr/share/applications/fullclear-vpn.desktop)" = "root sudo 640" ]'
  test_ "fenêtre VPN : trois actions polkit exactes, mot de passe administrateur (auth_admin), rien d'autre" python3 -I -c '
import sys, xml.etree.ElementTree as e
r = e.parse("/usr/share/polkit-1/actions/be.fullclear.vpn.policy").getroot(); vu = set()
for a in r.iter("action"):
    d = a.find("defaults"); n = {x.get("key"): x.text for x in a.iter("annotate")}
    ok = [d.findtext(k) for k in ("allow_any", "allow_inactive", "allow_active")] == ["no", "no", "auth_admin"]
    ok = ok and n == {"org.freedesktop.policykit.exec.path": "/usr/local/sbin/fullclear-vpn", "org.freedesktop.policykit.exec.argv1": a.get("id").removeprefix("be.fullclear.vpn.")}
    if not ok: sys.exit(1)
    vu.add(a.get("id"))
sys.exit(vu != {"be.fullclear.vpn.couper", "be.fullclear.vpn.remettre", "be.fullclear.vpn.approbation"})'
  test_ "fenêtre VPN : aucune règle polkit ne l'ouvre sans mot de passe" sh -c '! grep -rqs "be.fullclear.vpn" /etc/polkit-1/rules.d /usr/share/polkit-1/rules.d'
  test_ "contrôle du VPN toutes les 10 minutes (timer activé)" systemctl is-enabled fullclear-vpn-controle.timer
  test_ "options de tailscale up : serveur, nom du PC, tag:poste, sans DNS ni routes" sh -c 'f=/usr/local/sbin/fullclear-vpn; for o in "--login-server=" "--hostname=" "--advertise-tags=" "--accept-dns=false" "--accept-routes=false" "--timeout=0"; do grep -q -- "$o" "$f" || exit 1; done'
  test_ "jamais d'operator (un employé ne pilote pas tailscale)" sh -c '! grep -rqs -- "--operator" /usr/local/sbin/fullclear-vpn /etc/systemd/system/fullclear-vpn-*.service /etc/default/tailscaled'
  if [ "$(tailscale status --json 2>/dev/null | python3 -I -c 'import json,sys; print(json.load(sys.stdin).get("BackendState",""))' 2>/dev/null)" = Running ]; then
    test_ "tailscale : aucun operator dans les préférences" sh -c '! tailscale debug prefs | grep -Eq "\"OperatorUser\": *\"[^\"]"'
  fi
  test_ "pas d'icône tailscale au démarrage de session" sh -c '! ls /etc/xdg/autostart/ 2>/dev/null | grep -qi tailscale'
  if [ -d /etc/NetworkManager ]; then
    test_ "NetworkManager ne gère pas tailscale0" grep -q "unmanaged-devices=interface-name:tailscale0" /etc/NetworkManager/conf.d/90-fullclear-tailscale.conf
  fi
else echo "  INFO  VPN non demandé sur ce poste (base_vpn_actif)"; fi

echo "Polkit (tous les postes)"
# Règles d'origine relues : NetworkManager.rules (groupes sudo et netdev seulement), 20-gnome-initial-setup.rules
# (compte gnome-initial-setup seulement), 20-gdm.rules (groupe gdm : Wi-Fi système depuis l'écran de connexion),
# 50-fullclear-wifi-connexion.rules (poste hors ligne : écrans de connexion et groupe sudo, Wi-Fi seulement).
# Toute autre règle qui cite ces actions est refusée, et seuls des
# administrateurs (groupe sudo) peuvent être dans netdev ou empower.
test_ "aucune règle polkit n'ouvre la gestion des services ni NetworkManager aux employés" sh -c '
  grep -rlsE "systemd1\.manage-units|org\.freedesktop\.(NetworkManager|systemd1)" /etc/polkit-1/rules.d /usr/share/polkit-1/rules.d /etc/polkit-1/localauthority /var/lib/polkit-1/localauthority 2>/dev/null \
    | grep -vxE "/usr/share/polkit-1/rules.d/(org\.freedesktop\.NetworkManager|20-gnome-initial-setup|20-gdm)\.rules|/etc/polkit-1/rules.d/50-fullclear-wifi-connexion\.rules" | grep -q . && exit 1
  for g in netdev empower; do for u in $(getent group "$g" | cut -d: -f4 | tr , " "); do id -nG "$u" | tr " " "\n" | grep -qx sudo || exit 1; done; done
  ! grep -Eqs "^[^#].*(netdev|empower)" /etc/security/group.conf'

# Contrôle de COMPORTEMENT, en plus des contrôles de texte ci-dessus : polkit lui-même doit refuser ces actions à un
# compte qui n'est pas administrateur (testeur, hors du groupe sudo ; FC_COMPTE_EMPLOYE pour les essais). Il couvre une règle en « ou », un nom d'action
# rangé dans une variable, une règle générale qui accorde tout. Limite : le processus de testeur n'a pas de session
# locale active (conteneur) ; une valeur par défaut « allow_active=yes » d'une action n'est donc pas vue ici.
if command -v pkcheck >/dev/null && { [ -x /usr/lib/polkit-1/polkitd ] || [ -x /usr/libexec/polkitd ]; }; then
  # Témoin : polkit répond bien (root, processus 1, a le droit) ; sinon un refus ne prouverait rien.
  test_ "polkit répond (témoin : root autorisé)" pkcheck --action-id org.freedesktop.systemd1.manage-units --process 1
  # Processus de l'employé : sleep lancé directement sous son identité (setpriv exécute sans processus intermédiaire,
  # donc $! est bien ce sleep). Compte absent ou processus introuvable : ÉCHEC, jamais un faux vert.
  employe="${FC_COMPTE_EMPLOYE:-testeur}"
  pid_employe=""
  if id "$employe" >/dev/null 2>&1; then
    setpriv --reuid="$employe" --regid="$(id -g "$employe")" --init-groups sleep 120 >/dev/null 2>&1 < /dev/null &
    pid_employe=$!
    sleep 1
  fi
  test_ "processus de l'employé « $employe » prêt pour polkit" sh -c '[ -n "$1" ] && [ "$(ps -o user= -p "$1" 2>/dev/null | tr -d " ")" = "$2" ]' _ "$pid_employe" "$employe"
  for action in org.freedesktop.hostname1.set-static-hostname org.freedesktop.systemd1.manage-units \
                org.freedesktop.NetworkManager.settings.modify.system; do
    if ! pkaction --action-id "$action" >/dev/null 2>&1; then
      echo "  INFO  action $action absente de ce poste (paquet non installé) : rien à refuser"; continue
    fi
    # Refus = code 1 (non autorisé) ou 2 (mot de passe d'administrateur demandé) ; 0 = accordé ; autre = erreur.
    test_ "polkit refuse à un employé : $action" sh -c '[ -n "$2" ] || exit 1; pkcheck --action-id "$1" --process "$2"; r=$?; [ "$r" = 1 ] || [ "$r" = 2 ]' _ "$action" "$pid_employe"
  done
  [ -z "$pid_employe" ] || kill "$pid_employe" 2>/dev/null || true
else echo "  INFO  polkit absent : contrôle de comportement sauté"; fi

echo "Assistant de bienvenue"
test_ "assistant de bienvenue masqué pour toutes les sessions" sh -c '[ "$(readlink /etc/systemd/user/gnome-initial-setup-first-login.service)" = /dev/null ]'
test_ "nouveaux comptes : bienvenue déjà « faite » (/etc/skel)" test -s /etc/skel/.config/gnome-initial-setup-done
test_ "assistant de bienvenue masqué aussi après une mise à jour (upgrade-login)" sh -c '[ "$(readlink /etc/systemd/user/gnome-initial-setup-upgrade-login.service)" = /dev/null ]'
if [ -e /etc/update-manager/release-upgrades ]; then
  test_ "pas de recherche d'une nouvelle version d'Ubuntu (réglage et programme de la session)" sh -c 'grep -qx "Prompt=never" /etc/update-manager/release-upgrades.d/90-fullclear.cfg && f=/usr/lib/ubuntu-release-upgrader/check-new-release-gtk && { [ ! -e "$f" ] || { ! grep -q python3 "$f" && [ "$(stat -c %U:%G:%a "$f")" = root:root:755 ]; }; }'
fi

echo "Heure"
if timedatectl show >/dev/null 2>&1; then
  test_ "fuseau Europe/Brussels" sh -c '[ "$(timedatectl show -p Timezone --value)" = Europe/Brussels ]'
  test_ "horloge matérielle en UTC (pas en heure locale)" sh -c '[ "$(timedatectl show -p LocalRTC --value)" = no ]'
else echo "  INFO  timedatectl indisponible : heure non contrôlée"; fi

echo "Arrêt rapide et console"
test_ "arrêt : 10 s au plus par défaut (systemd l'applique)" sh -c '[ "$(systemctl show -p DefaultTimeoutStopUSec --value)" = 10s ]'
test_ "arrêt : 10 s au plus pour les services des sessions" grep -qx "DefaultTimeoutStopSec=10s" /etc/systemd/user.conf.d/90-fullclear-arret.conf
test_ "arrêt : apt et la mise à jour signée ne sont pas coupés (15 min)" sh -c 'for u in apt-daily-upgrade fullclear-ansible-pull snapd; do grep -qx "TimeoutStopSec=15min" "/etc/systemd/system/$u.service.d/90-fullclear-arret.conf" || exit 1; done'
test_ "console : pas de gras systemd (systemd.log_color=0 pour le noyau)" grep -q "systemd.log_color=0" /etc/default/grub.d/90-fullclear-console.cfg
if [ -r /boot/grub/grub.cfg ]; then
  test_ "console : systemd.log_color=0 dans grub.cfg" grep -q "systemd.log_color=0" /boot/grub/grub.cfg
fi

echo "Sudoers"
if [ -x /usr/sbin/sshd ]; then
  # Réglage vraiment appliqué par sshd (sshd -T, en root), pas seulement ce qui est écrit dans un fichier.
  mkdir -p /run/sshd 2>/dev/null || true
  ssh_effectif="$(/usr/sbin/sshd -T 2>/dev/null || true)"
  test_ "SSH réservé au groupe sudo (sshd -T)" grep -qx "allowgroups sudo" <<< "$ssh_effectif"
  test_ "SSH : anciens fichiers de réglage retirés" sh -c '! ls /etc/ssh/sshd_config.d/90-fullclear.conf /etc/ssh/sshd_config.d/50-fullclear-cle-seulement.conf 2>/dev/null | grep -q .'
  if [ -e /etc/fullclear/hors-ligne ] || grep -qsx "PasswordAuthentication no" /etc/ssh/sshd_config.d/00-fullclear.conf; then
    test_ "SSH : mot de passe refusé (sshd -T)" grep -qx "passwordauthentication no" <<< "$ssh_effectif"
    test_ "SSH : question au clavier refusée (sshd -T)" grep -qx "kbdinteractiveauthentication no" <<< "$ssh_effectif"
  elif grep -qx "passwordauthentication yes" <<< "$ssh_effectif"; then
    echo "  INFO  SSH accepte le mot de passe des administrateurs : poste préparé sans la clé Full Clear (voir README, SSH)"
  fi
fi
test_ "règle %admin neutralisée (un groupe « admin » de l'annuaire ne donne pas root)" sh -c '! grep -Eq "^[[:space:]]*%admin[[:space:]]" /etc/sudoers'
test_ "sudoers valide (visudo -c)" visudo -c

echo "Mise à jour automatique signée"
test_ "timer fullclear-ansible-pull activé" systemctl is-enabled fullclear-ansible-pull.timer
test_ "timer fullclear-ansible-pull actif" systemctl is-active fullclear-ansible-pull.timer
test_ "script installé" test -x /usr/local/sbin/fullclear-ansible-pull
test_ "jamais en même temps qu'une installation (verrou commun), ni avant la fin du premier démarrage" sh -c 'grep -q "/run/fullclear/installation.lock" /usr/local/sbin/fullclear-ansible-pull && grep -q "/etc/fullclear/premier-demarrage" /usr/local/sbin/fullclear-ansible-pull'
test_ "liste des clés autorisées installée, sans clé privée" sh -c 'test -f /etc/fullclear/signataires-autorises && ! grep -q "PRIVATE KEY" /etc/fullclear/signataires-autorises'
test_ "choix de l'installation notés (/etc/fullclear/poste.yml)" test -f /etc/fullclear/poste.yml
if [ -r /var/lib/fullclear/dernier-passage ]; then
  r="$(sed -n 's/^resultat=//p' /var/lib/fullclear/dernier-passage)"
  echo "        dernier passage : $(tr '\n' ' ' < /var/lib/fullclear/dernier-passage)"
  case "$r" in
    ok|saute) ok "dernier passage : $r" ;;
    disque-plein) echo "  INFO  dernier passage sauté : disque presque plein" ;;
    refus) echo "  INFO  dernier passage refusé (commit non signé ou aucune clé autorisée) : rien n'a été appliqué" ;;
    *) ko "dernier passage : ${r:-illisible}" ;;
  esac
else echo "  INFO  pas encore de passage automatique (5 minutes après le démarrage)"; fi

echo
if [ "$echecs" -eq 0 ]; then echo "Tous les contrôles du poste sont passés."; else echo "$echecs contrôle(s) en échec."; fi
exit "$echecs"
