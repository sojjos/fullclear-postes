#!/bin/sh
# Full Clear : commande de fin d'installation (late-command d'autoinstall.yaml), SANS RÉSEAU.
# Dans les deux modes : Wi-Fi choisi depuis l'écran de connexion (règle polkit, connexion système), menu texte
# fullclear-wifi (touche « w » du premier démarrage, console 6), Wi-Fi des administrateurs rendu disponible pour tous.
# Avec HORS_LIGNE=oui seulement (outils/preparer-iso.sh) :
#  1. copie le pool local de l'ISO (/cdrom/fullclear/paquets) dans /var/lib/fullclear/paquets et installe ce qui sert
#     au premier démarrage (Ansible, curl, git, serveur SSH, Clevis...), avec apt limité à ce seul pool (aucune attente réseau) ;
#  2. pose la finalisation au premier réseau (fullclear-finalisation).
# Variables pour les essais : FC_SOURCE (défaut /cdrom/fullclear), FC_CIBLE (défaut /target),
# FC_EN_CIBLE (défaut « curtin in-target -- »).
set -eu
SOURCE="${FC_SOURCE:-/cdrom/fullclear}"
CIBLE="${FC_CIBLE:-/target}"
EN_CIBLE="${FC_EN_CIBLE:-curtin in-target --}"
HORS_LIGNE=non
# shellcheck source=/dev/null
[ -r "$SOURCE/poste/premier-demarrage/tang.conf" ] && . "$SOURCE/poste/premier-demarrage/tang.conf"
echo "fullclear : Wi-Fi depuis l'écran de connexion, menu Wi-Fi (console 6 et premier démarrage)"
src="$SOURCE/poste/hors-ligne"
install -D -m 0644 "$src/50-fullclear-wifi-connexion.rules" "$CIBLE/etc/polkit-1/rules.d/50-fullclear-wifi-connexion.rules"
install -D -m 0755 "$src/fullclear-wifi" "$CIBLE/usr/local/sbin/fullclear-wifi"
install -D -m 0644 "$src/fullclear-wifi-console.service" "$CIBLE/etc/systemd/system/fullclear-wifi-console.service"
install -D -m 0755 "$src/90-fullclear-wifi-systeme" "$CIBLE/etc/NetworkManager/dispatcher.d/90-fullclear-wifi-systeme"
# Activé par le lien de systemd (comme « systemctl enable »), sans dépendre de la commande dans la cible.
mkdir -p "$CIBLE/etc/systemd/system/multi-user.target.wants"
ln -sf /etc/systemd/system/fullclear-wifi-console.service "$CIBLE/etc/systemd/system/multi-user.target.wants/fullclear-wifi-console.service"

# Serveur SSH pour Ansible, par clé seulement : installé ici, pas par l'installateur (voir autoinstall.yaml).
# 00- : lu avant 50-cloud-init.conf (sshd garde la première valeur). Le rôle (ssh.yml) reprend ce même fichier.
install -d -m 0755 "$CIBLE/etc/ssh/sshd_config.d"
printf '# Écrit par hors-ligne/preparer-cible.sh : SSH par clé seulement, administrateurs du poste seulement.\nPasswordAuthentication no\nKbdInteractiveAuthentication no\nAllowGroups sudo\n' \
  > "$CIBLE/etc/ssh/sshd_config.d/00-fullclear.conf"

if [ "$HORS_LIGNE" != oui ]; then
  $EN_CIBLE sh -c "apt-get update -q && DEBIAN_FRONTEND=noninteractive apt-get install -y -q openssh-server" \
    || echo "fullclear : pas de réseau, serveur SSH non installé (sudo apt install openssh-server plus tard)."
  echo "fullclear : ISO sans mode hors ligne (HORS_LIGNE=$HORS_LIGNE), rien d'autre à faire."
  exit 0
fi
pool="$SOURCE/paquets"
[ -s "$pool/Packages" ] && [ -s "$pool/LISTE" ] || { echo "fullclear : ARRÊT, pool de paquets absent de l'ISO ($pool)" >&2; exit 1; }
liste="$(tr '\n' ' ' < "$pool/LISTE")"
case "$liste" in *[!a-z0-9.+\ -]*) echo "fullclear : ARRÊT, LISTE invalide" >&2; exit 1 ;; esac

echo "fullclear : installation hors ligne de : $liste"
# Le pool est GARDÉ sur le poste (/var/lib/fullclear/paquets) : le premier démarrage y prend tous les logiciels du
# rôle (installer-poste.sh --paquets-locaux), puis l'efface. Ses listes apt sont à part : les sources apt du poste
# ne changent pas, et aucune source « trusted » n'y est ajoutée.
copie_rel=/var/lib/fullclear/paquets
copie="$CIBLE$copie_rel"
outils="$CIBLE/var/cache/fullclear-apt"
rm -rf "$copie" "$outils"
mkdir -p "$copie" "$outils/listes/partial" "$outils/aucune-autre-source"
# 2 à 3 Go à copier : contrôle de la place, puis avancement toutes les 10 s (sur l'eMMC d'un Surface, cela dure plusieurs
# minutes et l'installation semblait bloquée).
taille="$(du -sm "$pool" | cut -f1)"
libre="$(df -Pm "$CIBLE" | awk 'NR == 2 { print $4 }')"
if [ "$libre" -lt $(( taille + ${FC_MARGE_MO:-6000} )) ]; then
  echo "fullclear : ARRÊT, disque trop petit : $libre Mo libres, il faut $taille Mo pour les logiciels et ${FC_MARGE_MO:-6000} Mo pour les installer" >&2
  exit 1
fi
echo "fullclear : copie des logiciels de la clé sur le disque, $taille Mo ($libre Mo libres). Ne pas éteindre."
cp -a "$pool"/. "$copie/" &
copie_pid=$!
secondes=0
while kill -0 "$copie_pid" 2>/dev/null; do
  sleep 1; secondes=$(( secondes + 1 ))
  if [ $(( secondes % ${FC_PAS_COPIE:-10} )) = 0 ]; then
    echo "fullclear : copie des logiciels, $(du -sm "$copie" 2>/dev/null | cut -f1) Mo sur $taille Mo"
  fi
done
wait "$copie_pid" || { echo "fullclear : ARRÊT, copie des logiciels interrompue (clé USB ou disque ?)" >&2; exit 1; }
echo "fullclear : copie des logiciels terminée."
# Pool de l'ISO seulement : il vient de l'ISO vérifiée (SHA256SUMS), et chaque .deb a été vérifié au moment de la
# fabrication (outils/preparer-paquets.sh : archive Ubuntu et dépôt Google signés, SHA256 épinglés).
printf 'deb [trusted=yes] file:%s ./\n' "$copie_rel" > "$outils/sources.list"
opts="-o Dir::Etc::SourceList=/var/cache/fullclear-apt/sources.list -o Dir::Etc::SourceParts=/var/cache/fullclear-apt/aucune-autre-source"
opts="$opts -o Dir::State::Lists=/var/cache/fullclear-apt/listes -o APT::Get::List-Cleanup=false -o Acquire::Languages=none"
# shellcheck disable=SC2086
$EN_CIBLE sh -c "apt-get $opts update -q && DEBIAN_FRONTEND=noninteractive apt-get $opts install -y -q --no-install-recommends $liste"
rm -rf "$outils"

echo "fullclear : finalisation au premier réseau"
install -D -m 0755 "$src/fullclear-finalisation" "$CIBLE/usr/local/sbin/fullclear-finalisation"
install -D -m 0644 "$src/fullclear-finalisation.service" "$CIBLE/etc/systemd/system/fullclear-finalisation.service"
mkdir -p "$CIBLE/etc/fullclear"
printf '# Écrit par hors-ligne/preparer-cible.sh : poste installé sans réseau, finalisation au premier réseau.\n' \
  > "$CIBLE/etc/fullclear/hors-ligne"
# Le premier démarrage n'attend plus le réseau (il n'en a plus besoin) : pas d'attente de network-online.
unite="$CIBLE/etc/systemd/system/fullclear-premier-demarrage.service"
[ ! -f "$unite" ] || sed -i -e '/^Wants=network-online.target$/d' -e 's/^After=network-online.target /After=/' "$unite"
$EN_CIBLE systemctl enable fullclear-finalisation.service
echo "fullclear : préparation hors ligne terminée."
