#!/usr/bin/env bash
# Essai de l'installation SANS RÉSEAU (ISO HORS_LIGNE=oui), dans des conteneurs Ubuntu 26.04 avec systemd :
#  1. autoinstall.yaml : geoip coupé, repli offline-install, aucun paquet à télécharger, commande hors ligne ;
#  2. pool local (outils/preparer-paquets.sh), puis hors-ligne/preparer-cible.sh avec le conteneur COUPÉ du réseau :
#     Ansible, curl, git, Clevis installés depuis le pool seul ; règle polkit, menu Wi-Fi, finalisation posés ;
#     sur une ISO sans HORS_LIGNE, seulement le Wi-Fi ;
#  3. premier démarrage sans réseau : rôle base complet depuis le pool (Chrome, LibreOffice, ArtCraft, RustDesk),
#     puis report seul du reste ; finalisation en attente du réseau ; compte « install » utilisable hors ligne ;
#  4. retour du réseau : finalisation rapide (mise à jour signée, VPN), sans relancer le rôle ;
#  5. règle polkit (écrans de connexion et groupe sudo seulement), menu fullclear-wifi (faux nmcli), Wi-Fi de session
#     rendu système par le dispatcher NetworkManager.
# Non essayé ici : le vrai installateur (subiquity), le vrai Wi-Fi, GDM et LightDM, l'initramfs.
# À lancer depuis postes/poste. Variables : IMAGE_UBUNTU, CA_PROXY, CGROUP_HOTE.
set -euo pipefail
racine="$PWD"
echecs=0
ok() { echo "  OK    $1"; }
ko() { echo "  ÉCHEC $1"; echecs=$((echecs + 1)); }
travail="$(mktemp -d)"
trap 'rm -rf "$travail"; [ "${GARDER:-0}" = 1 ] || docker rm -f poste-hl tang-hl >/dev/null 2>&1 || true' EXIT
dans() { docker exec -i poste-hl "$@"; }
IMAGE_BASE="${IMAGE_UBUNTU:-public.ecr.aws/ubuntu/ubuntu:26.04}"
image="fullclear/poste-essai"
docker build -q -t "$image" --build-arg IMAGE="$IMAGE_BASE" -f tests/Dockerfile.poste-essai tests >/dev/null
# BUREAU_ESSAI=xfce : poste avec les vrais paquets de Xubuntu ; sans lui, aucun bureau n'est là et le rôle prend GNOME.
image_poste="$image"
if [ "${BUREAU_ESSAI:-}" = xfce ]; then
  image_poste=essai/xubuntu-bureau
  docker build -q -t "$image_poste" --build-arg IMAGE="$IMAGE_BASE" --build-arg PAQUETS="$(tr '\n' ' ' < tests/paquets-xubuntu.txt)" -f tests/Dockerfile.poste-essai tests >/dev/null
fi
PHRASE="fullclear-installation-temporaire"
SECOURS="essai-cle-secours-hors-ligne-0123456789"
ADMIN_MDP="Essai-Admin-Hors-Ligne-1"
CLE="ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIEssaiEssaiEssaiEssaiEssaiEssaiEssaiEssai1 essai@poste"

echo "1. autoinstall.yaml"
python3 -I - autoinstall.yaml <<'PY' && ok "geoip coupé, repli offline-install, pas de packages, mises à jour de sécurité seulement, ni pilotes ni codecs, commande hors ligne" || ko "autoinstall.yaml"
import sys, yaml
a = yaml.safe_load(open(sys.argv[1]))["autoinstall"]
assert a["apt"]["geoip"] is False, "geoip"
assert a["apt"]["fallback"] == "offline-install", "fallback"
assert "packages" not in a, "packages"
assert not a.get("ssh", {}).get("install-server"), "ssh : openssh-server n'est pas dans l'ISO Xubuntu, l'installateur s'arrête sans réseau"
assert a["updates"] == "security", "updates"
assert a["drivers"]["install"] is False and a["codecs"]["install"] is False, "drivers/codecs"
assert any("hors-ligne/preparer-cible.sh" in c for c in a["late-commands"]), "late-command"
PY

# Chaque paquet installé par apt dans le rôle doit être dans la liste du pool (sauf ceux qui viennent d'ailleurs :
# tailscale, VPN coupé par défaut ; firefox, seulement retiré).
python3 -I - ansible/roles/base/tasks outils/preparer-paquets.sh <<'PY' && ok "tous les paquets apt du rôle sont dans la liste du pool" || ko "paquets du rôle absents du pool"
import pathlib, re, sys, yaml
noms = set()
def parcourir(t):
    if isinstance(t, list):
        for x in t: parcourir(x)
    elif isinstance(t, dict):
        a = t.get("ansible.builtin.apt")
        if isinstance(a, dict) and a.get("state", "present") == "present" and "name" in a:
            n = a["name"]
            for x in (n if isinstance(n, list) else [n]):
                if isinstance(x, str) and "{{" not in x: noms.add(x)
        for v in t.values(): parcourir(v)
for f in pathlib.Path(sys.argv[1]).glob("*.yml"):
    parcourir(yaml.safe_load(f.read_text(encoding="utf-8")))
texte = pathlib.Path(sys.argv[2]).read_text(encoding="utf-8")
listes = re.findall(r"^(?:LISTE|ROLE|SANS_DEPENDANCES)=\((.*?)\)", texte, re.S | re.M)
pool = set(" ".join(listes).split()) | {"google-chrome-stable", "rustdesk", "clevis-initramfs", "clevis-tpm2"}
manque = sorted(noms - pool - {"tailscale"})
if manque:
    print("absents du pool :", manque); sys.exit(1)
PY

echo "2. Pool local et préparation du système installé, sans réseau"
docker network inspect essai-postes >/dev/null 2>&1 || docker network create essai-postes >/dev/null
docker rm -f poste-hl tang-hl >/dev/null 2>&1 || true
for c in tang-hl poste-hl; do
  i="$image"; [ "$c" != poste-hl ] || i="$image_poste"
  docker run -d --name "$c" --network essai-postes --privileged --cgroupns=host \
    -v "${CGROUP_HOTE:-/sys/fs/cgroup}:/sys/fs/cgroup:rw" --tmpfs /run --tmpfs /run/lock "$i" >/dev/null
done
sleep 4
for c in tang-hl poste-hl; do
  if [ -n "${CA_PROXY:-}" ]; then docker exec "$c" mkdir -p /usr/local/share/ca-certificates; docker cp "$CA_PROXY" "$c":/usr/local/share/ca-certificates/proxy-essai.crt; fi
  docker exec "$c" bash -c 'update-ca-certificates >/dev/null 2>&1; apt-get update -qq >/dev/null 2>&1'
done
# Pool : fabriqué comme par preparer-iso.sh (conteneur ubuntu:26.04, réseau ouvert).
mkdir -p "$travail/cdrom/fullclear"
# Pool complet (paquets du rôle, Chrome, RustDesk, 18 ArtCraft : environ 2,5 Go), lu depuis une copie du dossier.
# Fabriqué dans un conteneur à part (comme preparer-iso.sh), pour laisser le poste d'essai sans ces paquets.
docker run --rm -v "$racine:/depot:ro" -v "$travail/cdrom/fullclear:/sortie" ${CA_PROXY:+-v "$CA_PROXY:/usr/local/share/ca-certificates/proxy-essai.crt:ro"} \
  "$IMAGE_BASE" bash -c 'apt-get update -qq >/dev/null && apt-get install -y -qq ca-certificates >/dev/null 2>&1; update-ca-certificates >/dev/null 2>&1
    bash /depot/outils/preparer-paquets.sh /sortie/paquets' > "$travail/pool.txt" 2>&1 \
  && ok "$(tail -1 "$travail/pool.txt")" || { ko "pool"; tail -5 "$travail/pool.txt"; }
empreinte="$(sed -n 's/^Empreinte du pool .* : //p' "$travail/pool.txt")"; complete="$travail/cdrom/fullclear/paquets/LISTE-COMPLETE"
[ -n "$empreinte" ] && [ "$empreinte" = "$(sha256sum "$complete" | cut -d' ' -f1)" ] && grep -q "^openssh-server " "$complete" \
  && ok "empreinte du pool affichée, égale à celle de LISTE-COMPLETE ($(wc -l < "$complete") paquets)" || ko "empreinte du pool ($empreinte)"
rsync -a --exclude tests/ --exclude .git "$racine/" "$travail/cdrom/fullclear/poste/"
docker exec tang-hl bash -c '
  DEBIAN_FRONTEND=noninteractive apt-get install -y -qq tang jose nginx >/dev/null 2>&1; systemctl enable --now tangd.socket >/dev/null 2>&1
  cd /root && openssl req -x509 -newkey rsa:2048 -nodes -days 2 -subj "/CN=Autorite essai" -keyout ca.key -out ca.crt 2>/dev/null
  openssl req -newkey rsa:2048 -nodes -subj "/CN=tang-hl" -keyout s.key -out s.csr 2>/dev/null
  printf "subjectAltName=DNS:tang-hl\n" > e.cnf
  openssl x509 -req -in s.csr -CA ca.crt -CAkey ca.key -CAcreateserial -days 2 -extfile e.cnf -out s.crt 2>/dev/null
  printf "server { listen 443 ssl; ssl_certificate /root/s.crt; ssl_certificate_key /root/s.key; location / { proxy_pass http://127.0.0.1:80; } }\n" > /etc/nginx/sites-enabled/default
  systemctl restart nginx'
thp="$(docker exec tang-hl tang-show-keys 80 | head -1)"
[ -n "$thp" ] && ok "Tang prêt (empreinte $thp)" || ko "Tang prêt"
docker cp tang-hl:/root/ca.crt "$travail/ca-tang.crt" && docker cp "$travail/ca-tang.crt" poste-hl:/usr/local/share/ca-certificates/ca-tang.crt
dans bash -c 'update-ca-certificates >/dev/null 2>&1; apt-get install -y -qq util-linux >/dev/null 2>&1; echo "127.0.0.1 postes.fullclear.be" >> /etc/hosts'
printf 'TANG_URL="https://tang-hl"\nTANG_HOTE="tang-hl"\nTANG_THP="%s"\nHORS_LIGNE="oui"\n' "$thp" > "$travail/cdrom/fullclear/poste/premier-demarrage/tang.conf"
echo 0123456789abcdef0123456789abcdef01234567 > "$travail/cdrom/fullclear/poste/COMMIT"
docker cp "$travail/cdrom" poste-hl:/cdrom
for p in ansible-core curl git clevis clevis-luks jose cryptsetup; do
  dans dpkg -s "$p" >/dev/null 2>&1 && ko "$p déjà présent avant l'essai (l'essai ne prouverait rien)"
done

echo "   Coupure du réseau"
docker network disconnect essai-postes poste-hl
dans bash -c 'ip route show default 2>/dev/null | grep -q .' && ko "le conteneur a encore une route par défaut" || ok "conteneur sans route par défaut"
# ISO sans HORS_LIGNE : rien n'est fait.
sed 's/^HORS_LIGNE=.*/HORS_LIGNE="non"/' "$travail/cdrom/fullclear/poste/premier-demarrage/tang.conf" > "$travail/tang-non.conf"
dans bash -c 'mkdir -p /root/cdrom-non/fullclear && cp -r /cdrom/fullclear/poste /root/cdrom-non/fullclear/ && mkdir -p /root/cible-non'
docker cp "$travail/tang-non.conf" poste-hl:/root/cdrom-non/fullclear/poste/premier-demarrage/tang.conf
dans env FC_SOURCE=/root/cdrom-non/fullclear FC_CIBLE=/root/cible-non FC_EN_CIBLE=env sh /root/cdrom-non/fullclear/poste/hors-ligne/preparer-cible.sh > "$travail/non.txt" 2>&1 \
  && [ "$(dans sh -c 'cd /root/cible-non && find . -type f -o -type l | sort | tr "\n" " "')" = "./etc/NetworkManager/dispatcher.d/90-fullclear-wifi-systeme ./etc/polkit-1/rules.d/50-fullclear-wifi-connexion.rules ./etc/ssh/sshd_config.d/00-fullclear.conf ./etc/systemd/system/fullclear-wifi-console.service ./etc/systemd/system/multi-user.target.wants/fullclear-wifi-console.service ./usr/local/sbin/fullclear-wifi " ] \
  && ok "ISO sans HORS_LIGNE : seulement le Wi-Fi (menu, règle, connexion système), pas de pool ni de finalisation" || { ko "ISO sans HORS_LIGNE"; cat "$travail/non.txt"; dans find /root/cible-non -type f -o -type l; }
# Comme autoinstall.yaml : dossier copié, service du premier démarrage installé et activé, puis preparer-cible.sh.
dans bash -c 'mkdir -p /usr/share/fullclear /etc/fullclear && cp -r /cdrom/fullclear/poste /usr/share/fullclear/poste && chmod 700 /etc/fullclear
  cp /cdrom/fullclear/poste/premier-demarrage/fullclear-premier-demarrage.service /etc/systemd/system/
  touch /etc/fullclear/premier-demarrage; systemctl enable fullclear-premier-demarrage.service >/dev/null 2>&1'
debut=$(date +%s)
if dans env FC_PAS_COPIE=1 FC_CIBLE=/ FC_EN_CIBLE=env sh /cdrom/fullclear/poste/hors-ligne/preparer-cible.sh > "$travail/cible.txt" 2>&1; then
  ok "preparer-cible.sh sans réseau en $(( $(date +%s) - debut )) s"
else ko "preparer-cible.sh"; tail -15 "$travail/cible.txt"; fi
grep -q "fullclear : copie des logiciels de la clé sur le disque, [0-9]* Mo" "$travail/cible.txt" && grep -q "copie des logiciels terminée" "$travail/cible.txt" && grep -qE "copie des logiciels, [0-9]+ Mo sur [0-9]+ Mo" "$travail/cible.txt" \
  && ok "avancement de la copie affiché ($(grep -cE "Mo sur" "$travail/cible.txt") lignes)" || ko "avancement de la copie"
if dans env FC_CIBLE=/root/cible-petite FC_EN_CIBLE=true FC_MARGE_MO=99999999 sh -c 'mkdir -p /root/cible-petite; sh /cdrom/fullclear/poste/hors-ligne/preparer-cible.sh' > "$travail/petit.txt" 2>&1; then ko "disque trop petit accepté"
else grep -q "disque trop petit" "$travail/petit.txt" && ok "disque trop petit : arrêt avec un message clair" || ko "message du disque trop petit"; fi
for p in ansible-core curl git openssh-server clevis clevis-luks clevis-dracut jose cryptsetup; do
  dans dpkg -s "$p" >/dev/null 2>&1 || ko "$p non installé depuis le pool"
done
ok "Ansible, curl, git, serveur SSH, Clevis, jose, cryptsetup installés depuis le pool seul"
[ "$(dans bash -c 'mkdir -p /run/sshd; sshd -T' | grep -cx -e "passwordauthentication no" -e "kbdinteractiveauthentication no" -e "allowgroups sudo")" = 3 ] && ok "SSH : par clé seulement, mot de passe refusé, groupe sudo seulement, avant même le rôle" || ko "réglage SSH avant le rôle"
dans test ! -e /var/cache/fullclear-paquets && ok "copie du pool retirée du système" || ko "copie du pool restée"
dans grep -rqs fullclear-paquets /etc/apt/sources.list /etc/apt/sources.list.d && ko "pool laissé dans les sources apt" || ok "aucune source apt « trusted » laissée sur le poste"
for f in /etc/polkit-1/rules.d/50-fullclear-wifi-connexion.rules /usr/local/sbin/fullclear-wifi /usr/local/sbin/fullclear-finalisation \
         /etc/systemd/system/fullclear-finalisation.service /etc/fullclear/hors-ligne; do
  dans test -e "$f" || ko "$f absent"
done
dans systemctl is-enabled fullclear-wifi-console.service >/dev/null 2>&1 && ok "règle polkit, menu Wi-Fi (console 6 activée), finalisation posés" || ko "console Wi-Fi activée"
dans grep -q network-online /etc/systemd/system/fullclear-premier-demarrage.service && ko "premier démarrage attend encore le réseau" || ok "premier démarrage sans attente de network-online"
for u in fullclear-finalisation.service fullclear-wifi-console.service; do
  dans systemd-analyze verify "/etc/systemd/system/$u" > "$travail/v.txt" 2>&1 || true
  # « Binding to IPv6 » : noyau de la machine d'essai sans IPv6 (ssh.socket d'Ubuntu, lu par verify), pas l'unité.
  grep -v -e "not found" -e "plymouth" -e "Binding to IPv6 address not available since kernel does not support IPv6" "$travail/v.txt" | grep -q . && ko "$u : $(head -2 "$travail/v.txt")" || ok "$u : unité valide"
done

echo "3. Premier démarrage sans réseau : tous les logiciels depuis le pool, puis rien ne bloque"
# Compte d'installation « install » créé par l'installateur (FC_INSTALL_MDP), avec les groupes de subiquity.
dans bash -c "for g in adm cdrom dip lpadmin plugdev sudo users; do getent group \$g >/dev/null || groupadd -r \$g; done
  useradd -m -s /bin/bash -G adm,cdrom,dip,lpadmin,plugdev,sudo,users install && echo 'install:$ADMIN_MDP' | chpasswd"
groupes_avant="$(dans id -nG install | tr ' ' '\n' | sort | tr '\n' ' ')"
dans test -s /var/lib/fullclear/paquets/Packages && ok "pool gardé sur le poste pour le premier démarrage" || ko "pool sur le poste"
debut=$(date +%s)
# Horloge du PC corrigée vers l'arrière avant le premier démarrage : listes de paquets datées dans le futur.
dans sh -c 'mkdir -p /var/lib/apt/periodic; touch -d "+3 hours" /var/lib/apt/periodic/update-success-stamp /var/lib/apt/lists'
dans script -qec "bash /usr/share/fullclear/poste/premier-demarrage/premier-demarrage.sh" /dev/null < /dev/null > "$travail/pd.txt" 2>&1 || true
duree=$(( $(date +%s) - debut ))
grep -q "Logiciels installés." "$travail/pd.txt" && ok "logiciels installés depuis la clé, SANS RÉSEAU, en $duree s" || { ko "installation locale ($duree s)"; tail -8 "$travail/pd.txt"; dans grep -E "fatal|ARRÊT" /var/log/fullclear-installation.log | head -5; }
for p in google-chrome-stable libreoffice-writer libreoffice-l10n-fr rustdesk pdfcraft vectorcraft wordcraft imagemagick unattended-upgrades; do
  dans dpkg -s "$p" >/dev/null 2>&1 || ko "$p non installé"
done
ok "Chrome, LibreOffice FR, RustDesk, ArtCraft (dont PdfCraft), réglages : installés sans réseau"
dans grep -c ' : installé ' /var/log/fullclear-logiciels.log > "$travail/art.txt" 2>/dev/null || true
[ "$(cat "$travail/art.txt")" -ge 18 ] && ok "18 applications ArtCraft installées depuis la clé (empreintes vérifiées)" || ko "ArtCraft : $(cat "$travail/art.txt") installées"
dans dpkg -s firefox >/dev/null 2>&1 && ko "Firefox encore là" || ok "Firefox absent (Chrome seul)"
dans test -s /usr/share/fullclear/images/fond-ecran.png && dans bash -c 'ls /etc/dconf/db/gdm.d/00-fullclear-connexion /etc/lightdm/lightdm.conf.d/50-fullclear.conf 2>/dev/null | grep -q .' \
  && ok "habillage Full Clear appliqué sans réseau (fond d'écran avec le nom du PC, écran de connexion)" || ko "habillage Full Clear"
dans grep -q '^locale' /var/lib/fullclear/finalisation/installation.ok && ok "étape « installation » notée faite en local" || ko "installation.ok"
dans test ! -e /var/lib/fullclear/paquets && ok "pool effacé du poste après l'installation" || ko "pool effacé"
dans grep -rqs "file:" /etc/apt/sources.list /etc/apt/sources.list.d && ko "source apt locale laissée" || ok "sources apt du poste inchangées (aucune source locale « trusted »)"
grep -q "Installation reportée" "$travail/pd.txt" && ok "puis premier démarrage (Tang, annuaire) reporté seul (écran de connexion ensuite)" || { ko "report du premier démarrage"; tail -5 "$travail/pd.txt"; }
if [ "${BUREAU_ESSAI:-}" = xfce ]; then
  dans sh -c 'dpkg -s xfce4-docklike-plugin yaru-theme-gtk yaru-theme-icon fonts-ubuntu >/dev/null 2>&1 && test -s /etc/xdg/xdg-fullclear/xfce4/panel/default.xml && test ! -e /etc/dconf/db/local.d/00-fullclear && [ "$(readlink -f /usr/share/xfce4/backdrops/xubuntu-wallpaper.png)" = /usr/share/fullclear/images/fond-ecran.png ]' \
    && ok "bureau XFCE Full Clear posé sans réseau (dock, thème, police, fond)" || ko "bureau XFCE hors ligne"
fi
dans test -e /etc/fullclear/premier-demarrage && ok "premier démarrage gardé pour plus tard (câble)" || ko "drapeau du premier démarrage"
dans getent passwd fcadmin >/dev/null && ko "fcadmin créé" || ok "aucun compte fcadmin créé (compte install)"
groupes_apres="$(dans id -nG install | tr ' ' '\n' | sort | tr '\n' ' ')"
[ "$groupes_avant" = "$groupes_apres" ] && ok "groupes du compte install inchangés" || ko "groupes install : $groupes_avant -> $groupes_apres"
dans systemctl is-enabled fullclear-finalisation.service >/dev/null 2>&1 && ok "finalisation activée" || ko "finalisation activée"
dans systemctl start --no-block fullclear-finalisation.service; sleep 8
dans grep -q '^resultat=attente' /var/lib/fullclear/finalisation/etat && ok "finalisation en attente du réseau (état lisible)" || ko "état d'attente ($(dans cat /var/lib/fullclear/finalisation/etat 2>&1 | tr '\n' ' '))"
dans runuser -u nobody -- /usr/local/sbin/fullclear-finalisation etat > "$travail/etat.txt" 2>&1 && grep -q "installation  faite (locale" "$travail/etat.txt" \
  && ok "fullclear-finalisation etat lisible sans droits" || { ko "commande d'état"; cat "$travail/etat.txt"; }
{ sleep 3; printf '%s\n' "$ADMIN_MDP"; } | dans runuser -u nobody -- script -qec "su install -c 'id -un'" /dev/null > "$travail/su.txt" 2>&1 || true
grep -q 'install' "$travail/su.txt" && ! grep -q "Authentication failure" "$travail/su.txt" && ok "compte install utilisable hors ligne" || { ko "connexion install hors ligne"; cat "$travail/su.txt"; }
dans systemctl stop fullclear-finalisation.service

echo "4. Premier réseau : seulement la mise à jour signée et le VPN (rapide)"
dans bash -c 'mkdir -p /etc/systemd/system/fullclear-finalisation.service.d && printf "[Service]\nEnvironment=FC_PAUSE_RESEAU=3 FC_PAUSE_ECHEC=15 FC_ESSAIS_MISE_A_JOUR=1\n" > /etc/systemd/system/fullclear-finalisation.service.d/essai.conf; systemctl daemon-reload'
docker network connect essai-postes poste-hl
debut=$(date +%s)
dans systemctl start --no-block fullclear-finalisation.service
for _ in $(seq 120); do dans test -e /var/lib/fullclear/finalisation/termine && break; sleep 2; done
dans test -e /var/lib/fullclear/finalisation/termine && ok "finalisation terminée en $(( $(date +%s) - debut )) s" || { ko "finalisation"; dans cat /var/lib/fullclear/finalisation/historique; }
dans grep -q "installation en-cours" /var/lib/fullclear/finalisation/historique && ko "la finalisation a relancé le rôle" || ok "la finalisation n'a pas relancé le rôle (fait en local)"
dans systemctl is-enabled fullclear-finalisation.service >/dev/null 2>&1 && ko "service désactivé" || ok "service désactivé"

echo "5. Wi-Fi"
docker network connect essai-postes poste-hl 2>/dev/null || true
dans bash -c 'DEBIAN_FRONTEND=noninteractive apt-get install -y -qq --no-install-recommends network-manager >/dev/null 2>&1
  for u in gdm-greeter-2 lightdm marie; do id "$u" >/dev/null 2>&1 || useradd -r -M "$u"; done; systemctl restart polkit 2>/dev/null || true'
for u in gdm-greeter-2 lightdm install marie; do
  pid="$(dans bash -c "runuser -u $u -- sleep 60 >/dev/null 2>&1 & sleep 1; pgrep -u $u -n sleep")"
  if dans pkcheck --action-id org.freedesktop.NetworkManager.settings.modify.system --process "$pid" >/dev/null 2>&1; then r=oui; else r=non; fi
  if dans pkcheck --action-id org.freedesktop.NetworkManager.sleep-wake --process "$pid" >/dev/null 2>&1; then r2=oui; else r2=non; fi
  case "$u" in
    marie) [ "$r" = non ] && ok "$u (employé hors écran de connexion) : pas de connexion système" || ko "$u autorisé" ;;
    *) [ "$r" = oui ] && [ "$r2" = non ] && ok "$u : connexion Wi-Fi système autorisée, rien d'autre" || ko "$u : modify.system=$r sleep-wake=$r2" ;;
  esac
done
cat > "$travail/faux-nmcli" <<'EOF'
#!/bin/bash
echo "$*" >> /root/nmcli.log
case "$*" in
  "-t -f STATE general") echo disconnected ;;
  *"device wifi list"*) printf 'Bureau\\:FC:82:WPA2\nInvites:40:\nBureau\\:FC:30:WPA2\n' ;;
esac
EOF
docker cp "$travail/faux-nmcli" poste-hl:/root/faux-nmcli && dans chmod 755 /root/faux-nmcli
printf '1\nq\n' | dans env FC_NMCLI=/root/faux-nmcli /usr/local/sbin/fullclear-wifi > "$travail/wifi.txt" 2>&1 || true
grep -q "1. Bureau:FC" "$travail/wifi.txt" && grep -q "2. Invites" "$travail/wifi.txt" && ok "menu Wi-Fi : réseaux listés une fois chacun (nom avec « : »)" || { ko "liste Wi-Fi"; cat "$travail/wifi.txt"; }
dans grep -qx -- "--ask device wifi connect Bureau:FC" /root/nmcli.log && ok "connexion par nmcli --ask (mot de passe jamais en argument)" || { ko "appel nmcli"; dans cat /root/nmcli.log; }
dans runuser -u nobody -- /usr/local/sbin/fullclear-wifi >/dev/null 2>&1 && ko "fullclear-wifi accepté sans root" || ok "fullclear-wifi refusé sans root"
# Wi-Fi ouvert dans une session (restreint au compte, mot de passe du trousseau) : rendu système par le dispatcher.
dans test -x /etc/NetworkManager/dispatcher.d/90-fullclear-wifi-systeme && ok "script dispatcher Wi-Fi installé" || ko "dispatcher Wi-Fi absent"
dans bash -c 'printf "[keyfile]\nunmanaged-devices=*\n" > /etc/NetworkManager/conf.d/99-essai.conf; systemctl restart NetworkManager; sleep 3
  nmcli connection add type wifi ifname "*" con-name "Wi-Fi bureau" ssid "Bureau FC" connection.permissions user:install \
    wifi-sec.key-mgmt wpa-psk wifi-sec.psk "Mot de passe Wi-Fi 42" >/dev/null' 2>&1 | tail -2
uuid="$(dans nmcli -g connection.uuid connection show "Wi-Fi bureau" 2>/dev/null)"
dans env CONNECTION_UUID="$uuid" /etc/NetworkManager/dispatcher.d/90-fullclear-wifi-systeme wlan0 up
[ -z "$(dans nmcli -g connection.permissions connection show "$uuid")" ] && ok "Wi-Fi de session rendu disponible pour tout le système" || ko "permissions encore restreintes"
[ "$(dans nmcli -s -g 802-11-wireless-security.psk connection show "$uuid")" = "Mot de passe Wi-Fi 42" ] && ok "mot de passe gardé par le système" || ko "mot de passe Wi-Fi"
dans bash -c "systemctl restart NetworkManager; sleep 3; [ -z \"\$(nmcli -g connection.permissions connection show $uuid)\" ]" && ok "toujours système après redémarrage de NetworkManager (enregistré)" || ko "conversion non enregistrée"
dans journalctl -t fullclear-wifi --no-pager -o cat 2>/dev/null | grep -q "Mot de passe Wi-Fi 42" && ko "mot de passe Wi-Fi dans le journal" || ok "mot de passe Wi-Fi absent du journal"
# Réserve R1 de la sécurité : le Wi-Fi d'un compte qui n'est pas administrateur (marie, hors du groupe sudo) reste à lui.
dans bash -c 'nmcli connection add type wifi ifname "*" con-name "Wi-Fi marie" ssid "Point marie" connection.permissions user:marie \
    wifi-sec.key-mgmt wpa-psk wifi-sec.psk "Mot de passe marie 42" >/dev/null' 2>&1 | tail -2
uuid2="$(dans nmcli -g connection.uuid connection show "Wi-Fi marie" 2>/dev/null)"
dans env CONNECTION_UUID="$uuid2" /etc/NetworkManager/dispatcher.d/90-fullclear-wifi-systeme wlan0 up
[ -n "$(dans nmcli -g connection.permissions connection show "$uuid2")" ] && ok "Wi-Fi d'un compte non administrateur laissé à ce compte" || ko "Wi-Fi de marie rendu système"

echo
if [ "$echecs" -eq 0 ]; then echo "Essai hors ligne : tous les contrôles sont passés."; else echo "Essai hors ligne : $echecs contrôle(s) en échec."; fi
exit "$echecs"
