#!/usr/bin/env bash
# Essai du premier démarrage d'un poste au disque CHIFFRÉ (anciennes clés USB, interrupteur base_chiffrement_disque ;
# chiffrement coupé par défaut depuis la décision de Joska du 20/12/2026), dans un conteneur Ubuntu 26.04 :
# disque LUKS (fichier loop) chiffré avec la phrase temporaire PUBLIQUE d'autoinstall.yaml, /etc/crypttab,
# ce dossier copié dans /usr/share/fullclear/poste comme le fait autoinstall.yaml, tang.conf comme l'écrit
# preparer-iso.sh, service fullclear-premier-demarrage activé, serveur Tang derrière HTTPS (conteneur tang-pd).
# premier-demarrage.sh est lancé avec les réponses au clavier (pseudo-terminal), sans redémarrage final.
# Non essayé ici : le vrai démarrage (initramfs, écran tty1 avant l'écran de connexion), le device-mapper.
# À lancer depuis postes/poste. Variables : IMAGE_UBUNTU, CA_PROXY, CGROUP_HOTE.
set -euo pipefail
racine="$PWD"
echecs=0
ok() { echo "  OK    $1"; }
ko() { echo "  ÉCHEC $1"; echecs=$((echecs + 1)); }
travail="$(mktemp -d)"
trap 'rm -rf "$travail"; [ "${GARDER:-0}" = 1 ] || docker rm -f poste-pd tang-pd >/dev/null 2>&1 || true' EXIT
dans() { docker exec -i poste-pd "$@"; }
PHRASE="fullclear-installation-temporaire"
SECOURS="fcposte42"   # 9 caractères dont 2 chiffres : la longueur minimale décidée le 20/12/2026
CLE="ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIEssaiEssaiEssaiEssaiEssaiEssaiEssaiEssai1 essai@poste"
image="${IMAGE_UBUNTU:+fullclear/poste-essai-variante-gnome}"; image="${image:-fullclear/poste-essai}"
[ -z "${IMAGE_UBUNTU:-}" ] || docker build -q -t "$image" --build-arg IMAGE="$IMAGE_UBUNTU" -f tests/Dockerfile.poste-essai tests >/dev/null

# autoinstall.yaml ne chiffre plus le disque ; la phrase publique reste celle des anciennes clés USB.
grep -q "PHRASE_INSTALLATION_ISO=\"$PHRASE\"" installer-poste.sh && ok "et dans installer-poste.sh" || ko "phrase d'installer-poste.sh"

echo "Serveur Tang derrière HTTPS et poste « sorti de la clé »"
docker network inspect essai-postes >/dev/null 2>&1 || docker network create essai-postes >/dev/null
docker rm -f poste-pd tang-pd >/dev/null 2>&1 || true
for c in tang-pd poste-pd; do
  docker run -d --name "$c" --network essai-postes --privileged --cgroupns=host \
    -v "${CGROUP_HOTE:-/sys/fs/cgroup}:/sys/fs/cgroup:rw" --tmpfs /run --tmpfs /run/lock "$image" >/dev/null
done
sleep 4
for c in tang-pd poste-pd; do
  if [ -n "${CA_PROXY:-}" ]; then docker cp "$CA_PROXY" "$c":/usr/local/share/ca-certificates/proxy-essai.crt; fi
  docker exec "$c" bash -c 'update-ca-certificates >/dev/null 2>&1; apt-get update -qq >/dev/null 2>&1'
done
docker exec tang-pd bash -c '
  DEBIAN_FRONTEND=noninteractive apt-get install -y -qq tang jose nginx >/dev/null 2>&1; systemctl enable --now tangd.socket >/dev/null 2>&1
  cd /root && openssl req -x509 -newkey rsa:2048 -nodes -days 2 -subj "/CN=Autorite essai" -keyout ca.key -out ca.crt 2>/dev/null
  openssl req -newkey rsa:2048 -nodes -subj "/CN=tang-pd" -keyout s.key -out s.csr 2>/dev/null
  printf "subjectAltName=DNS:tang-pd\n" > e.cnf
  openssl x509 -req -in s.csr -CA ca.crt -CAkey ca.key -CAcreateserial -days 2 -extfile e.cnf -out s.crt 2>/dev/null
  printf "server { listen 443 ssl; ssl_certificate /root/s.crt; ssl_certificate_key /root/s.key; location / { proxy_pass http://127.0.0.1:80; } }\n" > /etc/nginx/sites-enabled/default
  systemctl restart nginx'
thp="$(docker exec tang-pd tang-show-keys 80 | head -1)"
[ -n "$thp" ] && ok "Tang prêt (empreinte $thp)" || ko "Tang prêt"
docker cp tang-pd:/root/ca.crt "$travail/ca-tang.crt" && docker cp "$travail/ca-tang.crt" poste-pd:/usr/local/share/ca-certificates/ca-tang.crt

# Comme autoinstall.yaml : disque chiffré avec la phrase publique, dossier copié, service activé, drapeau posé.
dans bash -c "DEBIAN_FRONTEND=noninteractive apt-get install -y -qq cryptsetup-bin curl util-linux >/dev/null 2>&1; update-ca-certificates >/dev/null 2>&1
  echo '127.0.0.1 postes.fullclear.be' >> /etc/hosts
  truncate -s 64M /root/disque.img"
dev="$(dans losetup -f --show /root/disque.img)"
printf '%s' "$PHRASE" | dans cryptsetup luksFormat -q --key-file=- "$dev"
uuid="$(dans blkid -s UUID -o value "$dev")"
dans bash -c "echo 'dm_crypt-0 UUID=$uuid none luks' > /etc/crypttab"
# Annuaire d'essai : le premier démarrage exige maintenant la liaison à l'annuaire (--exiger-annuaire).
docker cp tests/essai-ldap.sh poste-pd:/root/essai-ldap.sh
dans bash /root/essai-ldap.sh preparer > "$travail/ldap.txt" 2>&1 && ok "annuaire d'essai prêt" || { ko "annuaire d'essai"; tail -5 "$travail/ldap.txt"; }
rsync -a --exclude tests/ --exclude .git "$racine/" "$travail/poste/"
printf 'TANG_URL="https://tang-pd"\nTANG_HOTE="tang-pd"\nTANG_THP="%s"\n' "$thp" > "$travail/poste/premier-demarrage/tang.conf"
COMMIT_ESSAI=0123456789abcdef0123456789abcdef01234567   # comme outils/preparer-iso.sh l'écrit dans COMMIT
echo "$COMMIT_ESSAI" > "$travail/poste/COMMIT"
docker exec poste-pd mkdir -p /usr/share/fullclear /etc/fullclear
docker cp "$travail/poste" poste-pd:/usr/share/fullclear/poste
dans bash -c 'cp /usr/share/fullclear/poste/premier-demarrage/fullclear-premier-demarrage.service /etc/systemd/system/
  touch /etc/fullclear/premier-demarrage; systemctl daemon-reload; systemctl enable fullclear-premier-demarrage.service >/dev/null 2>&1'
dans systemctl is-enabled fullclear-premier-demarrage.service >/dev/null && ok "service du premier démarrage activé" || ko "service activé"
dans systemd-analyze verify /etc/systemd/system/fullclear-premier-demarrage.service >"$travail/verify.txt" 2>&1 \
  && ok "unité systemd valide (systemd-analyze verify)" || { grep -v "Unit .* not found\|display-manager\|plymouth" "$travail/verify.txt" | grep -q . && ko "unité systemd : $(head -2 "$travail/verify.txt")" || ok "unité systemd valide (seules des unités absentes du conteneur sont signalées)"; }

echo "Premier démarrage (réponses au clavier)"
# Questions : clé de secours (deux fois), mot de passe de liaison, configuration RustDesk (vide), mot de passe
# fcadmin (deux fois), clé SSH.
# D'abord trois clés refusées : 7 caractères (« ab12cde »), 8 caractères avec un seul chiffre (« abcdefg1 »),
# un accent (« éteint42 »).
printf '%s\n%s\n%s\n%s\n%s\n%s\n%s\n%s\n%s\n\n%s\n%s\n%s\n' ab12cde ab12cde abcdefg1 abcdefg1 éteint42 éteint42 "$SECOURS" "$SECOURS" essai-liaison-factice "Essai-Admin-Factice-1" "Essai-Admin-Factice-1" "$CLE" \
  | dans script -qec "env FC_DISQUE_CHIFFRE=1 FC_PAS_DE_REDEMARRAGE=1 FC_ATTENTE_HEURE=1 FC_OPTIONS_ESSAI='--sans-artcraft --sans-bureautique' bash /usr/share/fullclear/poste/premier-demarrage/premier-demarrage.sh" /dev/null \
  > "$travail/pd.txt" 2>&1 || true
[ "$(grep -c "Trop courte : 8 caractères au moins, dont 2 chiffres." "$travail/pd.txt")" = 2 ] \
  && ok "clés de secours trop faibles refusées (7 caractères ; 8 avec un seul chiffre)" || ko "refus des clés trop faibles"
grep -q "Caractères acceptés : lettres sans accent, chiffres et signes courants." "$travail/pd.txt" \
  && ok "clé avec accent refusée" || ko "refus d'une clé avec accent"
grep -q "Installation terminée" "$travail/pd.txt" && ok "premier démarrage terminé" || { ko "premier démarrage terminé"; grep -E "ARRÊT|fatal|msg" "$travail/pd.txt" | head -6; }
grep -q "Appliqué : disque lié au serveur Tang" "$travail/pd.txt" && ok "bilan : disque lié à Tang" || ko "bilan Tang"
dans test ! -e /etc/fullclear/premier-demarrage && ok "drapeau du premier démarrage retiré" || ko "drapeau retiré"
grep -q "Commit installé : $COMMIT_ESSAI" "$travail/pd.txt" && ok "commit de la clé USB lu (fichier COMMIT)" || ko "commit de la clé USB"
[ "$(dans cat /var/lib/fullclear/dernier-commit-applique 2>/dev/null)" = "$COMMIT_ESSAI" ] && ok "point de départ de la mise à jour automatique = commit de la clé" || ko "point de départ ($(dans cat /var/lib/fullclear/dernier-commit-applique 2>&1))"
dans systemctl is-enabled fullclear-premier-demarrage.service >/dev/null 2>&1 && ko "service désactivé" || ok "service du premier démarrage désactivé"

echo "Disque"
printf '%s' "$PHRASE" | dans cryptsetup open --test-passphrase --key-file=- "$dev" 2>/dev/null \
  && ko "phrase temporaire publique supprimée" || ok "phrase temporaire publique supprimée"
printf '%s' "$SECOURS" | dans cryptsetup open --test-passphrase --key-file=- "$dev" && ok "clé de secours tapée au clavier acceptée" || ko "clé de secours"
slot="$(dans clevis luks list -d "$dev" | awk -F: '/tang-pd/ {print $1; exit}')"
[ -n "$slot" ] && ok "liaison Clevis vers https://tang-pd" || ko "liaison Clevis"
dans bash -c "clevis luks pass -d $dev -s $slot | cryptsetup open --test-passphrase --key-file=- $dev" 2>/dev/null \
  && ok "Tang délivre la clé du disque" || ko "Tang délivre la clé"
dans grep -q 'install_items+=" /etc/ssl/certs/ca-certificates.crt "' /etc/dracut.conf.d/90-fullclear-clevis.conf \
  && ok "certificats et réseau prévus dans l'initramfs" || ko "configuration dracut"

echo "Secrets"
fuite=0; sed -n '/== 1. Système/,$p' "$travail/pd.txt" | grep -qF -e "$SECOURS" -e "Essai-Admin-Factice-1" && fuite=1
[ "$fuite" = 0 ] && ok "aucun secret dans la sortie" || ko "secret dans la sortie"
dans grep -qF -e "$SECOURS" -e "$PHRASE" /var/log/fullclear-installation.log && ko "secret dans le journal" || ok "aucun secret dans le journal"
dans losetup -d "$dev" || true

echo
if [ "$echecs" -eq 0 ]; then echo "Essai premier démarrage : tous les contrôles sont passés."; else echo "Essai premier démarrage : $echecs contrôle(s) en échec."; fi
exit "$echecs"
