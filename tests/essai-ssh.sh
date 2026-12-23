#!/usr/bin/env bash
# Essai du réglage SSH du rôle (ssh.yml), dans un conteneur Ubuntu 26.04 avec le vrai serveur OpenSSH :
#  1. poste préparé sans l'ISO (comme le ThinkPad) : groupe sudo seulement, connexion par mot de passe toujours possible ;
#  2. poste installé par une ancienne clé (50-fullclear-cle-seulement.conf, 90-fullclear.conf), avec un
#     50-cloud-init.conf qui autorise le mot de passe : fichier 00-fullclear.conf, anciens noms retirés, mot de passe refusé ;
#  3. poste installé par la clé actuelle (preparer-cible.sh) : même résultat ; dans tous les cas, second passage sans changement ;
#  4. connexions réelles : mot de passe, clé, compte hors du groupe sudo ; section SSH de verifier-poste.
# À lancer depuis postes/poste. Variables : IMAGE_UBUNTU, CGROUP_HOTE.
set -euo pipefail
echecs=0
ok() { echo "  OK    $1"; }
ko() { echo "  ÉCHEC $1"; echecs=$((echecs + 1)); }
travail="$(mktemp -d)"
trap 'rm -rf "$travail"; docker rm -f poste-ssh >/dev/null 2>&1 || true' EXIT
dans() { docker exec -i poste-ssh "$@"; }
base="${IMAGE_UBUNTU:-public.ecr.aws/ubuntu/ubuntu:26.04}"
docker build -q -t fullclear/poste-essai-ssh --build-arg IMAGE="$base" --build-arg PAQUETS="openssh-server sshpass" -f tests/Dockerfile.poste-essai tests >/dev/null
docker rm -f poste-ssh >/dev/null 2>&1 || true
docker run -d --name poste-ssh --network none --privileged --cgroupns=host \
  -v "${CGROUP_HOTE:-/sys/fs/cgroup}:/sys/fs/cgroup:rw" --tmpfs /run --tmpfs /run/lock fullclear/poste-essai-ssh >/dev/null
sleep 4
D=/etc/ssh/sshd_config.d
dans bash -c 'useradd -m -s /bin/bash -G sudo install; useradd -m -s /bin/bash marie; echo "install:Essai-Ssh-1" | chpasswd; echo "marie:Essai-Ssh-2" | chpasswd
  ssh-keygen -q -t ed25519 -N "" -f /root/cle
  for u in install marie; do install -d -m 700 -o $u -g $u /home/$u/.ssh; install -m 600 -o $u -g $u /root/cle.pub /home/$u/.ssh/authorized_keys; done
  systemctl enable --now ssh.service >/dev/null 2>&1'
printf -- '- hosts: poste-ssh\n  gather_facts: true\n  tasks:\n    - ansible.builtin.include_role:\n        name: base\n        tasks_from: ssh.yml\n' > "$travail/ssh.yml"
role() {
  ANSIBLE_ROLES_PATH="$PWD/ansible/roles" ansible-playbook -i 'poste-ssh,' -c community.docker.docker "$travail/ssh.yml" > "$travail/role.txt" 2>&1 \
    || { ko "rôle ($1)"; tail -8 "$travail/role.txt"; }
}
effectif() { dans sh -c 'mkdir -p /run/sshd; sshd -T' | grep -E "^(passwordauthentication|kbdinteractiveauthentication|allowgroups) " | sort | tr '\n' ' '; }
par_mdp() { dans sshpass -p "$2" ssh -o StrictHostKeyChecking=no -o PubkeyAuthentication=no "$1@127.0.0.1" true >/dev/null 2>&1; }
par_cle() { dans ssh -i /root/cle -o BatchMode=yes -o StrictHostKeyChecking=no "$1@127.0.0.1" true >/dev/null 2>&1; }
verif() { { sed -n '1,/^test_()/p' tests/verifier-poste.sh; sed -n '/^if \[ -x \/usr\/sbin\/sshd \]; then$/,/^fi$/p' tests/verifier-poste.sh; } | docker exec -i poste-ssh bash; }
controle() {  # nom, mot de passe attendu (yes|no)
  role "$1"; role "$1, second passage"
  grep -Eq 'changed=0 .*failed=0' "$travail/role.txt" && ok "$1 : second passage sans changement" || ko "$1 : second passage"
  local e; e="$(effectif)"
  [ "$e" = "allowgroups sudo kbdinteractiveauthentication no passwordauthentication $2 " ] && ok "$1 : $e" || ko "$1 : $e"
  [ "$(dans ls $D | grep fullclear)" = 00-fullclear.conf ] && ok "$1 : un seul fichier, 00-fullclear.conf" || ko "$1 : fichiers $(dans ls $D | tr '\n' ' ')"
  par_cle install && ok "$1 : administrateur accepté avec sa clé" || ko "$1 : clé refusée"
  ! par_cle marie && ! par_mdp marie Essai-Ssh-2 && ok "$1 : employé refusé" || ko "$1 : employé accepté"
  if [ "$2" = yes ]; then par_mdp install Essai-Ssh-1 && ok "$1 : mot de passe toujours accepté" || ko "$1 : mot de passe coupé"
  else ! par_mdp install Essai-Ssh-1 && ok "$1 : mot de passe refusé" || ko "$1 : mot de passe accepté"; fi
  verif > "$travail/verif.txt" 2>&1 || true
  ! grep -q "ÉCHEC" "$travail/verif.txt" && [ "$(grep -c "  OK" "$travail/verif.txt")" -ge 2 ] && ok "$1 : verifier-poste ($(grep -c "  OK" "$travail/verif.txt") contrôles SSH)" || { ko "$1 : verifier-poste"; cat "$travail/verif.txt"; }
}

echo "1. Poste préparé sans l'ISO"
dans sh -c "printf 'PasswordAuthentication yes\n' > $D/50-cloud-init.conf; printf 'AllowGroups sudo\n' > $D/90-fullclear.conf; systemctl reload ssh"
controle "sans l'ISO" yes
grep -q "INFO  SSH accepte le mot de passe" "$travail/verif.txt" && ok "sans l'ISO : verifier-poste le signale" || ko "sans l'ISO : pas de signalement"

echo "2. Poste installé par une ancienne clé, cloud-init autorise le mot de passe"
dans sh -c "rm -f $D/*fullclear*; printf 'PasswordAuthentication no\nKbdInteractiveAuthentication no\nAllowGroups sudo\n' > $D/50-fullclear-cle-seulement.conf; printf 'AllowGroups sudo\n' > $D/90-fullclear.conf
  mkdir -p /etc/fullclear; touch /etc/fullclear/hors-ligne; systemctl reload ssh"
par_mdp install Essai-Ssh-1 && ok "avant : le défaut existe (mot de passe accepté malgré l'ancien fichier)" || ko "avant : défaut non reproduit"
controle "ancienne clé" no

echo "3. Poste installé par la clé actuelle"
dans sh -c "rm -f $D/*fullclear*"
sed -n '/^printf .*SSH par clé seulement/,/00-fullclear.conf"$/p' hors-ligne/preparer-cible.sh | dans env CIBLE= sh
[ "$(effectif)" = "allowgroups sudo kbdinteractiveauthentication no passwordauthentication no " ] && ok "avant le rôle : mot de passe déjà refusé" || ko "avant le rôle : $(effectif)"
controle "clé actuelle" no

echo "4. verifier-poste voit le défaut"
dans sh -c "mv $D/00-fullclear.conf $D/90-fullclear.conf"
verif > "$travail/verif.txt" 2>&1 || true
[ "$(grep -c "ÉCHEC" "$travail/verif.txt")" = 2 ] && ok "mot de passe redevenu possible et ancien nom : signalés en échec" || { ko "défaut non vu"; cat "$travail/verif.txt"; }

echo
if [ "$echecs" -eq 0 ]; then echo "Essai SSH : tous les contrôles sont passés."; else echo "Essai SSH : $echecs contrôle(s) en échec."; fi
exit "$echecs"
