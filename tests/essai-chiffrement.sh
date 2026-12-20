#!/usr/bin/env bash
# Essai du chiffrement : un conteneur « tang-essai » joue le serveur Tang du VPS, installé par le rôle
# « tang » et publié en HTTPS par nginx avec une autorité d'essai (comme Traefik sur le VPS),
# le conteneur « poste-essai » reçoit un volume LUKS sur un fichier (périphérique loop),
# formaté comme le fait l'installateur avec la phrase temporaire d'installation.
# Puis le rôle « base » ajoute la clé de secours, lie le volume à Tang, supprime la phrase.
# À lancer depuis postes/poste, conteneur poste-essai déjà démarré sur le réseau « essai-postes ».
# Ce qui n'est PAS essayé ici : le déverrouillage pendant un vrai démarrage (initramfs, réseau au boot),
# ni l'ouverture réelle du volume (pas de device-mapper dans un conteneur).
set -euo pipefail
PHRASE=essai-phrase-installation-factice
SECOURS=essai-cle-secours-factice-0123456789
echecs=0
ok() { echo "  OK    $1"; }
ko() { echo "  ÉCHEC $1"; echecs=$((echecs + 1)); }
dans() { docker exec -i poste-essai "$@"; }

echo "Serveur Tang d'essai"
docker rm -f tang-essai >/dev/null 2>&1 || true
docker run -d --name tang-essai --network essai-postes --privileged --cgroupns=host \
  -v "${CGROUP_HOTE:-/sys/fs/cgroup}:/sys/fs/cgroup:rw" --tmpfs /run --tmpfs /run/lock fullclear/poste-essai >/dev/null
sleep 3
if [ -n "${CA_PROXY:-}" ]; then
  docker cp "$CA_PROXY" tang-essai:/usr/local/share/ca-certificates/proxy-essai.crt
  docker exec tang-essai update-ca-certificates >/dev/null 2>&1
fi
(cd ansible && ansible-playbook -i ../tests/inventaire.essai.ini tang.yml) > /tmp/tang-$$.log 2>&1 \
  && ok "rôle tang appliqué à la petite machine" || { ko "rôle tang appliqué à la petite machine"; tail -20 /tmp/tang-$$.log; }
thp="$(sed -n 's/.*thp: \([A-Za-z0-9_-]*\).*/\1/p' /tmp/tang-$$.log | head -1)"
port=80
rm -f /tmp/tang-$$.log
[ -n "$thp" ] || { ko "empreinte affichée par tang.yml"; exit 1; }
echo "  Tang écoute sur le port $port, empreinte $thp"

echo "HTTPS devant Tang (autorité d'essai connue du poste)"
docker exec tang-essai bash -c '
  DEBIAN_FRONTEND=noninteractive apt-get install -y -qq nginx >/dev/null 2>&1
  cd /root && openssl req -x509 -newkey rsa:2048 -nodes -days 2 -subj "/CN=Autorite essai" -keyout ca.key -out ca.crt 2>/dev/null
  openssl req -newkey rsa:2048 -nodes -subj "/CN=tang-essai" -keyout s.key -out s.csr 2>/dev/null
  printf "subjectAltName=DNS:tang-essai\n" > e.cnf
  openssl x509 -req -in s.csr -CA ca.crt -CAkey ca.key -CAcreateserial -days 2 -extfile e.cnf -out s.crt 2>/dev/null
  printf "server { listen 443 ssl; ssl_certificate /root/s.crt; ssl_certificate_key /root/s.key; location / { proxy_pass http://127.0.0.1:80; } }\n" > /etc/nginx/sites-enabled/default
  systemctl restart nginx'
docker cp tang-essai:/root/ca.crt /tmp/ca-tang-$$.crt
docker cp /tmp/ca-tang-$$.crt poste-essai:/usr/local/share/ca-certificates/ca-tang-essai.crt
rm -f /tmp/ca-tang-$$.crt
dans update-ca-certificates >/dev/null 2>&1
url="https://tang-essai"

echo "Volume LUKS factice (comme l'installateur)"
dans bash -c "apt-get install -y -qq cryptsetup-bin >/dev/null 2>&1; rm -f /root/disque.img; truncate -s 64M /root/disque.img"
dev="$(dans losetup -f --show /root/disque.img)"
printf '%s' "$PHRASE" | dans cryptsetup luksFormat -q --key-file=- "$dev"
echo "  volume $dev"

cat > /tmp/coffre-chiffrement-$$.yml <<YML
base_chiffrement: true
base_chiffrement_disque: true
base_chiffrement_initramfs: false
base_luks_peripherique: "$dev"
base_luks_phrase_installation: "$PHRASE"
base_luks_cle_secours: "$SECOURS"
base_tang_serveurs:
  - url: "$url"
    thp: "$thp"
YML
trap 'rm -f /tmp/coffre-chiffrement-$$.yml' EXIT

echo "Rôle « base » avec chiffrement : premier puis second passage"
(cd ansible && ansible-playbook -i ../tests/inventaire.essai.ini site.yml -e @../tests/coffre.essai.yml -e @/tmp/coffre-chiffrement-$$.yml) > /tmp/chiffrement-1-$$.log 2>&1 \
  && ok "premier passage" || { ko "premier passage"; tail -30 /tmp/chiffrement-1-$$.log; }
(cd ansible && ansible-playbook -i ../tests/inventaire.essai.ini site.yml -e @../tests/coffre.essai.yml -e @/tmp/coffre-chiffrement-$$.yml) > /tmp/chiffrement-2-$$.log 2>&1
if grep -Eq 'poste-essai +: ok=[0-9]+ +changed=0 .*failed=0' /tmp/chiffrement-2-$$.log; then ok "second passage sans changement"; else ko "second passage sans changement"; grep -E "changed:|failed" /tmp/chiffrement-2-$$.log | head; fi
if grep -q -e "$SECOURS" -e "$PHRASE" /tmp/chiffrement-1-$$.log /tmp/chiffrement-2-$$.log; then ko "aucun secret dans la sortie d'Ansible"; else ok "aucun secret dans la sortie d'Ansible"; fi
rm -f /tmp/chiffrement-1-$$.log /tmp/chiffrement-2-$$.log

echo "Contrôles du volume"
if dans clevis luks list -d "$dev" | grep -q "tang-essai"; then ok "liaison Clevis vers Tang enregistrée"; else ko "liaison Clevis vers Tang enregistrée"; fi
# Pas de device-mapper dans ce bac à sable : au lieu d'ouvrir le volume, on demande à Clevis
# (donc à Tang) la clé du volume, et on vérifie que LUKS l'accepte.
slot="$(dans clevis luks list -d "$dev" | awk -F: '/tang-essai/ {print $1; exit}')"
par_tang() { dans timeout 60 clevis luks pass -d "$dev" -s "$slot" 2>/dev/null | dans cryptsetup open --test-passphrase --key-file=- "$dev" 2>/dev/null; }
if par_tang; then ok "déverrouillage par Tang (sans phrase)"; else ko "déverrouillage par Tang (sans phrase)"; fi
if printf '%s' "$SECOURS" | dans cryptsetup open --test-passphrase --key-file=- "$dev"; then ok "clé de secours acceptée"; else ko "clé de secours acceptée"; fi
if printf '%s' "$PHRASE" | dans cryptsetup open --test-passphrase --key-file=- "$dev" 2>/dev/null; then ko "phrase d'installation supprimée"; else ok "phrase d'installation supprimée"; fi

echo "Initramfs construit avec la configuration du rôle (dracut sans noyau : pas de noyau en conteneur)"
dans dracut --no-kernel --force /root/initramfs-essai.img >/dev/null 2>&1 && ok "dracut construit l'initramfs" || ko "dracut construit l'initramfs"
contenu="$(dans lsinitrd /root/initramfs-essai.img 2>/dev/null | awk '{print $NF}')"
modules="$(dans lsinitrd -m /root/initramfs-essai.img 2>/dev/null)"
for f in usr/bin/clevis-decrypt-tang usr/bin/curl etc/ssl/certs/ca-certificates.crt usr/libexec/clevis-luks-askpass usr/lib/systemd/systemd-resolved; do
  if printf '%s\n' "$contenu" | grep -qx "$f"; then ok "initramfs contient $f"; else ko "initramfs contient $f"; fi
done
for m in clevis-pin-tang clevis-pin-sss systemd-networkd systemd-resolved systemd-cryptsetup; do
  if printf '%s\n' "$modules" | grep -qw "$m"; then ok "module dracut $m"; else ko "module dracut $m"; fi
done
if dans lsinitrd -f etc/cmdline.d/10-default.conf /root/initramfs-essai.img 2>/dev/null | grep -q "rd.neednet=1 ip=dhcp"; then ok "réseau au démarrage (rd.neednet=1 ip=dhcp)"; else ko "réseau au démarrage (rd.neednet=1 ip=dhcp)"; fi
dans rm -f /root/initramfs-essai.img

echo "PC volé : copie du disque avant la rotation des clés Tang"
dans cp /root/disque.img /root/disque-vole.img
vole="$(dans losetup -f --show /root/disque-vole.img)"
slot_vole="$(dans clevis luks list -d "$vole" | awk -F: '/tang-essai/ {print $1; exit}')"
par_tang_vole() { dans timeout 60 clevis luks pass -d "$vole" -s "$slot_vole" 2>/dev/null | dans cryptsetup open --test-passphrase --key-file=- "$vole" 2>/dev/null; }
if par_tang_vole; then ok "avant la rotation, le PC volé s'ouvre encore (limite connue)"; else ko "avant la rotation, le PC volé s'ouvre encore (limite connue)"; fi

echo "Rotation des clés Tang sur le serveur (nouvelle clé, ancienne cachée)"
docker exec tang-essai bash -c 'cd /var/lib/tang && for f in *.jwk; do mv "$f" ".$f"; done
  /usr/libexec/tangd-keygen /var/lib/tang >/dev/null'
nouveau_thp="$(docker exec tang-essai tang-show-keys "$port" | head -1)"
[ "$nouveau_thp" != "$thp" ] && ok "nouvelle empreinte Tang ($nouveau_thp)" || ko "nouvelle empreinte Tang"
sed -i "s/thp: \"$thp\"/thp: \"$nouveau_thp\"/" /tmp/coffre-chiffrement-$$.yml
(cd ansible && ansible-playbook -i ../tests/inventaire.essai.ini site.yml -e @../tests/coffre.essai.yml -e @/tmp/coffre-chiffrement-$$.yml) > /tmp/chiffrement-3-$$.log 2>&1
if grep -Eq 'poste-essai +: ok=[0-9]+ +changed=[1-9].*failed=0' /tmp/chiffrement-3-$$.log; then ok "postes restants liés à la nouvelle clé"; else ko "postes restants liés à la nouvelle clé"; tail -20 /tmp/chiffrement-3-$$.log; fi
rm -f /tmp/chiffrement-3-$$.log
if [ "$(dans clevis luks list -d "$dev" | wc -l)" = 1 ]; then ok "une seule liaison Clevis (l'ancienne est retirée)"; else ko "une seule liaison Clevis"; fi
slot="$(dans clevis luks list -d "$dev" | awk -F: '/tang-essai/ {print $1; exit}')"
echo "Suppression des anciennes clés sur le serveur"
docker exec tang-essai bash -c 'rm -f /var/lib/tang/.*.jwk'
if par_tang; then ok "poste restant : s'ouvre avec la nouvelle clé"; else ko "poste restant : s'ouvre avec la nouvelle clé"; fi
if par_tang_vole; then ko "PC volé : ne s'ouvre plus par Tang"; else ok "PC volé : ne s'ouvre plus par Tang"; fi
dans losetup -d "$vole" || true

echo "Serveur Tang injoignable (VPS en panne, ou pas de réseau)"
docker stop tang-essai >/dev/null
if par_tang; then ko "pas de déverrouillage sans Tang"; else ok "pas de déverrouillage sans Tang"; fi
if printf '%s' "$SECOURS" | dans cryptsetup open --test-passphrase --key-file=- "$dev"; then ok "clé de secours toujours valable sans Tang"; else ko "clé de secours toujours valable sans Tang"; fi

dans losetup -d "$dev" || true
docker rm -f tang-essai >/dev/null 2>&1 || true
echo
if [ "$echecs" -eq 0 ]; then echo "Essai chiffrement : tous les contrôles sont passés."; else echo "Essai chiffrement : $echecs contrôle(s) en échec."; fi
exit "$echecs"
