#!/usr/bin/env bash
# Full Clear : premier démarrage d'un poste installé par la clé USB (écran texte, avant l'écran de connexion).
# La clé USB ne contient aucun secret : tout ce qui est secret est demandé ici, au clavier, par installer-poste.sh :
# clé de secours du disque, mot de passe du compte de liaison, RustDesk, clé SSH de l'administrateur.
# Ensuite : liaison du disque au serveur Tang, suppression de la phrase temporaire d'installation, annuaire,
# réglages, Chrome et applications. Câble réseau obligatoire.
set -uo pipefail
racine=/usr/share/fullclear/poste
drapeau=/etc/fullclear/premier-demarrage
# Empreinte du serveur Tang, écrite dans la clé USB à sa fabrication (pas un secret).
. "$racine/premier-demarrage/tang.conf"
# ISO fabriquée avec HORS_LIGNE=oui : sans réseau, rien ne bloque. Si le serveur Tang ne répond pas dans les
# 20 secondes, le premier démarrage passe seul en « plus tard » et l'écran de connexion arrive. Les logiciels sont
# installés au premier réseau par fullclear-finalisation ; cet écran revient à chaque démarrage jusqu'à ce qu'il soit
# fait avec le câble (clé de secours, Tang, annuaire).
if [ "${HORS_LIGNE:-non}" = oui ]; then
  joignable=0
  for _ in 1 2 3 4; do
    if timeout 5 bash -c "exec 3<>/dev/tcp/${TANG_HOTE}/443" 2>/dev/null; then joignable=1; break; fi
    sleep 1
  done
  if [ "$joignable" = 0 ]; then
    echo "Poste Full Clear : pas de réseau, premier démarrage reporté. Se connecter avec le compte d'installation,"
    echo "choisir le Wi-Fi (icône réseau). Les logiciels s'installent seuls dès que le réseau est là."
    sleep 3; exit 0
  fi
fi
clear
cat <<TXT
==============================================================================
  Poste Full Clear : premier démarrage
==============================================================================
Ce poste termine son installation. Il faut :
  - le câble réseau branché (pas de Wi-Fi à cette étape) ;
  - la clé de secours du disque (gestionnaire de mots de passe) ;
  - le mot de passe du compte de liaison de l'annuaire, et la configuration RustDesk.
Rien de ce que vous tapez n'est affiché ni écrit sur le disque.
TXT
while true; do
  until timeout 5 bash -c "exec 3<>/dev/tcp/${TANG_HOTE}/443" 2>/dev/null; do
    printf '\nLe serveur %s ne répond pas. Brancher le câble réseau, puis Entrée (ou taper « plus-tard ») : ' "$TANG_HOTE"
    IFS= read -r r || r=""
    [ "$r" = plus-tard ] && { echo "Installation reportée : elle reprendra au prochain démarrage."; sleep 3; exit 0; }
  done
  # FC_OPTIONS_ESSAI : options en plus pour les essais en conteneur (par exemple --sans-artcraft).
  # shellcheck disable=SC2086
  if bash "$racine/installer-poste.sh" --chiffrement --tang-thp "$TANG_THP" --tang-url "$TANG_URL" ${FC_OPTIONS_ESSAI:-}; then
    rm -f "$drapeau"
    systemctl disable fullclear-premier-demarrage.service >/dev/null 2>&1 || true
    printf '\nInstallation terminée. Le poste redémarre dans 15 secondes : le disque doit s'"'"'ouvrir seul (Tang).\n'
    [ "${FC_PAS_DE_REDEMARRAGE:-0}" = 1 ] && exit 0
    sleep 15; systemctl reboot; exit 0
  fi
  printf '\nÉchec (journal : /var/log/fullclear-installation.log). Entrée pour recommencer, ou « plus-tard » : '
  IFS= read -r r || r=""
  [ "$r" = plus-tard ] && { echo "Installation reportée : elle reprendra au prochain démarrage."; sleep 3; exit 0; }
done
