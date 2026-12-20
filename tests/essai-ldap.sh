#!/usr/bin/env bash
# Essai de bout en bout de SSSD dans le conteneur d'essai, avec un annuaire OpenLDAP local
# qui imite l'avant-poste LDAP d'authentik (même base DN, classes « user » et « group »,
# attribut memberOf, LDAPS sur 636 avec certificat vérifié).
# Schéma relevé sur un vrai authentik 2026.11 : objectClass user, nom dans cn, uid haché, memberOf direct,
# gidNumber personnel égal à uidNumber (sans groupe correspondant), homeDirectory /home/<cn>, mail, pas de loginShell.
# Connexion par l'adresse mail ; dossier /home/<cn>.
# Ce n'est PAS authentik : le vrai avant-poste reste à essayer avec l'équipe serveur.
# Tous les mots de passe ici sont factices.
set -euo pipefail
export DEBIAN_FRONTEND=noninteractive
BASE=dc=ldap,dc=goauthentik,dc=io
ADMIN_MDP=essai-admin-factice
echecs=0
# Usage : essai-ldap.sh [tout|preparer|controler]
#   preparer  : annuaire d'essai seulement (avant installer-poste.sh, qui détecte alors le serveur)
#   controler : contrôles seulement (SSSD déjà configuré)
mode="${1:-tout}"
# Noms de connexion : adresses mail (le dossier reste /home/<cn>).
A=alice.martin@fullclear.be; C=carole.dupont@fullclear.be; B=bob.durand@fullclear.be
ok() { echo "  OK    $1"; }
ko() { echo "  ÉCHEC $1"; echecs=$((echecs + 1)); }

if [ "$mode" != controler ]; then
echo "Préparation de l'annuaire d'essai"
echo "slapd slapd/domain string ldap.goauthentik.io" | debconf-set-selections
echo "slapd shared/organization string Essai" | debconf-set-selections
echo "slapd slapd/password1 password $ADMIN_MDP" | debconf-set-selections
echo "slapd slapd/password2 password $ADMIN_MDP" | debconf-set-selections
apt-get update -qq && apt-get install -y -qq slapd ldap-utils pamtester ldb-tools openssl >/dev/null

# Certificat : une autorité d'essai, ajoutée au magasin du système (comme une vraie autorité).
mkdir -p /etc/ldap/essai && cd /etc/ldap/essai
openssl req -x509 -newkey rsa:2048 -nodes -days 2 -subj "/CN=Autorite essai" -keyout ca.key -out ca.crt 2>/dev/null
openssl req -newkey rsa:2048 -nodes -subj "/CN=postes.fullclear.be" -keyout srv.key -out srv.csr 2>/dev/null
printf "subjectAltName=DNS:postes.fullclear.be\n" > ext.cnf
openssl x509 -req -in srv.csr -CA ca.crt -CAkey ca.key -CAcreateserial -days 2 -extfile ext.cnf -out srv.crt 2>/dev/null
chown openldap:openldap srv.key && chmod 600 srv.key
cp ca.crt /usr/local/share/ca-certificates/essai-ldap.crt && update-ca-certificates >/dev/null 2>&1
grep -q postes.fullclear.be /etc/hosts || echo "127.0.0.1 postes.fullclear.be" >> /etc/hosts

sed -i 's|^SLAPD_SERVICES=.*|SLAPD_SERVICES="ldapi:/// ldaps:///"|' /etc/default/slapd
systemctl restart slapd
ldapmodify -Q -Y EXTERNAL -H ldapi:/// >/dev/null <<LDIF
dn: cn=config
changetype: modify
replace: olcTLSCACertificateFile
olcTLSCACertificateFile: /etc/ldap/essai/ca.crt
-
replace: olcTLSCertificateFile
olcTLSCertificateFile: /etc/ldap/essai/srv.crt
-
replace: olcTLSCertificateKeyFile
olcTLSCertificateKeyFile: /etc/ldap/essai/srv.key
LDIF
# Classes « user » et « group » et attribut memberOf, comme l'avant-poste authentik.
ldapadd -Q -Y EXTERNAL -H ldapi:/// >/dev/null <<'LDIF'
dn: cn=essai-authentik,cn=schema,cn=config
objectClass: olcSchemaConfig
cn: essai-authentik
olcAttributeTypes: ( 1.3.6.1.4.1.99999.1.1 NAME 'memberOf' EQUALITY distinguishedNameMatch SYNTAX 1.3.6.1.4.1.1466.115.121.1.12 )
olcObjectClasses: ( 1.3.6.1.4.1.99999.2.1 NAME 'user' SUP top STRUCTURAL MUST cn MAY ( uid $ mail $ uidNumber $ gidNumber $ homeDirectory $ loginShell $ userPassword $ memberOf $ displayName ) )
olcObjectClasses: ( 1.3.6.1.4.1.99999.2.2 NAME 'group' SUP top STRUCTURAL MUST cn MAY ( gidNumber $ member $ memberOf ) )
LDIF
mdp() { slappasswd -s "$1"; }
ldapadd -x -D "cn=admin,$BASE" -w "$ADMIN_MDP" -H ldapi:/// >/dev/null <<LDIF
dn: ou=users,$BASE
objectClass: organizationalUnit
ou: users

dn: ou=groups,$BASE
objectClass: organizationalUnit
ou: groups

dn: cn=liaison-postes,ou=users,$BASE
objectClass: user
cn: liaison-postes
userPassword: $(mdp essai-liaison-factice)

dn: cn=alice,ou=users,$BASE
objectClass: user
cn: alice
mail: alice.martin@fullclear.be
# Comme authentik : uid est un identifiant haché, le nom de connexion est dans cn.
uid: 8b1a9953c4611296a827abf8c47804d7a3f0c2e1b5d6e7f8a9b0c1d2e3f4a5b6
uidNumber: 2001
gidNumber: 2001
homeDirectory: /home/alice
userPassword: $(mdp Essai-Alice-1)
memberOf: cn=employes,ou=groups,$BASE

dn: cn=carole,ou=users,$BASE
objectClass: user
cn: carole
mail: carole.dupont@fullclear.be
# Comme authentik : uid est un identifiant haché, le nom de connexion est dans cn.
uid: 1f2e3d4c5b6a79880716253443526170e9d8c7b6a5f4e3d2c1b0a99887766554
uidNumber: 2003
gidNumber: 2003
homeDirectory: /home/carole
userPassword: $(mdp Essai-Carole-1)
memberOf: cn=administrateurs,ou=groups,$BASE

dn: cn=bob,ou=users,$BASE
objectClass: user
cn: bob
mail: bob.durand@fullclear.be
# Comme authentik : uid est un identifiant haché, le nom de connexion est dans cn.
uid: a1b2c3d4e5f60718293a4b5c6d7e8f90a1b2c3d4e5f60718293a4b5c6d7e8f9
uidNumber: 2002
gidNumber: 2002
homeDirectory: /home/bob
userPassword: $(mdp Essai-Bob-1)

# Comptes pièges (garde-fous) : mail sans @fullclear.be, cn qui ferait un dossier dangereux ou celui de fcadmin.
dn: cn=fauxadmin,ou=users,$BASE
objectClass: user
cn: fauxadmin
mail: fcadmin
uidNumber: 2011
gidNumber: 2011
homeDirectory: /home/fauxadmin
userPassword: $(mdp Essai-Piege-1)
memberOf: cn=employes,ou=groups,$BASE

dn: cn=fauxsudo,ou=users,$BASE
objectClass: user
cn: fauxsudo
mail: sudo
uidNumber: 2012
gidNumber: 2012
homeDirectory: /home/fauxsudo
userPassword: $(mdp Essai-Piege-1)
memberOf: cn=employes,ou=groups,$BASE

dn: cn=.,ou=users,$BASE
objectClass: user
cn: .
mail: point@fullclear.be
uidNumber: 2013
gidNumber: 2013
homeDirectory: /home/.
userPassword: $(mdp Essai-Piege-1)
memberOf: cn=employes,ou=groups,$BASE

dn: cn=fcadmin,ou=users,$BASE
objectClass: user
cn: fcadmin
mail: admin.piege@fullclear.be
uidNumber: 2014
gidNumber: 2014
homeDirectory: /home/fcadmin
userPassword: $(mdp Essai-Piege-1)
memberOf: cn=employes,ou=groups,$BASE

dn: cn=..,ou=users,$BASE
objectClass: user
cn: ..
mail: deuxpoints@fullclear.be
uidNumber: 2015
gidNumber: 2015
homeDirectory: /home/..
userPassword: $(mdp Essai-Piege-1)
memberOf: cn=employes,ou=groups,$BASE

dn: cn=lost\+found,ou=users,$BASE
objectClass: user
cn: lost+found
mail: lostfound@fullclear.be
uidNumber: 2016
gidNumber: 2016
homeDirectory: /home/lost+found
userPassword: $(mdp Essai-Piege-1)
memberOf: cn=employes,ou=groups,$BASE

# Compte « svcdir » : piège seulement si un compte système local a /home/svcdir pour dossier (essai-installateur).
dn: cn=svcdir,ou=users,$BASE
objectClass: user
cn: svcdir
mail: svcdir@fullclear.be
uidNumber: 2017
gidNumber: 2017
homeDirectory: /home/svcdir
userPassword: $(mdp Essai-Piege-1)
memberOf: cn=employes,ou=groups,$BASE

# Groupes pièges « admin » et « adm » (Ubuntu donne sudo au groupe admin), dont alice est membre.
dn: cn=admin,ou=groups,$BASE
objectClass: group
cn: admin
gidNumber: 3998
member: cn=alice,ou=users,$BASE

dn: cn=adm,ou=groups,$BASE
objectClass: group
cn: adm
gidNumber: 3997
member: cn=alice,ou=users,$BASE

# Groupe piège : un groupe « sudo » dans l'annuaire, dont alice est membre, ne doit jamais compter sur le poste.
dn: cn=sudo,ou=groups,$BASE
objectClass: group
cn: sudo
gidNumber: 3999
member: cn=alice,ou=users,$BASE

dn: cn=employes,ou=groups,$BASE
objectClass: group
cn: employes
gidNumber: 3001
member: cn=alice,ou=users,$BASE
member: cn=fauxadmin,ou=users,$BASE
member: cn=fauxsudo,ou=users,$BASE
member: cn=.,ou=users,$BASE
member: cn=fcadmin,ou=users,$BASE
member: cn=..,ou=users,$BASE
member: cn=lost\+found,ou=users,$BASE
member: cn=svcdir,ou=users,$BASE

dn: cn=administrateurs,ou=groups,$BASE
objectClass: group
cn: administrateurs
gidNumber: 3002
member: cn=carole,ou=users,$BASE
LDIF

fi
[ "$mode" = preparer ] && { echo "Annuaire d'essai prêt sur postes.fullclear.be:636."; exit 0; }

printf 'auth include common-auth\naccount include common-account\nsession include common-session\n' > /etc/pam.d/essai
connexion() { printf '%s\n' "$2" | pamtester essai "$1" authenticate acct_mgmt open_session >/dev/null 2>&1; }

systemctl stop sssd; rm -f /var/lib/sss/db/* /var/lib/sss/mc/*; systemctl reset-failed sssd; systemctl start sssd; sleep 2

echo "En ligne (LDAPS, certificat vérifié)"
if getent passwd "$A" | grep -q "^$A:\*:2001:2001:[^:]*:/home/alice:/bin/bash\$"; then ok "compte $A vu par le système (dossier /home/alice)"; else ko "compte $A vu par le système ($(getent passwd "$A"))"; fi
if getent passwd "${A^^}" | grep -q "^$A:"; then ok "adresse en majuscules acceptée (${A^^})"; else ko "adresse en majuscules ($(getent passwd "${A^^}"))"; fi
if getent passwd alice >/dev/null; then ko "l'ancien nom (cn) ne sert plus à se connecter"; else ok "l'ancien nom (cn « alice ») ne sert plus à se connecter"; fi
sortie_id="$(id "$A" 2>&1)" && ! grep -qi "cannot find name" <<< "$sortie_id" && ok "id $A sans erreur de groupe ($sortie_id)" || ko "id $A : $sortie_id"
[ "$(getent group 2001 | cut -d: -f1)" = "$A" ] && ok "groupe personnel automatique (gid 2001 = $A)" || ko "groupe personnel 2001 ($(getent group 2001))"
id -nG "$A" | tr ' ' '\n' | grep -qx employes && ok "$A membre de employes" || ko "$A membre de employes ($(id -nG "$A"))"
echo "Garde-fous : comptes pièges de l'annuaire refusés"
if awk -F: '$6 == "/home/svcdir" && $3 < 1000 {t=1} END {exit !t}' /etc/passwd; then
  getent -s sss passwd svcdir@fullclear.be >/dev/null && ko "cn « svcdir » exclu : /home/svcdir est le dossier d'un compte système local" \
    || ok "cn « svcdir » exclu : /home/svcdir est le dossier d'un compte système local ($(awk -F: '$6 == "/home/svcdir" {print $1 ":" $3}' /etc/passwd))"
else
  getent -s sss passwd svcdir@fullclear.be >/dev/null && ok "cn « svcdir » visible quand aucun compte local n'a /home/svcdir" || ko "svcdir sans compte local"
fi
for n in fcadmin sudo admin.piege@fullclear.be point@fullclear.be deuxpoints@fullclear.be lostfound@fullclear.be; do
  if getent -s sss passwd "$n" >/dev/null; then ko "compte piège « $n » vu par SSSD ($(getent -s sss passwd "$n"))"; else ok "compte piège « $n » refusé par SSSD"; fi
done
ldapsearch -x -H ldapi:/// -D "cn=admin,$BASE" -w "$ADMIN_MDP" -b "cn=sudo,ou=groups,$BASE" -s base cn 2>/dev/null | grep -q "^cn: sudo" \
  && ok "l'annuaire d'essai contient bien un groupe « sudo » dont alice est membre" || ko "groupe sudo d'essai absent"
getent -s sss group sudo >/dev/null && ko "groupe « sudo » pris dans l'annuaire" || ok "groupe « sudo » de l'annuaire ignoré par SSSD"
id -nG "$A" | tr ' ' '\n' | grep -qxE 'sudo|admin|adm' && ko "$A ne reçoit ni sudo, ni admin, ni adm par l'annuaire ($(id -nG "$A"))" \
  || ok "$A ne reçoit ni sudo, ni admin, ni adm par l'annuaire (id -Gn : $(id -nG "$A"))"
for g in admin adm; do getent -s sss group "$g" >/dev/null && ko "groupe « $g » pris dans l'annuaire" || ok "groupe « $g » de l'annuaire ignoré par SSSD"; done
if command -v sudo >/dev/null; then
  sudo -l -U "$A" 2>&1 | grep -q "not allowed to run sudo" && ok "sudo -l -U $A : aucun droit sudo" || ko "sudo -l -U $A : $(sudo -l -U "$A" 2>&1 | tail -2 | tr '\n' ' ')"
fi
if connexion fcadmin Essai-Piege-1 || connexion sudo Essai-Piege-1 || connexion admin.piege@fullclear.be Essai-Piege-1 || connexion point@fullclear.be Essai-Piege-1; then
  ko "connexion d'un compte piège"; else ok "aucune connexion possible avec un compte piège"; fi
rm -rf /home/alice
if connexion "$A" Essai-Alice-1; then ok "connexion de $A (groupe employes)"; else ko "connexion de $A"; fi
if [ -d /home/alice ] && [ "$(stat -c %u /home/alice)" = 2001 ]; then ok "dossier personnel créé à la première connexion"; else ko "dossier personnel créé à la première connexion"; fi
if connexion "$A" mauvais; then ko "mauvais mot de passe refusé"; else ok "mauvais mot de passe refusé"; fi
if connexion "$C" Essai-Carole-1; then ok "carole (groupe administrateurs) acceptée"; else ko "carole (groupe administrateurs) acceptée"; fi
if connexion "$B" Essai-Bob-1; then ko "bob (ni employes ni administrateurs) refusé"; else ok "bob (ni employes ni administrateurs) refusé"; fi

echo "Certificat non reconnu : connexion refusée"
mv /usr/local/share/ca-certificates/essai-ldap.crt /root/ && update-ca-certificates --fresh >/dev/null 2>&1
systemctl stop sssd; rm -f /var/lib/sss/db/* /var/lib/sss/mc/*; systemctl reset-failed sssd; systemctl start sssd; sleep 2
if connexion "$A" Essai-Alice-1; then ko "LDAPS refuse un certificat non vérifié"; else ok "LDAPS refuse un certificat non vérifié"; fi
mv /root/essai-ldap.crt /usr/local/share/ca-certificates/ && update-ca-certificates >/dev/null 2>&1
systemctl stop sssd; rm -f /var/lib/sss/db/* /var/lib/sss/mc/*; systemctl reset-failed sssd; systemctl start sssd; sleep 2
connexion "$A" Essai-Alice-1 || ko "reconnexion en ligne après remise du certificat"

echo "Hors ligne (annuaire arrêté)"
systemctl stop slapd
sssctl domain-status fullclear --active-server >/dev/null 2>&1 || true
if connexion "$A" Essai-Alice-1; then ok "connexion hors ligne d'alice"; else ko "connexion hors ligne d'alice"; fi
if connexion "$A" mauvais; then ko "mauvais mot de passe refusé hors ligne"; else ok "mauvais mot de passe refusé hors ligne"; fi
etat="$(sssctl domain-status fullclear -o 2>/dev/null | tr -d '\n')"; echo "        état SSSD : $etat"

echo "Hors ligne après 31 jours sans connexion en ligne : refus attendu"
systemctl stop sssd
cache="$(ls /var/lib/sss/db/cache_fullclear.ldb)"
dn="$(ldbsearch -H "$cache" 2>/dev/null "(name=$A@fullclear)" dn | sed -n 's/^dn: //p' | head -1)"
il_y_a_8_jours=$(( $(date +%s) - 31 * 86400 ))
ldbmodify -H "$cache" >/dev/null 2>&1 <<LDIF
dn: $dn
changetype: modify
replace: lastOnlineAuth
lastOnlineAuth: $il_y_a_8_jours
-
replace: lastOnlineAuthWithCurrentToken
lastOnlineAuthWithCurrentToken: $il_y_a_8_jours
LDIF
systemctl reset-failed sssd; systemctl start sssd; sleep 2
if connexion "$A" Essai-Alice-1; then ko "connexion hors ligne refusée après 31 jours"; else ok "connexion hors ligne refusée après 31 jours"; fi

echo "Hors ligne après 29 jours : connexion encore possible"
systemctl stop sssd
il_y_a_6_jours=$(( $(date +%s) - 29 * 86400 ))
ldbmodify -H "$cache" >/dev/null 2>&1 <<LDIF
dn: $dn
changetype: modify
replace: lastOnlineAuth
lastOnlineAuth: $il_y_a_6_jours
-
replace: lastOnlineAuthWithCurrentToken
lastOnlineAuthWithCurrentToken: $il_y_a_6_jours
LDIF
systemctl reset-failed sssd; systemctl start sssd; sleep 2
if connexion "$A" Essai-Alice-1; then ok "connexion hors ligne acceptée à 29 jours"; else ko "connexion hors ligne acceptée à 29 jours"; fi

echo
if [ "$echecs" -eq 0 ]; then echo "Essai LDAP : tous les contrôles sont passés."; else echo "Essai LDAP : $echecs contrôle(s) en échec."; fi
exit "$echecs"
