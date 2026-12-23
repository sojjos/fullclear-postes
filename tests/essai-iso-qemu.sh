#!/usr/bin/env bash
# Démarre une ISO Full Clear dans QEMU (UEFI, OVMF) sans KVM, avec un disque vide de 40 Go, et prend une capture
# d'écran chaque minute. Sert à vérifier que l'ISO démarre et que l'installateur prend bien autoinstall.yaml.
# Sans KVM (émulation pure), le démarrage d'Ubuntu Desktop prend de longues minutes.
# Usage : tests/essai-iso-qemu.sh <iso> <dossier-captures> [minutes, défaut 40]
# CPU : Nehalem par défaut (« max » fait planter l'affichage de l'installateur sans KVM). SANS_RESEAU=1 : aucune carte réseau.
set -euo pipefail
iso="${1:?iso}"; captures="${2:?dossier}"; minutes="${3:-40}"
mkdir -p "$captures"
t="$(mktemp -d)"; trap 'kill "$qemu" 2>/dev/null || true; rm -rf "$t"' EXIT
cp /usr/share/OVMF/OVMF_VARS_4M.fd "$t/vars.fd"
qemu-img create -f qcow2 "$t/disque.qcow2" 40G >/dev/null
reseau=(-netdev user,id=n0 -device virtio-net-pci,netdev=n0); [ "${SANS_RESEAU:-0}" = 0 ] || reseau=(-nic none)
acc=tcg; [ -e /dev/kvm ] && acc=kvm
qemu-system-x86_64 -machine q35,accel=$acc -cpu "${CPU:-Nehalem}" -smp 4 -m 6144 \
  -drive if=pflash,format=raw,readonly=on,file=/usr/share/OVMF/OVMF_CODE_4M.fd \
  -drive if=pflash,format=raw,file="$t/vars.fd" \
  -drive file="$t/disque.qcow2",if=virtio,format=qcow2 \
  -cdrom "$iso" -boot d -vga virtio -display none \
  "${reseau[@]}" \
  -monitor unix:"$t/moniteur",server,nowait -serial file:"$captures/console.log" &
qemu=$!
sleep 5
capture() {
  python3 -I - "$t/moniteur" "$1" <<'PY'
import socket, sys, time
s = socket.socket(socket.AF_UNIX); s.connect(sys.argv[1]); time.sleep(0.3); s.recv(4096)
s.sendall(("screendump %s\n" % sys.argv[2]).encode()); time.sleep(2); s.close()
PY
}
for i in $(seq -w 1 "$minutes"); do
  sleep 60
  kill -0 "$qemu" 2>/dev/null || { echo "QEMU s'est arrêté après $i min"; break; }
  capture "$t/ecran.ppm" && convert "$t/ecran.ppm" -resize 960x "$captures/ecran-$i.png" 2>/dev/null || true
  echo "minute $i : $(ls "$captures"/ecran-*.png 2>/dev/null | wc -l) captures"
done
