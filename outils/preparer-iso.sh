#!/usr/bin/env bash
# Fabrique l'image de la clé USB Full Clear à partir de l'ISO officielle d'Ubuntu Desktop 26.04.
#
# Usage :
#   outils/preparer-iso.sh <ubuntu-26.04-desktop-amd64.iso> <fullclear-postes.iso> [autoinstall.yaml]
#
# Le troisième argument est la copie locale d'autoinstall.yaml qui contient le vrai hachage
# du mot de passe d'administration et la vraie clé SSH (jamais commitée).
# Avec le fichier d'exemple du dépôt, le script refuse, sauf si ESSAI=1 (fabrication de test).
#
# Ajoute à l'ISO, sans toucher au démarrage (Secure Boot conservé) :
#   /autoinstall.yaml   réponses de l'installation automatique
#   /fullclear/...      images, raccourcis, dconf, mises à jour, paquet RustDesk
set -euo pipefail

src="${1:?ISO source manquante}"
sortie="${2:?ISO de sortie manquante}"
racine="$(cd "$(dirname "$0")/.." && pwd)"
autoinstall="${3:-$racine/autoinstall.yaml}"

if grep -q -e 'exempleFC' -e 'EXEMPLEexemple' -e 'phrase-installation-exemple' "$autoinstall" && [ "${ESSAI:-0}" != "1" ]; then
  echo "Refus : $autoinstall contient encore une valeur d'exemple (mot de passe, clé SSH ou phrase de chiffrement)." >&2
  echo "Faire une copie locale, y mettre les vraies valeurs, et la passer en 3e argument." >&2
  exit 1
fi

# Version et empreinte de RustDesk : une seule source, les valeurs par défaut du rôle Ansible.
defauts="$racine/ansible/roles/base/defaults/main.yml"
version="$(sed -n 's/^base_rustdesk_version: "\(.*\)"$/\1/p' "$defauts")"
empreinte="$(sed -n 's/^base_rustdesk_sha256: "\(.*\)"$/\1/p' "$defauts")"
[ -n "$version" ] && [ -n "$empreinte" ] || { echo "Version RustDesk introuvable dans $defauts" >&2; exit 1; }

travail="$(mktemp -d)"
trap 'rm -rf "$travail"' EXIT
mkdir -p "$travail/fullclear/rustdesk"
cp -r "$racine/images" "$racine/raccourcis" "$racine/dconf" "$racine/unattended-upgrades" "$travail/fullclear/"

deb="$travail/fullclear/rustdesk/rustdesk.deb"
if [ -n "${RUSTDESK_DEB:-}" ]; then
  cp "$RUSTDESK_DEB" "$deb"
else
  curl -fsSL -o "$deb" "https://github.com/rustdesk/rustdesk/releases/download/$version/rustdesk-$version-x86_64.deb"
fi
echo "$empreinte  $deb" | sha256sum -c --quiet - || { echo "Empreinte du paquet RustDesk incorrecte" >&2; exit 1; }

xorriso -indev "$src" -outdev "$sortie" \
  -map "$autoinstall" /autoinstall.yaml \
  -map "$travail/fullclear" /fullclear \
  -boot_image any replay

echo "Image prête : $sortie"
echo "Écrire sur la clé (remplacer sdX, vérifier avec lsblk) : sudo dd if=$sortie of=/dev/sdX bs=4M status=progress oflag=sync"
