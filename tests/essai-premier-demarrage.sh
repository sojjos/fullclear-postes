#!/usr/bin/env bash
# Essai du premier démarrage d'un poste installé par la clé USB, SANS chiffrement du disque (décision de Joska du
# 20/12/2026), dans un conteneur Ubuntu 26.04 avec systemd : ce dossier copié dans /usr/share/fullclear/poste comme le
# fait autoinstall.yaml, tang.conf comme l'écrit preparer-iso.sh, service activé.
#  1. autoinstall.yaml : disque entier LVM, sans mot de passe ;
#  2. serveur injoignable : une touche reporte, le drapeau reste, SSSD jamais en échec ;
#  3. annuaire d'essai (tests/essai-ldap.sh) : sans réponse au clavier, l'écran de connexion arrive (rien de lié) ;
#  4. mauvais mot de passe de liaison redemandé, puis bon : aucune question sur la clé de secours, pas de Tang, pas de
#     redémarrage ; drapeau retiré seulement avec la liaison faite ; SSSD actif ; RustDesk réglé depuis l'ISO
#     (serveur et clé publique), seul le mot de passe est demandé (faux rustdesk).
# L'ancien chemin (disque chiffré) : tests/essai-premier-demarrage-chiffre.sh.
# À lancer depuis postes/poste. Variables : IMAGE_UBUNTU, CA_PROXY, CGROUP_HOTE.
set -euo pipefail
racine="$PWD"
echecs=0
ok() { echo "  OK    $1"; }
ko() { echo "  ÉCHEC $1"; echecs=$((echecs + 1)); }
travail="$(mktemp -d)"
trap 'rm -rf "$travail"; [ "${GARDER:-0}" = 1 ] || docker rm -f poste-pd >/dev/null 2>&1 || true' EXIT
dans() { docker exec -i poste-pd "$@"; }
CLE="ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIEssaiEssaiEssaiEssaiEssaiEssaiEssaiEssai1 essai@poste"
image=fullclear/poste-essai
docker build -q -t "$image" --build-arg IMAGE="${IMAGE_UBUNTU:-public.ecr.aws/ubuntu/ubuntu:26.04}" -f tests/Dockerfile.poste-essai tests >/dev/null

echo "1. autoinstall.yaml"
python3 -I - autoinstall.yaml <<'PY' && ok "disque entier LVM, sans mot de passe ni chiffrement" || ko "autoinstall.yaml chiffre encore"
import sys, yaml
s = yaml.safe_load(open(sys.argv[1]))["autoinstall"]["storage"]["layout"]
assert s["name"] == "lvm" and "password" not in s and s["sizing-policy"] == "all", s
# SSD d'abord, sinon n'importe quel disque ; « size » partout (clé d'installation exclue).
assert s["match"] == [{"ssd": True, "size": "largest"}, {"size": "largest"}], s["match"]
PY

echo "2. Poste « sorti de la clé »"
docker rm -f poste-pd >/dev/null 2>&1 || true
docker run -d --name poste-pd --privileged --cgroupns=host -v "${CGROUP_HOTE:-/sys/fs/cgroup}:/sys/fs/cgroup:rw" \
  --tmpfs /run --tmpfs /run/lock "$image" >/dev/null
sleep 4
[ -z "${CA_PROXY:-}" ] || docker cp "$CA_PROXY" poste-pd:/usr/local/share/ca-certificates/proxy-essai.crt
dans bash -c 'update-ca-certificates >/dev/null 2>&1; apt-get update -qq >/dev/null 2>&1; echo "127.0.0.1 postes.fullclear.be" >> /etc/hosts'
rsync -a --exclude tests/ --exclude .git "$racine/" "$travail/poste/"
printf 'TANG_URL="https://tang.fullclear.be"\nTANG_HOTE="tang.fullclear.be"\nTANG_THP="EssaiEmpreinteTangFactice0123456789abcd"\nHORS_LIGNE="non"\n' \
  > "$travail/poste/premier-demarrage/tang.conf"
# Serveur RustDesk et clé publique écrits dans l'ISO (preparer-iso.sh, FC_RUSTDESK_*) : clé ed25519 factice.
CLE_RD="$(head -c 32 /dev/urandom | base64)"
MDP_RD="Essai-RustDesk-Factice-7"
printf '# Écrit par outils/preparer-iso.sh (pas un secret).\nRUSTDESK_SERVEUR="rustdesk.essai.invalid"\nRUSTDESK_CLE_PUBLIQUE="%s"\n' "$CLE_RD" \
  > "$travail/poste/premier-demarrage/rustdesk.conf"
docker exec poste-pd mkdir -p /usr/share/fullclear /etc/fullclear
docker cp "$travail/poste" poste-pd:/usr/share/fullclear/poste
dans bash -c 'cp /usr/share/fullclear/poste/premier-demarrage/fullclear-premier-demarrage.service /etc/systemd/system/
  touch /etc/fullclear/premier-demarrage; : > /etc/crypttab; systemctl daemon-reload; systemctl enable fullclear-premier-demarrage.service >/dev/null 2>&1'
# Faux rustdesk (avant le vrai dans le PATH) : note les réglages demandés, n'appelle aucun serveur.
dans bash -c 'printf "#!/bin/sh\necho \"\$*\" >> /root/rustdesk-appels.log\n[ \"\$1\" = --password ] && printf %%s \"\$2\" > /root/rustdesk-mdp\nexit 0\n" > /usr/local/bin/rustdesk; chmod 755 /usr/local/bin/rustdesk'
# Annuaire d'essai (OpenLDAP en LDAPS sur postes.fullclear.be:636, autorité d'essai, compte de liaison).
docker cp tests/essai-ldap.sh poste-pd:/root/essai-ldap.sh
dans bash /root/essai-ldap.sh preparer > "$travail/ldap.txt" 2>&1 && ok "annuaire d'essai prêt" || { ko "annuaire d'essai"; tail -5 "$travail/ldap.txt"; }
LIAISON=essai-liaison-factice

echo "3. Serveur injoignable : une touche pour passer"
printf 'p' | dans script -qec "env FC_ANNUAIRE=127.0.0.1:9 bash /usr/share/fullclear/poste/premier-demarrage/premier-demarrage.sh" /dev/null > "$travail/r.txt" 2>&1 || true
grep -q "Installation reportée" "$travail/r.txt" && dans test -e /etc/fullclear/premier-demarrage && ok "reporté, drapeau gardé" || { ko "report"; tail -5 "$travail/r.txt"; }
grep -q "clé de secours" "$travail/r.txt" && ko "la clé de secours est encore citée" || ok "rien sur la clé de secours ni Tang"

echo "3b. ISO hors ligne : attente du réseau (Wi-Fi qui se connecte après le démarrage)"
# Copie du dossier avec HORS_LIGNE=oui (sans pool : pas d'installation locale ici).
# installer-poste.sh remplacé par un échec immédiat : seul l'enchaînement de l'écran est essayé ici.
dans systemctl is-failed -q sssd 2>/dev/null && ko "SSSD en échec" || ok "SSSD jamais en échec (pas de liaison)"
dans bash -c 'cp -a /usr/share/fullclear/poste /root/poste-hl && sed -i "s/^HORS_LIGNE=.*/HORS_LIGNE=\"oui\"/" /root/poste-hl/premier-demarrage/tang.conf
  printf "#!/bin/sh\necho installateur-essai \"\$*\"\nexit 1\n" > /root/poste-hl/installer-poste.sh'
# installer-poste.sh finit avec le code 4 (dépôt de Chrome, Claude ou Tailscale refusé, tout le reste posé et lié).
dans bash -c 'cp -a /root/poste-hl /root/poste-c4; printf "#!/bin/sh\nmkdir -p /etc/sssd/conf.d; echo x > /etc/sssd/conf.d/90-liaison.conf\necho \"ATTENTION : le poste est installé, sauf un logiciel\"\nexit 4\n" > /root/poste-c4/installer-poste.sh; cp /etc/fullclear/premier-demarrage /root/drapeau'
dans script -qec "env FC_RACINE=/root/poste-c4 FC_ATTENTE_HEURE=1 FC_LIRE_CONSIGNE=1 FC_ANNUAIRE=127.0.0.1:636 bash /root/poste-c4/premier-demarrage/premier-demarrage.sh" /dev/null < /dev/null > "$travail/c4.txt" 2>&1 || true
grep -q "Installation terminée" "$travail/c4.txt" && ! grep -q "liaison à l'annuaire n'est pas faite" "$travail/c4.txt" && dans test ! -e /etc/fullclear/premier-demarrage && ok "dépôt tiers refusé : installation finie quand même, les mises à jour signées ne sont plus sautées" || { ko "dépôt tiers refusé au premier démarrage"; tail -8 "$travail/c4.txt"; }
dans bash -c 'rm -f /etc/sssd/conf.d/90-liaison.conf /var/lib/fullclear/finalisation/installation.ok; cp /root/drapeau /etc/fullclear/premier-demarrage; systemctl enable fullclear-premier-demarrage.service' >/dev/null 2>&1
debut=$(date +%s)
dans script -qec "env FC_RACINE=/root/poste-hl FC_ATTENTE_RESEAU=8 FC_ANNUAIRE=127.0.0.1:9 bash /root/poste-hl/premier-demarrage/premier-demarrage.sh" /dev/null < /dev/null > "$travail/hl1.txt" 2>&1 || true
duree=$(( $(date +%s) - debut ))
grep -q "Attente du réseau" "$travail/hl1.txt" && grep -q "Installation reportée" "$travail/hl1.txt" && [ "$duree" -ge 8 ] && [ "$duree" -le 30 ] \
  && ok "réseau absent : attente affichée, report après $duree s (FC_ATTENTE_RESEAU=8)" || { ko "attente du réseau ($duree s)"; tail -5 "$travail/hl1.txt"; }
debut=$(date +%s)
printf '\n' | dans script -qec "env FC_RACINE=/root/poste-hl FC_ATTENTE_RESEAU=60 FC_ANNUAIRE=127.0.0.1:9 bash /root/poste-hl/premier-demarrage/premier-demarrage.sh" /dev/null > "$travail/hl2.txt" 2>&1 || true
duree=$(( $(date +%s) - debut ))
grep -q "Installation reportée" "$travail/hl2.txt" && [ "$duree" -le 15 ] && ok "Entrée : report tout de suite ($duree s au lieu de 60)" || { ko "Entrée pendant l'attente ($duree s)"; tail -5 "$travail/hl2.txt"; }
# Le « Wi-Fi » arrive au bout de 5 s : un serveur se met à écouter pendant l'attente.
dans bash -c 'nohup sh -c "sleep 5; exec python3 -m http.server 8637 --bind 127.0.0.1" >/dev/null 2>&1 &'
debut=$(date +%s)
{ sleep 14; printf 'r'; sleep 3; printf 'p'; } | dans script -qec "env FC_RACINE=/root/poste-hl FC_ATTENTE_RESEAU=60 FC_ANNUAIRE=127.0.0.1:8637 bash /root/poste-hl/premier-demarrage/premier-demarrage.sh" /dev/null > "$travail/hl3.txt" 2>&1 || true
grep -q "Poste Full Clear : premier démarrage" "$travail/hl3.txt" && grep -q "installateur-essai" "$travail/hl3.txt" && grep -q "r : réessayer" "$travail/hl3.txt" \
  && ok "réseau arrivé pendant l'attente : la suite (annuaire) commence ; échec : réessayer ou passer" || { ko "réseau arrivé pendant l'attente"; tail -5 "$travail/hl3.txt"; }
[ "$(grep -c "installateur-essai" "$travail/hl3.txt")" -ge 2 ] && ! grep -q -- "--sans-question-rustdesk" "$travail/hl3.txt" \
  && ok "après un échec, « r » relance, et RustDesk est redemandé (pas appliqué tant qu'aucun essai n'a réussi)" || { ko "nouvel essai et RustDesk"; grep installateur-essai "$travail/hl3.txt"; }
grep -q "Wi-Fi enregistré" "$travail/hl3.txt" && ! grep -q "pas de Wi-Fi" "$travail/hl3.txt" && ok "texte : le Wi-Fi « pour tous les utilisateurs » suffit" || ko "texte du Wi-Fi"
dans test -e /etc/fullclear/premier-demarrage && ok "drapeau gardé" || ko "drapeau"
# Après 3 reports : attente ramenée à 20 s (ici FC_ATTENTE_RESEAU_COURTE=4 au lieu de FC_ATTENTE_RESEAU=60).
dans bash -c 'echo 3 > /var/lib/fullclear/premier-demarrage-reports'
debut=$(date +%s)
dans script -qec "env FC_RACINE=/root/poste-hl FC_ATTENTE_RESEAU=60 FC_ATTENTE_RESEAU_COURTE=4 FC_ANNUAIRE=127.0.0.1:9 bash /root/poste-hl/premier-demarrage/premier-demarrage.sh" /dev/null < /dev/null > "$travail/hl4.txt" 2>&1 || true
duree=$(( $(date +%s) - debut ))
grep -q "Attente du réseau, 4 s" "$travail/hl4.txt" && [ "$duree" -le 20 ] && ok "après 3 reports : attente courte ($duree s)" || { ko "attente courte ($duree s)"; tail -5 "$travail/hl4.txt"; }
dans rm -f /var/lib/fullclear/premier-demarrage-reports

echo "3b2. Ctrl+C ne coupe pas le premier démarrage ; arrêt pendant l'installation : rien ne reste"
{ sleep 3; printf '\003'; sleep 3; printf 'p'; } | dans script -qec "env FC_RACINE=/root/poste-hl FC_ATTENTE_RESEAU=60 FC_ANNUAIRE=127.0.0.1:9 bash /root/poste-hl/premier-demarrage/premier-demarrage.sh" /dev/null > "$travail/ctrlc.txt" 2>&1 || true
grep -q "Passé (Entrée)" "$travail/ctrlc.txt" && ok "Ctrl+C ignoré : l'écran continue, « p » passe ensuite" || { ko "Ctrl+C"; tail -5 "$travail/ctrlc.txt"; }
# Installation locale simulée (pool factice, installateur qui dure) puis arrêt du poste (SIGTERM).
dans bash -c 'mkdir -p /var/lib/fullclear/paquets && echo x > /var/lib/fullclear/paquets/Packages
  printf "#!/bin/sh\necho \"== 2. Ansible et outils (apt)\"\nsleep 60\n" > /root/poste-hl/installer-poste.sh
  nohup env FC_RACINE=/root/poste-hl FC_ATTENTE_RESEAU=1 FC_ANNUAIRE=127.0.0.1:9 bash /root/poste-hl/premier-demarrage/premier-demarrage.sh </dev/null >/root/pd-term.txt 2>&1 &'
# Appels séparés : la ligne de commande de celui qui arrête ne contient pas le chemin du script (pkill -f).
dans bash -c 'sleep 6; ls /run/fullclear/progression.* >/root/pendant.txt 2>&1' || true
dans bash -c 'pkill -TERM -f "[p]oste-hl/premier-demarrage/premier-demarrage.sh"; sleep 2' || true
dans grep -q progression /root/pendant.txt && ok "pendant l'installation : fichier de progression présent (root seulement)" || ko "fichier de progression pendant l'installation"
dans bash -c '! ls /run/fullclear/progression.* >/dev/null 2>&1 && ! pgrep -f "[p]oste-hl/installer-poste.sh" >/dev/null && ! pgrep -f "[s]leep 60" >/dev/null' && ok "arrêt (SIGTERM) : fichier de progression effacé, installation simulée arrêtée" || ko "nettoyage après SIGTERM"
dans grep -q "00:0[0-9]  2. Ansible et outils (apt)" /root/pd-term.txt && ok "ligne de progression : temps écoulé et étape" || { ko "ligne de progression"; dans cat -v /root/pd-term.txt | tail -3; }
dans rm -rf /var/lib/fullclear/paquets

echo "3c. Annuaire joignable, personne au clavier : l'écran de connexion arrive quand même"
debut=$(date +%s)
dans script -qec "env FC_INACTIVITE=5 FC_ATTENTE_HEURE=1 FC_OPTIONS_ESSAI='--sans-artcraft --sans-bureautique' bash /usr/share/fullclear/poste/premier-demarrage/premier-demarrage.sh" /dev/null \
  < <(sleep 300) > "$travail/inactif.txt" 2>&1 || true
duree=$(( $(date +%s) - debut ))
grep -q "pas de réponse au clavier" "$travail/inactif.txt" && grep -q "Installation reportée" "$travail/inactif.txt" && [ "$duree" -lt 150 ] \
  && ok "sans réponse : question abandonnée, puis report ($duree s)" || { ko "sans réponse au clavier ($duree s)"; tail -8 "$travail/inactif.txt"; }
dans test -e /etc/fullclear/premier-demarrage && dans test ! -e /etc/sssd/conf.d/90-liaison.conf && ok "rien de lié, drapeau gardé" || ko "drapeau ou liaison après abandon"

echo "4. Serveur joignable : premier démarrage (réponses au clavier)"
# Questions : mot de passe de liaison (faux, puis bon), mot de passe permanent RustDesk (deux fois ; serveur et clé
# viennent de l'ISO), mot de passe fcadmin (deux fois), clé SSH.
printf '%s\n%s\n%s\n%s\n%s\n%s\n%s\n' "Mauvais-Liaison-9" "$LIAISON" "$MDP_RD" "$MDP_RD" "Essai-Admin-Factice-1" "Essai-Admin-Factice-1" "$CLE" \
  | dans script -qec "env FC_ATTENTE_HEURE=1 FC_OPTIONS_ESSAI='--sans-artcraft --sans-bureautique' bash /usr/share/fullclear/poste/premier-demarrage/premier-demarrage.sh" /dev/null \
  > "$travail/pd.txt" 2>&1 || true
grep -q "Installation terminée. L'écran de connexion arrive." "$travail/pd.txt" && ok "premier démarrage terminé, sans redémarrage" || { ko "premier démarrage"; grep -E "ARRÊT|fatal" "$travail/pd.txt" | head -5; }
grep -qi "clé de secours\|tang" "$travail/pd.txt" && ko "question ou étape de chiffrement" || ok "aucune question sur la clé de secours, aucune étape Tang"
grep -q "Mot de passe refusé par l'annuaire, recommencer" "$travail/pd.txt" && grep -q "Mot de passe de liaison accepté" "$travail/pd.txt" \
  && ok "mauvais mot de passe de liaison redemandé tout de suite, puis accepté" || ko "test du mot de passe de liaison"
dans test ! -e /etc/fullclear/premier-demarrage && ok "drapeau retiré" || ko "drapeau retiré"
dans test -s /etc/sssd/conf.d/90-liaison.conf && dans systemctl is-active -q sssd && ok "liaison faite, SSSD actif" || ko "liaison ou SSSD"
dans grep -q "^en ligne" /var/lib/fullclear/finalisation/installation.ok && ok "installation.ok écrit (la finalisation ne refait rien)" || ko "installation.ok"
dans systemctl is-enabled fullclear-premier-demarrage.service >/dev/null 2>&1 && ko "service désactivé" || ok "service désactivé"
dans test ! -e /etc/dracut.conf.d/90-fullclear-clevis.conf && ok "rôle : chiffrement sauté (interrupteur base_chiffrement_disque coupé)" || ko "chiffrement appliqué"
dans test -s /usr/share/fullclear/images/fond-ecran.png && ok "habillage Full Clear appliqué (fond d'écran)" || ko "fond d'écran"
dans grep -qF -e "Essai-Admin-Factice-1" -e "$MDP_RD" -e "$LIAISON" -e "Mauvais-Liaison-9" /var/log/fullclear-installation.log && ko "secret dans le journal" || ok "aucun secret dans le journal"
grep -q "Configuration du serveur RustDesk" "$travail/pd.txt" && ko "la chaîne RustDesk est encore demandée" || ok "RustDesk : seul le mot de passe permanent est demandé"
grep -q "Choisissez un mot de passe pour prendre ce PC en main à distance (vide = plus tard)" "$travail/pd.txt" && ok "question RustDesk claire" || ko "texte de la question RustDesk"
# Le pseudo-terminal renvoie toutes les réponses dès le début (avant les questions) : on regarde depuis les questions.
sed -n '/== 5. Secrets/,$p' "$travail/pd.txt" | grep -qF "$MDP_RD" && ko "mot de passe RustDesk affiché" || ok "mot de passe RustDesk jamais affiché"
dans cat /root/rustdesk-appels.log > "$travail/rd.txt" 2>/dev/null || true
grep -qx -- "--option custom-rendezvous-server rustdesk.essai.invalid" "$travail/rd.txt" && grep -qx -- "--option relay-server rustdesk.essai.invalid" "$travail/rd.txt" \
  && grep -qxF -- "--option key $CLE_RD" "$travail/rd.txt" && grep -qxF -- "--password $MDP_RD" "$travail/rd.txt" && ! grep -q -- "--config" "$travail/rd.txt" \
  && ok "RustDesk réglé depuis l'ISO : serveur, relais, clé publique, mot de passe (sans chaîne --config)" || { ko "réglages RustDesk"; cat "$travail/rd.txt"; }

echo "5. Mot de passe RustDesk laissé vide : serveur et clé de l'ISO appliqués quand même"
dans bash -c ': > /root/rustdesk-appels.log'
# Questions : mot de passe RustDesk (vide), clé SSH (vide). Liaison déjà en place : pas de question d'annuaire.
printf '\n\n' | dans script -qec "bash /usr/share/fullclear/poste/installer-poste.sh --sans-serveur --sans-artcraft --sans-bureautique" /dev/null > "$travail/rd-vide.txt" 2>&1 || true
dans cat /root/rustdesk-appels.log > "$travail/rd2.txt" 2>/dev/null || true
grep -qx -- "--option custom-rendezvous-server rustdesk.essai.invalid" "$travail/rd2.txt" && grep -qxF -- "--option key $CLE_RD" "$travail/rd2.txt" \
  && ! grep -q -- "--password" "$travail/rd2.txt" && ok "serveur et clé appliqués, aucun mot de passe posé" || { ko "RustDesk sans mot de passe"; cat "$travail/rd2.txt"; grep -E "ARRÊT|fatal" "$travail/rd-vide.txt" | head -3; }
grep -q "un mot de passe déjà réglé reste inchangé" "$travail/rd-vide.txt" && ok "bilan : serveur appliqué, ancien mot de passe annoncé inchangé" || ko "bilan RustDesk"
[ "$(dans cat /root/rustdesk-mdp 2>/dev/null)" = "$MDP_RD" ] && ok "ancien mot de passe RustDesk resté en place" || ko "ancien mot de passe RustDesk perdu"
dans test -s /etc/sssd/conf.d/90-liaison.conf && dans systemctl is-active -q sssd && ok "liaison gardée (installation sans serveur après coup)" || ko "liaison perdue"

echo
if [ "$echecs" -eq 0 ]; then echo "Essai premier démarrage : tous les contrôles sont passés."; else echo "Essai premier démarrage : $echecs contrôle(s) en échec."; fi
exit "$echecs"
