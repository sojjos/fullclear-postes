#!/usr/bin/env bash
# Full Clear : premier démarrage d'un poste installé par la clé USB (écran texte, avant l'écran de connexion).
# La clé USB ne contient aucun secret : ce qui est secret est demandé ici, au clavier, par installer-poste.sh.
#
# Décision de Joska du 20/12/2026 : plus de chiffrement du disque sur les postes (rien à taper au démarrage). Sur un
# poste dont la racine n'est pas chiffrée, il reste : mot de passe du compte de liaison de l'annuaire, RustDesk
# (facultatif). Un poste installé par une ancienne clé, avec un disque LUKS, garde l'ancien chemin : clé de secours,
# liaison Tang, suppression de la phrase temporaire.
#
# ISO hors ligne (HORS_LIGNE=oui) : d'abord tous les logiciels depuis la clé, sans réseau ; ensuite, si le serveur
# (annuaire, ou Tang pour un disque chiffré) ne répond pas dans les 90 secondes (Entrée pour passer), la suite est
# reportée seule et l'écran de connexion arrive. Cet écran revient à chaque démarrage tant que la suite n'est pas faite.
set -uo pipefail
racine="${FC_RACINE:-/usr/share/fullclear/poste}"
drapeau=/etc/fullclear/premier-demarrage
# Écrit dans la clé USB à sa fabrication (pas un secret) : TANG_URL, TANG_HOTE, TANG_THP, HORS_LIGNE.
TANG_URL=""; TANG_HOTE=""; TANG_THP=""; HORS_LIGNE=non
# shellcheck source=/dev/null
. "$racine/premier-demarrage/tang.conf"
# Serveur de l'annuaire (hôte:port), joint en LDAPS ; FC_ANNUAIRE pour les essais.
ANNUAIRE="${FC_ANNUAIRE:-postes.fullclear.be:636}"

# Disque chiffré = la RACINE (/) est sur un volume LUKS (directement ou sous LVM) ; un swap chiffré seul ne compte
# pas. FC_DISQUE_CHIFFRE=1 : pour l'essai de l'ancien chemin en conteneur (racine en overlay).
chiffre=0
racine_src="$(findmnt -n -o SOURCE / 2>/dev/null)"
if [ -n "$racine_src" ] && lsblk -s -n -o TYPE "$racine_src" 2>/dev/null | grep -qx crypt; then chiffre=1; fi
[ "${FC_DISQUE_CHIFFRE:-0}" = 1 ] && chiffre=1
if [ "$chiffre" = 1 ]; then hote="$TANG_HOTE"; port=443; else hote="${ANNUAIRE%:*}"; port="${ANNUAIRE##*:}"; fi
joint() { timeout 5 bash -c "exec 3<>/dev/tcp/$hote/$port" 2>/dev/null; }

if [ "$HORS_LIGNE" = oui ]; then
  # Tous les logiciels du rôle depuis le pool local de la clé, sans réseau (une seule fois) : Chrome, LibreOffice,
  # ArtCraft, RustDesk, habillage Full Clear. Le réseau ne sert ensuite qu'à l'annuaire et aux mises à jour.
  pool=/var/lib/fullclear/paquets
  if [ ! -e /var/lib/fullclear/finalisation/installation.ok ] && [ -s "$pool/Packages" ]; then
    clear 2>/dev/null || true
    printf '\nPoste Full Clear : installation des logiciels depuis la clé, sans réseau (3 à 5 minutes).\n'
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
  # Attente du réseau : le Wi-Fi « disponible pour tous les utilisateurs » (connexion système) se connecte seul au
  # démarrage, mais il lui faut souvent 20 à 60 s. On attend jusqu'à FC_ATTENTE_RESEAU secondes (90 par défaut) ;
  # Entrée pour passer tout de suite.
  attente="${FC_ATTENTE_RESEAU:-90}"
  joignable=0
  debut=$(date +%s)
  printf '\nAttente du réseau (câble, ou Wi-Fi enregistré pour tous les utilisateurs), %s s au plus.\n' "$attente"
  printf 'Entrée pour passer et aller à l'"'"'écran de connexion.\n'
  while true; do
    if joint; then joignable=1; break; fi
    [ $(( $(date +%s) - debut )) -lt "$attente" ] || break
    if IFS= read -r -t 3 _; then break; fi
    # Pas de clavier (essais, entrée fermée) : read rend la main tout de suite, on attend quand même.
    [ -t 0 ] || sleep 3
  done
  if [ "$joignable" = 0 ]; then
    echo "Poste Full Clear : pas de réseau, premier démarrage reporté. Se connecter avec le compte d'installation,"
    echo "choisir le Wi-Fi (icône réseau). L'annuaire se configure au prochain démarrage avec le réseau."
    sleep 3; exit 0
  fi
fi

clear 2>/dev/null || true
if [ "$chiffre" = 1 ]; then
  cat <<TXT
==============================================================================
  Poste Full Clear : premier démarrage
==============================================================================
Ce poste termine son installation. Il faut :
  - le réseau : câble, ou Wi-Fi enregistré « pour tous les utilisateurs » ;
  - la clé de secours du disque (gestionnaire de mots de passe) ;
  - le mot de passe du compte de liaison de l'annuaire, et la configuration RustDesk.
Rien de ce que vous tapez n'est affiché ni écrit sur le disque.
TXT
else
  cat <<TXT
==============================================================================
  Poste Full Clear : premier démarrage
==============================================================================
Ce poste termine son installation (annuaire). Il faut le réseau (câble, ou Wi-Fi enregistré
« pour tous les utilisateurs », par exemple choisi dans la session install), et :
  - le mot de passe du compte de liaison de l'annuaire ;
  - la configuration RustDesk (facultatif : Entrée pour passer).
Rien de ce que vous tapez n'est affiché.
TXT
fi
while true; do
  until joint; do
    printf '\nLe serveur %s ne répond pas. Brancher le réseau, puis Entrée (ou taper « plus-tard ») : ' "$hote"
    IFS= read -r r || r=""
    [ "$r" = plus-tard ] && { echo "Installation reportée : elle reprendra au prochain démarrage."; sleep 3; exit 0; }
  done
  options=()
  [ "$chiffre" = 0 ] || options=(--chiffrement --tang-thp "$TANG_THP" --tang-url "$TANG_URL")
  # FC_OPTIONS_ESSAI : options en plus pour les essais en conteneur (par exemple --sans-artcraft).
  # shellcheck disable=SC2086
  if bash "$racine/installer-poste.sh" "${options[@]}" ${FC_OPTIONS_ESSAI:-}; then
    rm -f "$drapeau"
    systemctl disable fullclear-premier-demarrage.service >/dev/null 2>&1 || true
    if [ "$chiffre" = 0 ]; then
      printf "\nInstallation terminée. L'écran de connexion arrive.\n"; sleep 3; exit 0
    fi
    printf '\nInstallation terminée. Le poste redémarre dans 15 secondes : le disque doit s'"'"'ouvrir seul (Tang).\n'
    [ "${FC_PAS_DE_REDEMARRAGE:-0}" = 1 ] && exit 0
    sleep 15; systemctl reboot; exit 0
  fi
  printf '\nÉchec (journal : /var/log/fullclear-installation.log). Entrée pour recommencer, ou « plus-tard » : '
  IFS= read -r r || r=""
  [ "$r" = plus-tard ] && { echo "Installation reportée : elle reprendra au prochain démarrage."; sleep 3; exit 0; }
done
