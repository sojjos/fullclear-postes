#!/usr/bin/env bash
# Essai de installer-poste.sh sur un Ubuntu « déjà installé » (conteneur avec systemd),
# avec deux comptes locaux existants : marie (dans sudo) et paul (sans sudo).
# Le téléchargement est simulé par un serveur HTTP local (conteneur « serveur-essai ») qui sert
# le script et une archive au format de GitHub (dossier racine fullclear-postes-<version>/).
# Les réponses au clavier passent par un pseudo-terminal (commande script), comme dans un vrai terminal.
# À lancer depuis postes/poste. Variables : IMAGE_UBUNTU, CA_PROXY, CGROUP_HOTE (voir lancer-essais.sh).
set -euo pipefail
racine="$PWD"
image="${IMAGE_UBUNTU:-public.ecr.aws/ubuntu/ubuntu:26.04}"
echecs=0
ok() { echo "  OK    $1"; }
ko() { echo "  ÉCHEC $1"; echecs=$((echecs + 1)); }
travail="$(mktemp -d)"
trap 'rm -rf "$travail"; [ "${GARDER:-0}" = 1 ] || docker rm -f poste-installe serveur-essai >/dev/null 2>&1 || true' EXIT
dans() { docker exec -i poste-installe "$@"; }
CLE="ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIEssaiEssaiEssaiEssaiEssaiEssaiEssaiEssai1 essai@poste"
ADMIN_MDP="Essai-Admin-Factice-1"
LIAISON="essai-liaison-factice"

echo "Archive au format GitHub et serveur HTTP local"
mkdir -p "$travail/www" "$travail/src/fullclear-postes-essai"
tar -C "$racine" --exclude=./tests --exclude='./ansible/inventaire.ini' --exclude='./ansible/coffre.yml' -cf - . \
  | tar -C "$travail/src/fullclear-postes-essai" -xf -
tar -C "$travail/src" -czf "$travail/www/fullclear-postes-essai.tar.gz" fullclear-postes-essai
cp "$racine/installer-poste.sh" "$travail/www/"
sha="$(sha256sum "$travail/www/fullclear-postes-essai.tar.gz" | cut -d' ' -f1)"
# Chemin par défaut, comme après outils/publier-version.sh : version et empreinte figées dans le script,
# archive à l'adresse GitHub (ici réécrite vers le serveur local).
mkdir -p "$travail/www/archive" && cp "$travail/www/fullclear-postes-essai.tar.gz" "$travail/www/archive/essai-v1.tar.gz"
publier() {
  sed -e 's#https://github.com/$DEPOT/archive/#http://serveur-essai/archive/#' \
      -e "s/^VERSION_CONFIG=\".*\"$/VERSION_CONFIG=\"$1\"/" -e "s/^SHA256=\".*\"$/SHA256=\"$sha\"/" \
      "$racine/installer-poste.sh" > "$travail/www/$2"
  grep -q "http://serveur-essai/archive/" "$travail/www/$2" || { echo "réécriture de l'adresse impossible"; exit 1; }
}
publier essai-v1 installer-publie.sh
publier version-absente installer-casse.sh
docker network inspect essai-postes >/dev/null 2>&1 || docker network create essai-postes >/dev/null
docker rm -f serveur-essai poste-installe >/dev/null 2>&1 || true
docker run -d --name serveur-essai --network essai-postes -v "$travail/www:/www:ro" fullclear/poste-essai \
  python3 -m http.server 80 -d /www >/dev/null

echo "Ubuntu « déjà installé » ($image) avec comptes existants"
# BUREAU_ESSAI=xfce : image avec XFCE et LightDM (simulation de Xubuntu).
bureau="${BUREAU_ESSAI:-gnome}"
paquets=""
[ "$bureau" = xfce ] && paquets="xfce4-session xfdesktop4 xfce4-panel xfce4-terminal xfconf lightdm lightdm-gtk-greeter xubuntu-default-settings xdg-user-dirs dbus dbus-x11"
image_poste=fullclear/poste-essai
if [ -n "${IMAGE_UBUNTU:-}" ] || [ -n "$paquets" ]; then
  image_poste="fullclear/poste-essai-variante-$bureau"
  docker build -q -t "$image_poste" --build-arg IMAGE="$image" --build-arg PAQUETS="$paquets" -f tests/Dockerfile.poste-essai tests >/dev/null
fi
echo "  bureau simulé : $bureau"
docker run -d --name poste-installe --hostname pc-existant --network essai-postes --privileged --cgroupns=host \
  -v "${CGROUP_HOTE:-/sys/fs/cgroup}:/sys/fs/cgroup:rw" --tmpfs /run --tmpfs /run/lock "$image_poste" >/dev/null
sleep 4
if [ -n "${CA_PROXY:-}" ]; then
  docker cp "$CA_PROXY" poste-installe:/usr/local/share/ca-certificates/proxy-essai.crt
  dans update-ca-certificates >/dev/null 2>&1
fi
# FC_SANS_CONTROLE_DATE=1 : horloge de la machine d'essai en retard (fichier Release d'un dépôt « pas encore
# valide ») ; dans le conteneur d'essai seulement, jamais sur un poste.
if [ "${FC_SANS_CONTROLE_DATE:-0}" = 1 ]; then
  printf 'Acquire::Check-Date "false";\n' | dans tee /etc/apt/apt.conf.d/99-essai-date >/dev/null
fi
dans bash -c 'apt-get update -qq >/dev/null 2>&1; DEBIAN_FRONTEND=noninteractive apt-get install -y -qq curl util-linux >/dev/null 2>&1
  useradd -m -s /bin/bash -G sudo marie; echo "marie:Marie-1" | chpasswd
  useradd -m -s /bin/bash paul; echo "paul:Paul-1" | chpasswd
  echo "127.0.0.1 postes.fullclear.be" >> /etc/hosts'

# Lance la commande publique, réponses au clavier dans $1, options dans $2.
installer() {
  local reponses="$1" opts="$2" n="$3"
  printf '%b' "$reponses" | dans script -qec \
    "curl -fsSL http://serveur-essai/installer-poste.sh | sudo bash -s -- --sans-artcraft --sans-bureautique --archive http://serveur-essai/fullclear-postes-essai.tar.gz --sha256 ${4:-$sha} $opts" \
    /dev/null > "$travail/sortie-$n.txt" 2>&1
}
installer_publie() {
  printf '%b' "$1" | dans script -qec "curl -fsSL http://serveur-essai/$2 | sudo bash -s -- --sans-artcraft --sans-bureautique" /dev/null > "$travail/sortie-$3.txt" 2>&1
}
bilan() { grep -E 'localhost +: ok=' "$travail/sortie-$1.txt" | tail -1 | tr -s ' '; }

echo "1er passage : pas de serveur d'annuaire (détecté), compte fcadmin créé"
installer_publie "\n$ADMIN_MDP\n$ADMIN_MDP\n$CLE\n" installer-publie.sh 1 || true
grep -q "Téléchargement : http://serveur-essai/archive/essai-v1.tar.gz" "$travail/sortie-1.txt" \
  && ok "chemin par défaut : version figée, /etc/os-release réel lu sans écraser la version ($(dans sh -c '. /etc/os-release; echo $VERSION'))" \
  || { ko "chemin par défaut (version figée)"; grep -E "Télécharg|ARRÊT" "$travail/sortie-1.txt" || tail -5 "$travail/sortie-1.txt"; }
if grep -q "failed=0" <(bilan 1); then ok "rôle appliqué ($(bilan 1))"; else ko "rôle appliqué"; tail -30 "$travail/sortie-1.txt"; fi
grep -q "Bureau : $bureau (détecté)" "$travail/sortie-1.txt" && ok "bureau détecté : $bureau" || ko "bureau détecté : $bureau"
grep -q "ne répond pas : SSSD sauté" "$travail/sortie-1.txt" && ok "serveur absent détecté, SSSD sauté" || ko "serveur absent détecté"
grep -q "SAUTÉ    : connexion par l'annuaire" "$travail/sortie-1.txt" && ok "le bilan dit ce qui est sauté" || ko "le bilan dit ce qui est sauté"
grep -q "Empreinte SHA256 vérifiée" "$travail/sortie-1.txt" && ok "empreinte de l'archive vérifiée" || ko "empreinte de l'archive vérifiée"

echo "2e passage : même commande, rien ne doit changer"
installer "\n$CLE\n" "" 2 || true
if grep -Eq "changed=0 .*failed=0" <(bilan 2); then ok "second passage sans changement ($(bilan 2))"; else ko "second passage sans changement ($(bilan 2))"; grep -E "^changed:|^TASK" "$travail/sortie-2.txt" | grep -B1 "^changed" | head -20; fi

echo "Comptes locaux"
dans id -nG marie | grep -qw sudo && ok "marie garde sudo" || ko "marie garde sudo"
dans id paul >/dev/null && ok "paul existe toujours" || ko "paul existe toujours"
dans id -nG fcadmin | grep -qw sudo && ok "fcadmin créé, dans sudo" || ko "fcadmin créé, dans sudo"
dans grep -qF "$CLE" /home/fcadmin/.ssh/authorized_keys && ok "clé SSH de l'administrateur installée" || ko "clé SSH installée"
dans bash -c '[ "$(stat -c %a /home/fcadmin/.ssh/authorized_keys)" = 600 ]' && ok "authorized_keys en 0600" || ko "authorized_keys en 0600"
dans bash -c 'getent shadow fcadmin | cut -d: -f2 | grep -q "^[\$]6[\$]"' && ok "mot de passe fcadmin haché (SHA-512)" || ko "mot de passe fcadmin haché"
dans runuser -u marie -- /usr/bin/xterm -version >/dev/null 2>&1 && ok "marie (sudo) peut lancer le Terminal" || ko "marie peut lancer le Terminal"
dans runuser -u paul -- /usr/bin/xterm -version >/dev/null 2>&1 && ko "paul (sans sudo) ne peut plus lancer le Terminal" || ok "paul (sans sudo) ne peut plus lancer le Terminal"
if dans grep -rqF -e "$ADMIN_MDP" -e "$LIAISON" /var/log/fullclear-installation.log /root /tmp /run /etc 2>/dev/null; then ko "aucun secret en clair sur le disque"; else ok "aucun secret en clair sur le disque"; fi
dans bash -c '[ "$(stat -c %a /var/log/fullclear-installation.log)" = 600 ]' && ok "journal en 0600" || ko "journal en 0600"
dans bash -c '! ls -d /run/fullclear-installation.* >/dev/null 2>&1' && ok "fichiers temporaires effacés" || ko "fichiers temporaires effacés"

echo "Contrôles du poste (sans SSSD)"
docker cp tests/verifier-poste.sh poste-installe:/root/verifier-poste.sh
dans env SANS_SSSD=1 BUREAU="$bureau" bash /root/verifier-poste.sh > "$travail/verif-1.txt" 2>&1 && ok "verifier-poste.sh (sans SSSD) : tout passe" || { ko "verifier-poste.sh (sans SSSD)"; grep ÉCHEC "$travail/verif-1.txt" || true; }

echo "Archive modifiée : refus"
installer "\n" "" 3 "0000000000000000000000000000000000000000000000000000000000000000" || true
grep -q "empreinte SHA256 de l'archive incorrecte" "$travail/sortie-3.txt" && ok "empreinte fausse : rien n'est appliqué" || { ko "empreinte fausse refusée"; tail -5 "$travail/sortie-3.txt"; }

echo "Échec de téléchargement : message clair, pas d'arrêt silencieux"
installer_publie "\n" installer-casse.sh 7 || true
if grep -q "ARRÊT : téléchargement de la configuration impossible après 5 essais : vérifier le réseau, puis relancer" "$travail/sortie-7.txt" && ! grep -q "== 4\." "$travail/sortie-7.txt"; then
  ok "message clair : 5 essais, vérifier le réseau, rien n'est appliqué"
else ko "message clair en cas d'échec"; tail -5 "$travail/sortie-7.txt"; fi

echo "3e passage : l'annuaire répond (essai OpenLDAP imitant authentik), SSSD ajouté"
docker cp tests/essai-ldap.sh poste-installe:/root/essai-ldap.sh
dans bash /root/essai-ldap.sh preparer > "$travail/ldap-prep.txt" 2>&1 || { ko "annuaire d'essai"; tail "$travail/ldap-prep.txt"; }
# Compte système (uid < 1000) dont le dossier est sous /home : son nom de dossier doit être exclu des cn de l'annuaire.
dans useradd -r -M -d /home/svcdir -s /usr/sbin/nologin svcsys
installer "$LIAISON\n\n$CLE\n" "" 4 || true
grep -q "répond : SSSD sera configuré" "$travail/sortie-4.txt" && ok "serveur détecté" || ko "serveur détecté"
grep -q "ATTENTION : commit installé inconnu" "$travail/sortie-4.txt" && ok "archive sans identifiant de commit : avertissement affiché" || ko "avertissement commit inconnu"
if grep -q "failed=0" <(bilan 4); then ok "SSSD ajouté ($(bilan 4))"; else ko "SSSD ajouté"; tail -30 "$travail/sortie-4.txt"; fi
dans bash /root/essai-ldap.sh controler > "$travail/ldap.txt" 2>&1 && ok "essai LDAP : connexion, groupes, hors ligne 30 jours" || { ko "essai LDAP"; grep ÉCHEC "$travail/ldap.txt" || tail -15 "$travail/ldap.txt"; }
docker cp -q tests/essai-trousseau.sh poste-installe:/root/essai-trousseau.sh
dans bash /root/essai-trousseau.sh > "$travail/trousseau.txt" 2>&1 && ok "trousseau de session avec un compte de l'annuaire : $(grep -c '  OK' "$travail/trousseau.txt") contrôles" || { ko "trousseau"; grep ÉCHEC "$travail/trousseau.txt"; }
# Administrateur avec un compte de l'annuaire ajouté au groupe sudo du PC (cas de Joska) : pkexec accepte SON mot de passe.
dans bash -c 'DEBIAN_FRONTEND=noninteractive apt-get install -y -qq pkexec polkitd >/dev/null 2>&1; gpasswd -a alice.martin@fullclear.be sudo >/dev/null; systemctl reset-failed sssd; systemctl restart sssd polkit; sleep 3'
# Agent polkit lancé sous le nom d'alice, comme celui du bureau (l'agent texte de pkexec, en root, ne marche pas ici).
dans tee /usr/local/bin/essai-agent >/dev/null <<'SH'
#!/bin/bash
pkttyagent --process $$ & sleep 2
pkexec --disable-internal-agent /usr/bin/id -u > /tmp/resultat-pkexec 2>&1; echo "code $?" >> /tmp/resultat-pkexec
kill %1
SH
dans chmod 755 /usr/local/bin/essai-agent
essai_pkexec() {  # mot de passe : attend la question, choisit alice dans la liste, répond
  dans sh -c ': > /tmp/resultat-pkexec; chmod 666 /tmp/resultat-pkexec'
  mkfifo "$travail/touches"; : > "$travail/pkx.txt"
  timeout -k 2 40 docker exec -i poste-installe runuser -u alice.martin@fullclear.be -- script -qefc essai-agent /dev/null < "$travail/touches" > "$travail/pkx.txt" 2>&1 & local essai=$!
  exec 7> "$travail/touches"
  for _ in $(seq 15); do grep -q "Choose identity" "$travail/pkx.txt" && break; sleep 1; done
  tr -d '\r' < "$travail/pkx.txt" | sed -n 's/^ *\([0-9]*\)\. .*alice\.martin@fullclear\.be.*/\1/p' | head -1 >&7; sleep 3
  printf '%s\n' "$1" >&7; sleep 5; exec 7>&-; wait "$essai" || true; rm -f "$travail/touches"
  dans cat /tmp/resultat-pkexec
}
essai_pkexec Essai-Alice-1 > "$travail/pk1.txt"; grep -qx 0 "$travail/pk1.txt" && grep -qx "code 0" "$travail/pk1.txt" \
  && ok "administrateur de l'annuaire (groupe sudo) : son propre mot de passe suffit pour agir" || { ko "polkit avec un compte de l'annuaire"; cat "$travail/pkx.txt" "$travail/pk1.txt"; }
essai_pkexec mauvais-1 > "$travail/pk2.txt"; grep -qx "code 0" "$travail/pk2.txt" && ko "mauvais mot de passe accepté" || ok "mauvais mot de passe : refusé"
dans gpasswd -d alice.martin@fullclear.be sudo >/dev/null
dans env BUREAU="$bureau" bash /root/verifier-poste.sh > "$travail/verif-2.txt" 2>&1 && ok "verifier-poste.sh complet : tout passe" || { ko "verifier-poste.sh complet"; grep ÉCHEC "$travail/verif-2.txt" || true; }
n_fond="$(grep -cE '^  OK +(fond Full Clear installé|GNOME : fond du bureau = fond Full Clear|GNOME : écran verrouillé = fond Full Clear|GDM : fond de l.écran de connexion = fond Full Clear|XFCE : fond = fond Full Clear|LightDM : fond du greeter = fond Full Clear)' "$travail/verif-2.txt" || true)"
attendu=4; [ "$bureau" = xfce ] && attendu=3
[ "$n_fond" -ge "$attendu" ] && ok "fond Full Clear appliqué ($n_fond contrôles de verifier-poste : fichier, bureau, verrouillage, écran de connexion)" \
  || { ko "fond Full Clear appliqué ($n_fond/$attendu)"; grep -iE "fond|GDM|LightDM" "$travail/verif-2.txt" | head; }
dans id marie >/dev/null && ok "marie (compte local) existe toujours avec SSSD" || ko "marie existe avec SSSD"

echo "Passage automatique sans secret (ansible/poste-pull.yml) sur ce poste avec SSSD"
docker cp "$racine" poste-installe:/root/depot-pull
dans sha256sum /etc/sssd/conf.d/90-liaison.conf > "$travail/liaison-avant.txt"
dans bash -c 'cd /root/depot-pull/ansible && ansible-playbook -i localhost, -c local poste-pull.yml' > "$travail/pull.txt" 2>&1 \
  && ok "poste-pull.yml appliqué sans aucun secret ($(grep -E 'localhost +: ok=' "$travail/pull.txt" | tail -1 | tr -s ' '))" \
  || { ko "poste-pull.yml"; grep -E "fatal|msg" "$travail/pull.txt" | head -5; }
grep -A1 "TASK \[base : Écrire le mot de passe du compte de liaison\]" "$travail/pull.txt" | grep -q "^skipping:" && ok "le mot de passe de liaison n'est pas réécrit (tâche sautée)" || ko "le mot de passe de liaison n'est pas réécrit"
dans sha256sum /etc/sssd/conf.d/90-liaison.conf | cmp -s - "$travail/liaison-avant.txt" && ok "90-liaison.conf inchangé" || ko "90-liaison.conf modifié"
grep -q "TASK \[base : Recontrôler la configuration SSSD après le démarrage\]" "$travail/pull.txt" && ok "configuration SSSD remise et recontrôlée" || ko "SSSD dans le passage automatique"
dans rm -rf /root/depot-pull

echo "Outil de contrôle d'un compte (outils/tester-compte.sh)"
dans bash -c 'systemctl start slapd; systemctl reset-failed sssd; systemctl restart sssd; sleep 2'   # essai-ldap.sh arrête l'annuaire ; SSSD repasse en ligne
docker cp outils/tester-compte.sh poste-installe:/root/tester-compte.sh
dans bash /root/tester-compte.sh alice.martin@fullclear.be > "$travail/compte-a.txt" 2>&1 \
  && ok "tester-compte.sh alice.martin@fullclear.be : getent, id, dossier /home/alice, groupe employes" \
  || { ko "tester-compte.sh alice"; grep ÉCHEC "$travail/compte-a.txt" || tail -5 "$travail/compte-a.txt"; }
dans bash /root/tester-compte.sh bob.durand@fullclear.be > "$travail/compte-b.txt" 2>&1 \
  && ko "tester-compte.sh signale bob (ni employes ni administrateurs)" \
  || { grep -q "ni employes ni administrateurs" "$travail/compte-b.txt" && ok "tester-compte.sh signale bob (ni employes ni administrateurs)" || { ko "tester-compte.sh bob"; sed 's/^/        /' "$travail/compte-b.txt"; }; }

echo "Reprise d'un poste configuré avec l'ancien nom de connexion (cn, comme le ThinkPad)"
dans bash -c 'sed -i -e "s/^ldap_user_name = mail$/ldap_user_name = cn/" -e "/^re_expression = /d" /etc/sssd/sssd.conf; echo cn > /etc/fullclear/sssd-identifiant
  systemctl stop sssd; rm -f /var/lib/sss/db/* /var/lib/sss/mc/*; systemctl reset-failed sssd; systemctl start sssd; sleep 2
  getent passwd alice >/dev/null && echo document > /home/alice/document.txt && chown 2001:2001 /home/alice/document.txt' \
  && ok "ancien poste simulé : alice connue sous « alice », un document dans /home/alice" || ko "ancien poste simulé"
installer "$LIAISON\n\n$CLE\n" "" 8 || true
if grep -q "failed=0" <(bilan 8); then ok "installer-poste.sh repassé ($(bilan 8))"; else ko "installer-poste.sh repassé"; tail -30 "$travail/sortie-8.txt"; fi
grep -A2 "Repartir d'un cache SSSD vide" "$travail/sortie-8.txt" | grep -q "changed:" && ok "cache SSSD vidé une fois (nom de connexion changé)" || ko "cache SSSD vidé"
dans getent passwd alice.martin@fullclear.be | grep -q ':2001:2001:[^:]*:/home/alice:' && ok "alice.martin@fullclear.be reprend uid 2001 et /home/alice" || ko "reprise ($(dans getent passwd alice.martin@fullclear.be || true))"
dans getent passwd alice >/dev/null && ko "l'ancien nom « alice » ne répond plus" || ok "l'ancien nom « alice » ne répond plus"
dans runuser -u alice.martin@fullclear.be -- cat /home/alice/document.txt 2>/dev/null | grep -q document && ok "le document de /home/alice reste lisible par son propriétaire" || ko "document repris"
dans grep -q "^mail " /etc/fullclear/sssd-identifiant && ok "nom de connexion noté (mail)" || ko "nom de connexion noté"
installer "$LIAISON\n\n$CLE\n" "" 9 || true
grep -A2 "Repartir d'un cache SSSD vide" "$travail/sortie-9.txt" | grep -q "changed:" && ko "cache vidé une seule fois" || ok "passage suivant : le cache n'est plus vidé"

echo "Dépôts de Chrome et de Tailscale refusés (clé d'un autre) : tout le reste posé, consigne claire, réparable seul"
python3 tests/cle-piegee.py - "$travail/intrus.gpg"; dans tee /root/intrus.gpg < "$travail/intrus.gpg" >/dev/null
SANS="SANS_SSSD=1 BUREAU=$bureau"
dans env $SANS bash /root/verifier-poste.sh 2>/dev/null | grep ÉCHEC > "$travail/avant.txt" || true
dans sh -c 'mkdir -p /etc/fullclear; cp /etc/fullclear/options.yml /root/options.avant 2>/dev/null; printf "base_vpn_cle_url: file:///root/intrus.gpg\nbase_chrome_cle_url: file:///root/intrus.gpg\n" >> /etc/fullclear/options.yml; touch -d "31 days ago" /usr/share/keyrings/tailscale-archive-keyring.gpg /usr/share/keyrings/google-chrome.gpg; rm -f /usr/share/applications/fullclear-odoo.desktop'
code=0; printf '%b' "$LIAISON\n\n$CLE\n" | dans script -qec "curl -fsSL http://serveur-essai/installer-poste.sh | sudo bash -s -- --sans-artcraft --sans-bureautique --archive http://serveur-essai/fullclear-postes-essai.tar.gz --sha256 $sha" /dev/null > "$travail/sortie-r.txt" 2>&1 || code=$?
tr -d '\r' < "$travail/sortie-r.txt" > "$travail/r.txt"
grep -q "ATTENTION : le poste est installé, sauf ce qui vient de : Google Chrome, Tailscale (VPN)\." "$travail/r.txt" && grep -q "^Détail : chrome : clé d'une autre empreinte ; tailscale : clé d'une autre empreinte" "$travail/r.txt" && grep -q "REFUSÉ   : Google Chrome" "$travail/r.txt" && ! grep -q "Appliqué : Google Chrome" "$travail/r.txt" && ! grep -q "ARRÊT" "$travail/r.txt" && [ "$code" = 4 ] && ok "code 4, message en français, sites nommés, bilan complet affiché" || { ko "message du dépôt refusé (code $code)"; tail -12 "$travail/r.txt"; }
dans env $SANS bash /root/verifier-poste.sh 2>/dev/null | grep ÉCHEC > "$travail/apres.txt" || true
# Seul échec de plus attendu : les listes de Chrome, dépôt écarté pendant le passage (relues par la relance ci-dessous).
echo "  ÉCHEC apt connaît Chrome depuis le dépôt de Google" | sort - "$travail/avant.txt" > "$travail/attendu.txt"
dans test -e /usr/share/applications/fullclear-odoo.desktop && sort "$travail/apres.txt" | cmp -s - "$travail/attendu.txt" && ok "écran de connexion, verrou et reste du poste : verifier-poste ne signale en plus que le dépôt de Chrome" || { ko "poste après un dépôt refusé"; diff "$travail/avant.txt" "$travail/apres.txt" || true; }
dans sh -c 'rm -f /etc/fullclear/options.yml; [ ! -e /root/options.avant ] || cp /root/options.avant /etc/fullclear/options.yml'
installer "$LIAISON\n\n$CLE\n" "" 10 || true
grep -q "failed=0" <(bilan 10) && ! grep -q "ATTENTION : le poste est installé, sauf" "$travail/sortie-10.txt" && ok "cause levée, même commande relancée : tout est posé, plus d'avertissement" || ko "relance après le dépôt refusé ($(bilan 10))"
dans env $SANS bash /root/verifier-poste.sh 2>/dev/null | grep ÉCHEC > "$travail/apres.txt" || true
cmp -s "$travail/avant.txt" "$travail/apres.txt" && ok "après la relance : plus aucun échec de plus dans verifier-poste" || { ko "verifier-poste après la relance"; diff "$travail/avant.txt" "$travail/apres.txt" || true; }

echo "Option --retirer-sudo"
installer "\n$CLE\n" "--sans-serveur --retirer-sudo marie --retirer-sudo fcadmin" 5 || true
dans id -nG marie | grep -qw sudo && ko "marie retirée de sudo" || ok "marie retirée de sudo (option explicite)"
dans id -nG fcadmin | grep -qw sudo && ok "fcadmin jamais retiré" || ko "fcadmin jamais retiré"

echo
if [ "$echecs" -eq 0 ]; then echo "Essai installateur : tous les contrôles sont passés."; else echo "Essai installateur : $echecs contrôle(s) en échec."; fi
exit "$echecs"
