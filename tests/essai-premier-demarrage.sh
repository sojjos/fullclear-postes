#!/usr/bin/env bash
# Essai du premier démarrage d'un poste installé par la clé USB, SANS chiffrement du disque (décision de Joska du
# 20/12/2026), dans un conteneur Ubuntu 26.04 avec systemd : ce dossier copié dans /usr/share/fullclear/poste comme le
# fait autoinstall.yaml, tang.conf comme l'écrit preparer-iso.sh, service activé.
#  1. autoinstall.yaml : disque entier LVM, sans mot de passe ;
#  2. serveur injoignable : « plus-tard » reporte, le drapeau reste ;
#  3. serveur joignable : aucune question sur la clé de secours, pas de Tang, pas de redémarrage ; drapeau retiré ;
#     RustDesk réglé depuis l'ISO (serveur et clé publique), seul le mot de passe est demandé (faux rustdesk).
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
assert s["name"] == "lvm" and "password" not in s and s["match"] == {"size": "largest"}, s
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
dans bash -c 'printf "#!/bin/sh\necho \"\$*\" >> /root/rustdesk-appels.log\n" > /usr/local/bin/rustdesk; chmod 755 /usr/local/bin/rustdesk'
# Serveur d'essai qui joue l'annuaire (seulement pour « le réseau est là »).
dans bash -c 'nohup python3 -m http.server 8636 --bind 127.0.0.1 >/dev/null 2>&1 &'
sleep 1

echo "3. Serveur injoignable : « plus-tard »"
printf 'plus-tard\n' | dans script -qec "env FC_ANNUAIRE=127.0.0.1:9 bash /usr/share/fullclear/poste/premier-demarrage/premier-demarrage.sh" /dev/null > "$travail/r.txt" 2>&1 || true
grep -q "Installation reportée" "$travail/r.txt" && dans test -e /etc/fullclear/premier-demarrage && ok "reporté, drapeau gardé" || { ko "report"; tail -5 "$travail/r.txt"; }
grep -q "clé de secours" "$travail/r.txt" && ko "la clé de secours est encore citée" || ok "rien sur la clé de secours ni Tang"

echo "3b. ISO hors ligne : attente du réseau (Wi-Fi qui se connecte après le démarrage)"
# Copie du dossier avec HORS_LIGNE=oui (sans pool : pas d'installation locale ici).
# installer-poste.sh remplacé par un échec immédiat : seul l'enchaînement de l'écran est essayé ici.
dans bash -c 'cp -a /usr/share/fullclear/poste /root/poste-hl && sed -i "s/^HORS_LIGNE=.*/HORS_LIGNE=\"oui\"/" /root/poste-hl/premier-demarrage/tang.conf
  printf "#!/bin/sh\necho installateur-essai\nexit 1\n" > /root/poste-hl/installer-poste.sh'
debut=$(date +%s)
dans script -qec "env FC_RACINE=/root/poste-hl FC_ATTENTE_RESEAU=8 FC_ANNUAIRE=127.0.0.1:9 bash /root/poste-hl/premier-demarrage/premier-demarrage.sh" /dev/null < /dev/null > "$travail/hl1.txt" 2>&1 || true
duree=$(( $(date +%s) - debut ))
grep -q "Attente du réseau" "$travail/hl1.txt" && grep -q "premier démarrage reporté" "$travail/hl1.txt" && [ "$duree" -ge 8 ] && [ "$duree" -le 30 ] \
  && ok "réseau absent : attente affichée, report après $duree s (FC_ATTENTE_RESEAU=8)" || { ko "attente du réseau ($duree s)"; tail -5 "$travail/hl1.txt"; }
debut=$(date +%s)
printf '\n' | dans script -qec "env FC_RACINE=/root/poste-hl FC_ATTENTE_RESEAU=60 FC_ANNUAIRE=127.0.0.1:9 bash /root/poste-hl/premier-demarrage/premier-demarrage.sh" /dev/null > "$travail/hl2.txt" 2>&1 || true
duree=$(( $(date +%s) - debut ))
grep -q "premier démarrage reporté" "$travail/hl2.txt" && [ "$duree" -le 15 ] && ok "Entrée : report tout de suite ($duree s au lieu de 60)" || { ko "Entrée pendant l'attente ($duree s)"; tail -5 "$travail/hl2.txt"; }
# Le « Wi-Fi » arrive au bout de 5 s : un serveur se met à écouter pendant l'attente.
dans bash -c 'nohup sh -c "sleep 5; exec python3 -m http.server 8637 --bind 127.0.0.1" >/dev/null 2>&1 &'
debut=$(date +%s)
{ sleep 14; printf 'plus-tard\n'; } | dans script -qec "env FC_RACINE=/root/poste-hl FC_ATTENTE_RESEAU=60 FC_ANNUAIRE=127.0.0.1:8637 bash /root/poste-hl/premier-demarrage/premier-demarrage.sh" /dev/null > "$travail/hl3.txt" 2>&1 || true
grep -q "Poste Full Clear : premier démarrage" "$travail/hl3.txt" && grep -q "installateur-essai" "$travail/hl3.txt" && ! grep -q "premier démarrage reporté" "$travail/hl3.txt" \
  && ok "réseau arrivé pendant l'attente : la suite (annuaire) commence" || { ko "réseau arrivé pendant l'attente"; tail -5 "$travail/hl3.txt"; }
grep -q "Wi-Fi enregistré" "$travail/hl3.txt" && ! grep -q "pas de Wi-Fi" "$travail/hl3.txt" && ok "texte : le Wi-Fi « pour tous les utilisateurs » suffit" || ko "texte du Wi-Fi"
dans test -e /etc/fullclear/premier-demarrage && ok "drapeau gardé" || ko "drapeau"

echo "4. Serveur joignable : premier démarrage (réponses au clavier)"
# Questions : mot de passe permanent RustDesk (deux fois ; serveur et clé viennent de l'ISO), mot de passe fcadmin
# (deux fois), clé SSH.
printf '%s\n%s\n%s\n%s\n%s\n' "$MDP_RD" "$MDP_RD" "Essai-Admin-Factice-1" "Essai-Admin-Factice-1" "$CLE" \
  | dans script -qec "env FC_ANNUAIRE=127.0.0.1:8636 FC_OPTIONS_ESSAI='--sans-artcraft --sans-bureautique' bash /usr/share/fullclear/poste/premier-demarrage/premier-demarrage.sh" /dev/null \
  > "$travail/pd.txt" 2>&1 || true
grep -q "Installation terminée. L'écran de connexion arrive." "$travail/pd.txt" && ok "premier démarrage terminé, sans redémarrage" || { ko "premier démarrage"; grep -E "ARRÊT|fatal" "$travail/pd.txt" | head -5; }
grep -qi "clé de secours\|tang" "$travail/pd.txt" && ko "question ou étape de chiffrement" || ok "aucune question sur la clé de secours, aucune étape Tang"
dans test ! -e /etc/fullclear/premier-demarrage && ok "drapeau retiré" || ko "drapeau retiré"
dans systemctl is-enabled fullclear-premier-demarrage.service >/dev/null 2>&1 && ko "service désactivé" || ok "service désactivé"
dans test ! -e /etc/dracut.conf.d/90-fullclear-clevis.conf && ok "rôle : chiffrement sauté (interrupteur base_chiffrement_disque coupé)" || ko "chiffrement appliqué"
dans test -s /usr/share/fullclear/images/fond-ecran.png && ok "habillage Full Clear appliqué (fond d'écran)" || ko "fond d'écran"
dans grep -qF -e "Essai-Admin-Factice-1" -e "$MDP_RD" /var/log/fullclear-installation.log && ko "secret dans le journal" || ok "aucun secret dans le journal"
grep -q "Configuration du serveur RustDesk" "$travail/pd.txt" && ko "la chaîne RustDesk est encore demandée" || ok "RustDesk : seul le mot de passe permanent est demandé"
# Le pseudo-terminal renvoie toutes les réponses dès le début (avant les questions) : on regarde depuis les questions.
sed -n '/== 5. Secrets/,$p' "$travail/pd.txt" | grep -qF "$MDP_RD" && ko "mot de passe RustDesk affiché" || ok "mot de passe RustDesk jamais affiché"
dans cat /root/rustdesk-appels.log > "$travail/rd.txt" 2>/dev/null || true
grep -qx -- "--option custom-rendezvous-server rustdesk.essai.invalid" "$travail/rd.txt" && grep -qx -- "--option relay-server rustdesk.essai.invalid" "$travail/rd.txt" \
  && grep -qxF -- "--option key $CLE_RD" "$travail/rd.txt" && grep -qxF -- "--password $MDP_RD" "$travail/rd.txt" && ! grep -q -- "--config" "$travail/rd.txt" \
  && ok "RustDesk réglé depuis l'ISO : serveur, relais, clé publique, mot de passe (sans chaîne --config)" || { ko "réglages RustDesk"; cat "$travail/rd.txt"; }

echo
if [ "$echecs" -eq 0 ]; then echo "Essai premier démarrage : tous les contrôles sont passés."; else echo "Essai premier démarrage : $echecs contrôle(s) en échec."; fi
exit "$echecs"
