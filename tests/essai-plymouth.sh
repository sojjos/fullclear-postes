#!/usr/bin/env bash
# Essai de l'écran de démarrage Full Clear (tasks/plymouth.yml) sur un VRAI noyau Ubuntu 26.04 en conteneur :
# noyau, dracut, Clevis et la configuration dracut du rôle (pilotes USB-Ethernet), puis les vraies tâches du rôle et le
# handler qui refait l'initramfs. Contrôles par lsinitrd : thème Full Clear, logo, Plymouth, déverrouillage Clevis et
# Tang, pilotes. Puis interrupteur coupé : retour au thème d'Ubuntu.
# À lancer depuis postes/poste (environ 1 Go de paquets). Variables : CA_PROXY.
set -euo pipefail
racine="$PWD"
echecs=0
ok() { echo "  OK    $1"; }
ko() { echo "  ÉCHEC $1"; echecs=$((echecs + 1)); }
travail="$(mktemp -d)"
trap 'rm -rf "$travail"; [ "${GARDER:-0}" = 1 ] || docker rm -f poste-plymouth >/dev/null 2>&1 || true' EXIT
dans() { docker exec -i poste-plymouth "$@"; }

echo "Conteneur Ubuntu 26.04 avec noyau, dracut, Clevis et Plymouth"
docker rm -f poste-plymouth >/dev/null 2>&1 || true
docker run -d --name poste-plymouth mirror.gcr.io/library/ubuntu:26.04 sleep infinity >/dev/null
if [ -n "${CA_PROXY:-}" ]; then dans mkdir -p /usr/local/share/ca-certificates; docker cp "$CA_PROXY" poste-plymouth:/usr/local/share/ca-certificates/proxy-essai.crt; fi
dans bash -c 'export DEBIAN_FRONTEND=noninteractive; apt-get update -qq >/dev/null
  apt-get install -y -qq --no-install-recommends linux-image-generic dracut clevis-dracut clevis-luks systemd-resolved \
    systemd-cryptsetup ca-certificates cryptsetup curl netbase python3 plymouth plymouth-theme-spinner >/tmp/apt.log 2>&1 \
    || { tail -5 /tmp/apt.log; exit 1; }
  update-ca-certificates >/dev/null 2>&1 || true' && ok "paquets installés" || ko "paquets"
kver="$(dans sh -c 'ls /lib/modules | sort -V | tail -1')"
echo "        noyau $kver, thème avant : $(dans readlink -f /usr/share/plymouth/themes/default.plymouth)"
# Configuration dracut du rôle (chiffrement.yml), et Clevis toujours ajouté (pas de disque chiffré dans le conteneur).
awk '/dest: \/etc\/dracut.conf.d\/90-fullclear-clevis.conf/{f=1} f&&/content: \|/{c=1;next} c&&/^    [a-z]/{exit} c{sub(/^      /,""); print}' \
  ansible/roles/base/tasks/chiffrement.yml > "$travail/90-fullclear-clevis.conf"
docker cp "$travail/90-fullclear-clevis.conf" poste-plymouth:/etc/dracut.conf.d/90-fullclear-clevis.conf
printf 'add_dracutmodules+=" clevis crypt "\n' | dans tee /etc/dracut.conf.d/99-essai-clevis.conf >/dev/null

printf '[postes]\nposte-plymouth ansible_connection=community.docker.docker ansible_python_interpreter=/usr/bin/python3\n' > "$travail/inv.ini"
cat > "$travail/jeu.yml" <<'JEU'
- hosts: postes
  gather_facts: false
  vars:
    base_racine: "{{ playbook_dir_racine }}"
  tasks:
    - ansible.builtin.include_role:
        name: base
        tasks_from: plymouth.yml
JEU
jouer() { (cd ansible && ANSIBLE_BECOME=false ANSIBLE_ROLES_PATH=roles ansible-playbook -i "$travail/inv.ini" "$travail/jeu.yml" -e playbook_dir_racine="$racine" "$@" 2>&1); }

echo "Interrupteur à true : thème Full Clear"
jouer -e base_plymouth_fullclear=true > "$travail/r1.txt" && ok "tâches appliquées" || { ko "tâches"; grep -E "fatal|msg" "$travail/r1.txt" | head -5; }
grep -q "RUNNING HANDLER \[base : Reconstruire l'initramfs pour l'écran de démarrage\]" "$travail/r1.txt" && ok "initramfs refait par le handler" || ko "handler"
[ "$(dans readlink -f /usr/share/plymouth/themes/default.plymouth)" = /usr/share/plymouth/themes/fullclear/fullclear.plymouth ] \
  && ok "thème par défaut = fullclear" || ko "thème par défaut ($(dans readlink -f /usr/share/plymouth/themes/default.plymouth))"
dans lsinitrd "/boot/initrd.img-$kver" > "$travail/initrd.txt" 2>/dev/null || true
for f in usr/share/plymouth/themes/fullclear/fullclear.plymouth usr/share/plymouth/themes/fullclear/watermark.png \
         usr/share/plymouth/themes/fullclear/entry.png usr/share/plymouth/themes/fullclear/animation-0001.png \
         usr/lib/x86_64-linux-gnu/plymouth/two-step.so usr/bin/clevis-decrypt-tang etc/ssl/certs/ca-certificates.crt; do
  grep -q "$f" "$travail/initrd.txt" && ok "initramfs : $f" || ko "initramfs : $f absent"
done
manque=""; for m in r8152 ax88179_178a asix cdc_ether cdc_ncm usbnet; do grep -qE "/$m\.ko" "$travail/initrd.txt" || manque="$manque $m"; done
[ -z "$manque" ] && ok "initramfs : les 6 pilotes USB-Ethernet sont toujours là" || ko "initramfs : pilotes absents :$manque"
grep -qE "etc/alternatives/default.plymouth -> .*themes/fullclear/fullclear.plymouth" "$travail/initrd.txt" \
  && ok "initramfs : thème par défaut = fullclear (lien default.plymouth)" || ko "initramfs : thème par défaut ($(grep -o 'default.plymouth -> .*' "$travail/initrd.txt"))"
jouer -e base_plymouth_fullclear=true > "$travail/r2.txt"
grep -Eq 'changed=0 .*failed=0' "$travail/r2.txt" && ok "second passage sans changement (initramfs pas refait)" || ko "second passage ($(grep -E 'ok=' "$travail/r2.txt" | tail -1))"

# Une bibliothèque de l'écran de démarrage change (mise à jour simulée) : l'initramfs doit être refait au passage suivant.
dans bash -c 'echo 0000 > /var/lib/fullclear/initramfs-versions.sha256'
grep -h "dpkg-query" ansible/roles/base/tasks/plymouth.yml ansible/roles/base/handlers/main.yml | grep -q -e linux-image -e dracut \
  && ko "le noyau ou dracut compte encore dans l'empreinte" || ok "empreinte sans noyau ni dracut (leurs paquets refont l'initramfs)"
# dpkg en cours (un noyau en train d'être déballé) : la reconstruction attend, l'empreinte n'est pas écrite.
# Faux dpkg : python3 copié sous ce nom (sleep, multi-outils sous 26.04, s'arrête si on le renomme).
dans bash -c 'cp "$(readlink -f /usr/bin/python3)" /root/dpkg; nohup /root/dpkg -c "import time; time.sleep(600)" >/dev/null 2>&1 &'
sleep 1
jouer -e base_plymouth_fullclear=true > "$travail/r2a.txt"
dans bash -c 'for p in /proc/[0-9]*; do [ "$(cat $p/comm 2>/dev/null)" = dpkg ] && kill "${p#/proc/}"; done; sleep 1' || true
grep -q "RUNNING HANDLER \[base : Reconstruire l'initramfs pour l'écran de démarrage\]" "$travail/r2a.txt" && [ "$(dans cat /var/lib/fullclear/initramfs-versions.sha256)" = 0000 ] \
  && ok "dpkg en cours : initramfs pas refait, empreinte pas écrite (refait au passage suivant)" \
  || { ko "dpkg en cours ($(dans cat /var/lib/fullclear/initramfs-versions.sha256))"; grep -E "RUNNING HANDLER|changed:|ok=" "$travail/r2a.txt" | tail -6; }
jouer -e base_plymouth_fullclear=true > "$travail/r2b.txt"
grep -q "RUNNING HANDLER \[base : Reconstruire l'initramfs pour l'écran de démarrage\]" "$travail/r2b.txt" \
  && [ "$(dans cat /var/lib/fullclear/initramfs-versions.sha256)" != 0000 ] \
  && ok "versions changées (plymouth, libdrm, libc) : initramfs refait, empreinte écrite" || ko "initramfs non refait après un changement de versions"
jouer -e base_plymouth_fullclear=true > "$travail/r2c.txt"
grep -Eq 'changed=0 .*failed=0' "$travail/r2c.txt" && ok "puis passage suivant sans changement" || ko "passage après reconstruction ($(grep -E 'ok=' "$travail/r2c.txt" | tail -1))"

echo "Repli si plymouthd plante"
dans test -x /usr/local/sbin/fullclear-repli-ecran-demarrage && dans test -s /etc/systemd/system/fullclear-repli-ecran-demarrage.service && ok "repli installé (script et service ; activé par le rôle sous systemd)" || ko "repli installé"
dans bash -c 'printf "[    3.2] plymouthd[311]: segfault at 0 ip 0 sp 0 error 4 in libply-splash-core.so\n" > /root/journal-plante; printf "démarrage normal\n" > /root/journal-normal'
dans env FC_JOURNAL_ESSAI=/root/journal-normal FC_REPLI_GRUB=/root/repli.cfg /usr/local/sbin/fullclear-repli-ecran-demarrage >/dev/null
dans test ! -e /root/repli.cfg && ok "démarrage normal : rien ne change" || ko "repli sans plantage"
dans env FC_JOURNAL_ESSAI=/root/journal-plante FC_REPLI_GRUB=/root/repli.cfg /usr/local/sbin/fullclear-repli-ecran-demarrage >/dev/null
dans bash -c '. /root/repli.cfg; GRUB_CMDLINE_LINUX_DEFAULT="quiet splash"; . /root/repli.cfg; [ "$GRUB_CMDLINE_LINUX_DEFAULT" = "quiet splash plymouth.enable=0" ]' \
  && ok "plymouthd planté : démarrage suivant avec plymouth.enable=0 (GRUB)" || ko "repli après plantage"

echo "verifier-poste.sh : section écran de démarrage"
docker cp tests/verifier-poste.sh poste-plymouth:/root/verifier-poste.sh
dans bash /root/verifier-poste.sh > "$travail/verif.txt" 2>&1 || true
sed -n '/^Écran de démarrage/,/^[A-Z]/p' "$travail/verif.txt" | sed '$d' | sed 's/^/    /'
sed -n '/^Écran de démarrage/,/^[A-Z]/p' "$travail/verif.txt" | grep -q "ÉCHEC" && ko "verifier-poste : écran de démarrage" || ok "verifier-poste : écran de démarrage"

echo "Interrupteur à false : retour au thème d'Ubuntu"
jouer -e base_plymouth_fullclear=false > "$travail/r3.txt" && ok "tâches appliquées" || ko "tâches (false)"
[ "$(dans readlink -f /usr/share/plymouth/themes/default.plymouth)" != /usr/share/plymouth/themes/fullclear/fullclear.plymouth ] \
  && ok "thème d'Ubuntu rendu ($(dans readlink -f /usr/share/plymouth/themes/default.plymouth))" || ko "thème d'Ubuntu"
dans lsinitrd "/boot/initrd.img-$kver" > "$travail/initrd-2.txt" 2>/dev/null || true
grep -q "usr/bin/clevis-decrypt-tang" "$travail/initrd-2.txt" && grep -qE "default.plymouth -> .*bgrt" "$travail/initrd-2.txt" \
  && ok "initramfs refait : thème d'Ubuntu, Clevis toujours présent" || ko "initramfs après retour"

echo
if [ "$echecs" -eq 0 ]; then echo "Essai écran de démarrage : tous les contrôles sont passés."; else echo "Essai écran de démarrage : $echecs contrôle(s) en échec."; fi
exit "$echecs"
