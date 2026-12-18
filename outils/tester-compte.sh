#!/usr/bin/env bash
# Full Clear : vérifie qu'un employé de l'annuaire est bien vu par un poste, avec son adresse mail.
# Usage (sur le poste) : bash outils/tester-compte.sh prenom.nom@fullclear.be
# Contrôles : getent passwd (nom = adresse mail, dossier /home/<nom d'utilisateur authentik> sans « @ »),
# id (groupe personnel trouvé, pas de « cannot find name for group ID »), membre de employes ou administrateurs.
# Ne demande aucun mot de passe et ne modifie rien. Code de sortie : nombre de contrôles en échec.
set -uo pipefail
qui="${1:-}"
if [ -z "$qui" ]; then echo "Usage : $0 prenom.nom@fullclear.be" >&2; exit 2; fi
echecs=0
ok() { echo "  OK    $1"; }
ko() { echo "  ÉCHEC $1"; echecs=$((echecs + 1)); }

echo "Compte $qui"
ligne="$(getent passwd "$qui" || true)"
if [ -z "$ligne" ]; then
  ko "getent passwd $qui : compte introuvable"
  echo "        Compte créé ou ajouté à un groupe il y a moins de 5 minutes ? authentik peut mettre jusqu'à 303 s."
  echo "        Sinon : est-il membre de employes ou administrateurs ? L'adresse est-elle celle d'authentik ?"
  echo "        État SSSD : $(sssctl domain-status fullclear -o 2>/dev/null | tr -d '\n' || echo inconnu)"
  exit 1
fi
IFS=: read -r nom _ uid gid _ dossier shell <<< "$ligne"
echo "        getent : $nom, uid $uid, gid $gid, $dossier, $shell"
qui_min="$(printf '%s' "$qui" | tr '[:upper:]' '[:lower:]')"
[ "$nom" = "$qui_min" ] && ok "nom de connexion = adresse mail ($nom)" || ko "nom de connexion inattendu : $nom (attendu $qui_min)"
case "$dossier" in
  /home/*@*) ko "dossier personnel avec « @ » : $dossier" ;;
  /home/?*) ok "dossier personnel $dossier (sans « @ »)" ;;
  *) ko "dossier personnel inattendu : $dossier" ;;
esac
if [ -d "$dossier" ]; then
  [ "$(stat -c %u "$dossier")" = "$uid" ] && ok "dossier existant, appartient bien à l'uid $uid" || ko "dossier $dossier n'appartient pas à l'uid $uid ($(stat -c %u "$dossier"))"
else
  ok "dossier pas encore créé (il le sera à la première connexion)"
fi
[ "$uid" -ge 2000 ] 2>/dev/null && ok "uid $uid au-dessus de 2000 (pas de collision avec un compte local)" || ko "uid $uid sous 2000"

sortie_id="$(id "$qui" 2>&1)"; rc=$?
echo "        id : $sortie_id"
if [ "$rc" = 0 ] && ! grep -qi "cannot find name" <<< "$sortie_id"; then ok "id sans erreur de groupe"; else ko "id signale une erreur de groupe"; fi
groupe_principal="$(getent group "$gid" | cut -d: -f1)"
[ -n "$groupe_principal" ] && ok "groupe principal $gid trouvé ($groupe_principal)" || ko "groupe principal $gid sans nom"
if id -nG "$qui" 2>/dev/null | tr ' ' '\n' | grep -qxE 'employes|administrateurs'; then
  ok "membre de employes ou administrateurs"
else
  ko "ni employes ni administrateurs : la connexion sera refusée (l'ajouter au groupe dans authentik, puis attendre 5 minutes)"
fi

echo
if [ "$echecs" -eq 0 ]; then echo "Compte $qui : tous les contrôles sont passés."; else echo "Compte $qui : $echecs contrôle(s) en échec."; fi
exit "$echecs"
