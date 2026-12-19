#!/bin/bash
# publier-postes.sh : publication des réglages des PC Full Clear, depuis le Mac de Joska (version 2).
#
#   bash publier-postes.sh cle            crée la clé de signature (une seule fois) et affiche la clé PUBLIQUE
#   bash publier-postes.sh mettre-a-jour  publie la mise à jour préparée (branche « publication-2 ») sur main, signée
#
# La clé privée reste sur ce Mac, protégée par ta phrase de passe. Rien d'autre ne sort du Mac que des commits signés.
# Si le script s'arrête, relance simplement « mettre-a-jour » : il reprend là où il en était, sans rien refaire.
# (La première publication, mode « publier », est faite : version 1 du script, branche outil-publication.)
set -eu

CLE="$HOME/.ssh/fullclear-postes-publication"
DEPOT_SSH="git@github.com:sojjos/fullclear-postes.git"
DEPOT_WEB="https://github.com/sojjos/fullclear-postes"
DOSSIER="$HOME/fullclear-postes-publication"
HOTES="$HOME/.ssh/known_hosts_github_fullclear"
CLE_GITHUB="github.com ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIOMqqnkVzrm0SdG6UOoqKLsabgH5C9okWi0dh2l9GKJl"
# Mise à jour relue par la sécurité : main de départ, branche préparée, arbre attendu (contenu exact, au fichier près).
MAIN_DEPART="5ca3d7ec877f4535c39beb192f95c4e26a8a0f58"
BRANCHE_PREPAREE="publication-2"
ARBRE_ATTENDU="f0802ab18dfe71450649bccd59160162841396df"

stop() { echo; echo "ARRÊT : $*"; echo "Envoie-moi ce message. Relancer « mettre-a-jour » reprend là où il en était."; exit 1; }
hexa() { case "$1" in ""|*[!0-9a-f]*) return 1;; esac; [ ${#1} -eq "$2" ]; }
sans_phrase() { ssh-keygen -y -P "" -f "$CLE" >/dev/null 2>&1; }
# Commit signé par NOTRE clé seulement (fichier $moi), avec la ligne « Branche: main » dans son message signé.
signe_par_nous() { git -c gpg.ssh.allowedSignersFile="$moi" verify-commit "$1" >/dev/null 2>&1 \
                   && git log -1 --format=%B "$1" | grep -qx "Branche: main"; }
# Commit d'épinglage : enfant de $2, seul installer-poste.sh change, VERSION_CONFIG=$2, signé par nous.
epinglage_de() {
  [ "$(git rev-parse "$1^" 2>/dev/null || true)" = "$2" ] && signe_par_nous "$1" \
    && [ "$(git diff --name-only "$2" "$1")" = "installer-poste.sh" ] \
    && git show "$1:installer-poste.sh" | grep -qx "VERSION_CONFIG=\"$2\""
}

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

mettre-a-jour)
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
  git clone -q "$DEPOT_SSH" "$DOSSIER" || stop "accès GitHub refusé : la clé est-elle dans Deploy keys, avec « Allow write access » ?"
  cd "$DOSSIER"
  git config user.name "Full Clear publication"
  git config user.email "noreply@fullclear.be"
  git config gpg.format ssh
  git config gpg.ssh.program ssh-keygen
  git config user.signingkey "$CLE.pub"
  git config commit.gpgsign true
  git checkout -q main
  git fetch -q origin "$BRANCHE_PREPAREE" 2>/dev/null || true

  ligne="publication-postes namespaces=\"git\" $(cut -d' ' -f1,2 "$CLE.pub")"
  moi="$(mktemp)"; printf '%s\n' "$ligne" > "$moi"
  tete="$(git rev-parse origin/main)"
  A=""
  # Reprise sûre : on regarde où en est main, sans rien supposer.
  if [ "$(git rev-parse "$tete^{tree}")" = "$ARBRE_ATTENDU" ] && signe_par_nous "$tete" \
     && git merge-base --is-ancestor "$MAIN_DEPART" "$tete"; then
    echo "3/6 Déjà fait lors d'un passage précédent : je reprends à l'étape 4."
    A="$tete"
  elif git rev-parse -q --verify "$tete^" >/dev/null && a="$(git rev-parse "$tete^")" \
       && [ "$(git rev-parse "$a^{tree}")" = "$ARBRE_ATTENDU" ] && signe_par_nous "$a" \
       && git merge-base --is-ancestor "$MAIN_DEPART" "$a" && epinglage_de "$tete" "$a"; then
    echo
    echo "Déjà publié entièrement lors d'un passage précédent. Rien à faire."
    echo "Commit A : $a"
    echo "Commit B : $tete"
    exit 0
  else
    [ "$tete" = "$MAIN_DEPART" ] || stop "main n'est plus au commit attendu ($MAIN_DEPART) : quelqu'un a publié entre-temps."
    p="$(git rev-parse -q --verify "origin/$BRANCHE_PREPAREE" || true)"
    hexa "$p" 40 || stop "la branche $BRANCHE_PREPAREE est introuvable sur GitHub."
    git merge-base --is-ancestor "$MAIN_DEPART" "$p" || stop "la branche $BRANCHE_PREPAREE ne part pas de main."
    [ "$(git rev-parse "$p^{tree}")" = "$ARBRE_ATTENDU" ] || stop "le contenu de $BRANCHE_PREPAREE n'est pas celui relu par la sécurité."
    git show "$p:cles/signataires-autorises" | grep -qxF "$ligne" || stop "ta clé ne serait plus autorisée sur les postes."
    git merge -q --ff-only "$p" || stop "avance rapide impossible."

    echo "3/6 Commit signé de la mise à jour"
    git commit -q --allow-empty -S -m "Publication : mise à jour des postes ($(echo "$p" | cut -c1-7))" -m "Branche: main"
    signe_par_nous HEAD || stop "signature non vérifiée."
    [ "$(git rev-parse "HEAD^{tree}")" = "$ARBRE_ATTENDU" ] || stop "contenu inattendu."
    git push -q origin main || stop "envoi refusé."
    A="$(git rev-parse HEAD)"
  fi
  hexa "$A" 40 || stop "identifiant du commit A invalide."
  git checkout -q --detach "$A" && git branch -q -f main "$A" && git checkout -q main

  echo "4/6 Empreinte de l'archive publiée"
  tmp="$(mktemp -d)"
  essai=0
  until curl -fsSL -o "$tmp/a.tar.gz" "$DEPOT_WEB/archive/$A.tar.gz"; do
    essai=$((essai + 1)); [ "$essai" -lt 6 ] || stop "archive introuvable sur GitHub."; sleep 10
  done
  sha="$(shasum -a 256 "$tmp/a.tar.gz" | cut -d' ' -f1)"
  hexa "$sha" 64 || stop "empreinte invalide."
  tar -tzf "$tmp/a.tar.gz" | grep -q '/ansible/poste-local.yml$' || stop "archive incomplète."

  echo "5/6 Version figée dans installer-poste.sh et commit signé"
  perl -pi -e "s/^VERSION_CONFIG=\".*\"\$/VERSION_CONFIG=\"$A\"/; s/^SHA256=\".*\"\$/SHA256=\"$sha\"/" installer-poste.sh
  grep -qx "VERSION_CONFIG=\"$A\"" installer-poste.sh || stop "VERSION_CONFIG non mis à jour."
  grep -qx "SHA256=\"$sha\"" installer-poste.sh || stop "SHA256 non mis à jour."
  [ "$(git diff --name-only)" = "installer-poste.sh" ] || stop "changement inattendu : $(git diff --name-only)"
  git commit -q -S -am "installer-poste.sh : version $(echo "$A" | cut -c1-7)" -m "Branche: main"
  epinglage_de HEAD "$A" || stop "commit d'épinglage non conforme ou signature non vérifiée."
  git push -q origin main || stop "envoi refusé."

  echo "6/6 Fini."
  echo
  echo "Commit A : $A"
  echo "Commit B : $(git rev-parse HEAD)"
  echo "Envoie-moi ces deux lignes."
  ;;

*)
  echo "Usage : bash publier-postes.sh cle   puis   bash publier-postes.sh mettre-a-jour"
  exit 1
  ;;
esac
