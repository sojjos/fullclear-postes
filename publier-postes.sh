#!/bin/bash
# publier-postes.sh : publication des réglages des PC Full Clear, depuis le Mac de Joska.
#
#   bash publier-postes.sh cle       crée la clé de signature (une seule fois) et affiche la clé PUBLIQUE
#   bash publier-postes.sh publier   publie la version préparée (branche « publication ») sur main, signée
#
# La clé privée reste sur ce Mac, protégée par ta phrase de passe. Rien d'autre ne sort du Mac que des commits signés.
# Si le script s'arrête après l'étape 3, relance simplement « publier » : il reprend à l'étape 4.
set -eu

CLE="$HOME/.ssh/fullclear-postes-publication"
DEPOT_SSH="git@github.com:sojjos/fullclear-postes.git"
DEPOT_WEB="https://github.com/sojjos/fullclear-postes"
DOSSIER="$HOME/fullclear-postes-publication"
ATTENDU="3fb6d30cabc7f12dc8dfcdc445a9d15461032a30"   # tête de la branche « publication » relue par la sécurité
HOTES="$HOME/.ssh/known_hosts_github_fullclear"
CLE_GITHUB="github.com ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIOMqqnkVzrm0SdG6UOoqKLsabgH5C9okWi0dh2l9GKJl"

stop() { echo; echo "ARRÊT : $*"; echo "Envoie-moi ce message. Si l'étape 3 était finie, relancer « publier » reprend à l'étape 4."; exit 1; }
hexa() { case "$1" in ""|*[!0-9a-f]*) return 1;; esac; [ ${#1} -eq "$2" ]; }
sans_phrase() { ssh-keygen -y -P "" -f "$CLE" >/dev/null 2>&1; }

case "${1:-}" in
cle)
  mkdir -p "$HOME/.ssh"; chmod 700 "$HOME/.ssh"
  if [ -f "$CLE" ]; then
    echo "La clé existe déjà, je ne la recrée pas."
  else
    echo "Choisis une phrase de passe longue (par exemple 4 ou 5 mots). Elle te sera demandée deux fois."
    echo "Note-la dans ton gestionnaire de mots de passe : sans elle, la clé est inutilisable."
    echo
    ssh-keygen -t ed25519 -a 100 -C "publication-postes" -f "$CLE"
  fi
  sans_phrase && stop "la clé n'a pas de phrase de passe. Supprime $CLE et $CLE.pub puis relance."
  echo
  echo "Clé PUBLIQUE (tu peux la copier sans risque) :"
  echo
  cat "$CLE.pub"
  echo
  ;;

publier)
  command -v git >/dev/null 2>&1 || stop "git manque. Lance : xcode-select --install"
  [ -f "$CLE" ] || stop "pas de clé. Lance d'abord : bash publier-postes.sh cle"
  sans_phrase && stop "la clé n'a pas de phrase de passe."
  v="$(git --version | sed -n 's/^git version \([0-9]*\)\.\([0-9]*\).*/\1 \2/p')"
  set -- $v
  [ "${1:-0}" -gt 2 ] || { [ "${1:-0}" -eq 2 ] && [ "${2:-0}" -ge 34 ]; } || stop "git trop ancien ($(git --version)), il faut 2.34 ou plus."

  tmp=""; moi=""
  trap 'ssh-add -d "$CLE.pub" >/dev/null 2>&1; [ -n "$tmp" ] && rm -rf "$tmp"; [ -n "$moi" ] && rm -f "$moi"' EXIT
  echo "1/6 Phrase de passe de la clé (demandée une seule fois) :"
  ssh-add -t 3600 "$CLE" || stop "clé non chargée (phrase de passe refusée, ou agent ssh absent)."
  printf '%s\n' "$CLE_GITHUB" > "$HOTES"
  export GIT_SSH_COMMAND="ssh -i $CLE -o IdentitiesOnly=yes -o StrictHostKeyChecking=yes -o UserKnownHostsFile=$HOTES"

  echo "2/6 Copie du dépôt"
  rm -rf "$DOSSIER"
  git clone -q "$DEPOT_SSH" "$DOSSIER" || stop "accès GitHub refusé : la clé est-elle ajoutée dans Deploy keys, avec « Allow write access » ?"
  cd "$DOSSIER"
  git config user.name "Full Clear publication"
  git config user.email "noreply@fullclear.be"
  git config gpg.format ssh
  git config user.signingkey "$CLE.pub"
  git config commit.gpgsign true
  git checkout -q main

  ligne="publication-postes namespaces=\"git\" $(cut -d' ' -f1,2 "$CLE.pub")"
  tete="$(git rev-parse origin/main)"
  attendu_cles="$(git show "$ATTENDU:cles/signataires-autorises")
$ligne"
  moi="$(mktemp)"; printf '%s\n' "$ligne" > "$moi"
  if [ "$(git rev-parse "$tete^" 2>/dev/null || true)" = "$ATTENDU" ] \
     && [ "$(git diff --name-only "$ATTENDU" "$tete")" = "cles/signataires-autorises" ] \
     && [ "$(git show "$tete:cles/signataires-autorises")" = "$attendu_cles" ] \
     && git -c gpg.ssh.allowedSignersFile="$moi" verify-commit "$tete" 2>/dev/null; then
    echo "3/6 Déjà fait lors d'un passage précédent : je reprends à l'étape 4."
    A="$tete"
  else
    [ "$(git rev-parse origin/publication)" = "$ATTENDU" ] || stop "la branche publication n'est pas celle relue par la sécurité."
    git merge -q --ff-only origin/publication || stop "main a changé entre-temps."
    [ "$(git rev-parse HEAD)" = "$ATTENDU" ] || stop "main contient des commits non relus par la sécurité."

    echo "3/6 Ajout de la clé publique et commit signé"
    grep -qxF "$ligne" cles/signataires-autorises || printf '%s\n' "$ligne" >> cles/signataires-autorises
    git add cles/signataires-autorises
    git commit -q -S -m "Clé de signature des publications" -m "Branche: main"
    git -c gpg.ssh.allowedSignersFile=cles/signataires-autorises verify-commit HEAD 2>/dev/null || stop "signature non vérifiée."
    git push -q origin main || stop "envoi refusé."
    A="$(git rev-parse HEAD)"
  fi
  hexa "$A" 40 || stop "identifiant du commit A invalide."

  echo "4/6 Empreinte de l'archive publiée"
  sleep 5
  tmp="$(mktemp -d)"
  curl -fsSL -o "$tmp/a.tar.gz" "$DEPOT_WEB/archive/$A.tar.gz" || stop "archive introuvable sur GitHub."
  sha="$(shasum -a 256 "$tmp/a.tar.gz" | cut -d' ' -f1)"
  hexa "$sha" 64 || stop "empreinte invalide."
  tar -tzf "$tmp/a.tar.gz" | grep -q '/ansible/poste-local.yml$' || stop "archive incomplète."

  echo "5/6 Version figée dans installer-poste.sh et commit signé"
  perl -pi -e "s/^VERSION_CONFIG=\".*\"\$/VERSION_CONFIG=\"$A\"/; s/^SHA256=\".*\"\$/SHA256=\"$sha\"/" installer-poste.sh
  grep -qx "VERSION_CONFIG=\"$A\"" installer-poste.sh || stop "VERSION_CONFIG non mis à jour."
  grep -qx "SHA256=\"$sha\"" installer-poste.sh || stop "SHA256 non mis à jour."
  [ "$(git diff --name-only)" = "installer-poste.sh" ] || stop "changement inattendu : $(git diff --name-only)"
  git commit -q -S -am "installer-poste.sh : version $(echo "$A" | cut -c1-7)" -m "Branche: main"
  git -c gpg.ssh.allowedSignersFile=cles/signataires-autorises verify-commit HEAD 2>/dev/null || stop "signature non vérifiée."
  git push -q origin main || stop "envoi refusé."

  echo "6/6 Fini."
  echo
  echo "Commit A : $A"
  echo "Commit B : $(git rev-parse HEAD)"
  echo "Envoie-moi ces deux lignes."
  ;;

*)
  echo "Usage : bash publier-postes.sh cle   puis   bash publier-postes.sh publier"
  exit 1
  ;;
esac
