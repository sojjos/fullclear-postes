#!/usr/bin/env bash
# Full Clear : premier démarrage d'un poste installé par la clé USB (écran texte, avant l'écran de connexion).
# La clé USB ne contient aucun secret : ce qui est secret est demandé ici, au clavier, par installer-poste.sh.
#
# Décision de Joska du 20/12/2026 : plus de chiffrement du disque sur les postes (rien à taper au démarrage). Sur un
# poste dont la racine n'est pas chiffrée, il reste : mot de passe du compte de liaison de l'annuaire, RustDesk
# (facultatif). Un poste installé par une ancienne clé, avec un disque LUKS, garde l'ancien chemin : clé de secours,
# liaison Tang, suppression de la phrase temporaire.
#
# Un seul écran, jamais de piège : le poste arrive TOUJOURS à l'écran de connexion.
#  - ISO hors ligne (HORS_LIGNE=oui) : d'abord tous les logiciels depuis la clé, sans réseau (une seule fois).
#  - Attente du réseau (90 s, 20 s après 3 reports) : Entrée pour passer, « w » pour choisir un Wi-Fi.
#  - Heure : attente de la synchronisation, 30 s au plus.
#  - Liaison à l'annuaire (installer-poste.sh --exiger-annuaire) : le mot de passe est testé dès sa saisie et
#    redemandé s'il est refusé. Autre échec : « r » réessayer, « p » passer. Sans réponse au clavier pendant
#    2 minutes, à n'importe quelle question : on passe.
# Ce qui est passé revient au prochain démarrage. Le drapeau n'est retiré que si la liaison est faite
# (/etc/sssd/conf.d/90-liaison.conf, écrit seulement après un test réussi).
set -uo pipefail
racine="${FC_RACINE:-/usr/share/fullclear/poste}"
drapeau=/etc/fullclear/premier-demarrage
etat_dir=/var/lib/fullclear
reports_fichier="$etat_dir/premier-demarrage-reports"
liaison=/etc/sssd/conf.d/90-liaison.conf
# Écrit dans la clé USB à sa fabrication (pas un secret) : TANG_URL, TANG_HOTE, TANG_THP, HORS_LIGNE.
TANG_URL=""; TANG_HOTE=""; TANG_THP=""; HORS_LIGNE=non
# shellcheck source=/dev/null
. "$racine/premier-demarrage/tang.conf"
# Serveur de l'annuaire (hôte:port), joint en LDAPS ; FC_ANNUAIRE pour les essais.
ANNUAIRE="${FC_ANNUAIRE:-postes.fullclear.be:636}"
# Délai sans réponse au clavier avant de passer (secondes), pour chaque question, ici et dans installer-poste.sh.
INACTIVITE="${FC_INACTIVITE:-120}"
export FC_DELAI_QUESTION="$INACTIVITE"

# Disque chiffré = la RACINE (/) est sur un volume LUKS (directement ou sous LVM) ; un swap chiffré seul ne compte
# pas. FC_DISQUE_CHIFFRE=1 : pour l'essai de l'ancien chemin en conteneur (racine en overlay).
chiffre=0
racine_src="$(findmnt -n -o SOURCE / 2>/dev/null)"
if [ -n "$racine_src" ] && lsblk -s -n -o TYPE "$racine_src" 2>/dev/null | grep -qx crypt; then chiffre=1; fi
[ "${FC_DISQUE_CHIFFRE:-0}" = 1 ] && chiffre=1
hote="${ANNUAIRE%:*}"; port="${ANNUAIRE##*:}"
ouvert() { timeout 5 bash -c "exec 3<>/dev/tcp/$1/$2" 2>/dev/null; }
# Joint = l'annuaire répond (et Tang aussi, pour un disque chiffré de l'ancien chemin).
joint() { ouvert "$hote" "$port" || return 1; [ "$chiffre" = 0 ] || ouvert "$TANG_HOTE" 443; }

mkdir -p "$etat_dir"
reports="$(cat "$reports_fichier" 2>/dev/null || echo 0)"
[[ "$reports" =~ ^[0-9]+$ ]] || reports=0
reporter() {  # message
  echo "$(( reports + 1 ))" > "$reports_fichier"
  printf '\n%s\nInstallation reportée : cet écran reviendra au prochain démarrage. L'"'"'écran de connexion arrive.\n' "$1"
  sleep 3; exit 0
}
# Une touche (Entrée = vide) ; code 1 sans réponse dans le délai. Sans clavier (essais, entrée fermée) : une ligne.
touche() {  # délai
  local k=""
  if [ -t 0 ]; then
    # Code > 128 : délai écoulé. Autre échec (fin de l'entrée) : on attend quand même le délai.
    IFS= read -r -s -n 1 -t "$1" k || { [ $? -gt 128 ] || sleep "$1"; return 1; }
  elif ! IFS= read -r -t "$1" k; then
    sleep "$1"; return 1
  fi
  printf '%s' "$k"
}
wifi() {
  if [ -x /usr/local/sbin/fullclear-wifi ]; then timeout --foreground 300 /usr/local/sbin/fullclear-wifi || true
  else echo "Menu Wi-Fi absent sur ce poste."; sleep 2; fi
}
titre() {
  clear 2>/dev/null || true
  cat <<'TXT'
==============================================================================
  Poste Full Clear : premier démarrage
==============================================================================
TXT
}

if [ "$HORS_LIGNE" = oui ]; then
  # Tous les logiciels du rôle depuis le pool local de la clé, sans réseau (une seule fois) : Chrome, LibreOffice,
  # ArtCraft, RustDesk, habillage Full Clear. Le réseau ne sert ensuite qu'à l'annuaire et aux mises à jour.
  pool=/var/lib/fullclear/paquets
  if [ ! -e /var/lib/fullclear/finalisation/installation.ok ] && [ -s "$pool/Packages" ]; then
    titre
    printf '\nInstallation des logiciels depuis la clé, sans réseau (3 à 5 minutes).\n'
    printf 'Ne pas éteindre le poste. Journal : /var/log/fullclear-installation.log\n\n'
    mkdir -p /etc/fullclear/finalisation /var/lib/fullclear/finalisation
    chmod 0700 /etc/fullclear/finalisation
    vide=/etc/fullclear/finalisation/secrets
    [ -e "$vide" ] || { : > "$vide"; chmod 0600 "$vide"; }
    # FC_OPTIONS_ESSAI : options en plus pour les essais en conteneur.
    # shellcheck disable=SC2086
    if bash "$racine/installer-poste.sh" --sans-serveur --secrets-fichier "$vide" --paquets-locaux "$pool" \
         ${FC_OPTIONS_ESSAI:-} </dev/null >/dev/null 2>&1; then
      echo "locale $(date -u +%Y-%m-%dT%H:%M:%SZ)" > /var/lib/fullclear/finalisation/installation.ok
      rm -rf "$pool"
      echo "Logiciels installés."
    else
      echo "Échec de l'installation locale (journal : /var/log/fullclear-installation.log) : nouvel essai au prochain démarrage."
      sleep 5
    fi
  fi
fi

# Attente du réseau : le Wi-Fi « disponible pour tous les utilisateurs » (connexion système) se connecte seul au
# démarrage, mais il lui faut souvent 20 à 60 s. Après 3 reports, l'attente passe à 20 s.
attente="${FC_ATTENTE_RESEAU:-90}"
[ "$reports" -lt 3 ] || attente="${FC_ATTENTE_RESEAU_COURTE:-20}"
titre
printf 'Ce poste termine son installation : liaison à l'"'"'annuaire Full Clear (connexion des employés).\n'
printf 'Il faut le réseau : câble, ou Wi-Fi enregistré « pour tous les utilisateurs ».\n\n'
printf 'Attente du réseau, %s s au plus.   Entrée : passer.   w : choisir un Wi-Fi.\n' "$attente"
debut=$(date +%s)
while ! joint; do
  [ $(( $(date +%s) - debut )) -lt "$attente" ] || reporter "Pas de réseau vers l'annuaire ($hote)."
  if k="$(touche 3)"; then
    case "$k" in
      w|W) wifi; printf '\nAttente du réseau.   Entrée : passer.   w : choisir un Wi-Fi.\n'; debut=$(date +%s) ;;
      *) reporter "Passé (Entrée)." ;;
    esac
  fi
done

# Heure : un certificat est refusé si l'horloge est fausse. Attente de la synchronisation, 30 s au plus.
if command -v timedatectl >/dev/null && [ "$(timedatectl show -p NTP --value 2>/dev/null)" = yes ]; then
  for _ in $(seq 1 "${FC_ATTENTE_HEURE:-30}"); do
    [ "$(timedatectl show -p NTPSynchronized --value 2>/dev/null)" = yes ] && break
    sleep 1
  done
  [ "$(timedatectl show -p NTPSynchronized --value 2>/dev/null)" = yes ] \
    || printf 'Heure non synchronisée (poste à %s) : si le certificat est refusé, vérifier la date.\n' "$(date '+%d/%m/%Y %H:%M')"
fi

if [ "$chiffre" = 1 ]; then
  printf '\nIl faut la clé de secours du disque, le mot de passe du compte de liaison de l'"'"'annuaire et la\n'
  printf 'configuration RustDesk. Rien de ce que vous tapez n'"'"'est affiché ni écrit sur le disque.\n'
else
  printf '\nIl faut le mot de passe du compte de liaison de l'"'"'annuaire (redemandé s'"'"'il est refusé), et le mot\n'
  printf 'de passe RustDesk (facultatif : Entrée pour passer). Rien de ce que vous tapez n'"'"'est affiché.\n'
fi
printf 'Sans réponse pendant %s minutes, l'"'"'écran de connexion arrive.\n' "$(( INACTIVITE / 60 ))"
essai=0
while true; do
  essai=$(( essai + 1 ))
  options=(--exiger-annuaire)
  [ "$chiffre" = 0 ] || options+=(--chiffrement --tang-thp "$TANG_THP" --tang-url "$TANG_URL")
  # RustDesk n'est demandé qu'au premier essai.
  [ "$essai" = 1 ] || options+=(--sans-question-rustdesk)
  # FC_OPTIONS_ESSAI : options en plus pour les essais en conteneur (par exemple --sans-artcraft).
  # shellcheck disable=SC2086
  bash "$racine/installer-poste.sh" "${options[@]}" ${FC_OPTIONS_ESSAI:-}; code=$?
  if [ "$code" = 0 ] && [ -s "$liaison" ]; then
    rm -f "$drapeau" "$reports_fichier"
    mkdir -p /var/lib/fullclear/finalisation
    [ -e /var/lib/fullclear/finalisation/installation.ok ] \
      || echo "en ligne $(date -u +%Y-%m-%dT%H:%M:%SZ)" > /var/lib/fullclear/finalisation/installation.ok
    systemctl disable fullclear-premier-demarrage.service >/dev/null 2>&1 || true
    if [ "$chiffre" = 0 ]; then
      printf "\nInstallation terminée. L'écran de connexion arrive.\n"; sleep 3; exit 0
    fi
    printf '\nInstallation terminée. Le poste redémarre dans 15 secondes : le disque doit s'"'"'ouvrir seul (Tang).\n'
    [ "${FC_PAS_DE_REDEMARRAGE:-0}" = 1 ] && exit 0
    sleep 15; systemctl reboot; exit 0
  fi
  printf '\nLa liaison à l'"'"'annuaire n'"'"'est pas faite (journal : /var/log/fullclear-installation.log).\n'
  printf 'r : réessayer     p : passer (écran de connexion ; cet écran reviendra au prochain démarrage)     w : Wi-Fi\n'
  while true; do
    k="$(touche "$INACTIVITE")" || reporter "Pas de réponse au clavier."
    case "$k" in
      r|R) break ;;
      p|P) reporter "Passé." ;;
      w|W) wifi; printf 'r : réessayer     p : passer     w : Wi-Fi\n' ;;
    esac
  done
done
