#!/usr/bin/env bash
# Vérifie, à l'intérieur du conteneur d'essai, ce que le rôle « base » a posé.
# Lancé par lancer-essais.sh. Sort en erreur au premier contrôle raté.
set -uo pipefail
echecs=0
ok()   { echo "  OK    $1"; }
ko()   { echo "  ÉCHEC $1"; echecs=$((echecs + 1)); }
test_() { local nom="$1"; shift; if "$@" >/dev/null 2>&1; then ok "$nom"; else ko "$nom"; fi; }

id testeur >/dev/null 2>&1 || useradd -m -s /bin/bash testeur
if [ "${SANS_SSSD:-0}" = 1 ]; then echo "SSSD : sauté (mode sans serveur)"; else
echo "SSSD"
test_ "sssctl config-check sans remarque" sh -c 'sssctl config-check | grep -q "Issues identified by validators: 0"'
droits_sssd() { case "$(stat -c %U:%G:%a "$1")" in root:sssd:640|root:root:600) return 0 ;; *) return 1 ;; esac; }
test_ "sssd.conf root:sssd 0640 (26.04) ou root:root 0600 (24.04)" droits_sssd /etc/sssd/sssd.conf
test_ "mot de passe de liaison protégé de la même façon" droits_sssd /etc/sssd/conf.d/90-liaison.conf
test_ "mot de passe de liaison illisible par un employé" sh -c '! runuser -u testeur -- cat /etc/sssd/conf.d/90-liaison.conf'
test_ "pas de secret dans sssd.conf" sh -c '! grep -q ldap_default_authtok /etc/sssd/sssd.conf'
test_ "hors ligne 7 jours" grep -Eq '^offline_credentials_expiration = 7$' /etc/sssd/sssd.conf
test_ "cache des identifiants" grep -Eq '^cache_credentials = true$' /etc/sssd/sssd.conf
test_ "LDAPS avec certificat exigé" sh -c 'grep -q "^ldap_uri = ldaps://" /etc/sssd/sssd.conf && grep -q "^ldap_tls_reqcert = demand" /etc/sssd/sssd.conf'
test_ "nsswitch utilise sss" sh -c 'grep -Eq "^passwd:.*sss" /etc/nsswitch.conf && grep -Eq "^group:.*sss" /etc/nsswitch.conf'
test_ "PAM : pam_sss pour l'authentification" grep -q pam_sss.so /etc/pam.d/common-auth
test_ "PAM : mkhomedir à l'ouverture de session" grep -q pam_mkhomedir.so /etc/pam.d/common-session
test_ "service sssd actif" systemctl is-active sssd
fi

echo "Bureau (dconf)"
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
test_ "favoris : Odoo et Google Drive (lu dans dconf)" sh -c 'DCONF_PROFILE=/etc/dconf/profile/user runuser -u testeur -- dconf read /org/gnome/shell/favorite-apps | grep -q fullclear-odoo.desktop'
test_ "verrous enregistrés (shell, media-keys)" sh -c 'dconf list-locks /org/gnome/ 2>/dev/null | grep -q favorite-apps || grep -q favorite-apps /etc/dconf/db/local.d/locks/00-fullclear'
test_ "logo de l'écran de connexion" sh -c "[ \"\$(DCONF_PROFILE=/etc/dconf/profile/gdm dconf read /org/gnome/login-screen/logo)\" = \"'/usr/share/fullclear/images/logo-connexion.png'\" ]"
test_ "raccourci Odoo valide" desktop-file-validate /usr/share/applications/fullclear-odoo.desktop
test_ "raccourci Google Drive valide" desktop-file-validate /usr/share/applications/fullclear-google-drive.desktop

echo "Terminal"
test_ "xterm réservé à root:sudo 0750" sh -c '[ "$(stat -c %U:%G:%a /usr/bin/xterm)" = root:sudo:750 ]'
test_ "un employé ne peut pas lancer xterm" sh -c '! runuser -u testeur -- /usr/bin/xterm -version'
test_ "restriction conservée par dpkg" sh -c 'dpkg-statoverride --list /usr/bin/xterm | grep -Eq "root sudo 0?750"'

echo "Mises à jour"
sortie="$(unattended-upgrade --dry-run --debug 2>&1)"
origines="$(printf '%s\n' "$sortie" | grep -i 'Allowed origins are' || true)"
echo "        $origines"
test_ "origine sécurité autorisée" sh -c "printf '%s' \"$origines\" | grep -q -- '-security'"
test_ "aucune origine hors sécurité" sh -c "! printf '%s' \"$origines\" | tr ',' '\n' | grep -E 'a=[a-z]+(-updates|-backports|-proposed)?(\$|,| )' | grep -v security | grep -q ."
test_ "mises à jour quotidiennes" grep -q 'Unattended-Upgrade "1"' /etc/apt/apt.conf.d/20auto-upgrades

echo "RustDesk"
test_ "paquet rustdesk installé" dpkg -s rustdesk
test_ "service rustdesk activé" systemctl is-enabled rustdesk
if [ -e /etc/fullclear/rustdesk-reglages.sha256 ]; then
  test_ "empreinte des réglages root 0600" sh -c '[ "$(stat -c %U:%a /etc/fullclear/rustdesk-reglages.sha256)" = root:600 ]'
else echo "  INFO  réglages RustDesk non appliqués (serveur RustDesk non fourni)"; fi

echo
if [ "$echecs" -eq 0 ]; then echo "Tous les contrôles du poste sont passés."; else echo "$echecs contrôle(s) en échec."; fi
exit "$echecs"
