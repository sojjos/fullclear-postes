#!/usr/bin/env bash
# Essai de tasks/bienvenue.yml (assistant de bienvenue masqué, rappels Ubuntu Pro coupés), en conteneur Ubuntu 26.04 :
# un compte local a remplacé ~/.config par un lien vers un dossier de root (/usr/local/sbin). Après le rôle, la cible
# doit rester root:root et inchangée (aucune écriture de root dans un dossier personnel). Témoin : l'ancienne version
# de la tâche (commit 2729d1eb) se fait prendre.
# À lancer depuis postes/poste. Variables : IMAGE_UBUNTU, CGROUP_HOTE.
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

echo
if [ "$echecs" -eq 0 ]; then echo "Essai assistant de bienvenue : tous les contrôles sont passés."; else echo "Essai assistant de bienvenue : $echecs contrôle(s) en échec."; fi
exit "$echecs"
