#!/usr/bin/env bash
# Fige la version téléchargée par installer-poste.sh, après publication dans le dépôt public.
#
# Usage (à la racine du dépôt fullclear-postes, une fois le commit ou le tag poussé sur GitHub) :
#   outils/publier-version.sh <tag-ou-commit>
# Puis commiter et pousser installer-poste.sh sur main : la commande
#   curl -fsSL https://raw.githubusercontent.com/sojjos/fullclear-postes/main/installer-poste.sh | sudo bash
# télécharge alors exactement cette version, et vérifie son empreinte.
#
# L'archive d'un commit contient une ancienne copie du script : c'est normal, seule celle de main
# sert à télécharger. Pour servir l'archive depuis le VPS plus tard : la copier sur le VPS et lancer
# le script avec --archive <url> --sha256 <empreinte affichée ici>.
set -euo pipefail
ref="${1:?tag ou commit à publier}"
racine="$(cd "$(dirname "$0")/.." && pwd)"
depot="$(sed -n 's/^DEPOT="\(.*\)"$/\1/p' "$racine/installer-poste.sh")"
travail="$(mktemp -d)"; trap 'rm -rf "$travail"' EXIT
curl -fsSL -o "$travail/a.tar.gz" "https://github.com/$depot/archive/$ref.tar.gz"
empreinte="$(sha256sum "$travail/a.tar.gz" | cut -d' ' -f1)"
tar -tzf "$travail/a.tar.gz" | grep '/ansible/poste-local.yml$' >/dev/null || { echo "archive sans ansible/poste-local.yml" >&2; exit 1; }
sed -i -e "s/^VERSION_CONFIG=\".*\"$/VERSION_CONFIG=\"$ref\"/" -e "s/^SHA256=\".*\"$/SHA256=\"$empreinte\"/" "$racine/installer-poste.sh"
grep -q "^VERSION_CONFIG=\"$ref\"$" "$racine/installer-poste.sh" || { echo "VERSION_CONFIG non mis à jour" >&2; exit 1; }
echo "installer-poste.sh : VERSION_CONFIG=$ref SHA256=$empreinte"
