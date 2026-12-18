#!/usr/bin/env bash
# Diagnostic de la connexion d'un poste à l'annuaire (SSSD en LDAPS). Ne modifie aucun réglage
# (installe seulement ldap-utils s'il manque). Les secrets ne sont ni affichés ni gardés.
# Usage : sudo bash diagnostic-annuaire.sh [hôte] [port]
# Le mot de passe du compte de liaison est demandé au clavier (non affiché) ; vide = test de liaison sauté.
set -uo pipefail
hote="${1:-postes.fullclear.be}"; port="${2:-636}"
bundle=/etc/ssl/certs/ca-certificates.crt
ca_locale=/usr/local/share/ca-certificates/fullclear-annuaire.crt
conf=/etc/sssd/sssd.conf
t="$(mktemp -d)"; trap 'rm -rf "$t"' EXIT
titre() { printf '\n== %s\n' "$*"; }
info()  { printf '   %s\n' "$*"; }
command -v ldapsearch >/dev/null || { apt-get install -y -qq ldap-utils >/dev/null 2>&1 || true; }

titre "1. Configuration SSSD"
sssctl config-check 2>&1 | head -3 | sed 's/^/   /'
liaison_dn="$(sed -n 's/^ldap_default_bind_dn *= *//p' "$conf" 2>/dev/null)"
base="$(sed -n 's/^ldap_search_base *= *//p' "$conf" 2>/dev/null)"
info "ldap_uri : $(sed -n 's/^ldap_uri *= *//p' "$conf")   liaison : $liaison_dn"
info "État : $(sssctl domain-status fullclear -o 2>&1 | tr -d '\n')"

titre "2. Autorité installée par --ca"
if [ -f "$ca_locale" ]; then
  if openssl x509 -in "$ca_locale" -noout 2>/dev/null; then
    info "Format PEM : oui ; certificats dans le fichier : $(grep -c 'BEGIN CERTIFICATE' "$ca_locale")"
    grep -q 'PRIVATE KEY' "$ca_locale" && info "ATTENTION : le fichier contient une clé privée"
    openssl x509 -in "$ca_locale" -noout -subject -issuer -enddate -ext basicConstraints,subjectAltName 2>/dev/null | sed 's/^/   /'
    empreinte_ca="$(openssl x509 -in "$ca_locale" -noout -fingerprint -sha256 | cut -d= -f2)"
    info "Empreinte SHA256 : $empreinte_ca"
    if awk -v RS='-----END CERTIFICATE-----' '{print $0 RS > "'"$t"'/c" NR ".pem"}' "$bundle" \
       && for c in "$t"/c*.pem; do openssl x509 -in "$c" -noout -fingerprint -sha256 2>/dev/null; done | grep -qi "$empreinte_ca"; then
      info "Présent dans $bundle : oui"
    else
      info "Présent dans $bundle : NON (relancer update-ca-certificates ; fichier PEM .crt attendu)"
    fi
  else
    info "Le fichier n'est pas un certificat PEM (DER ? clé ? texte ?) : update-ca-certificates l'ignore."
  fi
else
  info "Aucune autorité interne installée ($ca_locale absent) : le certificat doit venir d'une autorité publique."
fi

titre "3. Certificat servi par $hote:$port"
for sni in avec sans; do
  opt=(-servername "$hote"); [ "$sni" = sans ] && opt=(-noservername)
  echo | timeout 10 openssl s_client -connect "$hote:$port" "${opt[@]}" -CAfile "$bundle" -verify_hostname "$hote" \
    > "$t/s_$sni.txt" 2>&1
  openssl x509 -in "$t/s_$sni.txt" -noout -fingerprint -sha256 -subject 2>/dev/null | tr '\n' ' ' | sed "s/^/   SNI $sni : /"; echo
  info "  vérification OpenSSL : $(grep -m1 'Verify return code' "$t/s_$sni.txt" | sed 's/^ *//')"
done
if [ -n "${empreinte_ca:-}" ]; then
  servi="$(openssl x509 -in "$t/s_avec.txt" -noout -fingerprint -sha256 2>/dev/null | cut -d= -f2)"
  [ "$servi" = "$empreinte_ca" ] && info "Le serveur sert bien le certificat installé." \
    || info "Le serveur sert un AUTRE certificat que celui installé par --ca (ou une chaîne signée par lui)."
fi

titre "4. TLS avec la bibliothèque de SSSD (libldap, GnuTLS)"
if LDAPTLS_CACERT="$bundle" LDAPTLS_REQCERT=demand ldapsearch -x -H "ldaps://$hote:$port" -b "" -s base namingContexts >"$t/root.txt" 2>&1; then
  info "TLS accepté (lecture anonyme de la racine réussie)."
else
  if grep -qiE "Can't contact LDAP server" "$t/root.txt"; then
    info "TLS REFUSÉ par libldap : certificat non reconnu ou nom différent de $hote."
  else
    info "TLS accepté ; le serveur refuse la lecture anonyme ($(head -1 "$t/root.txt")) : normal pour authentik."
  fi
fi

titre "5. Liaison avec le compte de liaison"
printf '   Mot de passe du compte de liaison (vide = sauter) : ' >/dev/tty
IFS= read -rs mdp </dev/tty || mdp=""; printf '\n' >/dev/tty
if [ -n "$mdp" ]; then
  printf '%s' "$mdp" > "$t/m"; chmod 600 "$t/m"; unset mdp
  # ldapsearch de portée « base », pas ldapwhoami : l'outpost LDAP d'authentik répond « Protocol error (2) » à WhoAmI.
  LDAPTLS_CACERT="$bundle" ldapsearch -x -LLL -H "ldaps://$hote:$port" -D "$liaison_dn" -y "$t/m" -b "$base" -s base -l 10 dn \
    >"$t/who.txt" 2>&1; rc=$?
  if [ "$rc" = 0 ] || [ "$rc" = 32 ]; then
    info "Liaison acceptée ($liaison_dn)."
    n="$(LDAPTLS_CACERT="$bundle" ldapsearch -x -LLL -H "ldaps://$hote:$port" -D "$liaison_dn" -y "$t/m" -b "$base" \
         "(|(objectClass=user)(objectClass=posixAccount))" dn 2>/dev/null | grep -c '^dn:')"
    info "Comptes visibles par la liaison : $n (0 = droits de recherche manquants pour ce compte)"
    info "Un compte créé il y a moins de 5 minutes peut ne pas être encore visible (jusqu'à 303 s relevés avec authentik)."
  else
    info "Liaison REFUSÉE : $(head -1 "$t/who.txt")"
  fi
  rm -f "$t/m"
fi

titre "6. Un employé précis"
printf '   Adresse mail d'"'"'un employé à chercher, prenom.nom@fullclear.be (vide = sauter) : ' >/dev/tty
IFS= read -r qui </dev/tty || qui=""
if [ -n "$qui" ]; then
  if getent passwd "$qui" >/dev/null; then info "getent trouve $qui : $(getent passwd "$qui" | cut -d: -f1,3,6)"
  else info "getent ne trouve pas $qui. Compte créé il y a moins de 5 minutes ? authentik peut mettre jusqu'à 303 s à le publier ;"
       info "sinon vérifier qu'il est dans le groupe employes ou administrateurs, et l'état SSSD ci-dessus."; fi
fi

titre "7. Journal SSSD (dernières causes)"
grep -hE "Bind result|sdap_async_connect_call request failed|going offline|TLS" /var/log/sssd/sssd_fullclear.log 2>/dev/null \
  | sed 's/^.*\] \[/[/' | sort | uniq -c | sort -rn | head -5 | sed 's/^/   /'
info "Lecture : « Input/output error » sans « Bind result » = TLS/certificat ; « Invalid credentials(49) » = mot de passe de liaison."
info "(Pour plus de détail : debug_level = 6 dans [domain/fullclear], puis systemctl restart sssd.)"
