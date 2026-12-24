#!/usr/bin/env bash
# Essai de Claude Desktop (tasks/claude-bureau.yml) dans un conteneur systemd : vrai dépôt d'Anthropic, clé à
# l'empreinte épinglée, épinglage apt au seul paquet claude-desktop, sans qemu, ovmf ni virtiofsd, trousseau et bac à
# sable présents, pas de dépôt en double, pas de lancement automatique, mises à jour automatiques, interrupteur coupé.
# À lancer depuis postes/poste. Variables : IMAGE_UBUNTU, CA_PROXY, CGROUP_HOTE.
set -euo pipefail
echecs=0
ok() { echo "  OK    $1"; }
ko() { echo "  ÉCHEC $1"; echecs=$((echecs + 1)); }
travail="$(mktemp -d)"
racine="$PWD"
trap 'rm -rf "$travail"; docker rm -f poste-claude >/dev/null 2>&1 || true' EXIT
dans() { docker exec -i poste-claude "$@"; }
image_poste=fullclear/poste-essai
docker build -q -t "$image_poste" --build-arg IMAGE="${IMAGE_UBUNTU:-public.ecr.aws/ubuntu/ubuntu:26.04}" -f tests/Dockerfile.poste-essai tests >/dev/null
docker rm -f poste-claude >/dev/null 2>&1 || true
docker run -d --name poste-claude --privileged --cgroupns=host -v "${CGROUP_HOTE:-/sys/fs/cgroup}:/sys/fs/cgroup:rw" \
  --tmpfs /run --tmpfs /run/lock "$image_poste" >/dev/null
sleep 3
if [ -n "${CA_PROXY:-}" ]; then
  docker cp "$CA_PROXY" poste-claude:/usr/local/share/ca-certificates/proxy-essai.crt; dans update-ca-certificates >/dev/null 2>&1
fi
printf '[postes]\nposte-claude ansible_connection=community.docker.docker ansible_python_interpreter=/usr/bin/python3\n' > "$travail/inv.ini"
printf -- '- hosts: postes\n  gather_facts: true\n  tasks:\n    - ansible.builtin.include_role:\n        name: base\n        tasks_from: claude-bureau.yml\n' > "$travail/jeu.yml"
# Comme le rôle entier : question au dépôt, puis une tâche apt qui relit les listes, puis Claude.
cat > "$travail/role.yml" <<'JEU'
- hosts: postes
  gather_facts: true
  tasks:
    - block:
        - ansible.builtin.include_role: { name: base, tasks_from: depots-tiers.yml }
          when: not (sans_question | default(false) | bool)
        - name: Installer un paquet Ubuntu, listes relues
          ansible.builtin.apt: { name: tree, update_cache: true, update_cache_retries: 2 }
        - ansible.builtin.include_role: { name: base, tasks_from: claude-bureau.yml }
        - ansible.builtin.include_role: { name: base, tasks_from: depots-bilan.yml }
      always:
        - ansible.builtin.include_role: { name: base, tasks_from: depots-remise.yml }
JEU
tout() { (cd ansible && ANSIBLE_ROLES_PATH=roles ansible-playbook -i "$travail/inv.ini" "$travail/role.yml" -e base_racine="$racine" "$@" 2>&1); }
panne() { dans sh -c 'echo "127.0.0.1 downloads.claude.ai" >> /etc/hosts'; }
retour() { dans sh -c 'sed "/downloads.claude.ai/d" /etc/hosts > /run/h && cat /run/h > /etc/hosts'; }
source_claude() { dans sed -n 's/^Enabled: //p' /etc/apt/sources.list.d/fullclear-claude-desktop.sources; }
empreinte_cle() { dans sha256sum /usr/share/keyrings/fullclear-claude-desktop.gpg; }
# Le nom de la tâche suivi de « ok: » : elle a vraiment tourné (sinon « skipping: »).
a_tourne() { grep -A1 "Télécharger la clé du dépôt (claude)" "$1" | grep -Eq "^(ok:|FAILED - RETRYING)"; }
jouer() { (cd ansible && ANSIBLE_ROLES_PATH=roles ansible-playbook -i "$travail/inv.ini" "$travail/jeu.yml" -e base_racine="$racine" "$@" 2>&1); }

echo "Poste neuf pendant une panne de downloads.claude.ai"
panne
tout > "$travail/p0.txt" && ok "le rôle continue" || { ko "poste neuf en panne"; grep -E "fatal|msg" "$travail/p0.txt" | head -5; }
grep -q "Dépôt injoignable (claude)" "$travail/p0.txt" && dans dpkg -s tree >/dev/null 2>&1 && dans sh -c '! dpkg -s claude-desktop >/dev/null 2>&1 && ! test -e /etc/apt/sources.list.d/fullclear-claude-desktop.sources' \
  && ok "message clair, le reste est installé, Claude attend" || ko "état du poste neuf en panne"
retour

echo "Installation"
debut=$(date +%s)
jouer > "$travail/r1.txt" && ok "passage en $(( $(date +%s) - debut )) s" || { ko "passage"; grep -E "fatal|msg" "$travail/r1.txt" | head -5; }
v="$(dans dpkg-query -W -f='${Version}' claude-desktop 2>/dev/null || true)"; [ -n "$v" ] && ok "claude-desktop $v installé" || ko "claude-desktop absent"
dans gpg --show-keys --with-colons /usr/share/keyrings/fullclear-claude-desktop.gpg 2>/dev/null | grep -q "^fpr:::::::::31DDDE24DDFAB679F42D7BD2BAA929FF1A7ECACE:" && ok "clé du dépôt à l'empreinte épinglée" || ko "empreinte de la clé"
dans apt-cache policy claude-desktop > "$travail/policy.txt" 2>&1
# Épinglage : la version de claude-desktop a la priorité 500 (règle du paquet), la source elle-même -1 (règle « * »).
grep -Eq "^ (\*\*\*)? +$v 500$" "$travail/policy.txt" && grep -Eq "^ +-1 https://downloads.claude.ai/claude-desktop/apt/stable stable/main" "$travail/policy.txt" \
  && ok "claude-desktop pris du dépôt officiel (500), le reste du dépôt refusé (-1)" || { ko "priorités de claude-desktop"; head -8 "$travail/policy.txt"; }
for p in qemu-system-x86 ovmf virtiofsd; do dans dpkg -s "$p" >/dev/null 2>&1 && ko "$p installé (lourd)"; done
ok "ni qemu-system-x86, ni ovmf, ni virtiofsd"
for p in gnome-keyring bubblewrap libsecret-1-0; do dans dpkg -s "$p" >/dev/null 2>&1 || ko "$p absent"; done
ok "trousseau (gnome-keyring, libsecret) et bac à sable (bubblewrap) installés"
dans sh -c '! test -e /etc/apt/sources.list.d/claude-desktop.list && ! test -e /etc/apt/apt.conf.d/50claude-desktop' && ok "le paquet n'a pas ajouté son propre dépôt (pas de doublon)" || ko "dépôt en double"
[ "$(dans grep -rl downloads.claude.ai /etc/apt/sources.list.d | wc -l)" = 1 ] && ok "un seul dépôt Claude déclaré" || ko "nombre de dépôts Claude"
dans sh -c '! ls /etc/xdg/autostart/ 2>/dev/null | grep -qi claude' && ok "pas de lancement automatique à l'ouverture de session" || ko "lancement automatique"
dans test -f /usr/share/applications/com.anthropic.Claude.desktop && ok "raccourci com.anthropic.Claude.desktop présent (favori GNOME)" || { ko "raccourci"; dans ls /usr/share/applications | grep -i claude; }
docker cp unattended-upgrades/50unattended-upgrades poste-claude:/etc/apt/apt.conf.d/50unattended-upgrades
dans sh -c 'DEBIAN_FRONTEND=noninteractive apt-get install -y -qq -o Dpkg::Options::=--force-confold unattended-upgrades >/dev/null 2>&1; unattended-upgrade --dry-run --debug 2>&1' > "$travail/uu.txt" || true
grep -q "origin=Anthropic,archive=stable,site=downloads.claude.ai" "$travail/uu.txt" && ! grep -q "Marking not allowed.*downloads.claude.ai" "$travail/uu.txt" \
  && ok "mises à jour automatiques de Claude Desktop (unattended-upgrades accepte le dépôt)" || { ko "unattended-upgrades"; grep -i claude "$travail/uu.txt" | head -3; }
jouer > "$travail/r2.txt"; grep -Eq 'changed=0 .*failed=0' "$travail/r2.txt" && ok "second passage sans changement" || { ko "second passage"; grep -E "^changed" "$travail/r2.txt" | head; }
a_tourne "$travail/r2.txt" && ko "clé retéléchargée au second passage" || ok "clé en place : pas retéléchargée"

echo "Panne de downloads.claude.ai, Claude déjà installé"
avant="$(empreinte_cle)"; panne
tout -e sans_question=true > "$travail/p1.txt" && ko "témoin : source active en panne, apt aurait dû échouer (l'essai ne prouve rien)" || { grep -q "Failed to update apt cache" "$travail/p1.txt" && ok "témoin : sans la mise en pause, la panne arrête le rôle dès la première tâche apt"; }
tout > "$travail/p2.txt" && ok "le rôle va au bout" || { ko "panne"; grep -E "fatal|msg" "$travail/p2.txt" | head -5; }
[ "$(source_claude)" = yes ] && [ "$(dans cat /run/fullclear/depots-muets)" = claude ] && [ "$(empreinte_cle)" = "$avant" ] && dans dpkg -s claude-desktop >/dev/null 2>&1 && ok "dépôt muet noté, source remise en fin de passage, Claude et sa clé gardés" || ko "état après la panne ($(source_claude))"
retour
tout > "$travail/p3.txt" && [ "$(source_claude)" = yes ] && dans apt-cache policy claude-desktop > "$travail/p4.txt" && grep -q downloads.claude.ai "$travail/p4.txt" && ok "site revenu : dépôt relu au passage suivant" || ko "retour du site ($(source_claude))"

echo "Clé"
dans touch -d "31 days ago" /usr/share/keyrings/fullclear-claude-desktop.gpg
jouer -e base_claude_cle_url=https://127.0.0.1:9/cle.asc > "$travail/k1.txt" && [ "$(grep -c "FAILED - RETRYING" "$travail/k1.txt")" = 4 ] && [ "$(empreinte_cle)" = "$avant" ] && ok "clé de 31 jours, téléchargement impossible : 5 essais, puis gardée, le rôle continue" || ko "clé vieille en panne"
jouer > "$travail/k2.txt" && a_tourne "$travail/k2.txt" && [ -n "$(dans find /usr/share/keyrings/fullclear-claude-desktop.gpg -mtime -1)" ] && ok "clé de 31 jours : relue une fois" || ko "relecture de la clé"
jouer > "$travail/k3.txt" && ! a_tourne "$travail/k3.txt" && ok "passage suivant : pas retéléchargée" || ko "clé relue deux fois"
dans sh -c 'export GNUPGHOME=/run/g; mkdir -m 700 -p $GNUPGHOME; gpg --batch --quiet --passphrase "" --quick-gen-key intrus default default never; gpg --armor --export > /run/intrus.asc; echo "<html>erreur</html>" > /run/page.asc; cp /usr/share/keyrings/fullclear-claude-desktop.gpg /run/bonne.gpg; cp /run/g/pubring.kbx /run/x 2>/dev/null; gpg --export > /usr/share/keyrings/fullclear-claude-desktop.gpg' >/dev/null 2>&1
jouer -e base_claude_cle_url=file:///run/page.asc > "$travail/k4.txt" && ok "page d'erreur à la place de la clé : traitée comme une panne" || ko "page d'erreur"
tout -e base_claude_cle_url=file:///run/intrus.asc > "$travail/k5.txt" && ko "clé d'une autre empreinte acceptée" || { grep "^fatal.*un dépôt a été refusé.*claude : clé d'une autre empreinte" "$travail/k5.txt" >/dev/null && ok "clé d'une autre empreinte : refusée, le reste appliqué, puis échec" || ko "refus de la clé"; }
jouer > "$travail/k6.txt" && [ "$(empreinte_cle)" = "$avant" ] && ok "mauvaise clé en place : remplacée par la bonne" || ko "réparation de la clé"
docker cp tests/verifier-poste.sh poste-claude:/root/verifier-poste.sh
dans sh -c 'mkdir -p /etc/fullclear; printf "base_claude_bureau: true\n" > /etc/fullclear/poste.yml'
dans bash -c 'id testeur >/dev/null 2>&1 || useradd -m testeur; SANS_SSSD=1 bash /root/verifier-poste.sh' > "$travail/verif.txt" 2>&1 || true
sed -n '/^Claude Desktop$/,/^[A-Z]/p' "$travail/verif.txt" | sed '$d' > "$travail/v.txt"
if grep -q "ÉCHEC" "$travail/v.txt" || ! grep -q "  OK" "$travail/v.txt"; then ko "verifier-poste, section Claude Desktop"; cat "$travail/v.txt"; else ok "verifier-poste, section Claude Desktop : $(grep -c '  OK' "$travail/v.txt") contrôles"; fi

echo "Interrupteur coupé"
jouer -e base_claude_bureau=false > "$travail/r3.txt" && ok "passage" || ko "passage coupé"
dans sh -c '! dpkg -s claude-desktop >/dev/null 2>&1 && ! test -e /etc/apt/sources.list.d/fullclear-claude-desktop.sources && ! test -e /etc/apt/preferences.d/fullclear-claude-desktop' \
  && ok "Claude Desktop, dépôt et épinglage retirés" || ko "retrait"
echo
if [ "$echecs" -eq 0 ]; then echo "Essai Claude Desktop : tous les contrôles sont passés."; else echo "Essai Claude Desktop : $echecs contrôle(s) en échec."; fi
exit "$echecs"
