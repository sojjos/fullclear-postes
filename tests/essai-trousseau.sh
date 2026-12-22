#!/usr/bin/env bash
# Trousseau de la session (jeton Nextcloud, mots de passe de Chrome) avec un compte de l'annuaire (SSSD). À lancer DANS un
# conteneur où SSSD et l'annuaire d'essai (essai-ldap.sh) marchent : essai-installateur.sh le fait. Pile PAM de GDM 50
# (gdm-password), sans les lignes SELinux.
#  1. mot de passe de l'annuaire tapé à l'ouverture : trousseau créé et déverrouillé seul ;
#  2. session suivante, SSSD hors ligne (annuaire coupé) : déverrouillé aussi ;
#  3. mot de passe changé dans l'annuaire : trousseau encore fermé avec l'ancien (voir README).
set -uo pipefail
echecs=0; ok() { echo "  OK    $1"; }; ko() { echo "  ÉCHEC $1"; echecs=$((echecs + 1)); }
A=alice.martin@fullclear.be; BASE=dc=ldap,dc=goauthentik,dc=io
DEBIAN_FRONTEND=noninteractive apt-get install -y -qq gnome-keyring libpam-gnome-keyring libsecret-tools dbus-x11 pamtester >/dev/null 2>&1
cat > /etc/pam.d/essai-gdm <<'P'
auth    requisite       pam_nologin.so
@include common-auth
auth    optional        pam_gnome_keyring.so
@include common-account
@include common-session
session optional        pam_gnome_keyring.so auto_start
@include common-password
P
systemctl start slapd 2>/dev/null; systemctl reset-failed sssd; systemctl restart sssd; sleep 3
maison="$(getent passwd "$A" | cut -d: -f6)"; numero="$(id -u "$A")"
[ -n "$maison" ] || { ko "compte $A inconnu de SSSD"; exit 1; }
mdp_ldap() { printf 'dn: cn=alice,ou=users,%s\nchangetype: modify\nreplace: userPassword\nuserPassword: %s\n' "$BASE" "$(slappasswd -s "$1")" | ldapmodify -x -D "cn=admin,$BASE" -w essai-admin-factice -H ldapi:/// >/dev/null; }
fin() { loginctl terminate-user "$numero" 2>/dev/null; sleep 3; pkill -KILL -u "$numero" 2>/dev/null; sleep 1; }
ouvrir() { printf '%s\n' "$1" | pamtester essai-gdm "$A" authenticate acct_mgmt open_session >/dev/null 2>&1; }
verrouille() {  # « b false » : déverrouillé. Bus de la vraie session systemd de l'employé.
  runuser -u "$A" -- busctl --user --timeout=10 --address="unix:path=/run/user/$numero/bus" get-property org.freedesktop.secrets \
    /org/freedesktop/secrets/collection/login org.freedesktop.Secret.Collection Locked 2>&1
}
mdp_ldap Essai-Alice-1; fin; rm -rf "$maison/.local/share/keyrings"
ouvrir Essai-Alice-1 || ko "ouverture de session"
r="$(verrouille)"; [ "$r" = "b false" ] && ok "compte de l'annuaire : trousseau créé et déverrouillé avec le mot de passe de session" || ko "trousseau à la première session ($r)"
fin; systemctl stop slapd; ouvrir Essai-Alice-1 || ko "ouverture hors ligne"
r="$(verrouille)"; [ "$r" = "b false" ] && ok "session hors ligne (annuaire coupé) : trousseau déverrouillé" || ko "trousseau hors ligne ($r)"
fin; systemctl start slapd; sleep 1; mdp_ldap Essai-Alice-Nouveau-2; systemctl reset-failed sssd; systemctl restart sssd; sleep 3
ouvrir Essai-Alice-Nouveau-2 && ok "mot de passe changé dans l'annuaire : la session s'ouvre avec le nouveau" || ko "ouverture avec le nouveau mot de passe"
r="$(verrouille)"; [ "$r" = "b true" ] && ok "limite confirmée : le trousseau garde l'ancien mot de passe (demandé à chaque session tant qu'il n'est pas changé, voir README)" || ko "trousseau après changement ($r)"
fin; mdp_ldap Essai-Alice-1; systemctl reset-failed sssd; systemctl restart sssd; sleep 2
exit "$echecs"
