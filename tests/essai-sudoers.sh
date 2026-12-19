#!/usr/bin/env bash
# Essai de la neutralisation des règles %admin (tasks/sudoers.yml) avec sudo classique et sudo-rs (sudo par défaut
# d'Ubuntu 26.04 Desktop), et du contrôle de base_ldap_groupes_autorises (tasks/verif-groupes.yml).
# À lancer depuis postes/poste. Variables : IMAGE_UBUNTU, CA_PROXY, CGROUP_HOTE.
set -euo pipefail
echecs=0
ok() { echo "  OK    $1"; }
ko() { echo "  ÉCHEC $1"; echecs=$((echecs + 1)); }
travail="$(mktemp -d)"
trap 'rm -rf "$travail"; docker rm -f poste-sudoers >/dev/null 2>&1 || true' EXIT
dans() { docker exec -i poste-sudoers "$@"; }

echo "Contrôle des groupes autorisés (verif-groupes.yml)"
cat > "$travail/groupes.yml" <<EOF
- hosts: localhost
  gather_facts: false
  tasks:
    - ansible.builtin.include_role:
        name: base
        tasks_from: verif-groupes.yml
EOF
groupes() {  # liste JSON → code de sortie d'ansible-playbook
  (cd ansible && ANSIBLE_ROLES_PATH=roles ansible-playbook -i localhost, -c local "$travail/groupes.yml" \
     -e "{\"base_ldap_groupes_autorises\": $1}" >/dev/null 2>&1)
}
groupes '["employes", "administrateurs"]' && ok "[employes, administrateurs] accepté" || ko "[employes, administrateurs] refusé"
for v in '["employes", "sudo"]' '["admin"]' '["Employes"]' '["employes\n"]' '["a)(cn=*"]' '[]'; do
  groupes "$v" && ko "$v accepté" || ok "$v refusé"
done

echo "Poste Ubuntu avec sudo classique et sudo-rs"
docker run -d --name poste-sudoers --privileged --cgroupns=host -v "${CGROUP_HOTE:-/sys/fs/cgroup}:/sys/fs/cgroup:rw" \
  --tmpfs /run --tmpfs /run/lock "${IMAGE_UBUNTU:-fullclear/poste-essai}" >/dev/null
sleep 3
if [ -n "${CA_PROXY:-}" ]; then
  docker cp "$CA_PROXY" poste-sudoers:/usr/local/share/ca-certificates/proxy-essai.crt
  dans update-ca-certificates >/dev/null 2>&1
fi
dans bash -c 'apt-get update -qq >/dev/null && DEBIAN_FRONTEND=noninteractive apt-get install -y -qq sudo sudo-rs python3 >/dev/null 2>&1'
dans dpkg-query -W sudo sudo-rs | sed 's/^/        /'
# Deux règles %admin (dont une décalée) et un compte membre d'un groupe local « admin », comme si l'annuaire
# en donnait un.
dans bash -c 'printf "\n  %%admin   ALL=(ALL) NOPASSWD: ALL\n" >> /etc/sudoers; groupadd -f admin; useradd -m -G admin piege'
[ "$(dans grep -cE '^[[:space:]]*%admin[[:space:]]' /etc/sudoers)" = 2 ] && ok "deux règles %admin avant le rôle" || ko "préparation"
for s in /usr/bin/sudo.ws /usr/lib/cargo/bin/sudo; do
  dans "$s" -l -U piege 2>&1 | grep -q "may run" && ok "avant : $s donne des droits au groupe admin (faille montrée)" || ko "avant : $s"
done

printf '[postes]\nposte-sudoers ansible_connection=community.docker.docker ansible_python_interpreter=/usr/bin/python3\n' > "$travail/inv.ini"
cat > "$travail/sudoers.yml" <<EOF
- hosts: postes
  gather_facts: false
  tasks:
    - ansible.builtin.include_role:
        name: base
        tasks_from: sudoers.yml
EOF
jouer() { (cd ansible && ANSIBLE_ROLES_PATH=roles ansible-playbook -i "$travail/inv.ini" "$travail/sudoers.yml" 2>&1); }
jouer > "$travail/r1.txt" && ok "tâche appliquée" || { ko "tâche"; tail -5 "$travail/r1.txt"; }
[ "$(dans grep -cE '^[[:space:]]*%admin[[:space:]]' /etc/sudoers)" = 0 ] && ok "plus aucune règle %admin active (les deux traitées)" || ko "règles %admin restantes : $(dans grep -nE '^[[:space:]]*%admin' /etc/sudoers)"
[ "$(dans grep -c '^# .*%admin.*retiré par Full Clear' /etc/sudoers)" = 2 ] && ok "les deux lignes gardées en commentaire" || ko "commentaires"
for v in /usr/sbin/visudo.ws /usr/lib/cargo/bin/visudo; do
  dans "$v" -cf /etc/sudoers >/dev/null 2>&1 && ok "$v -cf : fichier valide" || ko "$v -cf"
done
for s in /usr/bin/sudo.ws /usr/lib/cargo/bin/sudo; do
  dans "$s" -l -U piege 2>&1 | grep -q "not allowed to run sudo" && ok "après : $s -l -U piege répond « not allowed »" || ko "après : $s ($(dans "$s" -l -U piege 2>&1 | head -1))"
done
echo "        sudo actif (/usr/bin/sudo) : $(dans readlink -f /usr/bin/sudo)"
jouer > "$travail/r2.txt"
grep -Eq 'changed=0 .*failed=0' "$travail/r2.txt" && ok "second passage sans changement" || ko "second passage ($(grep -E 'ok=' "$travail/r2.txt" | tail -1))"

echo
if [ "$echecs" -eq 0 ]; then echo "Essai sudoers : tous les contrôles sont passés."; else echo "Essai sudoers : $echecs contrôle(s) en échec."; fi
exit "$echecs"
