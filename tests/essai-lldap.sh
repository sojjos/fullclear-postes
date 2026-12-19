#!/usr/bin/env bash
# Essai de la variante LLDAP avec la VRAIE image LLDAP (v0.6.4), en LDAPS avec une autorité interne.
# Un conteneur « lldap » joue le serveur (nom postes.fullclear.be dans /etc/hosts du poste) ;
# un Ubuntu 26.04 neuf reçoit installer-poste.sh lancé depuis les fichiers locaux, avec
# --annuaire lldap --ca <autorité>. Tous les mots de passe sont factices.
# À lancer depuis postes/poste. Variables : CA_PROXY, CGROUP_HOTE.
set -euo pipefail
racine="$PWD"
echecs=0
ok() { echo "  OK    $1"; }
ko() { echo "  ÉCHEC $1"; echecs=$((echecs + 1)); }
travail="$(mktemp -d)"
trap 'rm -rf "$travail"; [ "${GARDER:-0}" = 1 ] || docker rm -f lldap-essai poste-lldap >/dev/null 2>&1 || true' EXIT
dans() { docker exec -i poste-lldap "$@"; }
ADMIN_LLDAP="essai-admin-lldap-factice"
LIAISON="essai-liaison-lldap-factice"
CLE="ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIEssaiEssaiEssaiEssaiEssaiEssaiEssaiEssai1 essai@poste"

echo "Autorité interne et certificat postes.fullclear.be"
cd "$travail"
openssl req -x509 -newkey rsa:2048 -nodes -days 2 -subj "/CN=Autorite interne essai" -keyout ca.key -out ca.pem 2>/dev/null
openssl req -newkey rsa:2048 -nodes -subj "/CN=postes.fullclear.be" -keyout key.pem -out srv.csr 2>/dev/null
printf "subjectAltName=DNS:postes.fullclear.be\n" > ext.cnf
openssl x509 -req -in srv.csr -CA ca.pem -CAkey ca.key -CAcreateserial -days 2 -extfile ext.cnf -out cert.pem 2>/dev/null
chmod 644 key.pem cert.pem
cd "$racine"

echo "Serveur LLDAP v0.6.4 (LDAPS sur 636)"
docker network inspect essai-postes >/dev/null 2>&1 || docker network create essai-postes >/dev/null
docker rm -f lldap-essai poste-lldap >/dev/null 2>&1 || true
docker run -d --name lldap-essai --network essai-postes --sysctl net.ipv4.ip_unprivileged_port_start=0 \
  -v "$travail/cert.pem:/certs/cert.pem:ro" -v "$travail/key.pem:/certs/key.pem:ro" \
  -e LLDAP_JWT_SECRET=essai-jwt-factice-0123456789abcdef -e LLDAP_KEY_SEED=essai-graine-factice-0123456789 \
  -e LLDAP_LDAP_USER_PASS="$ADMIN_LLDAP" -e LLDAP_LDAP_BASE_DN=dc=fullclear,dc=be \
  -e LLDAP_LDAP_HOST=0.0.0.0 -e LLDAP_HTTP_HOST=0.0.0.0 \
  -e LLDAP_LDAPS_OPTIONS__ENABLED=true -e LLDAP_LDAPS_OPTIONS__PORT=636 \
  -e LLDAP_LDAPS_OPTIONS__CERT_FILE=/certs/cert.pem -e LLDAP_LDAPS_OPTIONS__KEY_FILE=/certs/key.pem \
  "${IMAGE_LLDAP:-ghcr.io/lldap/lldap:v0.6.4}" >/dev/null

echo "Ubuntu 26.04 neuf"
docker run -d --name poste-lldap --network essai-postes --privileged --cgroupns=host \
  -v "${CGROUP_HOTE:-/sys/fs/cgroup}:/sys/fs/cgroup:rw" --tmpfs /run --tmpfs /run/lock fullclear/poste-essai >/dev/null
sleep 4
if [ -n "${CA_PROXY:-}" ]; then
  docker cp "$CA_PROXY" poste-lldap:/usr/local/share/ca-certificates/proxy-essai.crt
  dans update-ca-certificates >/dev/null 2>&1
fi
ip_lldap="$(docker inspect -f '{{range .NetworkSettings.Networks}}{{.IPAddress}}{{end}}' lldap-essai)"
dans bash -c "echo '$ip_lldap postes.fullclear.be' >> /etc/hosts; apt-get update -qq >/dev/null 2>&1; DEBIAN_FRONTEND=noninteractive apt-get install -y -qq curl pamtester ldap-utils >/dev/null 2>&1"
docker cp "$travail/ca.pem" poste-lldap:/root/ca-annuaire.pem

echo "Comptes et groupes LLDAP (API GraphQL)"
cat > "$travail/lldap.py" <<'PY'
import json, sys, urllib.request
base = "http://lldap-essai:17170"
def post(chemin, donnees, jeton=None):
    req = urllib.request.Request(base + chemin, json.dumps(donnees).encode(), {"Content-Type": "application/json"})
    if jeton: req.add_header("Authorization", "Bearer " + jeton)
    return json.load(urllib.request.urlopen(req))
def gql(q):
    r = post("/api/graphql", {"query": q}, jeton)
    if r.get("errors"): sys.exit("GraphQL : " + json.dumps(r["errors"]))
    return r["data"]
jeton = post("/auth/simple/login", {"username": "admin", "password": sys.argv[1]})["token"]
for nom, genre in (("uidNumber", "INTEGER"), ("gidNumber", "INTEGER"), ("unixShell", "STRING")):
    gql('mutation { addUserAttribute(name: "%s", attributeType: %s, isList: false, isVisible: true, isEditable: false) { ok } }' % (nom, genre))
groupes = {g["displayName"]: g["id"] for g in gql("{ groups { id displayName } }")["groups"]}
for g in ("employes", "administrateurs"):
    groupes[g] = gql('mutation { createGroup(name: "%s") { id } }' % g)["createGroup"]["id"]
comptes = [("alice", 3001, "employes"), ("carole", 3003, "administrateurs"), ("bob", 3002, None), ("liaison-postes", None, "lldap_strict_readonly")]
for uid, num, groupe in comptes:
    gql('mutation { createUser(user: {id: "%s", email: "%s@essai.test", displayName: "%s"}) { id } }' % (uid, uid, uid))
    if num:
        gql('mutation { updateUser(user: {id: "%s", insertAttributes: [{name: "uidNumber", value: ["%d"]}, {name: "gidNumber", value: ["%d"]}, {name: "unixShell", value: ["/bin/bash"]}]}) { ok } }' % (uid, num, num))
    if groupe:
        gql('mutation { addUserToGroup(userId: "%s", groupId: %d) { ok } }' % (uid, groupes[groupe]))
print("comptes créés")
PY
docker cp "$travail/lldap.py" poste-lldap:/root/lldap.py
for i in $(seq 30); do dans python3 -I -c "import urllib.request; urllib.request.urlopen('http://lldap-essai:17170/health')" 2>/dev/null && break; sleep 1; done
if dans python3 -I /root/lldap.py "$ADMIN_LLDAP"; then ok "comptes et groupes créés dans LLDAP"; else ko "comptes et groupes créés dans LLDAP"; fi
mdp() { docker exec lldap-essai /app/lldap_set_password --base-url http://localhost:17170 --admin-username admin \
          --admin-password "$ADMIN_LLDAP" --username "$1" --password "$2" >/dev/null; }
mdp alice Essai-Alice-1 && mdp carole Essai-Carole-1 && mdp bob Essai-Bob-1 && mdp liaison-postes "$LIAISON" \
  && ok "mots de passe posés (lldap_set_password)" || ko "mots de passe posés"
docker exec -e LDAPTLS_CACERT=/root/ca-annuaire.pem poste-lldap ldapsearch -x -H ldaps://postes.fullclear.be:636 \
  -D uid=liaison-postes,ou=people,dc=fullclear,dc=be -w "$LIAISON" -b ou=people,dc=fullclear,dc=be "(uid=alice)" \
  objectClass memberOf uidNumber > "$travail/alice.ldif" 2>&1 || true
echo "  Ce que LLDAP renvoie pour alice :"; grep -E "^(objectClass|memberOf|uidNumber):" "$travail/alice.ldif" | sed 's/^/        /'
grep -q "^objectClass: posixAccount" "$travail/alice.ldif" && ok "LLDAP : objectClass posixAccount" || ko "LLDAP : objectClass posixAccount"
grep -qi "^memberOf: cn=employes,ou=groups,dc=fullclear,dc=be" "$travail/alice.ldif" && ok "LLDAP : memberOf présent" || ko "LLDAP : memberOf présent"

echo "installer-poste.sh --annuaire lldap --ca (fichiers locaux)"
docker cp "$racine" poste-lldap:/root/poste
printf '%s\n\n%s\n%s\n%s\n' "$LIAISON" "Essai-Admin-Factice-1" "Essai-Admin-Factice-1" "$CLE" | dans script -qec \
  "sudo bash /root/poste/installer-poste.sh --sans-artcraft --sans-bureautique --annuaire lldap --ca /root/ca-annuaire.pem" /dev/null > "$travail/inst.txt" 2>&1 || true
if grep -Eq "localhost +: ok=[0-9]+ +changed=[0-9]+ .*failed=0" "$travail/inst.txt"; then ok "installateur appliqué (variante lldap)"; else ko "installateur appliqué"; tail -30 "$travail/inst.txt"; fi
grep -q "Fichiers locaux" "$travail/inst.txt" && ok "mode fichiers locaux" || ko "mode fichiers locaux"

echo "Connexions"
dans bash -c "printf 'auth include common-auth\naccount include common-account\nsession include common-session\n' > /etc/pam.d/essai"
connexion() { printf '%s\n' "$2" | dans pamtester essai "$1" authenticate acct_mgmt open_session >/dev/null 2>&1; }
dans getent passwd alice | grep -q '^alice:\*:3001:3001:' && ok "alice vue par le système (uid 3001)" || ko "alice vue par le système ($(dans getent passwd alice || true))"
connexion alice Essai-Alice-1 && ok "alice (employes) se connecte" || ko "alice (employes) se connecte"
dans test -d /home/alice && ok "dossier personnel d'alice créé" || ko "dossier personnel d'alice créé"
connexion carole Essai-Carole-1 && ok "carole (administrateurs) se connecte" || ko "carole (administrateurs) se connecte"
connexion bob Essai-Bob-1 && ko "bob (sans groupe) refusé" || ok "bob (sans groupe) refusé"
connexion alice mauvais && ko "mauvais mot de passe refusé" || ok "mauvais mot de passe refusé"
docker stop lldap-essai >/dev/null
dans bash -c 'systemctl reset-failed sssd; true'
connexion alice Essai-Alice-1 && ok "alice se connecte hors ligne (LLDAP arrêté)" || ko "alice se connecte hors ligne"

echo
if [ "$echecs" -eq 0 ]; then echo "Essai LLDAP : tous les contrôles sont passés."; else echo "Essai LLDAP : $echecs contrôle(s) en échec."; fi
exit "$echecs"
