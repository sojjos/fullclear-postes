#!/usr/bin/env bash
# Démarre une machine virtuelle QEMU pour essai-vm.py. Mode d'emploi : tests/vm/LISEZMOI.md.
#   tests/vm/demarrer-vm.sh <dossier> [ISO]
# <dossier> reçoit tout : disque.qcow2 (créé, 64 Go, s'il manque), vars.fd, qmp et sh.sock (pilotage), console.log.
# ISO : clé Full Clear, seulement pour installer. Variables : FC_VM_ACCEL (kvm si possible, sinon tcg, très lent), FC_VM_CPU.
# La VM n'a aucun réseau. Processeur Nehalem sans KVM : avec « max », le rendu 3D logiciel de l'installateur plante (AVX2 émulé).
set -euo pipefail
dossier="$(mkdir -p "${1:?dossier de la VM}" && cd "$1" && pwd)"; iso="${2:-}"
if [ -z "${FC_VM_ACCEL:-}" ]; then if [ -w /dev/kvm ]; then FC_VM_ACCEL=kvm; else FC_VM_ACCEL="tcg,thread=multi,tb-size=1024"; fi; fi
case "$FC_VM_ACCEL" in kvm*) cpu="${FC_VM_CPU:-host}" ;; *) cpu="${FC_VM_CPU:-Nehalem}" ;; esac
[ -e "$dossier/disque.qcow2" ] || qemu-img create -f qcow2 "$dossier/disque.qcow2" 64G >/dev/null
[ -e "$dossier/vars.fd" ] || cp /usr/share/OVMF/OVMF_VARS_4M.fd "$dossier/vars.fd"
cle=(); [ -z "$iso" ] || cle=(-drive "if=none,id=cle,file=$iso,format=raw,readonly=on" -device virtio-blk-pci,drive=cle,bootindex=1)
cd "$dossier"
rm -f qmp sh.sock
setsid qemu-system-x86_64 -machine q35 -accel "$FC_VM_ACCEL" -cpu "$cpu" -smp 4 -m 4096 -nic none -display none \
  -drive if=pflash,format=raw,readonly=on,file=/usr/share/OVMF/OVMF_CODE_4M.fd -drive if=pflash,format=raw,file=vars.fd \
  -drive if=none,id=ssd,file=disque.qcow2,format=qcow2,discard=unmap -device nvme,drive=ssd,serial=ESSAI123456,bootindex=2 "${cle[@]}" \
  -vga none -device virtio-vga,max_outputs=2,id=gpu0 -device qemu-xhci -device usb-tablet -device usb-kbd \
  -chardev socket,id=liaison,path=sh.sock,server=on,wait=off -device usb-serial,chardev=liaison \
  -smbios type=1,serial=ESSAI12345678 -qmp unix:qmp,server,nowait -serial file:console.log > qemu.log 2>&1 < /dev/null &
echo $! > qemu.pid
sleep 2; kill -0 "$(cat qemu.pid)" || { cat qemu.log; exit 1; }
echo "VM démarrée (processus $(cat qemu.pid), $FC_VM_ACCEL). Dossier : $dossier"
