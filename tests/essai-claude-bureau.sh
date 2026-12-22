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
jouer() { (cd ansible && ANSIBLE_ROLES_PATH=roles ansible-playbook -i "$travail/inv.ini" "$travail/jeu.yml" -e base_racine="$racine" "$@" 2>&1); }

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
