#!/usr/bin/env bash
# Configure un PC Ubuntu DÉJÀ INSTALLÉ en poste Full Clear, en une commande :
#
#   curl -fsSL https://raw.githubusercontent.com/sojjos/fullclear-postes/main/installer-poste.sh | sudo bash
#
# Options (après « bash -s -- ») :
#   --sans-serveur        ne configure pas la connexion par l'annuaire (SSSD) ; à relancer plus tard
#   --annuaire NOM        authentik (défaut) ou lldap
#   --bureau NOM          gnome ou xfce (défaut : détecté ; XFCE si Xubuntu ou xfce4-session est installé)
#   --sans-artcraft       n'installe pas les applications ArtCraft (et les retire si elles sont installées)
#   --sans-bureautique    n'installe pas LibreOffice en français (essais ; ne retire rien)
#   --chiffrement         poste installé par la clé USB : lie le disque à Tang (avec --tang-thp), clé de secours demandée
#   --tang-thp EMPREINTE  empreinte du serveur Tang (tang-show-keys) ; --tang-url URL (défaut https://tang.fullclear.be)
#   --ca FICHIER          autorité de certification interne de l'annuaire (fichier PEM sur ce PC)
#   --coffre FICHIER      coffre Ansible chiffré : les secrets sont lus dedans au lieu d'être demandés
#   --retirer-sudo NOM    retire ce compte local du groupe sudo (répétable ; rien n'est retiré sans cette option)
#   --archive URL         autre source de l'archive (par exemple le VPS), avec --sha256
#   --sha256 EMPREINTE    empreinte SHA256 attendue de l'archive
#   --forcer              accepte une version d'Ubuntu non prévue
#   --secrets-fichier F   sans question (finalisation d'un poste installé hors ligne) : secrets lus dans F (root, 0600)
#   --paquets-locaux DIR  sans réseau : apt limité au pool local DIR (ISO hors ligne), Chrome, RustDesk, ArtCraft lus dedans
#   --exiger-annuaire     arrêt (code 3) si l'annuaire ne répond pas ou refuse la liaison, au lieu du mode sans serveur
#   --sans-question-rustdesk  ne demande rien pour RustDesk (nouvel essai du premier démarrage : déjà demandé)
#   --aide                affiche cette aide
#
# Ce que fait le script : vérifie Ubuntu, installe Ansible (apt), télécharge une version FIXE de la
# configuration et vérifie son empreinte, demande les secrets au clavier (sans les afficher, sans les
# écrire sur le disque), puis applique le rôle « base » sur ce PC (connexion locale).
# Pas de chiffrement du disque dans ce mode : on ne chiffre pas un disque déjà installé.
set -euo pipefail
# Même langue des messages d'apt quelle que soit la session : le rôle les lit (dépôt altéré ou en panne).
export LC_ALL=C.UTF-8

# Tout le script est dans la fonction « principal », appelée à la dernière ligne : avec « curl | bash »,
# bash a ainsi lu tout le script avant d'exécuter quoi que ce soit (pas d'exécution d'un script tronqué).
principal() {

# Version publiée : mise à jour par outils/publier-version.sh après chaque publication.
DEPOT="sojjos/fullclear-postes"
VERSION_CONFIG="A_PUBLIER"
SHA256="A_PUBLIER"
# Clé SSH publique de l'administrateur. VALEUR D'EXEMPLE : la remplacer par la vraie clé publique
# (une clé publique n'est pas un secret). Tant qu'elle est d'exemple, le script la demande.
CLE_SSH_ADMIN="ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIEXEMPLEexempleEXEMPLEexempleEXEMPLEexemple fcadmin@exemple"
ADMIN="fcadmin"
# Phrase temporaire PUBLIQUE posée par autoinstall.yaml (clé USB) : pas un secret, supprimée par --chiffrement.
PHRASE_INSTALLATION_ISO="fullclear-installation-temporaire"
LDAP_HOTE="postes.fullclear.be"
LDAP_PORT=636
JOURNAL="/var/log/fullclear-installation.log"

sans_serveur=0; annuaire="authentik"; bureau="auto"; artcraft=true; bureautique=true; chiffrement=false; tang_thp=""; tang_url="https://tang.fullclear.be"; ca=""; coffre=""; forcer=0
archive_url=""; archive_sha=""; retirer_sudo=(); commit_depart=""; secrets_fichier=""; admin_opts=(); paquets_locaux=""; apt_local=""
exiger_annuaire=0; question_rustdesk=1
# Commun avec la mise à jour automatique (fullclear-ansible-pull) : jamais deux installations Ansible en même temps.
# Dans /run/fullclear (0700, root) : un employé ne peut ni ouvrir ni bloquer ce verrou.
VERROU=/run/fullclear/installation.lock
# Écrit par la dernière étape du rôle seulement (depots-bilan.yml) : dépôts de Chrome, Claude ou Tailscale refusés.
REFUSES=/run/fullclear/depots-refuses
LIAISON_EN_PLACE=/etc/sssd/conf.d/90-liaison.conf

dire()   { printf '\n== %s\n' "$*"; }
info()   { printf '   %s\n' "$*"; }
# Code 3 : arrêt voulu, déjà expliqué par arreter (le piège ERR ne répète pas de message).
arreter() { printf '\nARRÊT : %s\n' "$*"; exit 3; }
# Tout échec inattendu affiche la ligne et la commande, au lieu de s'arrêter en silence.
# (Sur la sortie normale : la sortie d'erreur peut se perdre quand sudo ferme son terminal.)
echec_inattendu() {
  local code=$? ligne="$1" commande="$2"
  [ "$code" = 3 ] && exit 3
  printf '\nARRÊT : échec inattendu (code %s) à la ligne %s : %s\n' "$code" "$ligne" "$commande"
  printf 'Rien n'"'"'a été appliqué après cette ligne. Relancer la commande, ou transmettre ce message.\n'
  exit "$code"
}
set -E
trap 'echec_inattendu "$LINENO" "$BASH_COMMAND"' ERR
aide()   { sed -n '2,27p' "${BASH_SOURCE[0]:-/dev/null}" 2>/dev/null | sed 's/^# \{0,1\}//' || true; }

while [ $# -gt 0 ]; do
  case "$1" in
    --sans-serveur) sans_serveur=1 ;;
    --annuaire) annuaire="${2:?}"; shift ;;
    --bureau) bureau="${2:?}"; shift ;;
    --sans-artcraft) artcraft=false ;;
    --sans-bureautique) bureautique=false ;;
    --chiffrement) chiffrement=true ;;
    --tang-thp) tang_thp="${2:?}"; shift ;;
    --tang-url) tang_url="${2:?}"; shift ;;
    --ca) ca="${2:?}"; shift ;;
    --coffre) coffre="${2:?}"; shift ;;
    --retirer-sudo) retirer_sudo+=("${2:?}"); shift ;;
    --archive) archive_url="${2:?}"; shift ;;
    --sha256) archive_sha="${2:?}"; shift ;;
    --forcer) forcer=1 ;;
    --secrets-fichier) secrets_fichier="${2:?}"; shift ;;
    --paquets-locaux) paquets_locaux="${2:?}"; shift ;;
    --exiger-annuaire) exiger_annuaire=1 ;;
    --sans-question-rustdesk) question_rustdesk=0 ;;
    --aide|-h) aide; exit 0 ;;
    *) arreter "option inconnue : $1 (voir --aide)" ;;
  esac
  shift
done
case "$annuaire" in authentik|lldap) ;; *) arreter "--annuaire vaut authentik ou lldap" ;; esac
case "$bureau" in auto|gnome|xfce) ;; *) arreter "--bureau vaut gnome ou xfce" ;; esac
if [ "$chiffrement" = true ]; then
  [ -n "$tang_thp" ] || arreter "--chiffrement demande --tang-thp (empreinte du serveur Tang)"
  printf '%s' "$tang_thp" | grep -Eq '^[A-Za-z0-9_-]{20,}$' || arreter "--tang-thp : empreinte Tang invalide"
fi

[ "$(id -u)" = 0 ] || arreter "lancer avec sudo : curl -fsSL ... | sudo bash"
[ "$exiger_annuaire" = 0 ] || [ "$sans_serveur" = 0 ] || arreter "--exiger-annuaire et --sans-serveur ne vont pas ensemble"

# Un seul passage Ansible à la fois sur le poste (installation, premier démarrage, mise à jour automatique) : on attend
# jusqu'à 15 minutes que l'autre se termine.
install -d -m 0700 -o root -g root /run/fullclear
( umask 077; : >> "$VERROU" )
exec 8>"$VERROU"
if ! flock -n 8; then
  info "Une autre installation ou mise à jour Full Clear tourne : attente (15 minutes au plus)."
  flock -w 900 8 || arreter "une autre installation ou mise à jour Full Clear tourne encore après 15 minutes. Rien n'est cassé et rien n'a été changé : attendre qu'elle finisse, puis relancer la même commande ($VERROU)"
fi

# Les questions passent par le terminal, même quand le script arrive par « curl | sudo bash ».
# Avec --secrets-fichier (finalisation d'un poste installé hors ligne) : aucune question, aucun terminal.
if [ -n "$secrets_fichier" ]; then
  [ -f "$secrets_fichier" ] && [ "$(stat -c '%u %a' "$secrets_fichier")" = "0 600" ] \
    || arreter "--secrets-fichier : $secrets_fichier absent, ou pas root:root 0600"
  [ -z "$coffre" ] || arreter "--secrets-fichier et --coffre ne vont pas ensemble"
  exec 3</dev/null
  # Valeurs en base64, une par ligne NOM=valeur (fichier de fullclear-finalisation, vide aujourd'hui : aucun secret).
  secret_lu() { sed -n "s/^$1=//p" "$secrets_fichier" | head -1 | base64 -d 2>/dev/null || true; }
else
  exec 3</dev/tty 2>/dev/null || arreter "pas de terminal : lancer la commande dans un terminal ouvert sur ce PC"
fi
# FC_DELAI_QUESTION (premier démarrage) : secondes sans réponse avant d'abandonner (code 3), pour que l'écran de
# connexion arrive toujours. Vide : on attend sans limite (commande lancée à la main).
# Appelé dans « $(...) » : le message va au terminal, sinon il serait avalé avec la réponse.
sans_reponse() { printf '\nARRÊT : pas de réponse au clavier\n' >/dev/tty; exit 3; }
delai_question=()
[[ "${FC_DELAI_QUESTION:-}" =~ ^[0-9]+$ ]] && delai_question=(-t "$FC_DELAI_QUESTION")
lire_secret() {
  local valeur
  printf '%s' "$1" >/dev/tty
  IFS= read -rs "${delai_question[@]}" valeur <&3 || sans_reponse
  printf '\n' >/dev/tty
  printf '%s' "$valeur"
}
lire() {
  local valeur
  printf '%s' "$1" >/dev/tty
  IFS= read -r "${delai_question[@]}" valeur <&3 || sans_reponse
  printf '%s' "$valeur"
}
lire_mot_de_passe_nouveau() {
  local a b
  while true; do
    a="$(lire_secret "$1 : ")" || exit 3
    b="$(lire_secret "Confirmer : ")" || exit 3
    if [ -n "$a" ] && [ "$a" = "$b" ]; then printf '%s' "$a"; return; fi
    printf 'Vide ou différent, recommencer.\n' >/dev/tty
  done
}

dire "1. Système"
# os-release est lu dans un sous-shell : ses variables (VERSION, ID...) n'écrasent pas celles du script.
os_nom="$(. /etc/os-release && printf '%s' "${PRETTY_NAME:-inconnu}")"
os_cle="$(. /etc/os-release && printf '%s:%s' "${ID:-}" "${VERSION_ID:-}")"
info "$os_nom"
case "$os_cle" in
  ubuntu:26.04) info "Version prévue." ;;
  ubuntu:24.04) info "Ubuntu 24.04 : accepté (essayé en conteneur, voir README.md, section « PC déjà installé »)." ;;
  *) [ "$forcer" = 1 ] || arreter "Ubuntu 26.04 attendu (ou 24.04). Ajouter --forcer pour essayer quand même." ;;
esac

dire "2. Ansible et outils (apt)"
if [ -n "$paquets_locaux" ]; then
  # Pool local de l'ISO hors ligne : apt ne voit QUE ce dossier (aucune source réseau, aucune attente), pour ce script
  # et pour Ansible (APT_CONFIG est lu par apt-get et par le module apt). Les sources du poste ne changent pas.
  [ -s "$paquets_locaux/Packages" ] || arreter "--paquets-locaux : $paquets_locaux/Packages absent"
  paquets_locaux="$(readlink -f "$paquets_locaux")"
  apt_local="$(mktemp -d /run/fullclear-apt.XXXXXX)"
  mkdir -p "$apt_local/listes/partial" "$apt_local/aucune"
  printf 'deb [trusted=yes] file:%s ./\n' "$paquets_locaux" > "$apt_local/sources.list"
  printf 'Dir::Etc::SourceList "%s/sources.list";\nDir::Etc::SourceParts "%s/aucune";\nDir::State::Lists "%s/listes";\nAPT::Get::List-Cleanup "false";\nAcquire::Languages "none";\n' \
    "$apt_local" "$apt_local" "$apt_local" > "$apt_local/apt.conf"
  export APT_CONFIG="$apt_local/apt.conf"
  info "Paquets depuis le pool local $paquets_locaux (sans réseau)."
fi
export DEBIAN_FRONTEND=noninteractive
# Les mises à jour automatiques d'Ubuntu ne doivent pas tenir le verrou d'apt pendant l'installation : elles sont
# arrêtées proprement (elles finissent le paquet en cours), puis apt attend le verrou jusqu'à 10 minutes.
for u in apt-daily.service apt-daily-upgrade.service unattended-upgrades.service; do
  systemctl stop "$u" >/dev/null 2>&1 || true
done
# Une coupure pendant dpkg laisse des paquets à moitié installés : on termine d'abord ce qui était commencé.
if [ -n "$(ls -A /var/lib/dpkg/updates 2>/dev/null)" ]; then
  info "Paquets à moitié installés (coupure) : dpkg --configure -a."
  dpkg --configure -a </dev/null >/dev/null 2>&1 || true
fi
APT_VERROU=(-o DPkg::Lock::Timeout=600)
# Réseau capricieux : un échec de la mise à jour des listes n'arrête pas tout, les listes en place servent.
apt-get "${APT_VERROU[@]}" update -qq </dev/null \
  || info "ATTENTION : apt-get update a échoué (réseau ?) : listes de paquets déjà en place utilisées."
apt-get "${APT_VERROU[@]}" install -y -qq ansible-core curl ca-certificates openssl ldap-utils </dev/null >/dev/null
info "$(ansible --version | head -1)"
# La suite appelle /usr/bin/curl (paquet apt) : sur certains postes, « curl » est un snap qui affiche un avertissement.
[ -x /usr/bin/curl ] || arreter "/usr/bin/curl absent après l'installation par apt"

dire "3. Configuration Full Clear"
travail="$(mktemp -d /run/fullclear-installation.XXXXXX)"
trap 'rm -rf "$travail" ${apt_local:+"$apt_local"}' EXIT
source_locale=""
if [ -n "${BASH_SOURCE[0]:-}" ] && [ -f "${BASH_SOURCE[0]}" ] && [ -f "$(dirname "${BASH_SOURCE[0]}")/ansible/poste-local.yml" ]; then
  source_locale="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
fi
if [ -n "$archive_url" ] || [ -z "$source_locale" ]; then
  if [ -z "$archive_url" ]; then
    [ "$VERSION_CONFIG" != "A_PUBLIER" ] || arreter "aucune version publiée dans ce script (voir outils/publier-version.sh)"
    archive_url="https://github.com/$DEPOT/archive/$VERSION_CONFIG.tar.gz"
    archive_sha="$SHA256"
  fi
  [ -n "$archive_sha" ] || arreter "--archive demande aussi --sha256"
  info "Téléchargement : $archive_url"
  # Réseau lent ou coupé un instant : nouveaux essais ; transfert figé pendant 60 s : abandonné, puis repris.
  /usr/bin/curl -fsSL --connect-timeout 30 --speed-limit 1000 --speed-time 60 --max-time 600 \
    --retry 4 --retry-delay 10 --retry-all-errors -o "$travail/config.tar.gz" "$archive_url" </dev/null \
    || arreter "téléchargement de la configuration impossible après 5 essais : vérifier le réseau, puis relancer"
  echo "$archive_sha  $travail/config.tar.gz" | sha256sum -c --quiet - \
    || arreter "empreinte SHA256 de l'archive incorrecte : rien n'est appliqué"
  info "Empreinte SHA256 vérifiée."
  # Identifiant du commit de l'archive (en-tête « comment » des archives GitHub, faites par git archive) :
  # point de départ de la mise à jour automatique contre les retours en arrière.
  commit_depart="$(python3 -c 'import sys, tarfile; print(tarfile.open(sys.argv[1]).pax_headers.get("comment", ""))' \
                   "$travail/config.tar.gz" 2>/dev/null | grep -xE '[0-9a-f]{40}' || true)"
  mkdir "$travail/config"
  tar -xzf "$travail/config.tar.gz" -C "$travail/config" </dev/null
  playbook="$(find "$travail/config" -maxdepth 3 -path '*/ansible/poste-local.yml' | head -1)"
  [ -n "$playbook" ] || arreter "archive inattendue : ansible/poste-local.yml absent"
  racine="$(dirname "$(dirname "$playbook")")"
else
  racine="$source_locale"
  info "Fichiers locaux : $racine"
  commit_depart="$(git -C "$racine" rev-parse HEAD 2>/dev/null | grep -xE '[0-9a-f]{40}' || true)"
  [ -d "$racine/.git" ] || commit_depart=""
  # Clé USB : outils/preparer-iso.sh écrit le commit du dépôt dans COMMIT.
  if [ -z "$commit_depart" ] && [ -f "$racine/COMMIT" ]; then
    commit_depart="$(head -1 "$racine/COMMIT" | grep -xE '[0-9a-f]{40}' || true)"
  fi
fi
if [ -n "$commit_depart" ]; then
  info "Commit installé : $commit_depart (point de départ de la mise à jour automatique)."
else
  info "ATTENTION : commit installé inconnu (archive sans identifiant de commit, ou fichiers locaux hors d'un clone git)."
  info "            La mise à jour automatique n'aura pas de point de départ : jusqu'à son premier passage réussi, elle"
  info "            accepterait n'importe quel commit signé par une clé autorisée, même plus ancien."
fi

dire "4. Annuaire ($annuaire)"
# sssd_sans_secret : la liaison est déjà faite (90-liaison.conf) et aucun nouveau mot de passe n'est donné. SSSD reste
# alors configuré tel quel (comme la mise à jour automatique) : une installation sans serveur ne le défait jamais.
sssd=true; sssd_sans_secret=false
liaison_en_place=0; [ -s "$LIAISON_EN_PLACE" ] && liaison_en_place=1
sans_liaison() {  # raison
  if [ "$liaison_en_place" = 1 ]; then
    sssd_sans_secret=true; info "$1 : la liaison déjà en place est gardée (SSSD inchangé)."
  else
    sssd=false; info "$1 : SSSD sauté."
  fi
}
if [ "$sans_serveur" = 1 ]; then
  sans_liaison "Mode sans serveur demandé"
elif [ -n "$secrets_fichier" ] && [ -z "$(secret_lu LIAISON)" ]; then
  sans_liaison "Mot de passe de liaison laissé pour plus tard"
elif timeout 5 bash -c "exec 9<>/dev/tcp/$LDAP_HOTE/$LDAP_PORT" 2>/dev/null; then
  info "$LDAP_HOTE:$LDAP_PORT répond : SSSD sera configuré."
elif [ "$exiger_annuaire" = 1 ]; then
  arreter "l'annuaire $LDAP_HOTE:$LDAP_PORT ne répond pas (réseau ?) : rien n'est appliqué"
else
  sans_liaison "$LDAP_HOTE:$LDAP_PORT ne répond pas"
fi
extra_ca=()
if [ -n "$ca" ]; then
  [ -f "$ca" ] || arreter "fichier CA introuvable : $ca"
  extra_ca=(-e "base_ldap_ca_fichier=$(readlink -f "$ca")")
fi

dire "5. Secrets (rien n'est affiché ni écrit sur le disque)"
# Test du mot de passe de liaison juste après la saisie, AVANT Ansible, avec la même bibliothèque que SSSD (libldap) :
# 0 accepté (32 : base introuvable, mais TLS et liaison acceptés), 49 mot de passe refusé : redemandé. Autre code
# (TLS, réseau, autorité en DER) : on continue, le rôle refait le test et n'active rien s'il échoue.
# L'adresse, le compte et la base viennent des valeurs du rôle (defaults/main.yml, base_annuaires).
liaison_code=0; liaison_erreur=""
tester_liaison() {  # mot de passe
  local valeurs uri dn base bundle
  valeurs="$(python3 -c 'import sys, yaml
d = yaml.safe_load(open(sys.argv[1]))["base_annuaires"][sys.argv[2]]
print(d["uri"]); print(d["liaison_dn"]); print(d["base_dn"])' "$racine/ansible/roles/base/defaults/main.yml" "$annuaire" 2>/dev/null)" \
    || { liaison_code=0; liaison_erreur="valeurs de l'annuaire illisibles : test laissé à Ansible"; return 0; }
  uri="$(sed -n 1p <<<"$valeurs")"; dn="$(sed -n 2p <<<"$valeurs")"; base="$(sed -n 3p <<<"$valeurs")"
  bundle=/etc/ssl/certs/ca-certificates.crt
  if [ -n "$ca" ] && grep -q 'BEGIN CERTIFICATE' "$ca" 2>/dev/null; then
    bundle="$travail/ca-essai.pem"; cat /etc/ssl/certs/ca-certificates.crt "$ca" > "$bundle" 2>/dev/null
  fi
  set +e; trap - ERR
  liaison_erreur="$(printf '%s' "$1" | LDAPTLS_CACERT="$bundle" LDAPTLS_REQCERT=demand \
    ldapsearch -x -LLL -H "$uri" -D "$dn" -y /dev/stdin -b "$base" -s base -l 10 -o nettimeout=10 dn 2>&1 >/dev/null)"
  liaison_code=$?
  set -e; trap 'echec_inattendu "$LINENO" "$BASH_COMMAND"' ERR
  [ "$liaison_code" = 32 ] && liaison_code=0
  return 0
}
liaison=""; rustdesk_config=""; rustdesk_mdp=""; admin_hache=""; cle_ssh=""; secours=""
phrase_installation="$PHRASE_INSTALLATION_ISO"
if [ -n "$secrets_fichier" ]; then
  # Finalisation d'un poste installé hors ligne (fullclear-finalisation) : jamais de chiffrement par ce chemin. La
  # clé de secours et Tang se font au premier démarrage avec le câble, où la clé est tapée au clavier.
  [ "$chiffrement" != true ] || arreter "--secrets-fichier ne va pas avec --chiffrement (clé de secours tapée au premier démarrage)"
  info "Secrets lus dans $secrets_fichier (finalisation d'un poste installé hors ligne)."
  liaison="$(secret_lu LIAISON)"
  if [ -n "$liaison" ] && [ "$sssd" = true ] && [ "$sssd_sans_secret" = false ]; then
    tester_liaison "$liaison"
    [ "$liaison_code" != 49 ] || arreter "mot de passe de liaison refusé par l'annuaire"
  fi
  rustdesk_config="$(secret_lu RUSTDESK_CONFIG)"; rustdesk_mdp="$(secret_lu RUSTDESK_MDP)"
  cle_ssh="$(secret_lu CLE_SSH)"
  # Poste installé hors ligne avec le compte « install » : pas de compte fcadmin créé sans mot de passe.
  getent passwd "$ADMIN" >/dev/null || admin_opts=(-e base_admin_local=false)
  [ -z "$cle_ssh" ] || printf '%s' "$cle_ssh" | grep -Eq '^(ssh-ed25519|ssh-rsa|ecdsa-sha2-[a-z0-9-]+) [A-Za-z0-9+/=]+' \
    || arreter "la clé SSH notée n'est pas une clé SSH publique"
elif [ "$chiffrement" = true ]; then
  [ -s /etc/crypttab ] || arreter "--chiffrement : aucun disque chiffré (/etc/crypttab vide)"
  info "Clé de secours du disque : celle du gestionnaire de mots de passe (au moins 8 caractères, dont 2 chiffres)."
  while true; do
    secours="$(lire_mot_de_passe_nouveau "Clé de secours du disque")"
    # ASCII imprimable seulement : un accent peut être impossible à taper à l'invite de l'initramfs (clavier
    # américain), et sous une locale C ${#secours} compterait les octets.
    if LC_ALL=C grep -q '[^ -~]' <<<"$secours"; then
      printf 'Caractères acceptés : lettres sans accent, chiffres et signes courants.\n' >/dev/tty; continue
    fi
    # Décision de Joska (20/12/2026, risque connu) : 8 caractères au moins, dont 2 chiffres.
    [ "${#secours}" -ge 8 ] && [ "$(printf '%s' "$secours" | tr -cd '0-9' | wc -c)" -ge 2 ] && break
    printf 'Trop courte : 8 caractères au moins, dont 2 chiffres.\n' >/dev/tty
  done
fi
# Serveur RustDesk et clé publique écrits dans l'ISO (preparer-iso.sh), pas des secrets : seul le mot de passe
# permanent est alors demandé. Fichier absent ou invalide : chaîne de configuration exportée, comme avant.
rustdesk_serveur=""; rustdesk_cle=""; rustdesk_opts=()
if [ -r "$racine/premier-demarrage/rustdesk.conf" ]; then
  rustdesk_serveur="$(sed -n 's/^RUSTDESK_SERVEUR="\(.*\)"$/\1/p' "$racine/premier-demarrage/rustdesk.conf" | head -1)"
  rustdesk_cle="$(sed -n 's/^RUSTDESK_CLE_PUBLIQUE="\(.*\)"$/\1/p' "$racine/premier-demarrage/rustdesk.conf" | head -1)"
  if printf '%s' "$rustdesk_serveur" | grep -Eqx '[A-Za-z0-9]([A-Za-z0-9.-]*[A-Za-z0-9])?' \
     && printf '%s' "$rustdesk_cle" | grep -Eqx '[A-Za-z0-9+/]{42}[AEIMQUYcgkosw048]='; then
    info "Serveur RustDesk de la clé USB : $rustdesk_serveur (clé publique $rustdesk_cle)."
    rustdesk_opts=(-e "base_rustdesk_serveur=$rustdesk_serveur" -e "base_rustdesk_cle_publique=$rustdesk_cle")
  else
    info "ATTENTION : premier-demarrage/rustdesk.conf invalide (serveur ou clé publique ed25519) : ignoré."
    rustdesk_serveur=""; rustdesk_cle=""
  fi
fi
lire_mdp_facultatif() {  # question : vide = plus tard, sinon deux fois
  local a b
  while true; do
    a="$(lire_secret "$1 (vide = plus tard) : ")" || exit 3
    [ -n "$a" ] || return 0
    b="$(lire_secret "Confirmer : ")" || exit 3
    if [ "$a" = "$b" ]; then printf '%s' "$a"; return; fi
    printf 'Différent, recommencer.\n' >/dev/tty
  done
}
if [ -n "$secrets_fichier" ]; then
  :
elif [ -z "$coffre" ]; then
  if [ "$sssd" = true ] && [ "$sssd_sans_secret" = false ]; then
    while true; do
      liaison="$(lire_secret "Mot de passe du compte de liaison de l'annuaire : ")"
      [ -n "$liaison" ] || { printf 'Vide, recommencer.\n' >/dev/tty; continue; }
      tester_liaison "$liaison"
      [ "$liaison_code" = 0 ] && { info "Mot de passe de liaison accepté par l'annuaire."; break; }
      if [ "$liaison_code" = 49 ]; then printf 'Mot de passe refusé par l'"'"'annuaire, recommencer.\n' >/dev/tty; continue; fi
      # Autre échec (certificat, réseau) : Ansible refait le test et donne le message détaillé (empreintes).
      info "Test de l'annuaire impossible ici (code $liaison_code) : le contrôle détaillé suit."
      break
    done
  fi
  if [ "$question_rustdesk" = 0 ]; then
    info "RustDesk : pas de question (déjà demandé ; réglage plus tard avec la même commande)."
  elif [ -n "$rustdesk_serveur" ]; then
    rustdesk_mdp="$(lire_mdp_facultatif "Choisissez un mot de passe pour prendre ce PC en main à distance")"
  else
    rustdesk_config="$(lire_secret "Configuration du serveur RustDesk (chaîne exportée ; vide = plus tard) : ")"
    if [ -n "$rustdesk_config" ]; then
      rustdesk_mdp="$(lire_mot_de_passe_nouveau "Mot de passe permanent RustDesk")"
    fi
  fi
else
  [ -f "$coffre" ] || arreter "coffre introuvable : $coffre"
  info "Secrets lus dans le coffre $coffre (le mot de passe du coffre sera demandé)."
fi
if [ -z "$secrets_fichier" ] && ! getent passwd "$ADMIN" >/dev/null && [ -e /etc/fullclear/hors-ligne ]; then
  # Poste de l'ISO hors ligne : le compte d'installation « install » est l'administrateur, pas de question fcadmin.
  admin_opts=(-e base_admin_local=false)
  info "Compte $ADMIN absent (poste de l'ISO hors ligne, compte install) : pas de compte $ADMIN créé."
elif [ -z "$secrets_fichier" ] && ! getent passwd "$ADMIN" >/dev/null; then
  info "Le compte $ADMIN n'existe pas : il va être créé (groupe sudo)."
  admin_hache="$(lire_mot_de_passe_nouveau "Mot de passe du compte $ADMIN" | openssl passwd -6 -stdin)"
fi
[ -n "$secrets_fichier" ] || cle_ssh="$CLE_SSH_ADMIN"
if [ -z "$secrets_fichier" ] && [ -e /etc/fullclear/hors-ligne ] && printf '%s' "$cle_ssh" | grep -q EXEMPLE; then
  # Poste de l'ISO hors ligne : pas de question (installation la plus courte) ; clé ajoutée plus tard si besoin.
  cle_ssh=""
elif [ -z "$secrets_fichier" ] && printf '%s' "$cle_ssh" | grep -q EXEMPLE; then
  cle_ssh="$(lire "Clé SSH publique de l'administrateur (ssh-ed25519 ... ; vide = aucune) : ")"
  [ -z "$cle_ssh" ] || printf '%s' "$cle_ssh" | grep -Eq '^(ssh-ed25519|ssh-rsa|ecdsa-sha2-[a-z0-9-]+) [A-Za-z0-9+/=]+' \
    || arreter "ce n'est pas une clé SSH publique"
fi
rustdesk_reglages=false
if [ -n "$rustdesk_config" ] || [ -n "$coffre" ]; then rustdesk_reglages=true; fi
# Serveur et clé publique de l'ISO : appliqués dans tous les cas ; seul le mot de passe permanent est facultatif.
if [ -n "$rustdesk_serveur" ]; then rustdesk_reglages=true; fi
rustdesk_mdp_donne=false; [ -z "$rustdesk_mdp" ] && [ -z "$coffre" ] || rustdesk_mdp_donne=true

dire "6. Comptes locaux existants"
info "Membres du groupe sudo avant : $(getent group sudo | cut -d: -f4)"
for compte in "${retirer_sudo[@]}"; do
  if [ "$compte" = "$ADMIN" ] || [ "$compte" = "${SUDO_USER:-}" ]; then
    info "Refus : $compte n'est pas retiré de sudo (compte $ADMIN ou compte qui lance le script)."
  elif id -nG "$compte" 2>/dev/null | tr ' ' '\n' | grep -qx sudo; then
    gpasswd -d "$compte" sudo >/dev/null && info "$compte retiré du groupe sudo (option --retirer-sudo)."
  else
    info "$compte n'est pas dans le groupe sudo."
  fi
done

dire "7. Application du rôle « base » sur ce PC"
touch "$JOURNAL" && chmod 600 "$JOURNAL"
chiffrement_opts=()
if [ "$chiffrement" = true ]; then
  chiffrement_opts=(-e base_chiffrement=true -e base_chiffrement_disque=true -e base_chiffrement_initramfs=true
    -e "{\"base_tang_serveurs\": [{\"url\": \"$tang_url\", \"thp\": \"$tang_thp\"}]}")
fi
# Liaison déjà en place, pas de nouveau mot de passe : rien à tester avec l'annuaire (comme la mise à jour automatique).
sssd_opts=()
[ "$sssd_sans_secret" = false ] || sssd_opts=(-e base_sssd_controle_connexion=false)
coffre_opts=()
[ -z "$coffre" ] || coffre_opts=(-e "@$(readlink -f "$coffre")" --ask-vault-pass)
rm -f "$REFUSES"
set +e
trap - ERR
( cd "$racine/ansible" && \
  FC_LIAISON="$liaison" FC_RUSTDESK_CONFIG="$rustdesk_config" FC_RUSTDESK_MDP="$rustdesk_mdp" \
  FC_ADMIN_HACHE="$admin_hache" FC_CLE_SSH="$cle_ssh" \
  FC_LUKS_INSTALL="$phrase_installation" FC_LUKS_SECOURS="$secours" \
  ANSIBLE_CONFIG="$racine/ansible/ansible.cfg" ANSIBLE_BECOME=false ANSIBLE_LOCALHOST_WARNING=false \
  ansible-playbook -i localhost, -c local poste-local.yml \
    -e "base_sssd=$sssd" -e "base_sssd_sans_secret=$sssd_sans_secret" "${sssd_opts[@]}" -e "base_annuaire=$annuaire" -e "base_bureau=$bureau" -e "base_logiciels_artcraft=$artcraft" -e "base_logiciels_bureautique=$bureautique" "${chiffrement_opts[@]}" -e "base_rustdesk_appliquer_reglages=$rustdesk_reglages" \
    "${extra_ca[@]}" "${coffre_opts[@]}" "${admin_opts[@]}" "${rustdesk_opts[@]}" ${paquets_locaux:+-e "base_paquets_locaux=$paquets_locaux"} ${commit_depart:+-e "base_pull_commit_depart=$commit_depart"} <&3 ) 2>&1 | tee -a "$JOURNAL"
code=${PIPESTATUS[0]}
set -e
trap 'echec_inattendu "$LINENO" "$BASH_COMMAND"' ERR
unset liaison rustdesk_config rustdesk_mdp admin_hache secours phrase_installation

dire "8. Bilan"
info "Membres du groupe sudo après : $(getent group sudo | cut -d: -f4)"
# Dépôt refusé : tout le reste est posé (écran de connexion, verrou, annuaire). Bilan normal, puis code 4 et consigne.
refuses=""
if [ "$code" != 0 ] && [ -s "$REFUSES" ]; then refuses="$(cat "$REFUSES")"; code=0; fi
if [ "$code" != 0 ]; then
  arreter "Ansible a échoué (code $code). Journal : $JOURNAL"
fi
bureau_retenu="$(grep -o '"msg": "Bureau : [^"]*"' "$JOURNAL" | tail -1 | sed 's/.*Bureau : //; s/"$//' || true)"
info "Bureau : ${bureau_retenu:-inconnu}"
info "Appliqué : fond et logo, raccourcis Odoo et Google Drive, réglages du bureau, Terminal réservé au groupe sudo,"
info "           mises à jour de sécurité automatiques, agent RustDesk, compte $ADMIN."
chrome="Appliqué : Google Chrome"
case "; $refuses" in *"; chrome :"*) chrome="REFUSÉ   : Google Chrome, voir la fin" ;; esac
if [ "$artcraft" = true ]; then info "$chrome."; info "Appliqué : applications ArtCraft aux versions épinglées (journal /var/log/fullclear-logiciels.log)."
else info "$chrome."; info "SAUTÉ    : applications ArtCraft (--sans-artcraft)."; fi
[ "$sssd" = true ]  && info "Appliqué : connexion par l'annuaire ($annuaire), hors ligne 30 jours." \
                    || info "SAUTÉ    : connexion par l'annuaire (SSSD). Relancer la même commande quand le serveur répond."
if [ "$rustdesk_reglages" != true ]; then
  info "SAUTÉ    : réglages RustDesk (serveur et mot de passe). Relancer avec la chaîne de configuration."
elif [ -n "$rustdesk_serveur" ] && [ "$rustdesk_mdp_donne" = false ]; then
  info "Appliqué : serveur RustDesk $rustdesk_serveur et sa clé publique."
  info "Mot de passe de prise en main : non choisi ; un mot de passe déjà réglé reste inchangé (README, section RustDesk)."
fi
[ -n "$cle_ssh" ] || info "SAUTÉ    : clé SSH de l'administrateur."
if [ "$chiffrement" = true ]; then info "Appliqué : disque lié au serveur Tang ($tang_url), clé de secours ajoutée, phrase temporaire supprimée."
else info "SAUTÉ    : chiffrement du disque (impossible sur un disque déjà installé ; réinstaller avec la clé USB)."; fi
info "Journal : $JOURNAL"
if [ -n "$refuses" ]; then
  printf '\nATTENTION : le poste est installé, sauf ce qui vient de : %s.\n' "$(grep -oE '(^|; )(chrome|claude|tailscale) :' <<< "$refuses" | grep -oE 'chrome|claude|tailscale' | sed 's/chrome/Google Chrome/; s/claude/Claude/; s/tailscale/Tailscale (VPN)/' | paste -sd, - | sed 's/,/, /g')"
  printf 'Son site a envoyé des fichiers ou une clé qui ne sont pas les bons : rien n'"'"'a été installé depuis lui.\n'
  if [ -e /etc/fullclear/premier-demarrage ] && [ ! -e /etc/sssd/conf.d/90-liaison.conf ]; then
    printf 'À faire : finir le premier démarrage (liaison à l'"'"'annuaire). Avant, ce PC ne réessaie pas tout seul. Si ce message revient,\n'
  else
    printf 'À faire : rien tout de suite, la mise à jour automatique réessaie toutes les 4 heures. Si ce message revient demain,\n'
  fi
  printf 'prévenir la personne qui publie les postes. Ne pas remettre le PC à un employé avant un verifier-poste sans échec.\n'
  printf 'Détail : %s\n' "$refuses"
  exit 4
fi
}

principal "$@"
