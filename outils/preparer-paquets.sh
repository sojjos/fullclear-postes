#!/usr/bin/env bash
# Fabrique le pool local de paquets de l'ISO hors ligne (outils/preparer-iso.sh avec HORS_LIGNE=oui).
#
# Usage (en root, dans un conteneur ubuntu:26.04, réseau ouvert) :
#   bash outils/preparer-paquets.sh <dossier de sortie vide>
# Variable : POOL_COMPLET=non pour le seul pool minimal (Ansible, curl, git, Clevis : ancienne ISO hors ligne).
#
# Sortie :
#   *.deb, Packages, LISTE   dépôt apt local : tout ce que le rôle base installe par apt, AVEC toutes les dépendances
#                            (calculées comme si rien n'était installé), et Google Chrome ; LISTE = paquets installés
#                            pendant l'installation (Ansible, curl, git, Clevis...)
#   LISTE-COMPLETE           tous les paquets, triés : nom, version, architecture, SHA256. Son empreinte est affichée à la
#                            fin : deux ISO avec la même empreinte contiennent exactement les mêmes paquets
#   logiciels/               RustDesk et ArtCraft, aux versions et SHA256 épinglés dans le rôle (defaults/main.yml),
#                            rangés comme sur GitHub (le rôle les lit par file:// au lieu de https://)
#   cles/google-chrome.asc   clé du dépôt Google, empreinte principale vérifiée (base_chrome_cle_empreinte)
#   cles/claude-desktop.asc  clé du dépôt de Claude Desktop, empreinte vérifiée (base_claude_cle_empreinte)
#
# Sécurité : les paquets Ubuntu viennent de l'archive signée (vérifiée par apt) ; Chrome du dépôt Google signé par la
# clé dont l'empreinte est épinglée dans le rôle ; RustDesk et ArtCraft sont refusés si leur SHA256 diffère de celui
# épinglé dans le rôle. Aucun secret.
set -euo pipefail
sortie="${1:?dossier de sortie}"
racine="$(cd "$(dirname "$0")/.." && pwd)"
SERIE_CODE="${SERIE_CODE:-resolute}"
POOL_COMPLET="${POOL_COMPLET:-oui}"
# Installés pendant l'installation (hors-ligne/preparer-cible.sh) : ce qui sert au premier démarrage.
LISTE=(ansible-core curl git openssh-client openssh-server python3-apt ca-certificates
       cryptsetup systemd-cryptsetup clevis clevis-luks clevis-dracut clevis-systemd jose)
# Tout ce que le rôle base installe par apt (tasks/*.yml), pour l'appliquer sans réseau au premier démarrage.
ROLE=(gpg dconf-cli imagemagick fonts-montserrat unattended-upgrades plymouth plymouth-theme-spinner
      libreoffice-writer libreoffice-calc libreoffice-impress libreoffice-gtk3 libreoffice-l10n-fr libreoffice-help-fr
      hunspell-fr hyphen-fr mythes-fr fonts-crosextra-carlito fonts-crosextra-caladea language-pack-fr language-pack-gnome-fr
      ldap-utils openssl sssd-ldap sssd-tools libnss-sss libpam-sss systemd-resolved xdg-utils
      systemd-zram-generator yaru-theme-gtk yaru-theme-icon fonts-ubuntu xfce4-docklike-plugin xfce4-whiskermenu-plugin xsecurelock xss-lock x11-utils python3-gi
      nextcloud-desktop gnome-keyring libpam-gnome-keyring libsecret-tools libnotify-bin xdg-user-dirs)
# LibreOffice déjà sur l'ISO Xubuntu et que le rôle n'installe pas : dans le pool, pour que TOUT LibreOffice passe à la
# même version sans réseau (tasks/bureautique.yml). essai-libreoffice.sh vérifie qu'il n'en manque aucun.
ROLE+=(libreoffice-gnome libreoffice-style-elementary libreoffice-style-yaru fonts-opensymbol)
# Sans leurs dépendances, déjà sur l'ISO Ubuntu Desktop (Nautilus tirerait tout GNOME, 250 Mo, inutile sous Xubuntu).
# Nautilus lui-même : le module exige exactement la même version.
SANS_DEPENDANCES=(nautilus-nextcloud python3-nautilus gir1.2-nautilus-4.1 nautilus nautilus-data libnautilus-extension4)

arreter() { printf 'ARRÊT : %s\n' "$*" >&2; exit 1; }
[ "$(id -u)" = 0 ] || arreter "à lancer en root (conteneur ubuntu:26.04)"
code="$(. /etc/os-release && printf '%s' "${VERSION_CODENAME:-}")"
[ "$code" = "$SERIE_CODE" ] || arreter "série $SERIE_CODE attendue (trouvé « $code ») : les paquets doivent être ceux du poste"
[ "$(dpkg --print-architecture)" = amd64 ] || arreter "architecture amd64 attendue"
mkdir -p "$sortie"
[ -z "$(ls -A "$sortie")" ] || arreter "$sortie n'est pas vide"

export DEBIAN_FRONTEND=noninteractive
apt-get update -qq
# squashfs-tools : pour outils/preparer-iso.sh (INSTALLATEUR_AUTO).
apt-get install -y -qq apt-utils curl gpg python3-yaml ca-certificates squashfs-tools >/dev/null

travail="$(mktemp -d)"; trap 'rm -rf "$travail"' EXIT
chmod 0755 "$travail"   # apt télécharge sous l'utilisateur _apt
mkdir -p "$travail/archives/partial" "$sortie/logiciels" "$sortie/cles"
: > "$travail/status"
locaux=()
if [ "$POOL_COMPLET" = oui ]; then
  # Valeurs épinglées lues dans le rôle (une seule source).
  python3 -I - "$racine/ansible/roles/base/defaults/main.yml" > "$travail/epingles.sh" <<'PY'
import shlex, sys, yaml
d = yaml.safe_load(open(sys.argv[1], encoding="utf-8"))
print("CHROME_CLE_URL=%s" % shlex.quote(d["base_chrome_cle_url_internet"]))
print("CHROME_EMPREINTE=%s" % shlex.quote(d["base_chrome_cle_empreinte"]))
print("CLAUDE_CLE_URL=%s" % shlex.quote(d["base_claude_cle_url_internet"]))
print("CLAUDE_EMPREINTE=%s" % shlex.quote(d["base_claude_cle_empreinte"]))
print("CLAUDE_DEPOT=%s" % shlex.quote(d["base_claude_depot"]))
print("CLAUDE_PAQUETS=%s" % shlex.quote(" ".join(["claude-desktop"] + d["base_claude_complements"])))
print("RUSTDESK_VERSION=%s" % shlex.quote(str(d["base_rustdesk_version"])))
print("RUSTDESK_SHA256=%s" % shlex.quote(d["base_rustdesk_sha256"]))
print("ARTCRAFT_SOURCE=%s" % shlex.quote(d["base_artcraft_source_internet"]))
print("ARTCRAFT=%s" % shlex.quote("\n".join("%s %s %s" % (a["nom"], a["version"], a["sha256"]) for a in d["base_artcraft_applications"])))
PY
  # shellcheck source=/dev/null
  . "$travail/epingles.sh"
  # Empreinte de la clé PRINCIPALE (première ligne « fpr: »), et une seule clé principale. La chercher n'importe où laisserait
  # passer la clé d'un autre, à laquelle la clé attendue aurait été ajoutée comme sous-clé (une clé publique suffit).
  cle_attendue() { [ "$(grep -m1 '^fpr:' "$1")" = "fpr:::::::::$2:" ] && [ "$(grep -c '^pub:' "$1")" = 1 ]; }

  echo "Google Chrome : clé du dépôt (empreinte $CHROME_EMPREINTE)"
  curl -fsSL -o "$sortie/cles/google-chrome.asc" "$CHROME_CLE_URL"
  gpg --show-keys --with-colons "$sortie/cles/google-chrome.asc" > "$travail/chrome-cle.txt"
  cle_attendue "$travail/chrome-cle.txt" "$CHROME_EMPREINTE" \
    || arreter "clé Google : empreinte inattendue ou plusieurs clés principales"
  gpg --dearmor --yes -o "$travail/google-chrome.gpg" "$sortie/cles/google-chrome.asc"
  mkdir -p "$travail/sources.d"
  printf 'deb [arch=amd64 signed-by=%s] https://dl.google.com/linux/chrome-stable/deb/ stable main\n' \
    "$travail/google-chrome.gpg" > "$travail/sources.d/google-chrome.list"
  ROLE+=(google-chrome-stable)

  echo "Claude Desktop : clé du dépôt (empreinte $CLAUDE_EMPREINTE)"
  curl -fsSL -o "$sortie/cles/claude-desktop.asc" "$CLAUDE_CLE_URL"
  gpg --show-keys --with-colons "$sortie/cles/claude-desktop.asc" > "$travail/claude-cle.txt"
  cle_attendue "$travail/claude-cle.txt" "$CLAUDE_EMPREINTE" \
    || arreter "clé Claude Desktop : empreinte inattendue ou plusieurs clés principales"
  gpg --dearmor --yes -o "$travail/claude-desktop.gpg" "$sortie/cles/claude-desktop.asc"
  printf 'deb [arch=amd64 signed-by=%s] %s stable main\n' "$travail/claude-desktop.gpg" "$CLAUDE_DEPOT" \
    > "$travail/sources.d/claude-desktop.list"
  # Même épinglage que sur le poste : de ce dépôt, seulement claude-desktop.
  hote_claude="$(printf '%s' "$CLAUDE_DEPOT" | sed -E 's#^https?://([^/]+).*#\1#')"
  printf 'Package: claude-desktop\nPin: origin "%s"\nPin-Priority: 500\n\nPackage: *\nPin: origin "%s"\nPin-Priority: -1\n' \
    "$hote_claude" "$hote_claude" > "$travail/preferences"

  echo "RustDesk $RUSTDESK_VERSION (SHA256 épinglé)"
  deb="rustdesk-$RUSTDESK_VERSION-x86_64.deb"
  mkdir -p "$sortie/logiciels/rustdesk/releases/download/$RUSTDESK_VERSION"
  f="$sortie/logiciels/rustdesk/releases/download/$RUSTDESK_VERSION/$deb"
  curl -fsSL --retry 3 -o "$f" "https://github.com/rustdesk/rustdesk/releases/download/$RUSTDESK_VERSION/$deb"
  [ "$(sha256sum "$f" | cut -d' ' -f1)" = "$RUSTDESK_SHA256" ] || arreter "RustDesk : SHA256 différent de celui épinglé"
  locaux+=("$f")

  echo "ArtCraft (versions et SHA256 épinglés)"
  while read -r app version empreinte; do
    [ -n "$app" ] || continue
    deb="$app-$version-linux-x86_64.deb"
    d="$sortie/logiciels/storytold/$app/releases/download/v$version"
    mkdir -p "$d"
    curl -fsSL --retry 3 --max-time 1800 -o "$d/$deb" "$ARTCRAFT_SOURCE/$app/releases/download/v$version/$deb"
    [ "$(sha256sum "$d/$deb" | cut -d' ' -f1)" = "$empreinte" ] || arreter "$app : SHA256 différent de celui épinglé"
    echo "   $app $version"
    locaux+=("$d/$deb")
  done <<< "$ARTCRAFT"
fi

# État dpkg vide : apt télécharge toute la chaîne de dépendances, pas seulement ce qui manque à ce conteneur.
paquets=("${LISTE[@]}")
[ "$POOL_COMPLET" != oui ] || paquets+=("${ROLE[@]}")
opts=(-o Dir::State::status="$travail/status" -o Dir::Cache::archives="$travail/archives")
[ ! -f "$travail/preferences" ] || opts+=(-o Dir::Etc::Preferences="$travail/preferences")
if [ "$POOL_COMPLET" = oui ]; then
  opts+=(-o Dir::Etc::SourceParts="$travail/sources.d" -o Dir::State::Lists="$travail/listes")
  mkdir -p "$travail/listes/partial"
  cp /etc/apt/sources.list.d/* "$travail/sources.d/" 2>/dev/null || true
  apt-get "${opts[@]}" update -qq
fi
# Avec les paquets recommandés : le rôle installe par apt avec eux (comme en ligne) ; sans eux, des outils manqueraient
# (par exemple fontconfig pour écrire le nom du PC sur le fond d'écran).
apt-get install -y -qq --download-only "${opts[@]}" "${paquets[@]}" "${locaux[@]}" >/dev/null
if [ "$POOL_COMPLET" = oui ]; then
  # Claude Desktop SANS ses recommandations (qemu-system-x86, ovmf, virtiofsd : plusieurs centaines de Mo), comme le
  # rôle l'installe (install_recommends: false) ; ses compléments utiles sont nommés dans base_claude_complements.
  # shellcheck disable=SC2086
  apt-get install -y -qq --download-only --no-install-recommends "${opts[@]}" $CLAUDE_PAQUETS >/dev/null
  # shellcheck disable=SC2206
  paquets+=($CLAUDE_PAQUETS)
fi
cp "$travail/archives/"*.deb "$sortie/"
if [ "$POOL_COMPLET" = oui ]; then
  (cd "$travail/archives" && apt-get download -qq "${opts[@]}" "${SANS_DEPENDANCES[@]}" >/dev/null && for p in "${SANS_DEPENDANCES[@]}"; do cp "$p"_*.deb "$sortie/"; done)
  paquets+=("${SANS_DEPENDANCES[@]}")
fi
(cd "$sortie" && apt-ftparchive packages . > Packages 2>/dev/null)
printf '%s\n' "${LISTE[@]}" > "$sortie/LISTE"
for p in "${paquets[@]}"; do
  grep -qx "Package: $p" "$sortie/Packages" || arreter "$p absent du pool"
done
awk '/^Package: / { p = $2 } /^Version: / { v = $2 } /^Architecture: / { a = $2 } /^SHA256: / { s = $2 }
     /^$/ { if (p) print p, v, a, s; p = "" } END { if (p) print p, v, a, s }' "$sortie/Packages" | LC_ALL=C sort > "$sortie/LISTE-COMPLETE"
nombre="$(find "$sortie" -name '*.deb' | wc -l)"
[ "$(grep -cE '^[^ ]+ [^ ]+ [^ ]+ [0-9a-f]{64}$' "$sortie/LISTE-COMPLETE")" = "$nombre" ] || arreter "liste complète des paquets incohérente avec le pool"
echo "Empreinte du pool (SHA256 de LISTE-COMPLETE) : $(sha256sum < "$sortie/LISTE-COMPLETE" | cut -d' ' -f1)"
echo "Pool hors ligne : $(find "$sortie" -name '*.deb' | wc -l) paquets, $(du -sh "$sortie" | cut -f1)"
