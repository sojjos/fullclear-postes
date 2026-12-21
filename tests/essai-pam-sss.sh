#!/usr/bin/env bash
# Essai du profil PAM fullclear-sss (tasks/pam-sss.yml), en conteneur Ubuntu 26.04 avec systemd, SSSD et userdb :
# SSSD CASSÉ (tube /var/lib/sss/pipes/pam qui ne répond pas, comme les sockets en échec du ThinkPad), un utilisateur
# dynamique comme gdm-greeter (userdb, absent de /etc/passwd) et un compte local doivent passer la phase account.
# Témoin : avec le profil « sss » d'Ubuntu, l'utilisateur dynamique est refusé (écran de connexion bloqué).
# À lancer depuis postes/poste. Variables : IMAGE_UBUNTU, CA_PROXY, CGROUP_HOTE.
set -euo pipefail
racine="$PWD"
echecs=0
ok() { echo "  OK    $1"; }
ko() { echo "  ÉCHEC $1"; echecs=$((echecs + 1)); }
travail="$(mktemp -d)"
trap 'rm -rf "$travail"; docker rm -f poste-pam >/dev/null 2>&1 || true' EXIT
dans() { docker exec -i poste-pam "$@"; }
image=fullclear/poste-essai
docker build -q -t "$image" --build-arg IMAGE="${IMAGE_UBUNTU:-public.ecr.aws/ubuntu/ubuntu:26.04}" -f tests/Dockerfile.poste-essai tests >/dev/null
docker rm -f poste-pam >/dev/null 2>&1 || true
docker run -d --name poste-pam --privileged --cgroupns=host -v "${CGROUP_HOTE:-/sys/fs/cgroup}:/sys/fs/cgroup:rw" \
  --tmpfs /run --tmpfs /run/lock "$image" >/dev/null
sleep 4
[ -z "${CA_PROXY:-}" ] || docker cp "$CA_PROXY" poste-pam:/usr/local/share/ca-certificates/proxy-essai.crt
dans bash -c 'update-ca-certificates >/dev/null 2>&1; apt-get update -qq >/dev/null 2>&1
  DEBIAN_FRONTEND=noninteractive apt-get install -y -qq libpam-sss sssd-ldap libnss-sss libnss-systemd pamtester python3 >/dev/null 2>&1
  printf "auth include common-auth\naccount include common-account\n" > /etc/pam.d/essai-ecran
  useradd -m localier
  mkdir -p /etc/userdb
  printf "{\"userName\":\"essai-greeter\",\"uid\":60600,\"gid\":60600,\"disposition\":\"dynamic\",\"homeDirectory\":\"/\",\"shell\":\"/usr/sbin/nologin\"}\n" > /etc/userdb/essai-greeter.user
  ln -sf essai-greeter.user /etc/userdb/60600.user; systemctl restart systemd-userdbd 2>/dev/null || true; sleep 1
  systemctl stop sssd 2>/dev/null || true
  mkdir -p /var/lib/sss/pipes; rm -f /var/lib/sss/pipes/pam
  nohup python3 -c "
import socket, os
s = socket.socket(socket.AF_UNIX); s.bind(\"/var/lib/sss/pipes/pam\"); os.chmod(\"/var/lib/sss/pipes/pam\", 0o666); s.listen(5)
while True:
    c, _ = s.accept(); c.close()
" >/dev/null 2>&1 &
  sleep 1'
dans getent passwd essai-greeter >/dev/null && ! dans grep -q "^essai-greeter:" /etc/passwd && ok "utilisateur dynamique essai-greeter (userdb, absent de /etc/passwd), SSSD cassé" || ko "préparation"
compte() { dans pamtester essai-ecran "$1" acct_mgmt >/dev/null 2>&1; }

echo "1. Témoin : profil « sss » d'Ubuntu"
compte essai-greeter && ko "témoin : l'utilisateur dynamique passe déjà (l'essai ne prouverait rien)" || ok "témoin : utilisateur dynamique refusé quand SSSD est cassé (écran de connexion bloqué)"

echo "2. Profil fullclear-sss du rôle"
printf '[postes]\nposte-pam ansible_connection=community.docker.docker ansible_python_interpreter=/usr/bin/python3\n' > "$travail/inv.ini"
cat > "$travail/jeu.yml" <<JEU
- hosts: postes
  gather_facts: false
  vars:
    base_racine: "$racine"
  tasks:
    - ansible.builtin.include_tasks: $racine/ansible/roles/base/tasks/pam-sss.yml
JEU
(cd ansible && ANSIBLE_BECOME=false ansible-playbook -i "$travail/inv.ini" "$travail/jeu.yml") > "$travail/r1.txt" 2>&1 && ok "tâches appliquées" || { ko "tâches"; grep -E "fatal|msg" "$travail/r1.txt" | head -5; }
(cd ansible && ANSIBLE_BECOME=false ansible-playbook -i "$travail/inv.ini" "$travail/jeu.yml") > "$travail/r2.txt" 2>&1
grep -Eq 'changed=0 .*failed=0' "$travail/r2.txt" && ok "second passage sans changement" || ko "second passage ($(grep -E 'ok=' "$travail/r2.txt" | tail -1))"
dans grep -E "^account.*pam_sss" /etc/pam.d/common-account | sed 's/^/        /'
compte essai-greeter && ok "utilisateur dynamique (comme gdm-greeter) accepté malgré SSSD cassé" || ko "utilisateur dynamique encore refusé"
compte localier && ok "compte local accepté malgré SSSD cassé" || ko "compte local refusé"
dans grep -qE "^auth.*pam_sss\.so use_first_pass" /etc/pam.d/common-auth && ok "authentification par l'annuaire toujours en place" || ko "pam_sss auth absent"
dans bash -c 'DEBIAN_FRONTEND=noninteractive pam-auth-update --package >/dev/null 2>&1; grep -E "^account.*pam_sss" /etc/pam.d/common-account' | grep -q "system_err=ignore" \
  && ok "choix gardé après une mise à jour (pam-auth-update --package)" || ko "choix perdu après pam-auth-update --package"
[ "$(dans grep -c pam_sss /etc/pam.d/common-account)" = 1 ] && ok "une seule ligne pam_sss (profil sss désactivé)" || ko "pam_sss en double"

echo "Ligne pam_sss en double (ligne d'Ubuntu ajoutée à côté)"
dans sed -i '/^account.*pam_sss\.so/a account	[default=bad success=ok user_unknown=ignore]	pam_sss.so' /etc/pam.d/common-account
[ "$(dans grep -cE '^account.*pam_sss\.so' /etc/pam.d/common-account)" = 2 ] && ok "doublon posé" || ko "doublon non posé"
compte essai-greeter && ko "témoin : le doublon devrait bloquer l'utilisateur dynamique" || ok "témoin : avec le doublon, l'utilisateur dynamique est refusé"
docker cp tests/verifier-poste.sh poste-pam:/root/verifier-poste.sh
dans env SANS_SSSD=1 bash /root/verifier-poste.sh > "$travail/verif.txt" 2>/dev/null || true
grep -q "ÉCHEC PAM gardé : UNE seule ligne" "$travail/verif.txt" && ok "verifier-poste signale le doublon" || ko "verifier-poste ne voit pas le doublon"
(cd ansible && ANSIBLE_BECOME=false ansible-playbook -i "$travail/inv.ini" "$travail/jeu.yml") > "$travail/r3.txt" 2>&1 && ok "rôle relancé" || { ko "rôle relancé"; grep -E "fatal|msg" "$travail/r3.txt" | head -5; }
[ "$(dans grep -cE '^account.*pam_sss\.so' /etc/pam.d/common-account)" = 1 ] && dans grep -E '^account.*pam_sss\.so' /etc/pam.d/common-account | grep -q system_err=ignore \
  && ok "le rôle remet une seule ligne, celle de fullclear-sss" || ko "doublon toujours là"
compte essai-greeter && ok "utilisateur dynamique de nouveau accepté" || ko "utilisateur dynamique refusé après correction"

echo
if [ "$echecs" -eq 0 ]; then echo "Essai PAM SSSD : tous les contrôles sont passés."; else echo "Essai PAM SSSD : $echecs contrôle(s) en échec."; fi
exit "$echecs"
