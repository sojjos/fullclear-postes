#!/bin/sh
# Full Clear : message « Installation pas terminée », à l'écran texte et sur l'écran de connexion (GDM, LightDM).
# Lancé par fullclear-premier-demarrage.service :
#   retirer    avant le premier démarrage : le message d'un démarrage précédent disparaît ;
#   controler  après (ExecStopPost, l'écran de connexion attend encore) : message si la limite de temps est atteinte, si le
#              script a été coupé, ou si les logiciels de la clé ne sont pas installés ; sinon, retiré. Rien si le drapeau
#              /etc/fullclear/premier-demarrage n'existe plus : l'installation est finie, une coupure après est sans effet.
# N'arrête jamais le démarrage : une étape impossible (dconf absent...) est sautée. FC_RACINE_SYSTEME : pour les essais.
R="${FC_RACINE_SYSTEME:-}"
poste="${FC_RACINE:-/usr/share/fullclear/poste}"
marque="$R/var/lib/fullclear/installation-inachevee"
gdm="$R/etc/dconf/db/gdm.d/90-fullclear-installation-inachevee"
lightdm="$R/usr/share/lightdm/lightdm-gtk-greeter.conf.d/99-fullclear-installation-inachevee.conf"
TEXTE="Installation pas terminée : redémarrer le PC, le laisser branché, ne pas le remettre à un employé."
COURT="Installation pas terminée : redémarrer le PC"

maj_dconf() { [ -z "$R" ] && command -v dconf >/dev/null && dconf update; }
retirer() {
  rm -f "$marque" "$lightdm"
  [ ! -e "$gdm" ] || { rm -f "$gdm"; maj_dconf; }
}
afficher() {  # raison, pour le journal et verifier-poste
  mkdir -p "$R/var/lib/fullclear"
  printf '%s %s\n' "$(date -u +%Y-%m-%dT%H:%M:%SZ)" "$1" > "$marque"
  printf '\n\n  ********************************************************************************\n\n'
  printf '  Installation pas terminée.\n\n  Redémarrer le PC, le laisser branché, ne pas le remettre à un employé.\n'
  printf '\n  ********************************************************************************\n'
  if [ -d "$R/usr/share/gdm" ]; then
    # Le profil fourni par Ubuntu ne lit pas les réglages locaux (gdm.d) : celui du rôle, posé si le rôle n'est pas passé.
    mkdir -p "$R/etc/dconf/profile" "$R/etc/dconf/db/gdm.d"
    [ -e "$R/etc/dconf/profile/gdm" ] || install -m 0644 "$poste/dconf/profile/gdm" "$R/etc/dconf/profile/gdm"
    printf "[org/gnome/login-screen]\nbanner-message-enable=true\nbanner-message-text='%s'\n" "$TEXTE" > "$gdm"
    chmod 0644 "$gdm"; maj_dconf
  fi
  if [ -d "$R/usr/share/lightdm" ]; then
    # Pas de zone de message dans lightdm-gtk-greeter : consigne complète dans l'image de fond, texte court à la place de
    # l'heure. L'heure tient dans 49 octets au plus : un texte plus long disparaît sans erreur (vu à l'essai).
    mkdir -p "$(dirname "$lightdm")"
    printf '[greeter]\nbackground=%s\nuser-background=false\nindicators=~spacer;~clock;~spacer;~session;~power\nclock-format=%s\n' \
      "$poste/images/installation-inachevee.png" "$COURT" > "$lightdm"
    chmod 0644 "$lightdm"
  fi
  [ -n "$R" ] || sleep 10
}

case "${1:-}" in
  retirer) retirer ;;
  controler)
    pool="$R/var/lib/fullclear/paquets/Packages"; fait="$R/var/lib/fullclear/finalisation/installation.ok"
    if [ ! -e "$R/etc/fullclear/premier-demarrage" ]; then retirer
    elif [ "${SERVICE_RESULT:-success}" = timeout ]; then afficher "limite de temps atteinte"
    elif [ "${SERVICE_RESULT:-success}" != success ]; then afficher "premier démarrage coupé ($SERVICE_RESULT)"
    elif [ -s "$pool" ] && [ ! -e "$fait" ]; then afficher "logiciels de la clé non installés"
    else retirer; fi ;;
  *) echo "usage : $0 retirer|controler" >&2; exit 2 ;;
esac
exit 0
