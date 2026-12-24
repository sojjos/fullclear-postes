#!/usr/bin/env bash
# Essai de la mise à jour automatique signée (pull/fullclear-ansible-pull, son timer, ansible/poste-pull.yml).
# Un faux dépôt fullclear-postes (copie de ce dossier) est servi en HTTP par le conteneur « serveur-git » ;
# une clé SSH d'essai, créée ici et jetée à la fin, est la seule clé autorisée.
# Contrôles : timer présent et actif ; aucune clé autorisée = refus ; commit non signé, commit signé par une autre
# clé : refus, rien appliqué ; commit signé : appliqué ; retour en arrière refusé ; batterie faible : sauté ;
# installation en cours, premier démarrage pas terminé, disque presque plein : sauté ;
# un seul passage à la fois ; état lu par verifier-poste.
# À lancer depuis postes/poste. Variables : IMAGE_UBUNTU, CA_PROXY, CGROUP_HOTE.
set -euo pipefail
racine="$PWD"
echecs=0
ok() { echo "  OK    $1"; }
ko() { echo "  ÉCHEC $1"; echecs=$((echecs + 1)); }
travail="$(mktemp -d)"
trap 'rm -rf "$travail"; [ "${GARDER:-0}" = 1 ] || docker rm -f poste-pull serveur-git >/dev/null 2>&1 || true' EXIT
dans() { docker exec -i poste-pull "$@"; }
etat() { dans sed -n "s/^$1=//p" /var/lib/fullclear/dernier-passage 2>/dev/null || true; }
# Un passage réussi relance le timer, qui peut démarrer aussitôt un autre passage : on l'arrête et on attend la fin de ce
# passage, sinon « systemctl start » s'y raccroche et l'essai lit son résultat au lieu du nouveau.
passage() {
  dans bash -c 'systemctl stop fullclear-ansible-pull.timer; while systemctl is-active fullclear-ansible-pull.service | grep -q activating; do sleep 1; done
    systemctl start fullclear-ansible-pull.service' >/dev/null 2>&1
}  # code ≠ 0 si refus
nom_odoo() { dans sed -n 's/^Name=//p' /usr/share/applications/fullclear-odoo.desktop 2>/dev/null | head -1; }

echo "Clés et faux dépôt"
ssh-keygen -q -t ed25519 -N "" -C essai-publication -f "$travail/cle" >/dev/null
ssh-keygen -q -t ed25519 -N "" -C intrus -f "$travail/intrus" >/dev/null
autorises="essai-publication namespaces=\"git\" $(cut -d' ' -f1,2 "$travail/cle.pub")"
src="$travail/src"; mkdir -p "$src"
rsync -a --exclude .git --exclude tests --exclude '*.iso' "$racine/" "$src/"
printf '# Clé d essai (tests/essai-pull.sh)\n%s\n' "$autorises" > "$src/cles/signataires-autorises"
g() { git -C "$src" -c user.name=Essai -c user.email=essai@example.invalid -c gpg.format=ssh -c gpg.ssh.program=ssh-keygen -c commit.gpgsign=false "$@"; }
signe() { g -c user.signingkey="$travail/cle" commit -q -S "$@"; }
publier() { git -C "$src" push -q --force "$travail/www/fullclear-postes.git" HEAD:main && git -C "$travail/www/fullclear-postes.git" update-server-info; }
g init -q -b main; g add -A; signe -m "version 1 signée" -m "Branche: main"
v1="$(git -C "$src" rev-parse HEAD)"
mkdir -p "$travail/www"; git init -q --bare "$travail/www/fullclear-postes.git"; publier
ok "dépôt d'essai : commit $(echo "$v1" | cut -c1-12) signé par la clé d'essai"

echo "Poste"
image_poste=fullclear/poste-essai
if [ -n "${IMAGE_UBUNTU:-}" ]; then
  image_poste=fullclear/poste-essai-variante-gnome
  docker build -q -t "$image_poste" --build-arg IMAGE="$IMAGE_UBUNTU" --build-arg PAQUETS="" -f tests/Dockerfile.poste-essai tests >/dev/null
fi
docker network inspect essai-postes >/dev/null 2>&1 || docker network create essai-postes >/dev/null
docker rm -f poste-pull serveur-git >/dev/null 2>&1 || true
docker run -d --name serveur-git --network essai-postes -v "$travail/www:/www:ro" fullclear/poste-essai \
  python3 -m http.server 80 -d /www >/dev/null
docker run -d --name poste-pull --network essai-postes --privileged --cgroupns=host \
  -v "${CGROUP_HOTE:-/sys/fs/cgroup}:/sys/fs/cgroup:rw" --tmpfs /run --tmpfs /run/lock "$image_poste" >/dev/null
sleep 4
if [ -n "${CA_PROXY:-}" ]; then
  docker cp "$CA_PROXY" poste-pull:/usr/local/share/ca-certificates/proxy-essai.crt
  dans update-ca-certificates >/dev/null 2>&1
fi
printf '[postes]\nposte-pull ansible_connection=community.docker.docker ansible_python_interpreter=/usr/bin/python3\n' > "$travail/inventaire.ini"
# Le timer compte depuis le démarrage de l'HÔTE (conteneur) : il partirait au hasard pendant l'essai et prendrait le
# verrou (passage « déjà en cours », code 0). On l'arrête après chaque passage du rôle ; il est relancé avant verifier-poste.
role() {
  local r=0
  (cd ansible && ansible-playbook -i "$travail/inventaire.ini" site.yml -e @../tests/coffre.essai.yml -e base_chrome=false \
     -e base_sssd=false -e base_vpn_actif=false -e base_pull_depot=http://serveur-git/fullclear-postes.git "$@") || r=$?
  [ -n "${GARDER_TIMER:-}" ] || figer_timer
  return "$r"
}
figer_timer() {
  dans systemctl stop fullclear-ansible-pull.timer >/dev/null 2>&1 || true
  while dans systemctl is-active -q fullclear-ansible-pull.service; do sleep 2; done
}

echo "Installation : aucune clé autorisée (valeur du dépôt)"
GARDER_TIMER=1 role > "$travail/role-1.txt" 2>&1 && ok "rôle appliqué" || { ko "rôle appliqué"; grep -E "fatal|msg" "$travail/role-1.txt" | head -5; }
dans systemctl is-enabled fullclear-ansible-pull.timer >/dev/null && dans systemctl is-active fullclear-ansible-pull.timer >/dev/null \
  && ok "timer activé et actif" || ko "timer activé et actif"
figer_timer
dans systemctl show -p TimersMonotonic --value fullclear-ansible-pull.timer | grep -q "OnBootUSec=5min" \
  && dans systemctl show -p TimersMonotonic --value fullclear-ansible-pull.timer | grep -q "OnUnitActiveUSec=4h" \
  && ok "5 min après le démarrage, puis toutes les 4 h" || ko "horaires du timer ($(dans systemctl show -p TimersMonotonic --value fullclear-ansible-pull.timer))"
dans grep -q "^base_bureau: gnome" /etc/fullclear/poste.yml && ok "choix de l'installation notés (/etc/fullclear/poste.yml)" || ko "poste.yml"
dans test ! -e /var/lib/fullclear/mise-a-jour-tentee || ko "tentée avant toute mise à jour"
passage && ko "sans clé autorisée : refus" || { [ "$(etat resultat)" = refus ] && ok "sans clé autorisée : refus, rien appliqué ($(etat detail | cut -c1-60)…)" || ko "sans clé autorisée ($(etat resultat))"; }

echo "site.yml tient le verrou d'installation (la mise à jour automatique ne passe pas pendant le rôle)"
libre() { dans flock -n /run/fullclear/installation.lock true && ! dans systemctl is-active -q fullclear-role.service && dans test ! -e /run/fullclear/role-tient; }
libre && ok "rôle fini : verrou rendu" || ko "verrou gardé après le rôle"
GARDER_TIMER=1 role > "$travail/role-v.txt" 2>&1 & pid=$!
for _ in $(seq 120); do dans test -e /run/fullclear/role-tient && break; sleep 1; done
dans /usr/local/sbin/fullclear-ansible-pull >/dev/null 2>&1 || true
[ "$(etat resultat)" = saute ] && etat detail | grep "installation Full Clear en cours" >/dev/null && kill -0 "$pid" 2>/dev/null && ok "mise à jour automatique lancée pendant le rôle : sautée" || ko "pendant le rôle ($(etat resultat) : $(etat detail))"
role > "$travail/role-v2.txt" 2>&1 && ko "deux passages de site.yml en même temps" || { grep "un autre passage de site.yml" "$travail/role-v2.txt" >/dev/null && ok "second site.yml en même temps : refusé, message clair" || ko "message du second passage"; }
dans test -e /run/fullclear/role-tient && ok "le refus du second ne rend pas le verrou du premier" || ko "verrou du premier rendu par le second"
wait "$pid" && libre && ok "premier passage réussi, verrou rendu" || ko "premier passage"
role -e base_annuaire=faux > "$travail/role-e.txt" 2>&1 && ko "rôle en échec attendu" || { libre && ok "rôle en échec : verrou rendu aussi" || ko "verrou gardé après un échec"; }
dans bash -c 'flock /run/fullclear/installation.lock sleep 25' & sleep 1; debut=$(date +%s)
role -e base_annuaire=faux > "$travail/role-a.txt" 2>&1 || true
grep "Prendre le verrou" "$travail/role-a.txt" >/dev/null && [ $(( $(date +%s) - debut )) -ge 23 ] && ok "installation déjà en cours : site.yml attend son tour" || ko "attente du verrou"
wait; figer_timer

echo "Clé d'essai autorisée"
role -e "$(python3 -c 'import json,sys; print(json.dumps({"base_pull_signataires": sys.argv[1]}))' "$autorises")" > "$travail/role-2.txt" 2>&1 && ok "rôle appliqué avec la clé d'essai" || ko "rôle (clé d'essai)"
odoo_avant="$(nom_odoo)"
passage && ok "commit signé : passage réussi" || { ko "commit signé : passage"; dans journalctl -u fullclear-ansible-pull --no-pager | tail -15; }
dans test -e /var/lib/fullclear/mise-a-jour-tentee && ok "mise à jour notée comme tentée (verifier-poste)" || ko "témoin mise-a-jour-tentee"
[ "$(etat resultat)" = ok ] && [ "$(etat sha)" = "$v1" ] && ok "état : ok, sha $(echo "$v1" | cut -c1-12), $(etat detail)" || ko "état après passage ($(etat resultat) $(etat sha))"

echo "Commit NON signé : refus"
sed -i 's/^Name=.*/Name=Odoo PIEGE non signé/' "$src/raccourcis/fullclear-odoo.desktop"
g add -A; g commit -q -m "non signé" -m "Branche: main"; publier
passage && ko "commit non signé refusé" || ok "commit non signé : le service échoue"
[ "$(etat resultat)" = refus ] && etat detail | grep -q "non signé" && ok "état : refus, « $(etat detail | cut -c1-70)… »" || ko "état refus ($(etat resultat) : $(etat detail))"
[ "$(nom_odoo)" = "$odoo_avant" ] && ok "rien n'est appliqué (raccourci Odoo inchangé : $odoo_avant)" || ko "commit non signé appliqué ($(nom_odoo))"
# Pas de « grep -q » : il ferme le tube au premier résultat, journalctl s'arrête en erreur et pipefail compte un échec.
# journald peut écrire la ligne une ou deux secondes après la fin du service : on attend jusqu'à 15 s.
journal_refus() { for _ in $(seq 15); do dans journalctl -u fullclear-ansible-pull --no-pager | grep "refus (commit non signé" >/dev/null && return 0; sleep 1; done; return 1; }
journal_refus && ok "message clair dans journald" || { ko "journald"; dans journalctl -u fullclear-ansible-pull --no-pager | tail -8; }

echo "Commit signé par une clé NON autorisée : refus"
g -c user.signingkey="$travail/intrus" commit -q -S --amend -m "signé par un intrus" -m "Branche: main"; publier
passage && ko "clé non autorisée refusée" || ok "clé non autorisée : le service échoue"
[ "$(etat resultat)" = refus ] && [ "$(nom_odoo)" = "$odoo_avant" ] && ok "refus, rien appliqué" || ko "clé non autorisée ($(etat resultat), $(nom_odoo))"

echo "Commit signé par la clé autorisée : appliqué"
sed -i 's/^Name=.*/Name=Odoo essai signé/' "$src/raccourcis/fullclear-odoo.desktop"
g add -A; signe --amend -m "version 2 signée" -m "Branche: main"; publier
v2="$(git -C "$src" rev-parse HEAD)"
passage && ok "passage réussi" || { ko "passage (commit signé v2)"; dans journalctl -u fullclear-ansible-pull --no-pager | tail -15; }
[ "$(etat resultat)" = ok ] && [ "$(etat sha)" = "$v2" ] && ok "état : ok, sha $(echo "$v2" | cut -c1-12)" || ko "état v2 ($(etat resultat) $(etat sha))"
[ "$(nom_odoo)" = "Odoo essai signé" ] && ok "changement appliqué (raccourci Odoo : $(nom_odoo))" || ko "changement appliqué ($(nom_odoo))"

echo "Chemins automatiques : ils tiennent déjà le verrou, le rôle ne le demande pas une seconde fois"
# Seul site.yml (lancé à la main) prend le verrou. installer-poste.sh et le premier démarrage passent par poste-local.yml,
# la mise à jour signée par poste-pull.yml ; le premier démarrage est essayé en vrai par essai-hors-ligne-ubuntu.sh.
! grep -rlE "fullclear-role|installation\.lock" ansible/roles ansible/poste-local.yml ansible/poste-pull.yml | grep . && ! grep -nE "ansible-playbook.*site\.yml" installer-poste.sh pull/fullclear-ansible-pull premier-demarrage/* hors-ligne/* | grep . \
  && ok "ni le rôle, ni poste-local.yml, ni poste-pull.yml ne touchent au verrou ; aucun chemin automatique ne lance site.yml" || ko "verrou demandé deux fois"
passage & pid=$!; sleep 15
{ ! dans flock -n /run/fullclear/installation.lock true; } && ! dans systemctl is-active -q fullclear-role.service && kill -0 "$pid" 2>/dev/null && ok "pendant la mise à jour signée : verrou tenu par elle, pas par le rôle" || ko "verrou pendant la mise à jour signée"
debut=$(date +%s); wait "$pid" && [ $(( $(date +%s) - debut )) -lt 600 ] && [ "$(etat resultat)" = ok ] && libre && ok "elle finit sans s'attendre elle-même, verrou libre ensuite" || ko "fin de la mise à jour signée ($(etat detail))"

echo "Retour en arrière vers un ancien commit signé : refus"
git -C "$src" checkout -q "$v1" && publier && git -C "$src" checkout -q main
passage && ko "retour en arrière refusé" || { [ "$(etat resultat)" = refus ] && etat detail | grep -q "retour en arrière" && ok "retour en arrière refusé, rien appliqué" || ko "retour en arrière ($(etat detail))"; }
[ "$(nom_odoo)" = "Odoo essai signé" ] && ok "le poste garde la version 2" || ko "version gardée ($(nom_odoo))"
git -C "$src" checkout -q main; publier

echo "Commit signé mais prévu pour une autre branche : refus"
sed -i 's/^Name=.*/Name=Odoo branche essai/' "$src/raccourcis/fullclear-odoo.desktop"
g add -A; signe -m "essai sur une autre branche" -m "Branche: essai"; publier
passage && ko "commit d'une autre branche refusé" || { [ "$(etat resultat)" = refus ] && etat detail | grep -q "Branche: main" && ok "commit signé « Branche: essai » poussé sur main : refusé" || ko "autre branche ($(etat detail))"; }
signe --amend -m "sans ligne de branche"; publier
passage && ko "commit signé sans ligne de branche refusé" || { [ "$(etat resultat)" = refus ] && ok "commit signé sans ligne « Branche: » : refusé" || ko "sans ligne de branche ($(etat resultat))"; }
[ "$(nom_odoo)" = "Odoo essai signé" ] && ok "rien n'est appliqué (le poste garde la version 2)" || ko "version gardée ($(nom_odoo))"
git -C "$src" reset -q --hard "$v2"; publier

echo "Poste neuf : point de départ posé à l'installation"
dans rm -f /var/lib/fullclear/dernier-commit-applique
role -e "$(python3 -c 'import json,sys; print(json.dumps({"base_pull_signataires": sys.argv[1], "base_pull_commit_depart": sys.argv[2]}))' "$autorises" "$v2")" \
  > "$travail/role-3.txt" 2>&1 && ok "rôle appliqué avec le commit installé" || ko "rôle (point de départ)"
[ "$(dans cat /var/lib/fullclear/dernier-commit-applique)" = "$v2" ] && ok "point de départ = commit installé" || ko "point de départ ($(dans cat /var/lib/fullclear/dernier-commit-applique))"
git -C "$src" checkout -q "$v1" && publier && git -C "$src" checkout -q main
passage && ko "poste neuf : ancien commit signé refusé" || { etat detail | grep -q "retour en arrière" && ok "poste neuf : ancien commit signé refusé (retour en arrière)" || ko "poste neuf ($(etat detail))"; }
role -e "$(python3 -c 'import json,sys; print(json.dumps({"base_pull_signataires": sys.argv[1], "base_pull_commit_depart": sys.argv[2]}))' "$autorises" "$v1")" > "$travail/role-4.txt" 2>&1
[ "$(dans cat /var/lib/fullclear/dernier-commit-applique)" = "$v2" ] && ok "un nouveau passage du rôle ne recule pas le point de départ" || ko "point de départ reculé"
publier

echo "Changement de clé de signature"
ssh-keygen -q -t ed25519 -N "" -C nouvelle -f "$travail/nouvelle" >/dev/null
nouvelle="publication-nouvelle namespaces=\"git\" $(cut -d' ' -f1,2 "$travail/nouvelle.pub")"
liste() { printf '%s\n' "$@" > "$src/cles/signataires-autorises"; g add -A; }
sur_poste() { dans grep -c '^[^#]' /etc/fullclear/signataires-autorises || true; }
# Remplacement direct : appliqué, mais le poste refuse ensuite ce même commit (signé par la clé qu'il vient de retirer).
dans cp /etc/fullclear/signataires-autorises /root/liste-ancienne; dans cp /var/lib/fullclear/dernier-commit-applique /root/applique-ancien
liste "$nouvelle"; signe -m "clé remplacée d'un coup" -m "Branche: main"; publier
passage && [ "$(sur_poste)" = 1 ] && dans grep -q '^publication-nouvelle ' /etc/fullclear/signataires-autorises && ok "remplacement signé par l'ancienne clé : appliqué" || ko "remplacement direct ($(etat detail))"
passage && ko "remplacement direct : second passage" || ok "remplacement direct : le passage suivant est refusé jusqu'à une publication signée par la nouvelle clé"
git -C "$src" reset -q --hard "$v2"; publier; dans cp /root/liste-ancienne /etc/fullclear/signataires-autorises; dans cp /root/applique-ancien /var/lib/fullclear/dernier-commit-applique
# Procédure conseillée : les deux clés d'abord (signé par l'ancienne), puis la nouvelle seule (signé par la nouvelle).
liste "$autorises" "$nouvelle"; signe -m "deux clés" -m "Branche: main"; publier
passage && passage && [ "$(sur_poste)" = 2 ] && ok "étape 1, deux clés, signé par l'ancienne : appliqué, et accepté encore au passage suivant" || ko "deux clés ($(etat detail))"
liste "$nouvelle"; g -c user.signingkey="$travail/nouvelle" commit -q -S -m "ancienne clé retirée" -m "Branche: main"; publier
v3="$(git -C "$src" rev-parse HEAD)"
passage && passage && [ "$(sur_poste)" = 1 ] && [ "$(etat sha)" = "$v3" ] && ok "étape 2, nouvelle clé seule, signé par la nouvelle : appliqué" || ko "nouvelle clé seule ($(etat detail))"
g commit -q --allow-empty -m vide; signe --amend --allow-empty -m "signé par l'ancienne clé" -m "Branche: main"; publier
passage && ko "ancienne clé encore acceptée" || ok "ancienne clé retirée : ses commits sont refusés"
git -C "$src" reset -q --hard "$v3"; publier
# PC éteint pendant l'étape 1 : il ne connaît que l'ancienne clé.
dans cp /root/liste-ancienne /etc/fullclear/signataires-autorises; dans cp /root/applique-ancien /var/lib/fullclear/dernier-commit-applique
passage && ko "PC éteint pendant l'étape 1" || { [ "$(etat resultat)" = refus ] && ok "PC éteint pendant l'étape 1 : refuse tout, rien appliqué, jamais débloqué seul" || ko "PC éteint ($(etat resultat))"; }
# Reprise à la main : les commandes sont celles de docs/publication.md, lues dans le fichier (bloc 1 : contrôle, bloc 2 :
# pose), dans un shell root comme après « sudo -i ». Seule la ligne « cle= » change.
bloc() { awk -v n="$1" '/^<!-- essai-pull.sh/ { v = 1; next } v && /^```bash$/ { b++; d = 1; next } /^```$/ { d = 0; next } v && d && b == n' "$racine/docs/publication.md"; }
# systemd refuse plus de 5 démarrages en 10 s : compteur remis à zéro, les refus de l'essai s'enchaînant aussitôt.
reprendre() { figer_timer; dans systemctl reset-failed fullclear-ansible-pull.service >/dev/null 2>&1 || true; { printf 'cle=%q\n' "$1"; bloc 1 | sed 1d; bloc 2; } | dans bash > "$travail/reprise.txt" 2>&1 || true; }
[ "$(bloc 1 | sed -n 1p)" = "cle='ssh-ed25519 AAAA...'" ] && bloc 2 | grep -q signataires-autorises || ko "blocs de docs/publication.md introuvables"
pub() { cut -d' ' -f1,2 "$1.pub"; }
avant_reprise="$(dans sha256sum /etc/fullclear/signataires-autorises)"; bon=1
for piege in "$(pub "$travail/intrus") $(pub "$travail/nouvelle")" "$(pub "$travail/nouvelle") $(pub "$travail/intrus")" \
             "$(pub "$travail/intrus")"$'\n'"$(pub "$travail/nouvelle")" "x namespaces=\"git\" $(pub "$travail/intrus") $(pub "$travail/nouvelle")" "ssh-ed25519 AAAA..."; do
  reprendre "$piege"
  grep -q "^REFUS" "$travail/reprise.txt" && ! grep -q "^256 SHA256" "$travail/reprise.txt" && [ "$(dans sha256sum /etc/fullclear/signataires-autorises)" = "$avant_reprise" ] || { bon=0; cat "$travail/reprise.txt"; }
done
[ "$bon" = 1 ] && ok "reprise : clé pirate glissée avant ou après la bonne, sur une ou deux lignes : refus, aucune empreinte affichée, liste inchangée" || ko "reprise : clé pirate"
reprendre "$(pub "$travail/nouvelle")"
grep -qF "$(ssh-keygen -lf "$travail/nouvelle.pub" | cut -d' ' -f2)" "$travail/reprise.txt" && [ "$(etat resultat)" = ok ] && [ "$(etat sha)" = "$v3" ] && [ "$(sur_poste)" = 1 ] \
  && ok "reprise avec la bonne clé : empreinte affichée, passage réussi" || { ko "reprise ($(etat detail))"; cat "$travail/reprise.txt"; }
# Clé de secours déjà dans la liste, clé principale perdue : les deux temps, signés par la clé de secours.
ssh-keygen -q -t ed25519 -N "" -C publication-secours -f "$travail/secours" >/dev/null
ssh-keygen -q -t ed25519 -N "" -C suivante -f "$travail/suivante" >/dev/null
secours="publication-secours namespaces=\"git\" $(pub "$travail/secours")"; suivante="publication-postes namespaces=\"git\" $(pub "$travail/suivante")"
par() { local c="$1"; shift; g -c user.signingkey="$travail/$c" commit -q -S "$@" -m "Branche: main"; publier; }
liste "$nouvelle" "$secours"; par nouvelle -m "clé de secours ajoutée"; passage && [ "$(sur_poste)" = 2 ] || ko "ajout de la clé de secours ($(etat detail))"
liste "$suivante" "$nouvelle" "$secours"; par secours -m "clé perdue, signé par la clé de secours"; passage && [ "$(sur_poste)" = 3 ] || ko "signature de secours ($(etat detail))"
liste "$suivante" "$secours"; par suivante -m "clé perdue retirée"
passage && [ "$(sur_poste)" = 2 ] && [ "$(etat sha)" = "$(git -C "$src" rev-parse HEAD)" ] && ok "clé principale perdue : remplacée grâce à la clé de secours, sans toucher au PC" || ko "clé de secours ($(etat detail))"

echo "Batterie et verrou"
dans bash -c 'mkdir -p /root/alim/BAT0 /root/alim/AC; echo Battery > /root/alim/BAT0/type; echo 20 > /root/alim/BAT0/capacity; echo Mains > /root/alim/AC/type; echo 0 > /root/alim/AC/online'
dans env FC_ALIMENTATION=/root/alim /usr/local/sbin/fullclear-ansible-pull >/dev/null 2>&1
[ "$(etat resultat)" = saute ] && ok "batterie à 20 % sans secteur : passage sauté ($(etat detail))" || ko "batterie faible ($(etat resultat))"
dans bash -c 'echo 1 > /root/alim/AC/online'
dans env FC_ALIMENTATION=/root/alim /usr/local/sbin/fullclear-ansible-pull >/dev/null 2>&1
[ "$(etat resultat)" = ok ] && ok "sur secteur : passage fait" || ko "sur secteur ($(etat resultat) : $(etat detail))"
dans bash -c 'flock /run/fullclear/ansible-pull.lock sleep 20 & sleep 1; /usr/local/sbin/fullclear-ansible-pull' > "$travail/verrou.txt" 2>&1 || true
grep -q "déjà en cours" "$travail/verrou.txt" && ok "un seul passage à la fois (verrou)" || ko "verrou ($(cat "$travail/verrou.txt" | head -2))"
dans flock /run/fullclear/ansible-pull.lock true   # attendre la fin du verrou de l'essai précédent
dans bash -c 'flock /run/fullclear/installation.lock sleep 25 & sleep 1; /usr/local/sbin/fullclear-ansible-pull' >/dev/null 2>&1 || true
[ "$(etat resultat)" = saute ] && etat detail | grep -q "installation Full Clear en cours" \
  && ok "jamais pendant une installation (verrou commun avec installer-poste.sh) : $(etat detail)" || ko "verrou d'installation ($(etat resultat) : $(etat detail))"
dans bash -c 'touch /etc/fullclear/premier-demarrage; /usr/local/sbin/fullclear-ansible-pull; rm -f /etc/fullclear/premier-demarrage' >/dev/null 2>&1 || true
[ "$(etat resultat)" = saute ] && etat detail | grep -q "premier démarrage" \
  && ok "premier démarrage pas terminé : passage sauté" || ko "premier démarrage ($(etat resultat) : $(etat detail))"
dans flock /run/fullclear/installation.lock true   # verrou d'installation libéré
dans env FC_LIBRE_MINIMUM_KO=999999999999 /usr/local/sbin/fullclear-ansible-pull >/dev/null 2>&1 || true
[ "$(etat resultat)" = disque-plein ] && ok "disque presque plein : passage sauté, sortie 0 ($(etat detail))" || ko "disque plein ($(etat resultat) : $(etat detail))"
dans /usr/local/sbin/fullclear-ansible-pull >/dev/null 2>&1
[ "$(etat resultat)" = ok ] && ok "verrous libérés : passage fait" || ko "après les verrous ($(etat resultat) : $(etat detail))"

echo "Activation sur place du VPN et des dossiers partagés (poste installé sans eux, comme le ThinkPad)"
dans grep -q '^base_vpn_actif: false' /etc/fullclear/poste.yml && dans sh -c '! command -v tailscale && ! command -v nextcloud' >/dev/null && ok "avant : VPN et client Nextcloud absents, VPN figé à false dans poste.yml" || ko "état de départ"
dans /usr/local/sbin/fullclear-activer vpn nextcloud > "$travail/activer.txt" 2>&1 || true
grep -q "Résultat : ok" "$travail/activer.txt" && dans sh -c 'command -v tailscale && command -v nextcloud && test -x /usr/local/bin/fullclear-nextcloud && test -e /etc/xdg/autostart/fullclear-nextcloud.desktop && systemctl is-enabled fullclear-vpn-inscription.service' >/dev/null \
  && ok "fullclear-activer vpn nextcloud : installés par la mise à jour signée, sans réinstaller le poste" || { ko "activation sur place"; cat "$travail/activer.txt"; dans journalctl -u fullclear-ansible-pull --no-pager -o cat | grep -E "fatal|msg" | tail -4; }
passage || true
[ "$(etat resultat)" = ok ] && dans test -e /etc/xdg/autostart/fullclear-nextcloud.desktop && ok "passage suivant : les options activées sur place restent" || ko "passage suivant ($(etat resultat))"

echo "Dépôt de Tailscale en panne, puis passage coupé net"
src_ts=/etc/apt/sources.list.d/tailscale.sources
dans sh -c 'echo "127.0.0.1 pkgs.tailscale.com" >> /etc/hosts'
passage || true
[ "$(etat resultat)" = ok ] && etat detail | grep "dépôts sans réponse, repris plus tard : tailscale" >/dev/null && dans grep -qx "Enabled: yes" "$src_ts" && ok "passage réussi, dépôt muet dit dans l'état, source remise" || ko "dépôt muet ($(etat resultat) : $(etat detail))"
dans sh -c 'sed "/pkgs.tailscale.com/d" /etc/hosts > /run/h && cat /run/h > /etc/hosts'
pause() { dans sed -i 's/^Enabled: yes/Enabled: no/' "$src_ts"; }
pause; dans sh -c 'touch /etc/fullclear/premier-demarrage; /usr/local/sbin/fullclear-ansible-pull; rm -f /etc/fullclear/premier-demarrage' >/dev/null 2>&1 || true
dans grep -qx "Enabled: yes" "$src_ts" && ok "passage précédent coupé net : source remise au début du suivant, même s'il s'arrête aussitôt" || ko "source restée en pause"
pause; dans bash -c 'flock /run/fullclear/installation.lock sleep 6 & sleep 1; /usr/local/sbin/fullclear-ansible-pull' >/dev/null 2>&1 || true
dans grep -qx "Enabled: no" "$src_ts" && ok "installation en cours : sa pause n'est pas levée" || ko "pause levée pendant une installation"
dans flock /run/fullclear/installation.lock true; passage || true
[ "$(etat resultat)" = ok ] && ! etat detail | grep "sans réponse" >/dev/null && dans grep -qx "Enabled: yes" "$src_ts" && ok "passage suivant : dépôt lu, plus rien à signaler" || ko "après la panne ($(etat detail))"

echo "Clé de Tailscale remplacée par celle d'un autre : refusée, le reste appliqué, dit dans l'état"
python3 tests/cle-piegee.py - "$travail/intrus.gpg"; dans tee /root/intrus.gpg < "$travail/intrus.gpg" >/dev/null
dans sh -c 'cp /etc/fullclear/options.yml /root/options.avant; echo "base_vpn_cle_url: file:///root/intrus.gpg" >> /etc/fullclear/options.yml; touch -d "31 days ago" /usr/share/keyrings/tailscale-archive-keyring.gpg; rm /usr/share/applications/fullclear-odoo.desktop'
avant="$(dans sha256sum /usr/share/keyrings/tailscale-archive-keyring.gpg)"
passage && ko "dépôt refusé : le passage aurait dû finir en échec" || { [ "$(etat resultat)" = echec ] && etat detail | grep "dépôt refusé (pas une panne) : tailscale : clé d'une autre empreinte" >/dev/null && ok "état : echec, « $(etat detail | cut -c1-120) »" || ko "état ($(etat resultat) : $(etat detail))"; }
[ -n "$(nom_odoo)" ] && [ "$(dans sha256sum /usr/share/keyrings/tailscale-archive-keyring.gpg)" = "$avant" ] && dans grep -qx "Enabled: yes" "$src_ts" && dans systemctl is-active -q tailscaled && ok "le reste est appliqué (raccourci reposé) ; bonne clé gardée, source remise, Tailscale en marche" || ko "après un dépôt refusé"
dans cp /root/options.avant /etc/fullclear/options.yml; passage && [ "$(etat resultat)" = ok ] && ok "cause levée : passage réussi" || ko "passage après le refus ($(etat detail))"

echo "verifier-poste.sh : section mise à jour automatique"
dans systemctl start fullclear-ansible-pull.timer
docker cp tests/verifier-poste.sh poste-pull:/root/verifier-poste.sh
dans bash /root/verifier-poste.sh > "$travail/verif.txt" 2>&1 || true
sed -n '/^Mise à jour automatique signée/,/^$/p' "$travail/verif.txt" | sed 's/^/    /'
sed -n '/^Mise à jour automatique signée/,/^$/p' "$travail/verif.txt" | grep -q "ÉCHEC" && ko "verifier-poste : section mise à jour" || ok "verifier-poste : section mise à jour"

echo
if [ "$echecs" -eq 0 ]; then echo "Essai mise à jour automatique : tous les contrôles sont passés."; else echo "Essai mise à jour automatique : $echecs contrôle(s) en échec."; fi
exit "$echecs"
