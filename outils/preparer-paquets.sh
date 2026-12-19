#!/usr/bin/env bash
# Fabrique le pool local de paquets de l'ISO hors ligne (outils/preparer-iso.sh avec HORS_LIGNE=oui).
#
# Usage (en root, dans un conteneur ubuntu:26.04, réseau ouvert) :
#   bash outils/preparer-paquets.sh <dossier de sortie vide>
# Sortie : les .deb, un index Packages (apt-ftparchive) et LISTE (les paquets à installer, un par ligne).
#
# Les paquets viennent de l'archive Ubuntu par apt, qui vérifie la signature de l'archive et l'empreinte de chaque
# .deb. On télécharge la liste ET toutes ses dépendances, comme si rien n'était installé : le pool suffit à lui seul,
# quelle que soit la version des paquets déjà présents dans l'ISO officielle.
# Ces paquets sont installés pendant l'installation, sans réseau, par hors-ligne/preparer-cible.sh.
set -euo pipefail
sortie="${1:?dossier de sortie}"
SERIE_CODE="${SERIE_CODE:-resolute}"
# Ce qui doit exister sur le poste AVANT le premier réseau : Ansible (rôle base au premier réseau), curl,
# git (mise à jour signée), Clevis et jose (liaison Tang), cryptsetup (clé de secours au premier démarrage).
PAQUETS=(ansible-core curl git openssh-client python3-apt ca-certificates
         cryptsetup systemd-cryptsetup clevis clevis-luks clevis-dracut clevis-systemd jose)

arreter() { printf 'ARRÊT : %s\n' "$*" >&2; exit 1; }
[ "$(id -u)" = 0 ] || arreter "à lancer en root (conteneur ubuntu:26.04)"
code="$(. /etc/os-release && printf '%s' "${VERSION_CODENAME:-}")"
[ "$code" = "$SERIE_CODE" ] || arreter "série $SERIE_CODE attendue (trouvé « $code ») : les paquets doivent être ceux du poste"
[ "$(dpkg --print-architecture)" = amd64 ] || arreter "architecture amd64 attendue"
mkdir -p "$sortie"
[ -z "$(ls -A "$sortie")" ] || arreter "$sortie n'est pas vide"

export DEBIAN_FRONTEND=noninteractive
apt-get update -qq
command -v apt-ftparchive >/dev/null || apt-get install -y -qq apt-utils >/dev/null

travail="$(mktemp -d)"; trap 'rm -rf "$travail"' EXIT
chmod 0755 "$travail"   # apt télécharge sous l'utilisateur _apt
mkdir -p "$travail/archives/partial"
: > "$travail/status"
# État dpkg vide : apt télécharge toute la chaîne de dépendances, pas seulement ce qui manque à ce conteneur.
apt-get install -y -qq --download-only --no-install-recommends \
  -o Dir::State::status="$travail/status" -o Dir::Cache::archives="$travail/archives" \
  "${PAQUETS[@]}" >/dev/null
cp "$travail/archives/"*.deb "$sortie/"
(cd "$sortie" && apt-ftparchive packages . > Packages)
printf '%s\n' "${PAQUETS[@]}" > "$sortie/LISTE"
for p in "${PAQUETS[@]}"; do
  grep -qx "Package: $p" "$sortie/Packages" || arreter "$p absent du pool"
done
echo "Pool hors ligne : $(ls "$sortie"/*.deb | wc -l) paquets, $(du -sh "$sortie" | cut -f1)"
