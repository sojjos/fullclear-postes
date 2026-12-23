#!/usr/bin/env bash
# Contrôle d'une ISO Xubuntu Full Clear fabriquée avec INSTALLATEUR_AUTO=oui : l'installateur s'ouvre avec le bureau de la
# clé (menu de démarrage, couche ajoutée, sommes de contrôle). Ne démarre pas l'ISO.
# Usage, depuis postes/poste : bash tests/controler-installateur-auto.sh <ISO>    (xorriso, squashfs-tools)
set -euo pipefail
iso="${1:?ISO Xubuntu à contrôler}"; echecs=0
couche=minimal.standard.live.fullclear.squashfs
ok() { echo "  OK    $1"; }
ko() { echo "  ÉCHEC $1"; echecs=$((echecs + 1)); }
x="$(mktemp -d)"; trap 'rm -rf "$x"' EXIT
xorriso -osirrox on -indev "$iso" -extract /boot/grub/grub.cfg "$x/grub.cfg" -extract /md5sum.txt "$x/md5sum.txt" \
  -extract "/casper/$couche" "$x/$couche" >/dev/null 2>&1 || { ko "menu, sommes ou couche absents de l'ISO"; exit 1; }
lignes="$(grep -cE '^[[:space:]]*linux[[:space:]]' "$x/grub.cfg")"
[ "$lignes" -ge 1 ] && [ "$(grep -cE "^[[:space:]]*linux[[:space:]]+/casper/vmlinuz layerfs-path=$couche" "$x/grub.cfg")" = "$lignes" ] \
  && ok "couche demandée par les $lignes entrées du menu (« safe graphics » comprise)" || ko "menu de démarrage"
! grep -E '^[[:space:]]*linux[[:space:]]' "$x/grub.cfg" | grep -qw autoinstall \
  && ok "pas de mot « autoinstall » au démarrage : confirmation demandée avant d'effacer" || ko "effacement sans confirmation"
unsquashfs -q -n -d "$x/couche" "$x/$couche" >/dev/null 2>&1 || true
[ "$(cd "$x/couche" && find . -type f)" = ./etc/xdg/autostart/fullclear-installateur.desktop ] \
  && cmp -s "$x/couche/etc/xdg/autostart/fullclear-installateur.desktop" live/etc/xdg/autostart/fullclear-installateur.desktop \
  && ok "la couche contient seulement l'ouverture de l'installateur" || ko "contenu de la couche"
[ -z "$(cd "$x/couche" && find . ! -perm -o+r)" ] && ok "fichiers de la couche lisibles par le compte de la clé" || ko "droits de la couche"
for f in "boot/grub/grub.cfg:$x/grub.cfg" "casper/$couche:$x/$couche"; do
  [ "$(grep -F "  ./${f%%:*}" "$x/md5sum.txt")" = "$(md5sum < "${f#*:}" | cut -d' ' -f1)  ./${f%%:*}" ] \
    && ok "somme de contrôle de ${f%%:*}" || ko "somme de contrôle de ${f%%:*}"
done
exit "$echecs"
