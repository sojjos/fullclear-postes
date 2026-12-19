#!/bin/sh
# Full Clear : commande de fin d'installation (late-command d'autoinstall.yaml), SANS RÉSEAU.
# Ne fait rien si l'ISO n'a pas été fabriquée avec HORS_LIGNE=oui (outils/preparer-iso.sh).
# Avec HORS_LIGNE=oui :
#  1. installe dans le système installé les paquets du pool local de l'ISO (/cdrom/fullclear/paquets : Ansible,
#     curl, git, Clevis...), avec apt limité à ce seul pool (aucune source réseau, aucune attente) ;
#  2. pose la règle polkit qui permet de choisir un Wi-Fi depuis l'écran de connexion (connexion système), le menu
#     texte fullclear-wifi et sa console tty6, et la finalisation au premier réseau (fullclear-finalisation).
# Variables pour les essais : FC_SOURCE (défaut /cdrom/fullclear), FC_CIBLE (défaut /target),
# FC_EN_CIBLE (défaut « curtin in-target -- »).
set -eu
SOURCE="${FC_SOURCE:-/cdrom/fullclear}"
CIBLE="${FC_CIBLE:-/target}"
EN_CIBLE="${FC_EN_CIBLE:-curtin in-target --}"
HORS_LIGNE=non
# shellcheck source=/dev/null
[ -r "$SOURCE/poste/premier-demarrage/tang.conf" ] && . "$SOURCE/poste/premier-demarrage/tang.conf"
if [ "$HORS_LIGNE" != oui ]; then
  echo "fullclear : ISO sans mode hors ligne (HORS_LIGNE=$HORS_LIGNE), rien à faire."
  exit 0
fi
pool="$SOURCE/paquets"
[ -s "$pool/Packages" ] && [ -s "$pool/LISTE" ] || { echo "fullclear : ARRÊT, pool de paquets absent de l'ISO ($pool)" >&2; exit 1; }
liste="$(tr '\n' ' ' < "$pool/LISTE")"
case "$liste" in *[!a-z0-9.+\ -]*) echo "fullclear : ARRÊT, LISTE invalide" >&2; exit 1 ;; esac

echo "fullclear : installation hors ligne de : $liste"
copie_rel=/var/cache/fullclear-paquets
copie="$CIBLE$copie_rel"
rm -rf "$copie"
mkdir -p "$copie/listes/partial" "$copie/aucune-autre-source"
cp "$pool"/*.deb "$pool/Packages" "$copie/"
# Pool de l'ISO seulement : il vient de l'ISO vérifiée (SHA256SUMS), et chaque .deb a été vérifié par apt contre
# l'archive signée d'Ubuntu au moment de la fabrication (outils/preparer-paquets.sh).
printf 'deb [trusted=yes] file:%s ./\n' "$copie_rel" > "$copie/sources.list"
opts="-o Dir::Etc::SourceList=$copie_rel/sources.list -o Dir::Etc::SourceParts=$copie_rel/aucune-autre-source"
opts="$opts -o Dir::State::Lists=$copie_rel/listes -o APT::Get::List-Cleanup=false -o Acquire::Languages=none"
# shellcheck disable=SC2086
$EN_CIBLE sh -c "apt-get $opts update -q && DEBIAN_FRONTEND=noninteractive apt-get $opts install -y -q --no-install-recommends $liste"
rm -rf "$copie"

echo "fullclear : Wi-Fi depuis l'écran de connexion, menu Wi-Fi, finalisation au premier réseau"
src="$SOURCE/poste/hors-ligne"
install -D -m 0644 "$src/50-fullclear-wifi-connexion.rules" "$CIBLE/etc/polkit-1/rules.d/50-fullclear-wifi-connexion.rules"
install -D -m 0755 "$src/fullclear-wifi" "$CIBLE/usr/local/sbin/fullclear-wifi"
install -D -m 0755 "$src/fullclear-finalisation" "$CIBLE/usr/local/sbin/fullclear-finalisation"
install -D -m 0644 "$src/fullclear-wifi-console.service" "$CIBLE/etc/systemd/system/fullclear-wifi-console.service"
install -D -m 0644 "$src/fullclear-finalisation.service" "$CIBLE/etc/systemd/system/fullclear-finalisation.service"
mkdir -p "$CIBLE/etc/fullclear"
printf '# Écrit par hors-ligne/preparer-cible.sh : poste installé sans réseau, finalisation au premier réseau.\n' \
  > "$CIBLE/etc/fullclear/hors-ligne"
# Le premier démarrage n'attend plus le réseau (il n'en a plus besoin) : pas d'attente de network-online.
unite="$CIBLE/etc/systemd/system/fullclear-premier-demarrage.service"
[ ! -f "$unite" ] || sed -i -e '/^Wants=network-online.target$/d' -e 's/^After=network-online.target /After=/' "$unite"
$EN_CIBLE systemctl enable fullclear-wifi-console.service fullclear-finalisation.service
echo "fullclear : préparation hors ligne terminée."
