#!/usr/bin/env bash
# Fabrique les ISO de clé USB Full Clear : Ubuntu Desktop et Xubuntu 26.04 LTS, à refaire chaque mois.
#
# Usage (à la racine du dépôt, conteneur ubuntu:26.04 non privilégié, sans montage) :
#   SORTIE_ISO=<dossier vide> TANG_THP=<empreinte Tang> bash outils/preparer-iso.sh
# Sortie : fullclear-ubuntu-26.04-AAAAMM.iso, fullclear-xubuntu-26.04-AAAAMM.iso et SHA256SUMS dans SORTIE_ISO.
# Outils : curl, gnupg (gpgv), xorriso, rsync, coreutils, python3-yaml (posé par preparer-paquets.sh si HORS_LIGNE=oui).
#
# Variables :
#   SORTIE_ISO   dossier de sortie (obligatoire)
#   TANG_THP     empreinte du serveur Tang (`tang-show-keys` sur le serveur) : pas un secret, écrite dans l'ISO
#   TANG_URL     défaut https://tang.fullclear.be
#   SAVEURS      défaut « ubuntu xubuntu »
#   CACHE_ISO    dossier où garder les ISO officielles entre deux fabrications (défaut : dossier temporaire)
#   MOIS         défaut : mois courant (AAAAMM)
#   MIROIR_UBUNTU, MIROIR_XUBUNTU  autre source des ISO officielles (la signature Ubuntu reste exigée)
#   INSTALLATEUR_AUTO  oui (défaut) : sur la clé Xubuntu, l'installateur s'ouvre seul avec le bureau ; non : icône à
#                double-cliquer. Demande mksquashfs (squashfs-tools, installé tout seul avec HORS_LIGNE=oui).
#   HORS_LIGNE   oui : ISO qui s'installe SANS RÉSEAU (pool local de paquets fabriqué par outils/preparer-paquets.sh,
#                en root, dans un conteneur ubuntu:26.04 ; premier démarrage sans réseau ; finalisation au premier
#                réseau). non (défaut) : comportement d'avant (premier démarrage avec le câble réseau).
#   FC_RUSTDESK_SERVEUR, FC_RUSTDESK_CLE_PUBLIQUE  serveur RustDesk de Full Clear (nom, ports par défaut 21115 à
#                21117) et sa clé publique (contenu de id_ed25519.pub du serveur hbbs : base64 d'une clé ed25519). Pas des
#                secrets : écrits dans premier-demarrage/rustdesk.conf ; le premier démarrage ne demande alors que le mot
#                de passe permanent RustDesk. Les deux ou aucun ; une clé mal formée est refusée.
#   FC_INSTALL_MDP mot de passe du compte d'installation « install » (administrateur, sudo), donné par
#                l'environnement (Coolify, valeur verrouillée). Seule son empreinte SHA-512 (openssl passwd -6, lu sur
#                l'entrée standard) entre dans l'autoinstall de l'ISO, qui ne demande alors plus de compte. Le texte en
#                clair n'est ni affiché, ni journalisé, ni écrit sur disque. Absent : l'installateur demande le compte.
#
# Sécurité : l'ISO officielle n'est utilisée que si SHA256SUMS porte une signature valide de la clé des images
# Ubuntu (outils/cles/ubuntu-cdimage.asc, empreinte vérifiée ci-dessous) et si son SHA256 correspond.
# Aucun secret n'entre dans l'ISO : le script refuse s'il en trouve un dans ce qui est copié.
set -euo pipefail
racine="$(cd "$(dirname "$0")/.." && pwd)"
SORTIE_ISO="${SORTIE_ISO:?SORTIE_ISO : dossier de sortie}"
SERIE="26.04"
SAVEURS="${SAVEURS:-ubuntu xubuntu}"
MOIS="${MOIS:-$(date +%Y%m)}"
TANG_URL="${TANG_URL:-https://tang.fullclear.be}"
TANG_THP="${TANG_THP:-}"
HORS_LIGNE="${HORS_LIGNE:-non}"
INSTALLATEUR_AUTO="${INSTALLATEUR_AUTO:-oui}"
CLE_UBUNTU_EMPREINTE="843938DF228D22F7B3742BC0D94AA3F0EFE21092"   # Ubuntu CD Image Automatic Signing Key (2012)

echo_() { printf '== %s\n' "$*"; }
arreter() { printf 'ARRÊT : %s\n' "$*" >&2; exit 1; }
printf '%s' "$TANG_THP" | grep -Eq '^[A-Za-z0-9_-]{20,}$' || arreter "TANG_THP manquant ou invalide (empreinte du serveur Tang)"
case "$HORS_LIGNE" in oui|non) ;; *) arreter "HORS_LIGNE vaut oui ou non" ;; esac
case "$INSTALLATEUR_AUTO" in oui|non) ;; *) arreter "INSTALLATEUR_AUTO vaut oui ou non" ;; esac
FC_RUSTDESK_SERVEUR="${FC_RUSTDESK_SERVEUR:-}"; FC_RUSTDESK_CLE_PUBLIQUE="${FC_RUSTDESK_CLE_PUBLIQUE:-}"
if [ -n "$FC_RUSTDESK_SERVEUR$FC_RUSTDESK_CLE_PUBLIQUE" ]; then
  printf '%s' "$FC_RUSTDESK_SERVEUR" | grep -Eqx '[A-Za-z0-9]([A-Za-z0-9.-]*[A-Za-z0-9])?' \
    || arreter "FC_RUSTDESK_SERVEUR invalide (nom du serveur seul, sans port ni https://)"
  printf '%s' "$FC_RUSTDESK_CLE_PUBLIQUE" | grep -Eqx '[A-Za-z0-9+/]{42}[AEIMQUYcgkosw048]=' \
    && [ "$(printf '%s' "$FC_RUSTDESK_CLE_PUBLIQUE" | base64 -d 2>/dev/null | wc -c)" = 32 ] \
    || arreter "FC_RUSTDESK_CLE_PUBLIQUE invalide : base64 d'une clé ed25519 attendu (44 caractères, id_ed25519.pub du serveur)"
fi
[ "$HORS_LIGNE" = oui ] || python3 -I -c 'import yaml' 2>/dev/null || arreter "paquet python3-yaml manquant (contrôle d'autoinstall.yaml)"
if [ "$INSTALLATEUR_AUTO" = oui ] && [[ " $SAVEURS " == *" xubuntu "* ]] && [ "$HORS_LIGNE" != oui ] && ! command -v mksquashfs >/dev/null; then
  echo_ "ATTENTION : paquet squashfs-tools absent : l'installateur Xubuntu ne s'ouvrira pas seul (icône du bureau)"
  INSTALLATEUR_AUTO=non
fi
mkdir -p "$SORTIE_ISO"
travail="$(mktemp -d)"; trap 'rm -rf "$travail"' EXIT
cache="${CACHE_ISO:-$travail/cache}"; mkdir -p "$cache"

echo_ "Clé de signature des images Ubuntu"
export GNUPGHOME="$travail/gnupg"; mkdir -m 700 "$GNUPGHOME"
gpg --batch --quiet --show-keys --with-colons "$racine/outils/cles/ubuntu-cdimage.asc" > "$travail/ubuntu-cle.txt"
# Clé principale (première ligne « fpr: »), et une seule : une sous-clé ajoutée à la clé d'un autre ne passe pas.
[ "$(grep -m1 '^fpr:' "$travail/ubuntu-cle.txt")" = "fpr:::::::::$CLE_UBUNTU_EMPREINTE:" ] && [ "$(grep -c '^pub:' "$travail/ubuntu-cle.txt")" = 1 ] \
  || arreter "outils/cles/ubuntu-cdimage.asc n'a pas l'empreinte attendue"
gpg --batch --quiet --dearmor -o "$travail/ubuntu-cdimage.gpg" "$racine/outils/cles/ubuntu-cdimage.asc"

echo_ "Contenu Full Clear de l'ISO (sans essais ni fichiers locaux)"
contenu="$travail/fullclear"
mkdir -p "$contenu/poste"
rsync -a --exclude .git --exclude tests/ --exclude 'ansible/inventaire.ini' --exclude 'ansible/coffre.yml' \
  --exclude '*.iso' "$racine/" "$contenu/poste/"
TANG_HOTE="$(printf '%s' "$TANG_URL" | sed -E 's#^https?://([^/:]+).*#\1#')"
printf '# Écrit par outils/preparer-iso.sh (pas un secret).\nTANG_URL="%s"\nTANG_HOTE="%s"\nTANG_THP="%s"\nHORS_LIGNE="%s"\n' \
  "$TANG_URL" "$TANG_HOTE" "$TANG_THP" "$HORS_LIGNE" > "$contenu/poste/premier-demarrage/tang.conf"
# Commit du dépôt mis sur la clé : point de départ de la mise à jour automatique (installer-poste.sh le lit).
# Seulement depuis un clone propre dont HEAD est publié sur la branche suivie par les postes (BRANCHE_ISO, main par
# défaut) : un commit local ou modifié serait inconnu des postes et bloquerait leur mise à jour automatique.
BRANCHE_ISO="${BRANCHE_ISO:-main}"
commit_iso="$(git -C "$racine" rev-parse HEAD 2>/dev/null || true)"
if [ ! -d "$racine/.git" ] || ! [[ "$commit_iso" =~ ^[0-9a-f]{40}$ ]]; then
  echo_ "ATTENTION : pas de clone git ($racine) : l'ISO n'aura pas de COMMIT (avertissement au premier démarrage)"
elif [ -n "$(git -C "$racine" status --porcelain 2>/dev/null)" ]; then
  echo_ "ATTENTION : clone modifié (git status) : l'ISO n'aura pas de COMMIT"
elif ! git -C "$racine" merge-base --is-ancestor "$commit_iso" "origin/$BRANCHE_ISO" 2>/dev/null; then
  echo_ "ATTENTION : HEAD ($commit_iso) n'est pas publié sur origin/$BRANCHE_ISO : l'ISO n'aura pas de COMMIT"
else
  echo "$commit_iso" > "$contenu/poste/COMMIT"; echo_ "Commit du dépôt : $commit_iso (publié sur origin/$BRANCHE_ISO)"
fi
# Garde-fou : aucun secret dans ce qui part sur la clé.
if grep -rIlE -e '-----BEGIN [A-Z ]*PRIVATE KEY-----' \
     -e '^\s*base_(sssd_liaison_mot_de_passe|rustdesk_mot_de_passe|luks_cle_secours):\s*"[^A"{]' "$contenu" \
     | grep -v '/coffre.exemple.yml$' | grep -q .; then
  arreter "un fichier ressemble à un secret dans le contenu de l'ISO"
fi
[ ! -e "$contenu/poste/ansible/coffre.yml" ] || arreter "coffre.yml ne doit pas entrer dans l'ISO"
# Mise à jour automatique : un poste sans aucune clé de signature autorisée refuse toutes les mises à jour. L'ISO n'est
# donc fabriquée que si cles/signataires-autorises contient au moins une clé publique.
grep -qE '^[^#[:space:]].* (ssh-ed25519|ssh-rsa|ecdsa-sha2-[a-z0-9-]+|sk-ssh-ed25519@openssh.com) ' "$contenu/poste/cles/signataires-autorises" 2>/dev/null \
  || arreter "cles/signataires-autorises ne contient aucune clé publique : les postes refuseraient toute mise à jour"
rm -f "$contenu/poste/premier-demarrage/rustdesk.conf"
if [ -n "$FC_RUSTDESK_SERVEUR" ]; then
  printf '# Écrit par outils/preparer-iso.sh (pas un secret).\nRUSTDESK_SERVEUR="%s"\nRUSTDESK_CLE_PUBLIQUE="%s"\n' \
    "$FC_RUSTDESK_SERVEUR" "$FC_RUSTDESK_CLE_PUBLIQUE" > "$contenu/poste/premier-demarrage/rustdesk.conf"
  echo_ "Serveur RustDesk : $FC_RUSTDESK_SERVEUR (clé publique $FC_RUSTDESK_CLE_PUBLIQUE)"
fi
if [ "$HORS_LIGNE" = oui ]; then
  echo_ "Pool local de paquets (installation sans réseau)"
  bash "$racine/outils/preparer-paquets.sh" "$contenu/paquets" || arreter "pool de paquets hors ligne"
fi

# autoinstall de l'ISO : celui du dépôt, ou, avec FC_INSTALL_MDP, le compte « install » déjà rempli.
autoinstall_iso="$racine/autoinstall.yaml"
if [ -n "${FC_INSTALL_MDP:-}" ]; then
  echo_ "Compte d'installation « install » (empreinte SHA-512 du mot de passe, jamais le mot de passe)"
  empreinte="$(printf '%s' "$FC_INSTALL_MDP" | openssl passwd -6 -stdin)"
  unset FC_INSTALL_MDP
  [[ "$empreinte" =~ ^\$6\$ ]] || arreter "empreinte du mot de passe d'installation"
  autoinstall_iso="$travail/autoinstall.yaml"
  EMPREINTE="$empreinte" awk '
    /^  interactive-sections:$/ { saute = 1; next }
    saute && /^    - identity$/ { saute = 0
      print "  identity:"
      print "    hostname: fc-poste"
      print "    realname: Installation Full Clear"
      print "    username: install"
      print "    password: \"" ENVIRON["EMPREINTE"] "\""
      next }
    { saute = 0; print }' "$racine/autoinstall.yaml" > "$autoinstall_iso"
  unset empreinte
  grep -q '^    username: install$' "$autoinstall_iso" && ! grep -q '^  interactive-sections:' "$autoinstall_iso" \
    || arreter "autoinstall : compte d'installation non écrit"
fi

for saveur in $SAVEURS; do
  case "$saveur" in
    ubuntu)  base="${MIROIR_UBUNTU:-https://releases.ubuntu.com/$SERIE}" ;;
    xubuntu) base="${MIROIR_XUBUNTU:-https://cdimage.ubuntu.com/xubuntu/releases/$SERIE/release}" ;;
    *) arreter "saveur inconnue : $saveur" ;;
  esac
  echo_ "$saveur : ISO officielle"
  curl -fsSL -o "$travail/$saveur.SHA256SUMS" "$base/SHA256SUMS"
  curl -fsSL -o "$travail/$saveur.SHA256SUMS.gpg" "$base/SHA256SUMS.gpg"
  gpgv --keyring "$travail/ubuntu-cdimage.gpg" "$travail/$saveur.SHA256SUMS.gpg" "$travail/$saveur.SHA256SUMS" 2>/dev/null \
    || arreter "$saveur : signature de SHA256SUMS invalide"
  iso="$(grep -oE "$saveur-$SERIE(\.[0-9]+)?-desktop-amd64\.iso$" "$travail/$saveur.SHA256SUMS" | sort -V | tail -1)"
  [ -n "$iso" ] || arreter "$saveur : pas d'ISO desktop $SERIE dans SHA256SUMS"
  attendu="$(grep -E "[ *]$iso\$" "$travail/$saveur.SHA256SUMS" | cut -d' ' -f1)"
  if [ ! -f "$cache/$iso" ] || [ "$(sha256sum "$cache/$iso" | cut -d' ' -f1)" != "$attendu" ]; then
    echo "   téléchargement de $iso"
    curl -fSL --retry 3 -o "$cache/$iso" "$base/$iso"
  fi
  [ "$(sha256sum "$cache/$iso" | cut -d' ' -f1)" = "$attendu" ] || arreter "$saveur : SHA256 de $iso incorrect"
  echo "   $iso : signature et SHA256 vérifiés"

  # Tout paquet que l'installateur demandera doit être dans l'ISO officielle : sinon, sans réseau, il s'arrête après avoir
  # effacé le disque.
  listes="$travail/listes-$saveur"; mkdir -p "$listes"
  extraire=(-extract /dists "$listes/dists")
  while IFS= read -r f; do extraire+=(-extract "$f" "$listes$f"); done < <(xorriso -indev "$cache/$iso" \
    -find /casper -maxdepth 1 \( -name '*.manifest' -o -name install-sources.yaml \) 2>/dev/null | tr -d "'")
  xorriso -osirrox on -indev "$cache/$iso" "${extraire[@]}" >"$travail/listes-$saveur.log" 2>&1 \
    || arreter "$saveur : listes de paquets illisibles dans l'ISO officielle"
  controle="$(python3 -I "$racine/outils/controler-autoinstall.py" "$autoinstall_iso" "$listes" 2>&1)" \
    || { printf '%s\n' "$controle" >&2; arreter "$saveur : autoinstall.yaml a besoin du réseau"; }
  echo "   $controle"

  # Xubuntu : son installateur ne s'ouvre pas seul (son service attend graphical-session.target, que XFCE n'active pas).
  # Une petite couche (dossier live/) s'ajoute au système de la clé et l'ouvre avec le bureau. Elle n'est pas copiée sur
  # le poste, et la confirmation avant d'effacer le disque reste demandée. Ubuntu : l'installateur s'ouvre déjà seul.
  live=()
  if [ "$saveur" = xubuntu ] && [ "$INSTALLATEUR_AUTO" = oui ]; then
    couche=minimal.standard.live.fullclear.squashfs
    xorriso -osirrox on -indev "$cache/$iso" -extract /boot/grub/grub.cfg "$travail/grub.cfg" \
      -extract /md5sum.txt "$travail/md5sum.txt" >"$travail/live.log" 2>&1 || arreter "$saveur : menu de démarrage illisible"
    chmod u+w "$travail/grub.cfg" "$travail/md5sum.txt"
    grep -q '  \./casper/minimal\.standard\.live\.squashfs$' "$travail/md5sum.txt" || arreter "$saveur : couches de l'ISO officielle changées"
    sed -i "s#^\([[:space:]]*linux[[:space:]][[:space:]]*/casper/vmlinuz\)#\1 layerfs-path=$couche#" "$travail/grub.cfg"
    [ "$(grep -c "layerfs-path=$couche" "$travail/grub.cfg")" = "$(grep -cE '^[[:space:]]*linux[[:space:]]' "$travail/grub.cfg")" ] \
      && grep -q "layerfs-path=$couche" "$travail/grub.cfg" || arreter "$saveur : menu de démarrage inattendu"
    rm -f "$travail/$couche"
    mksquashfs "$racine/live" "$travail/$couche" -all-root -noappend -quiet >"$travail/live.log" 2>&1 || arreter "$saveur : couche de la clé"
    # La clé contrôle ses fichiers au démarrage (md5sum.txt) : le menu modifié et la couche y sont inscrits.
    sed -i '\#  \./boot/grub/grub\.cfg$#d' "$travail/md5sum.txt"
    printf '%s  ./boot/grub/grub.cfg\n%s  ./casper/%s\n' "$(md5sum < "$travail/grub.cfg" | cut -d' ' -f1)" \
      "$(md5sum < "$travail/$couche" | cut -d' ' -f1)" "$couche" >> "$travail/md5sum.txt"
    live=(-map "$travail/grub.cfg" /boot/grub/grub.cfg -map "$travail/$couche" "/casper/$couche" -map "$travail/md5sum.txt" /md5sum.txt)
    echo "   installateur ouvert avec le bureau de la clé"
  fi

  sortie="$SORTIE_ISO/fullclear-$saveur-$SERIE-$MOIS.iso"
  echo_ "$saveur : fabrication de $(basename "$sortie")"
  rm -f "$sortie"
  xorriso -indev "$cache/$iso" -outdev "$sortie" \
    -map "$autoinstall_iso" /autoinstall.yaml \
    -map "$contenu" /fullclear "${live[@]}" \
    -boot_image any replay >"$travail/xorriso-$saveur.log" 2>&1 \
    || { tail -20 "$travail/xorriso-$saveur.log" >&2; arreter "$saveur : xorriso a échoué"; }
done

echo_ "SHA256SUMS"
(cd "$SORTIE_ISO" && sha256sum fullclear-*-"$SERIE"-"$MOIS".iso > SHA256SUMS && cat SHA256SUMS)
# Rappel, en dernier pour être lu : sans cela, une publication suivante pourrait être refusée par les PC de cette ISO.
if [ -s "$contenu/poste/COMMIT" ]; then
  echo_ "À FAIRE avant de servir cette ISO : dans postes/publication/publier-postes.sh (dépôt app-fullclear), écrire"
  echo "   DERNIERE_ISO=\"$(cat "$contenu/poste/COMMIT")\""
fi
