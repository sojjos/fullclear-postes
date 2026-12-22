#!/usr/bin/env bash
# Disque utilisé en entier (sizing-policy: all) : autoinstall.yaml est donné au VRAI installateur de l'ISO officielle
# Xubuntu 26.04 (subiquity, paquet snap ubuntu-desktop-bootstrap de l'ISO), en mode simulation (--dry-run), avec un PC simulé
# qui n'a qu'un SSD de 64 Go comme le Surface Laptop Go 1. Témoin : sans la ligne, la moitié du disque est perdue.
# Non essayé ici : l'écriture réelle sur un disque, le fuseau horaire et la commande de fin (retirés de la copie d'essai).
# À lancer en root depuis postes/poste (xorriso, environ 4 Go libres dans TMPDIR). Variable : ISO_XUBUNTU, ISO officielle déjà
# vérifiée (SHA256SUMS signé).
set -euo pipefail
echecs=0
ok() { echo "  OK    $1"; }
ko() { echo "  ÉCHEC $1"; echecs=$((echecs + 1)); }
: "${ISO_XUBUNTU:?ISO officielle xubuntu-26.04.x-desktop-amd64.iso}"
t="$(mktemp -d)"; r="$t/racine"
fin() {
  for m in "$r/dev" "$r/proc" "$r/snap/core24/current" "$r/snap/ubuntu-desktop-bootstrap/1" "$r" "$t/b" "$t/l3" "$t/l2" "$t/l1" "$t/haut"; do
    if mountpoint -q "$m"; then umount "$m" || umount -l "$m"; fi
  done
  # Jamais d'effacement à travers un montage resté en place (/dev de la machine d'essai).
  if grep -q " $t/" /proc/mounts; then echo "  montage resté sous $t : dossier laissé" >&2; else rm -rf "$t"; fi
}
trap fin EXIT
mkdir -p "$t"/{iso,l1,l2,l3,b,haut} "$r"
xorriso -osirrox on -indev "$ISO_XUBUNTU" -extract /casper "$t/iso/casper" >/dev/null 2>&1; chmod -R u+w "$t/iso"
mount -t squashfs -o loop,ro "$t/iso/casper/minimal.squashfs" "$t/l1"
mount -t squashfs -o loop,ro "$t/iso/casper/minimal.standard.squashfs" "$t/l2"
mount -t squashfs -o loop,ro "$t/iso/casper/minimal.standard.live.squashfs" "$t/l3"
mount -t tmpfs tmpfs "$t/haut"; mkdir "$t/haut/u" "$t/haut/w"
mount -t overlay overlay -o "lowerdir=$t/l3:$t/l2:$t/l1,upperdir=$t/haut/u,workdir=$t/haut/w" "$r"
mkdir -p "$r/snap/ubuntu-desktop-bootstrap/1" "$r/snap/core24/current" "$r/cdrom"
mount -t squashfs -o loop,ro "$(ls "$t"/l3/var/lib/snapd/snaps/ubuntu-desktop-bootstrap_*.snap)" "$t/b"
mount --bind "$t/b" "$r/snap/ubuntu-desktop-bootstrap/1"
mount -t squashfs -o loop,ro "$(ls "$t"/l2/var/lib/snapd/snaps/core24_*.snap)" "$r/snap/core24/current"
mount -t proc proc "$r/proc"; mount --bind /dev "$r/dev"
cp "$t/iso/casper/install-sources.yaml" "$r/cdrom/"

python3 -I - autoinstall.yaml "$t/b/bin/subiquity/examples/machines/simple.json" "$r/root" <<'PY'
import copy, json, sys, yaml
a = yaml.safe_load(open(sys.argv[1], encoding="utf-8"))["autoinstall"]
a.pop("interactive-sections"); a.pop("timezone"); a["late-commands"] = []
a["identity"] = {"hostname": "fc-poste", "username": "install", "password": "$6$essai$x"}
yaml.safe_dump(a, open(sys.argv[3] + "/avec.yaml", "w"))
b = copy.deepcopy(a); b["storage"]["layout"].pop("sizing-policy"); yaml.safe_dump(b, open(sys.argv[3] + "/sans.yaml", "w"))
m = json.load(open(sys.argv[2])); s = m["storage"]["blockdev"]["/dev/sda"]["attrs"]
s["size"] = "64021856256"; s["queue/rotational"] = s["rotational"] = "0"
json.dump(m, open(sys.argv[3] + "/pc.json", "w"))
PY
# Pas de systemd dans ce dossier : les commandes simulées sont lancées directement.
cat > "$r/usr/local/bin/systemd-run" <<'SH'
#!/bin/bash
while [ $# -gt 0 ]; do case "$1" in --property) shift 2 ;; --setenv) export "$2"; shift 2 ;; --) shift; break ;; --*) shift ;; *) break ;; esac; done
exec "$@"
SH
cat > "$r/root/simuler" <<'SH'
#!/bin/bash
export SNAP=/snap/ubuntu-desktop-bootstrap/1 LANG=C.UTF-8 PYTHONIOENCODING=utf-8 PYTHONDONTWRITEBYTECODE=1; P=$SNAP/usr/bin/python3.12
export PYTHONPATH=$SNAP/usr/lib/python3/site-packages:$SNAP/usr/lib/python3/dist-packages:$SNAP/lib/python3.12/site-packages
export PATH=$SNAP/bin:$SNAP/sbin:$PATH PY3OR2_PYTHON=$P SUBIQUITY_ROOT=$SNAP/bin/subiquity
mkdir -p "/tmp/$1"; cd "$SUBIQUITY_ROOT"
exec timeout -k 5 60 "$P" -m subiquity.cmd.server --dry-run --output-base "/tmp/$1" --storage-version 2 --machine-config /root/pc.json --bootloader uefi \
  --socket "/tmp/$1/sock" --no-wlan-listener --source-catalog /cdrom/install-sources.yaml --autoinstall "/root/$1.yaml" > "/tmp/$1/sortie" 2>&1
SH
chmod 755 "$r/usr/local/bin/systemd-run" "$r/root/simuler"

journal() { cat "$r/tmp/$1/subiquity-server-debug.log" 2>/dev/null || true; }
taille() { journal "$1" | sed -n 's/.* lv_size \([0-9]*\) for .*/\1/p' | head -1; }
for cas in avec sans; do env -u https_proxy -u HTTPS_PROXY chroot "$r" /root/simuler "$cas" & done
for _ in $(seq 55); do [ -n "$(taille avec)" ] && [ -n "$(taille sans)" ] && break; sleep 1; done
avec="$(taille avec)"; sans="$(taille sans)"
pkill -f "output-base /tmp/(avec|sans) .*/root/pc.json" || true; wait || true
go() { echo "$(( ${1:-0} / 1000000000 )) Go"; }
[ "${avec:-0}" -ge 58000000000 ] && ok "autoinstall.yaml sur un SSD de 64 Go : $(go "$avec") pour le système (disque entier)" \
  || { ko "disque pas utilisé en entier ($(go "$avec"))"; tail -5 "$r/tmp/avec/sortie"; }
[ "${sans:-0}" -gt 0 ] && [ "$sans" -lt 35000000000 ] && ok "témoin, sans sizing-policy : $(go "$sans") seulement" || ko "témoin ($(go "$sans"))"

echo
if [ "$echecs" -eq 0 ]; then echo "Essai disque Xubuntu : tous les contrôles sont passés."; else echo "Essai disque Xubuntu : $echecs contrôle(s) en échec."; fi
exit "$echecs"
