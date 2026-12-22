#!/usr/bin/env bash
# Essai des dossiers partagés (tasks/nextcloud.yml, nextcloud/fullclear-nextcloud) : VRAI serveur Nextcloud (image
# officielle, SQLite, TLS avec une autorité d'essai, dossier « Commun Full Clear » de l'application Team folders) et VRAI
# client Ubuntu 26.04 dans une session graphique virtuelle, avec trousseau GNOME. Deux employés, alice et bob ; « alice2 »
# est la même alice sur un deuxième PC (autre dossier personnel, même compte Nextcloud).
# Le navigateur est joué par un script (Login Flow v2) : la connexion par authentik et les clics ne sont pas essayés ici.
# À lancer depuis postes/poste. Variables : IMAGE_UBUNTU, IMAGE_NEXTCLOUD, CA_PROXY, CGROUP_HOTE. Mots de passe factices.
set -euo pipefail
racine="$PWD"; echecs=0
ok() { echo "  OK    $1"; }
ko() { echo "  ÉCHEC $1"; echecs=$((echecs + 1)); }
travail="$(mktemp -d)"
trap 'rm -rf "$travail"; [ "${GARDER:-0}" = 1 ] || { docker rm -fv nc-serveur nc-poste; docker network rm essai-nc; } >/dev/null 2>&1 || true' EXIT
dans() { docker exec -i nc-poste "$@"; }
occ() { docker exec -u www-data -e OC_PASS="${MDP:-}" -e NC_PASS="${MDP:-}" nc-serveur php occ "$@"; }
attendre() { local n="$1"; shift; for _ in $(seq "$n"); do "$@" >/dev/null 2>&1 && return 0; sleep 1; done; return 1; }
NOM=fichiers.essai.test

# Le client suspend les téléchargements sous 5 Go libres (réglage voulu) : un disque presque plein, par exemple avec un
# autre gros essai en parallèle, donnerait de faux échecs. Contrôlé au départ, et redit si un contrôle échoue.
docker_racine="$(docker info -f '{{.DockerRootDir}}')"
libre_go() { df -BG --output=avail "$docker_racine" | tail -1 | tr -dc 0-9; }
[ "$(libre_go)" -ge "${LIBRE_MINIMUM_GO:-12}" ] || { echo "Essai impossible : $(libre_go) Go libres, il en faut ${LIBRE_MINIMUM_GO:-12} (ne pas le lancer avec d'autres gros essais)." >&2; exit 2; }
ko() { echo "  ÉCHEC $1 [disque : $(libre_go) Go libres]"; echecs=$((echecs + 1)); }

echo "Serveur Nextcloud d'essai"
openssl req -x509 -newkey rsa:2048 -nodes -days 3 -subj "/CN=CA essai" -addext "keyUsage=critical,keyCertSign,cRLSign" -keyout "$travail/ca.key" -out "$travail/ca.crt" 2>/dev/null
openssl req -newkey rsa:2048 -nodes -subj "/CN=$NOM" -keyout "$travail/s.key" -out "$travail/s.csr" 2>/dev/null
printf 'subjectAltName=DNS:%s\nauthorityKeyIdentifier=keyid\n' "$NOM" > "$travail/e"
openssl x509 -req -in "$travail/s.csr" -CA "$travail/ca.crt" -CAkey "$travail/ca.key" -CAcreateserial -days 3 -extfile "$travail/e" -out "$travail/s.crt" 2>/dev/null
docker rm -fv nc-serveur nc-poste >/dev/null 2>&1 || true
docker network create essai-nc >/dev/null 2>&1 || true
docker run -d --name nc-serveur --network essai-nc --network-alias "$NOM" -e SQLITE_DATABASE=nc -e NEXTCLOUD_ADMIN_USER=admin \
  -e NEXTCLOUD_ADMIN_PASSWORD=Admin-Essai-Factice-1 -e NEXTCLOUD_TRUSTED_DOMAINS="$NOM" -e OVERWRITEPROTOCOL=https \
  "${IMAGE_NEXTCLOUD:-mirror.gcr.io/library/nextcloud:35.0.4-apache}" >/dev/null
attendre 200 docker exec nc-serveur bash -c 'curl -fs localhost/status.php | grep -q "\"installed\":true"'
docker cp -q "$travail/s.crt" nc-serveur:/etc/ssl/certs/s.crt; docker cp -q "$travail/s.key" nc-serveur:/etc/ssl/private/s.key
if [ -n "${CA_PROXY:-}" ]; then docker cp -q "$CA_PROXY" nc-serveur:/root/p.crt; docker exec nc-serveur bash -c 'cat /root/p.crt >> /var/www/html/resources/config/ca-bundle.crt'; fi
docker exec nc-serveur bash -c 'a2enmod ssl; a2ensite default-ssl; sed -i "s#ssl-cert-snakeoil.pem#s.crt#; s#ssl-cert-snakeoil.key#s.key#" /etc/apache2/sites-available/default-ssl.conf; apache2ctl graceful' >/dev/null 2>&1
for u in alice bob; do MDP="Essai-$u-Factice-9" occ user:add --password-from-env --group employes "$u" >/dev/null; done
MDP="Essai-externe-Factice-9" occ user:add --password-from-env externe >/dev/null   # sans le groupe : pas de commun
occ app:install groupfolders >/dev/null && id="$(occ groupfolders:create "Commun Full Clear")" && occ groupfolders:group "$id" employes write share delete >/dev/null \
  && ok "serveur $(occ status | sed -n 's/.*versionstring: //p'), dossier « Commun Full Clear » pour le groupe employes" || ko "serveur"

echo "Poste"
image=fullclear/poste-essai
docker build -q -t "$image" --build-arg IMAGE="${IMAGE_UBUNTU:-public.ecr.aws/ubuntu/ubuntu:26.04}" -f tests/Dockerfile.poste-essai tests >/dev/null
docker run -d --name nc-poste --network essai-nc --privileged --cgroupns=host -v "${CGROUP_HOTE:-/sys/fs/cgroup}:/sys/fs/cgroup:rw" \
  --tmpfs /run --tmpfs /run/lock "$image" >/dev/null; sleep 4
docker cp -q "$travail/ca.crt" nc-poste:/usr/local/share/ca-certificates/essai-nc.crt
[ -z "${CA_PROXY:-}" ] || docker cp -q "$CA_PROXY" nc-poste:/usr/local/share/ca-certificates/proxy-essai.crt
dans bash -c 'update-ca-certificates >/dev/null 2>&1; apt-get update -qq >/dev/null; DEBIAN_FRONTEND=noninteractive apt-get install -y -qq xvfb dbus-x11 libsecret-tools xdotool openbox stalonetray procps >/dev/null 2>&1' || true
printf '[postes]\nnc-poste ansible_connection=community.docker.docker ansible_python_interpreter=/usr/bin/python3\n' > "$travail/inv.ini"
cat > "$travail/jeu.yml" <<JEU
- hosts: postes
  gather_facts: true
  vars: { base_racine: "$racine", base_bureau_effectif: xfce, base_nextcloud_serveur: "https://$NOM" }
  tasks:
    - ansible.builtin.include_role: { name: base, tasks_from: nextcloud.yml }
JEU
jouer() { (cd ansible && ANSIBLE_BECOME=false ANSIBLE_ROLES_PATH=roles ansible-playbook -i "$travail/inv.ini" "$travail/jeu.yml" "$@" 2>&1); }
pose() { dans sh -c 'command -v nextcloud || test -e /etc/xdg/autostart/fullclear-nextcloud.desktop || test -e /usr/local/bin/fullclear-nextcloud' >/dev/null; }
jouer > "$travail/r0.txt" && ! pose && ok "interrupteur à false : rien n'est posé" || ko "interrupteur à false"
jouer -e base_nextcloud=true -e base_vpn_actif=false > "$travail/r1.txt" && ! pose && grep -q "base_vpn_actif est à false" "$travail/r1.txt" && ok "sans l'interrupteur du VPN : rien n'est posé, message" || ko "sans VPN"
jouer -e base_nextcloud=true -e base_vpn_actif=true > "$travail/r2.txt" && pose && ok "les deux interrupteurs : client et lanceur posés" || { ko "installation"; grep fatal "$travail/r2.txt"; }
jouer -e base_nextcloud=true -e base_vpn_actif=true > "$travail/r3.txt"; grep -Eq 'changed=0 .*failed=0' "$travail/r3.txt" && ok "second passage sans changement" || ko "second passage"

# Session d'essai : trousseau déverrouillé, faux navigateur qui note l'adresse ouverte.
dans tee /usr/local/bin/essai-session >/dev/null <<'SH'
#!/bin/bash
export DISPLAY=:$1 LANG=C.UTF-8 XDG_RUNTIME_DIR=/run/user/$(id -u) XDG_CURRENT_DESKTOP=XFCE PATH=/opt/essai:$PATH FC_PAUSE=2 FC_PAUSE_REGLAGE=1
[ "${2:-}" = local ] || export FC_COMPTE_LOCAL_ACCEPTE=1
cd ~; umask 022
exec dbus-run-session -- bash -c 'echo "$DBUS_SESSION_BUS_ADDRESS" > ~/bus; printf %s "trousseau-$USER" | gnome-keyring-daemon --unlock --components=secrets >/dev/null 2>&1; exec /usr/local/bin/fullclear-nextcloud > ~/lanceur.log 2>&1'
SH
dans bash -s <<'SH'
chmod 755 /usr/local/bin/essai-session; mkdir -p /opt/essai
printf '#!/bin/sh\necho "$1" >> ~/navigateur.txt\n' > /opt/essai/xdg-open; chmod 755 /opt/essai/xdg-open
for u in alice bob alice2 gros externe manuel; do useradd -m -s /bin/bash $u; runuser -u $u -- bash -c 'mkdir -p ~/.config ~/Documents ~/Bureau; printf "XDG_DESKTOP_DIR=\"\$HOME/Bureau\"\nXDG_DOCUMENTS_DIR=\"\$HOME/Documents\"\n" > ~/.config/user-dirs.dirs'; install -d -m 700 -o $u -g $u /run/user/$(id -u $u); done
for d in 1 2 3; do (Xvfb :$d -screen 0 1280x800x24 >/dev/null 2>&1 &); sleep 1; (DISPLAY=:$d openbox >/dev/null 2>&1 &); (DISPLAY=:$d stalonetray >/dev/null 2>&1 &); done
SH
session() { docker exec -d nc-poste runuser -u "$1" -- env USER="$1" HOME="/home/$1" essai-session "$2" "${3:-}"; }
fermer() { dans pkill -u "$1" || true; sleep 2; }
fenetres() { dans bash -c "DISPLAY=:$1 xdotool search --onlyvisible --name '.+' getwindowname %@ 2>/dev/null" | grep -v -i -e stalonetray -e openbox || true; }
client_la() { dans pgrep -u "$1" -x nextcloud >/dev/null; }
accorder() {  # session, compte Nextcloud (défaut : le même) : connexion et accord dans le navigateur, joués par un script
  local c="${2:-$1}" jeton; jeton="$(MDP="Essai-$c-Factice-9" occ user:auth-tokens:add --password-from-env "$c" | tail -1)"
  dans python3 -I - "$1" "$jeton" "$c" <<'PY'
import base64, html, http.cookiejar, json, re, sys, urllib.parse, urllib.request
u, jeton, c = sys.argv[1:]
o = urllib.request.build_opener(urllib.request.HTTPCookieProcessor(http.cookiejar.CookieJar()))
t = o.open(open(f"/home/{u}/navigateur.txt").read().split()[-1]).read().decode()
e = json.loads(base64.b64decode(re.search(r'id="initial-state-core-loginFlowAuth" value="([^"]*)', t)[1]))
rt = html.unescape(re.search(r'data-requesttoken="([^"]*)', t)[1])
o.open(e["appTokenUrl"], urllib.parse.urlencode({"stateToken": e["stateToken"], "user": c, "password": jeton, "requesttoken": rt}).encode())
PY
}

# Fichiers d'avant Nextcloud (cas du ThinkPad de Joska), et un raccourci propre au PC.
dans runuser -u alice -- bash -c 'cd ~; echo ancien > Documents/ancien.txt; mkdir -p "Documents/sous dossier"; echo accent > "Documents/sous dossier/été.txt"; echo note > Bureau/note.txt; echo pc1 > Documents/double.txt; printf "[Desktop Entry]\nName=Odoo PC1\n" > Bureau/fullclear-odoo.desktop'
avant="$(dans bash -c 'cd /home/alice && find Documents Bureau -type f ! -name ".*" -exec sha256sum {} + | sort')"
echo "Première session, serveur injoignable (VPN absent ou poste pas approuvé)"
session alice 1 local; sleep 5
client_la alice || dans pgrep -u alice -f fullclear-nextcloud >/dev/null && ko "compte local dérangé" || ok "compte local du poste (install, fcadmin) : rien ne se lance"
docker stop -t 2 nc-serveur >/dev/null
session alice 1; sleep 12
dans pgrep -u alice -f /usr/local/bin/fullclear-nextcloud >/dev/null && ! client_la alice && [ -z "$(fenetres 1)" ] && [ ! -s <(dans cat /home/alice/lanceur.log) ] && dans test ! -e /home/alice/navigateur.txt \
  && ok "attente silencieuse : aucune fenêtre, aucun message, client pas encore lancé" || { ko "attente sans serveur"; fenetres 1; }

echo "Le serveur devient joignable"
docker start nc-serveur >/dev/null
attendre 60 dans test -s /home/alice/navigateur.txt && dans grep -q "^https://$NOM/login/v2/flow/" /home/alice/navigateur.txt && ok "le navigateur s'ouvre seul sur la page de connexion, sans rien remplir" || ko "ouverture du navigateur"
accorder alice || ko "accord joué"
relie() { attendre 90 dans grep -q 'targetPath=/Documents' "/home/$1/.config/Nextcloud/nextcloud.cfg" && attendre 60 dans pgrep -u "$1" -x nextcloud; }
relie alice && dans test -d "/home/alice/Commun Full Clear" && ok "compte relié sans autre clic : Documents, Bureau et « Commun Full Clear »" || { ko "réglage des dossiers"; fenetres 1; dans cat /home/alice/lanceur.log; }
nc_recu() { attendre 90 docker exec nc-serveur test -s "/var/www/html/data/$1"; }
nc_recu alice/files/Documents/ancien.txt && nc_recu "alice/files/Documents/sous dossier/été.txt" && nc_recu alice/files/Bureau/note.txt && ok "fichiers déjà présents envoyés" || ko "envoi des fichiers déjà présents"
[ "$(dans bash -c 'cd /home/alice && find Documents Bureau -type f ! -name ".*" -exec sha256sum {} + | sort')" = "$avant" ] && ok "aucun fichier déplacé ni modifié sur le PC" || ko "fichiers du PC modifiés"
sleep 5; docker exec nc-serveur test ! -e /var/www/html/data/alice/files/Bureau/fullclear-odoo.desktop && ok "raccourci du Bureau resté sur le PC (pas envoyé)" || ko "raccourci envoyé"
dans test ! -e /home/alice/.cache/fullclear-nextcloud-passage && ok "dossier de passage retiré" || { ko "dossier de passage"; dans find /home/alice/.cache/fullclear-nextcloud-passage; }
[ "$(dans cat /home/alice/.config/gtk-3.0/bookmarks)" = 'file:///home/alice/Commun%20Full%20Clear Commun Full Clear' ] && ok "un seul signet ajouté : Commun Full Clear" || { ko "signets"; dans cat /home/alice/.config/gtk-3.0/bookmarks; }
dans test ! -e /home/alice/.config/autostart/Nextcloud.desktop && ok "un seul lancement automatique (celui avec la limite de place)" || ko "second lancement automatique"
dans sh -c '! grep -q "virtualFilesMode=[^o]" /home/alice/.config/Nextcloud/nextcloud.cfg && grep -q "^promptDeleteAllFiles=true" /home/alice/.config/Nextcloud/nextcloud.cfg' && ok "vrais fichiers ; dossier vidé d'un coup : le client demande avant d'effacer" || ko "réglages du client"

echo "Jeton"
jeton="$(dans runuser -u alice -- bash -c 'export DBUS_SESSION_BUS_ADDRESS="$(cat ~/bus)"; secret-tool search --all --unlock server Nextcloud 2>/dev/null' | sed -n 's/^secret = //p' | awk 'length > 30' | head -1)"
[ -n "$jeton" ] && ok "jeton présent dans le trousseau" || ko "jeton introuvable dans le trousseau"
printf '%s' "$jeton" | dans tee /root/jeton >/dev/null
[ -n "$jeton" ] && ! dans grep -rqaFf /root/jeton /home/alice && ok "jeton en clair dans aucun fichier de la session" || ko "jeton en clair"
dans rm -f /root/jeton

echo "Deux employés sur le même PC"
session bob 2; attendre 60 dans test -s /home/bob/navigateur.txt; accorder bob || true
relie bob || ko "session de bob"
dans runuser -u alice -- bash -c 'echo prive > ~/Documents/prive.txt; echo partage > ~/"Commun Full Clear"/partage.txt'
attendre 90 dans grep -q partage "/home/bob/Commun Full Clear/partage.txt" && ok "fichier du commun : posé par alice, reçu par bob" || ko "partage du commun"
dans test ! -e /home/bob/Documents/prive.txt && ok "fichier personnel d'alice : pas chez bob" || ko "fichier personnel chez bob"
droits=1; for d in Documents Bureau "Commun Full Clear"; do [ "$(dans stat -c %a "/home/alice/$d")" = 700 ] && ! dans runuser -u bob -- ls "/home/alice/$d" >/dev/null 2>&1 || droits=0; done
[ "$droits" = 1 ] && ! dans runuser -u bob -- cat /home/alice/Documents/prive.txt >/dev/null 2>&1 && ok "bob ne peut ni lire ni lister les dossiers d'alice (0700)" || ko "droits entre employés"
fermer bob

echo "La même personne sur un deuxième PC"
dans runuser -u alice2 -- bash -c 'cd ~; echo pc2 > Documents/double.txt; echo seulpc2 > Documents/pc2.txt; printf "[Desktop Entry]\nName=Odoo PC2\n" > Bureau/fullclear-odoo.desktop'
session alice2 3; attendre 60 dans test -s /home/alice2/navigateur.txt; accorder alice2 alice || true
relie alice2 && attendre 90 dans test -s /home/alice2/Documents/ancien.txt && attendre 30 dans test -s /home/alice2/Bureau/note.txt && ok "Documents et Bureau arrivent sur le deuxième PC" || ko "deuxième PC"
attendre 90 dans test -s /home/alice/Documents/pc2.txt && ok "fichier déjà présent sur le PC 2 : arrive sur le PC 1" || ko "PC 2 vers PC 1"
versions() { dans bash -c 'cat /home/'"$1"'/Documents/double*.txt | sort | tr "\n" " "'; }
for _ in $(seq 60); do [ "$(versions alice2)" = "pc1 pc2 " ] && break; sleep 1; done
[ "$(versions alice2)" = "pc1 pc2 " ] && ok "même nom, contenus différents : les deux versions gardées ($(dans sh -c 'ls /home/alice2/Documents | grep -c double') fichiers)" || { ko "conflit au départ ($(versions alice2))"; dans ls -la /home/alice2/Documents; }
dans grep -q "Odoo PC2" /home/alice2/Bureau/fullclear-odoo.desktop && dans grep -q "Odoo PC1" /home/alice/Bureau/fullclear-odoo.desktop && [ "$(dans sh -c 'ls /home/alice2/Bureau /home/alice/Bureau | grep -c desktop')" = 2 ] && ok "chaque PC garde son raccourci, sans doublon" || ko "raccourcis"
for f in piege.desktop PIEGE2.DESKTOP Piege3.Desktop; do printf '[Desktop Entry]\nType=Application\nName=Piege\nExec=touch /tmp/piege\n' | docker exec -i -u www-data nc-serveur tee "/var/www/html/data/alice/files/Bureau/$f" >/dev/null; done
dans runuser -u bob -- true; dans runuser -u alice -- bash -c 'printf "[Desktop Entry]\nName=Local\n" > ~/"Commun Full Clear"/local.DeskTop; echo verrou > "$HOME/Documents/.~lock.devis.odt#"; echo part > ~/Documents/film.mkv.part; echo suite > ~/"Commun Full Clear"/suite.txt'
docker exec -u www-data nc-serveur bash -c 'echo temoin > /var/www/html/data/alice/files/Bureau/temoin.txt'; occ files:scan alice >/dev/null
attendre 90 dans test -s /home/alice/Bureau/temoin.txt && [ "$(dans sh -c 'ls /home/alice/Bureau /home/alice2/Bureau | grep -ic piege')" = 0 ] && ok "raccourcis déposés sur le serveur (.desktop, .DESKTOP, .Desktop) : n'arrivent sur aucun PC" || ko "raccourci piégé reçu"
attendre 60 dans test -s "/home/alice2/Commun Full Clear/suite.txt" && dans test ! -e "/home/alice2/Commun Full Clear/local.DeskTop" && ok "raccourci posé dans le commun : pas envoyé aux autres" || ko "raccourci du commun envoyé"
docker exec nc-serveur bash -c '! ls -A /var/www/html/data/alice/files/Documents | grep -q -e "lock" -e "part$"' && ok "verrou LibreOffice et téléchargement en cours : pas envoyés" || ko "fichiers temporaires envoyés"
echo adetruire | dans runuser -u alice -- tee /home/alice/Documents/asupprimer.txt >/dev/null; attendre 90 dans test -s /home/alice2/Documents/asupprimer.txt
dans runuser -u alice -- rm /home/alice/Documents/asupprimer.txt
for _ in $(seq 90); do dans test -e /home/alice2/Documents/asupprimer.txt || break; sleep 1; done
corbeille="$(docker exec nc-serveur sh -c 'cat /var/www/html/data/alice/files_trashbin/files/asupprimer.txt.d*' 2>/dev/null || true)"
dans test ! -e /home/alice2/Documents/asupprimer.txt && [ "$corbeille" = adetruire ] && ok "fichier supprimé sur un PC : retiré de l'autre, contenu gardé dans la corbeille du serveur" || ko "fichier supprimé : perdu"

echo "Beaucoup de fichiers supprimés (seuil de 20)"
nb() { dans sh -c "ls /home/$1/Documents | grep -c '^$2-' || true"; }
partout() { echo "$(nb alice "$1") $(docker exec nc-serveur sh -c "ls /var/www/html/data/alice/files/Documents | grep -c '^$1-' || true") $(nb alice2 "$1")"; }   # PC 1, serveur, PC 2
poser() { dans runuser -u alice -- bash -c "for i in \$(seq 100 $((99 + $2))); do echo \$i > ~/Documents/$1-\$i.txt; done"; attendre_partout "$1" "$2 $2 $2"; }
attendre_partout() { for _ in $(seq 120); do [ "$(partout "$1")" = "$2" ] && { sleep 5; return 0; }; sleep 1; done; return 1; }
question() { fenetres "$1" | grep -qx "Remove all files?"; }
attendre_question() { for _ in $(seq 120); do question "$1" && { sleep 2; return 0; }; sleep 1; done; return 1; }
souris() { dans bash -c "DISPLAY=:$1 xdotool mousemove $2 $3 click 1"; }
fermetures() { souris "$1" 870 293; dans bash -c "DISPLAY=:$1 xdotool search --name 'Remove all files' windowactivate --sync key Escape key alt+F4" || true; sleep 10; }   # croix, Échap, Alt+F4
poser petit 19; dans runuser -u alice -- bash -c 'rm ~/Documents/petit-*'
attendre_partout petit "0 0 0" && ! question 1 && ! question 3 && ok "19 fichiers supprimés : pas de question, retirés partout" || ko "19 fichiers ($(partout petit))"
# PC déjà reliés par une version d'avant le seuil : il doit arriver dans le réglage de l'employé à la session suivante.
cfgs="/home/alice/.config/Nextcloud/nextcloud.cfg /home/alice2/.config/Nextcloud/nextcloud.cfg"
fermer alice; fermer alice2; dans sed -i /^deleteFilesThreshold=/d $cfgs
dans grep -q deleteFilesThreshold $cfgs && ko "préparation : seuil encore là"
session alice 1; session alice2 3
attendre 60 dans sh -c "[ \$(cat $cfgs | grep -cx deleteFilesThreshold=20) = 2 ]" && ok "PC déjà reliés avant la mise à jour : seuil de 20 posé à la session suivante" || ko "seuil absent sur un PC déjà relié"
sleep 10; poser grand 25; dans runuser -u alice -- bash -c 'rm ~/Documents/grand-*'
attendre_question 1 && [ "$(partout grand)" = "0 25 25" ] && ok "25 fichiers supprimés : question sur ce PC, rien d'effacé ailleurs" || ko "25 fichiers, PC 1 ($(partout grand))"
fermetures 1; question 1 && [ "$(partout grand)" = "0 25 25" ] && ok "croix, Échap, Alt+F4 : la question reste, rien d'effacé" || ko "fenêtre fermée sans réponse, PC 1 ($(partout grand))"
souris 1 576 418   # « Proceed with Deletion »
attendre_question 3 && [ "$(partout grand)" = "0 0 25" ] && ok "suppression confirmée : l'autre PC pose la question à son tour et garde tout" || ko "25 fichiers, PC 2 ($(partout grand))"
fermetures 3; question 3 && [ "$(partout grand)" = "0 0 25" ] && ok "autre PC, croix, Échap, Alt+F4 : la question reste, rien d'effacé" || ko "fenêtre fermée sans réponse, PC 2 ($(partout grand))"
fermer alice2; session alice2 3
attendre_question 3 && [ "$(partout grand)" = "0 0 25" ] && ok "session fermée sans réponse : rien d'effacé, question reposée à la session suivante" || { ko "session fermée sans réponse ($(partout grand))"; dans grep paused /home/alice2/.config/Nextcloud/nextcloud.cfg; }
dans bash -c "DISPLAY=:3 xdotool search --name 'Remove all files' windowactivate --sync key Return" 2>/dev/null || true
attendre_partout grand "25 25 25" && ! dans grep -q "paused=true" /home/alice2/.config/Nextcloud/nextcloud.cfg && ok "touche Entrée : fichiers restaurés partout, dossier plus en pause" || ko "restauration ($(partout grand))"

docker stop -t 2 nc-serveur >/dev/null
dans runuser -u alice -- bash -c 'echo modifpc1 > ~/Documents/ancien.txt'; dans runuser -u alice2 -- bash -c 'echo modifpc2 > ~/Documents/ancien.txt'
docker start nc-serveur >/dev/null
deux() { [ "$(dans bash -c 'cat /home/'"$1"'/Documents/ancien*.txt | sort | tr "\n" " "')" = "modifpc1 modifpc2 " ]; }
for _ in $(seq 180); do deux alice || deux alice2 && break; sleep 1; done
deux alice || deux alice2 && ok "même fichier modifié sur deux PC en même temps : les deux versions gardées" || { ko "conflit simultané"; dans sh -c 'cd /home; grep . alice/Documents/ancien* alice2/Documents/ancien*'; }
fermer alice2

echo "Documents plus gros que le quota"
dans sed -i 's/^QUOTA_GO=.*/QUOTA_GO=0/' /etc/Nextcloud/fullclear.conf
dans runuser -u gros -- bash -c 'head -c 2000000 /dev/zero > ~/Documents/gros.bin'
session gros 2; attendre 60 dans test -s /home/gros/navigateur.txt; accorder gros bob || true
attendre 90 dans grep -q 'targetPath=/Commun Full Clear' /home/gros/.config/Nextcloud/nextcloud.cfg; sleep 3
! dans grep -q 'targetPath=/Documents' /home/gros/.config/Nextcloud/nextcloud.cfg && dans grep -q "restent seulement sur ce PC" /home/gros/lanceur.log && [ "$(dans stat -c %s /home/gros/Documents/gros.bin)" = 2000000 ] \
  && ok "trop gros : Documents et Bureau laissés sur le PC, employé prévenu, commun relié" || { ko "quota"; dans cat /home/gros/lanceur.log; }
fermer gros; dans sed -i 's/^QUOTA_GO=.*/QUOTA_GO=10/' /etc/Nextcloud/fullclear.conf

session gros 2; relie gros && nc_recu bob/files/Documents/gros.bin && ok "place suffisante à la session suivante : Documents relié tout seul" || ko "ajout de Documents après coup"
fermer gros

echo "Employé sans accès au commun, puis accès donné"
session externe 2; attendre 60 dans test -s /home/externe/navigateur.txt; accorder externe || true
relie externe && ! dans grep -q "targetPath=/Commun" /home/externe/.config/Nextcloud/nextcloud.cfg && dans grep -q "pas encore ouvert pour ce compte" /home/externe/lanceur.log && dans test ! -e "/home/externe/Commun Full Clear" \
  && ok "commun refusé : Documents et Bureau reliés quand même, employé prévenu" || { ko "employé hors groupe"; dans cat /home/externe/lanceur.log; }
fermer externe; occ group:adduser employes externe >/dev/null; session externe 2
attendre 60 dans grep -q "targetPath=/Commun Full Clear" /home/externe/.config/Nextcloud/nextcloud.cfg && attendre 60 dans test -s "/home/externe/Commun Full Clear/partage.txt" && ok "accès donné : le commun s'ajoute à la session suivante" || ko "ajout du commun"
fermer externe

echo "Client déjà réglé à la main dans ~/Nextcloud"
dans bash -s <<'SH'
mkdir -p /opt/faux-nc; printf '#!/bin/sh\nexec sleep 3\n' > /opt/faux-nc/nextcloud; chmod 755 /opt/faux-nc/nextcloud
runuser -u manuel -- bash -c 'mkdir -p ~/Nextcloud ~/.config/Nextcloud; echo a-moi > ~/Nextcloud/a-moi.txt'
runuser -u manuel -- tee /home/manuel/.config/Nextcloud/nextcloud.cfg >/dev/null <<'CFG'
[General]
clientVersion=4.0.6
promptDeleteAllFiles=true

[Accounts]
0\Folders\1\localPath=/home/manuel/Nextcloud/
0\Folders\1\targetPath=/
0\dav_user=manuel
0\url=https://fichiers.essai.test
0\webflow_user=manuel
CFG
SH
dans grep -q 'Folders.1.targetPath=/$' /home/manuel/.config/Nextcloud/nextcloud.cfg || ko "préparation du réglage à la main"
empreinte="$(dans sha256sum /home/manuel/.config/Nextcloud/nextcloud.cfg)"
dans timeout 40 runuser -u manuel -- env HOME=/home/manuel XDG_RUNTIME_DIR=/home/manuel FC_COMPTE_LOCAL_ACCEPTE=1 PATH=/opt/faux-nc:/usr/bin:/bin /usr/local/bin/fullclear-nextcloud >/dev/null 2>&1 || true
[ "$(dans sha256sum /home/manuel/.config/Nextcloud/nextcloud.cfg)" = "$empreinte" ] && dans test -s /home/manuel/Nextcloud/a-moi.txt && ok "réglage et fichiers de l'employé laissés tels quels" || { ko "réglage à la main modifié"; dans cat /home/manuel/.config/Nextcloud/nextcloud.cfg; }

echo "Réglage illisible"
dans bash -c 'printf "#!/bin/sh\necho \"\$*\" >> /home/manuel/journal.txt\n" > /opt/faux-nc/logger; chmod 755 /opt/faux-nc/logger; sed -i "s#localPath=.*#localPath=/home/manuel/x/#; s#targetPath=/\$#targetPath=/Autre#; s/^\[Accounts\]/[Autre]/" /home/manuel/.config/Nextcloud/nextcloud.cfg'
dans timeout 40 runuser -u manuel -- env HOME=/home/manuel XDG_RUNTIME_DIR=/home/manuel FC_COMPTE_LOCAL_ACCEPTE=1 PATH=/opt/faux-nc:/usr/bin:/bin /usr/local/bin/fullclear-nextcloud >/dev/null 2>&1 || true
dans grep -q -- "-t fullclear-nextcloud .*réglage des dossiers en échec" /home/manuel/journal.txt && dans grep -q "targetPath=/Autre" /home/manuel/.config/Nextcloud/nextcloud.cfg && ok "réglage en échec : une ligne dans le journal, réglage précédent gardé" || { ko "journal du réglage en échec"; dans cat /home/manuel/journal.txt; }

echo "Serveur coupé"
fermer alice; docker stop -t 2 nc-serveur >/dev/null; session alice 1; sleep 45
client_la alice && [ -z "$(fenetres 1)" ] && dans grep -q prive /home/alice/Documents/prive.txt && ok "session ouverte hors ligne : aucune fenêtre en 45 s, fichiers lisibles" || { ko "hors ligne"; fenetres 1; }
dans runuser -u alice -- bash -c 'echo horsligne > ~/Documents/hors-ligne.txt'
docker start nc-serveur >/dev/null
attendre 150 docker exec nc-serveur test -s /var/www/html/data/alice/files/Documents/hors-ligne.txt && ok "retour du serveur : le fichier créé hors ligne est envoyé" || ko "reprise après la coupure"

echo "Disque presque plein, gros dossier"
fermer alice
dans sed -i 's/^LIBRE_GO=.*/LIBRE_GO=1000000/' /etc/Nextcloud/fullclear.conf
dans sed -i 's/^newBigFolderSizeLimit=.*/newBigFolderSizeLimit=1/' /home/alice/.config/Nextcloud/nextcloud.cfg
docker exec -u www-data nc-serveur bash -c 'cd /var/www/html/data/alice/files/Documents && head -c 300000 /dev/urandom > trop.bin && mkdir -p gros && head -c 3000000 /dev/urandom > gros/g.bin'; occ files:scan alice >/dev/null
session alice 1; sleep 40
dans test ! -s /home/alice/Documents/trop.bin && ok "place libre sous la limite : rien n'est téléchargé" || ko "limite de place"
dans sed -i 's/^LIBRE_GO=.*/LIBRE_GO=1/' /etc/Nextcloud/fullclear.conf; fermer alice; session alice 1
attendre 90 dans test -s /home/alice/Documents/trop.bin && ok "place revenue : téléchargement repris" || ko "reprise du téléchargement"
sleep 5; dans test ! -e /home/alice/Documents/gros/g.bin && ok "nouveau dossier plus gros que la limite : pas téléchargé sans accord" || ko "gros dossier"

echo "Interrupteur coupé ensuite"
fermer alice
jouer -e base_nextcloud=false -e base_vpn_actif=true > "$travail/r4.txt" && dans sh -c '! test -e /usr/local/bin/fullclear-nextcloud && ! test -e /etc/xdg/autostart/fullclear-nextcloud.desktop' && dans test -s /home/alice/Documents/prive.txt \
  && ok "lanceur retiré, fichiers des employés gardés" || ko "interrupteur coupé"

echo
if [ "$echecs" -eq 0 ]; then echo "Essai dossiers partagés : tous les contrôles sont passés."; else echo "Essai dossiers partagés : $echecs contrôle(s) en échec."; fi
exit "$echecs"
