#!/usr/bin/env bash
# Essai de tasks/bienvenue.yml (assistant de bienvenue masqué, rappels Ubuntu Pro coupés), en conteneur Ubuntu 26.04 :
# un compte local a remplacé ~/.config par un lien vers un dossier de root (/usr/local/sbin). Après le rôle, la cible
# doit rester root:root et inchangée (aucune écriture de root dans un dossier personnel). Témoin : l'ancienne version
# de la tâche (commit 2729d1eb) se fait prendre.
# Puis tasks/nouvelle-version.yml, avec les vrais paquets d'Ubuntu : plus de recherche de nouvelle version dans la session,
# même après une mise à jour du paquet, et mises à jour de sécurité intactes.
# À lancer depuis postes/poste. Variables : IMAGE_UBUNTU, CA_PROXY, CGROUP_HOTE.
set -euo pipefail
racine="$PWD"
echecs=0
ok() { echo "  OK    $1"; }
ko() { echo "  ÉCHEC $1"; echecs=$((echecs + 1)); }
travail="$(mktemp -d)"
trap 'rm -rf "$travail"; docker rm -f poste-bienvenue >/dev/null 2>&1 || true' EXIT
dans() { docker exec -i poste-bienvenue "$@"; }
image=fullclear/poste-essai
docker build -q -t "$image" --build-arg IMAGE="${IMAGE_UBUNTU:-public.ecr.aws/ubuntu/ubuntu:26.04}" -f tests/Dockerfile.poste-essai tests >/dev/null
docker rm -f poste-bienvenue >/dev/null 2>&1 || true
docker run -d --name poste-bienvenue --privileged --cgroupns=host -v "${CGROUP_HOTE:-/sys/fs/cgroup}:/sys/fs/cgroup:rw" \
  --tmpfs /run --tmpfs /run/lock "$image" >/dev/null
sleep 4
prepare() {
  dans bash -c 'id piege >/dev/null 2>&1 || useradd -m -s /bin/bash piege; rm -rf /home/piege/.config; mkdir -p /usr/local/sbin
    chown root:root /usr/local/sbin; chmod 0755 /usr/local/sbin; ln -s /usr/local/sbin /home/piege/.config'
}
etat_cible() { dans stat -c '%U:%G %a' /usr/local/sbin; }
printf '[postes]\nposte-bienvenue ansible_connection=community.docker.docker ansible_python_interpreter=/usr/bin/python3\n' > "$travail/inv.ini"
jouer() {  # fichier de tâches
  cat > "$travail/jeu.yml" <<JEU
- hosts: postes
  gather_facts: true
  tasks:
    - ansible.builtin.include_tasks: $1
JEU
  (cd ansible && ANSIBLE_BECOME=false ansible-playbook -i "$travail/inv.ini" "$travail/jeu.yml" 2>&1)
}

echo "1. Version actuelle de bienvenue.yml"
prepare
jouer "$racine/ansible/roles/base/tasks/bienvenue.yml" > "$travail/r1.txt" && ok "tâches appliquées" || { ko "tâches"; grep -E "fatal|msg" "$travail/r1.txt" | head -5; }
[ "$(etat_cible)" = "root:root 755" ] && ok "lien ~/.config vers /usr/local/sbin : cible inchangée (root:root 755)" || ko "cible modifiée : $(etat_cible)"
dans test ! -e /usr/local/sbin/gnome-initial-setup-done && ok "rien écrit dans la cible du lien" || ko "fichier écrit dans /usr/local/sbin"
[ "$(dans readlink /etc/systemd/user/gnome-initial-setup-first-login.service)" = /dev/null ] && ok "assistant masqué pour toutes les sessions" || ko "assistant non masqué"
dans test -s /etc/skel/.config/gnome-initial-setup-done && ok "nouveaux comptes : fichier « fait » dans /etc/skel" || ko "/etc/skel"

echo "2. Témoin : ancienne version de la tâche (2729d1eb)"
if git -C "$racine" show 2729d1eb:postes/poste/ansible/roles/base/tasks/bienvenue.yml > "$travail/ancien.yml" 2>/dev/null; then
  prepare
  jouer "$travail/ancien.yml" > "$travail/r2.txt" || true
  [ "$(etat_cible)" != "root:root 755" ] && ok "l'ancienne version se fait prendre (cible devenue $(etat_cible)) : l'essai détecte la faille" \
    || ko "témoin : l'ancienne version n'a pas été prise, l'essai ne prouve rien"
else echo "  INFO  commit 2729d1eb introuvable : témoin sauté"; fi

echo "3. Recherche d'une nouvelle version d'Ubuntu"
if [ -n "${CA_PROXY:-}" ]; then docker cp -q "$CA_PROXY" poste-bienvenue:/usr/local/share/ca-certificates/proxy-essai.crt; dans update-ca-certificates >/dev/null 2>&1; fi
nv="$racine/ansible/roles/base/tasks/nouvelle-version.yml"; f=/usr/lib/ubuntu-release-upgrader/check-new-release-gtk
jouer "$nv" > "$travail/n0.txt" && dans test ! -e "$f" && ok "poste sans ces paquets : rien à faire, aucune erreur" || ko "poste sans ces paquets"
dans bash -c 'apt-get update -qq; DEBIAN_FRONTEND=noninteractive apt-get install -y -qq --no-install-recommends ubuntu-release-upgrader-gtk update-notifier unattended-upgrades
  # La plus ancienne version encore publiée : elle sera vraiment mise à jour plus bas.
  v="$(apt-cache madison ubuntu-release-upgrader-gtk | tail -1 | cut -d"|" -f2 | tr -d " ")"
  apt-get install -y -qq --allow-downgrades --no-install-recommends ubuntu-release-upgrader-gtk="$v" ubuntu-release-upgrader-core="$v" python3-distupgrade="$v"' >/dev/null 2>&1 || ko "paquets d'Ubuntu"
version_rug() { dans dpkg-query -W -f='${Version}' ubuntu-release-upgrader-gtk; }
securite() { dans bash -c 'cat /etc/apt/apt.conf.d/* | sha256sum; systemctl is-enabled unattended-upgrades apt-daily-upgrade.timer; sha256sum /usr/bin/update-notifier /etc/xdg/autostart/update-notifier.desktop'; }
avant="$(securite)"
prompt() { dans python3 -c 'import sys
from UpdateManager.Core.MetaRelease import MetaReleaseCore
print(MetaReleaseCore(False, False).prompt)' 2>/dev/null; }
dans grep -q python3 "$f" && prompt | grep -Eqx "lts|normal" && ok "témoin : Ubuntu cherche une nouvelle version (Prompt=$(prompt))" || ko "témoin ($(prompt))"
jouer "$nv" > "$travail/n1.txt" && ok "tâches appliquées" || { ko "tâches"; grep -E "fatal|msg" "$travail/n1.txt" | head -5; }
[ "$(prompt)" = never ] && ok "réglage lu par Ubuntu : never" || ko "réglage ($(prompt))"
inerte() { ! dans grep -q python3 "$f" && dans timeout 5 "$f" && dans test -e "$f.ubuntu"; }
inerte && ok "programme de la session écarté : ne fait plus rien, original gardé à côté" || ko "programme de la session"
jouer "$nv" > "$travail/n2.txt"; grep -Eq 'changed=0 .*failed=0' "$travail/n2.txt" && ok "second passage sans changement" || ko "second passage"
ancienne="$(version_rug)"
dans bash -c 'DEBIAN_FRONTEND=noninteractive apt-get install -y -qq --only-upgrade ubuntu-release-upgrader-gtk ubuntu-release-upgrader-core' >/dev/null 2>&1
[ "$(version_rug)" != "$ancienne" ] && inerte && [ "$(prompt)" = never ] && ok "paquet mis à jour ($ancienne vers $(version_rug)) : toujours écarté" || ko "après mise à jour du paquet ($ancienne vers $(version_rug))"
jouer "$nv" > "$travail/n3.txt"; grep -Eq 'changed=0 .*failed=0' "$travail/n3.txt" && ok "passage après la mise à jour du paquet : sans changement" || ko "passage après la mise à jour"
dans bash -c 'DEBIAN_FRONTEND=noninteractive apt-get install -y -qq --reinstall ubuntu-release-upgrader-gtk ubuntu-release-upgrader-core' >/dev/null 2>&1
inerte && [ "$(prompt)" = never ] && ok "paquet réinstallé : toujours écarté" || ko "après réinstallation du paquet"
[ "$(securite)" = "$avant" ] && ok "mises à jour de sécurité inchangées (réglages apt, unattended-upgrades, update-notifier)" || ko "mises à jour de sécurité modifiées"
docker cp -q tests/verifier-poste.sh poste-bienvenue:/root/verifier-poste.sh
dans bash -c 'SANS_SSSD=1 bash /root/verifier-poste.sh' > "$travail/verif.txt" 2>&1 || true
[ "$(grep "nouvelle version d'Ubuntu" "$travail/verif.txt" | grep -c '  OK')" = 1 ] && ok "verifier-poste le contrôle" || { ko "verifier-poste"; grep "nouvelle version" "$travail/verif.txt"; }

echo
if [ "$echecs" -eq 0 ]; then echo "Essai assistant de bienvenue et nouvelles versions : tous les contrôles sont passés."; else echo "Essai assistant de bienvenue et nouvelles versions : $echecs contrôle(s) en échec."; fi
exit "$echecs"
