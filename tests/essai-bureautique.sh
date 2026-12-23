#!/usr/bin/env bash
# Essai de la bureautique en français (tasks/bureautique.yml) : vraie installation dans le conteneur d'essai.
# À lancer depuis postes/poste. Variables : IMAGE_UBUNTU, CA_PROXY, CGROUP_HOTE.
set -euo pipefail
echecs=0
ok() { echo "  OK    $1"; }
ko() { echo "  ÉCHEC $1"; echecs=$((echecs + 1)); }
travail="$(mktemp -d)"; racine="$PWD"
trap 'rm -rf "$travail"; docker rm -f poste-bureau >/dev/null 2>&1 || true' EXIT
dans() { docker exec -i poste-bureau "$@"; }
image_poste=fullclear/poste-essai
if [ -n "${IMAGE_UBUNTU:-}" ]; then
  image_poste=fullclear/poste-essai-variante-gnome
  docker build -q -t "$image_poste" --build-arg IMAGE="$IMAGE_UBUNTU" --build-arg PAQUETS="" -f tests/Dockerfile.poste-essai tests >/dev/null
fi
docker rm -f poste-bureau >/dev/null 2>&1 || true
docker run -d --name poste-bureau --privileged --cgroupns=host -v "${CGROUP_HOTE:-/sys/fs/cgroup}:/sys/fs/cgroup:rw" \
  --tmpfs /run --tmpfs /run/lock "$image_poste" >/dev/null
sleep 3
if [ -n "${CA_PROXY:-}" ]; then
  docker cp "$CA_PROXY" poste-bureau:/usr/local/share/ca-certificates/proxy-essai.crt; dans update-ca-certificates >/dev/null 2>&1
fi
printf '[postes]\nposte-bureau ansible_connection=community.docker.docker ansible_python_interpreter=/usr/bin/python3\n' > "$travail/inv.ini"
printf -- '- hosts: postes\n  gather_facts: false\n  tasks:\n    - ansible.builtin.include_role:\n        name: base\n        tasks_from: bureautique.yml\n' > "$travail/jeu.yml"
jouer() { (cd ansible && ANSIBLE_ROLES_PATH=roles ansible-playbook -i "$travail/inv.ini" "$travail/jeu.yml" -e base_racine="$racine" 2>&1); }
jouer > "$travail/r1.txt" && ok "installation" || { ko "installation"; grep -E "fatal|msg" "$travail/r1.txt" | head -5; }
for p in libreoffice-writer libreoffice-calc libreoffice-impress libreoffice-l10n-fr libreoffice-help-fr hunspell-fr fonts-crosextra-carlito fonts-crosextra-caladea language-pack-fr; do
  dans dpkg-query -W -f='${Status}' "$p" 2>/dev/null | grep -q "install ok installed" || ko "$p absent"
done
ok "paquets LibreOffice, français, dictionnaires, polices et langue installés"
v="$(dans timeout 120 soffice --headless --version 2>/dev/null | head -1)"; [ -n "$v" ] && ok "LibreOffice se lance : $v" || ko "LibreOffice ne se lance pas"
dans test -f /usr/share/applications/libreoffice-writer.desktop && ok "raccourci libreoffice-writer.desktop (favori GNOME) présent" || ko "raccourci Writer"
dans fc-match Calibri | grep -qi carlito && ok "Calibri remplacée par Carlito (documents Microsoft)" || ko "police Carlito ($(dans fc-match Calibri))"
docker cp -q tests/verifier-poste.sh poste-bureau:/root/verifier-poste.sh
dans bash -c 'mkdir -p /etc/fullclear; printf "base_logiciels_bureautique: true\nbase_libreoffice_formats_office: true\n" > /etc/fullclear/poste.yml; SANS_SSSD=1 bash /root/verifier-poste.sh' > "$travail/verif.txt" 2>&1 || true
sed -n '/^Bureautique$/,/^[A-Z]/p' "$travail/verif.txt" > "$travail/v.txt"
if [ "$(grep -c '  OK' "$travail/v.txt")" -ge 9 ] && ! grep -q "ÉCHEC" "$travail/v.txt"; then ok "verifier-poste, section Bureautique : $(grep -c '  OK' "$travail/v.txt") contrôles"; else ko "verifier-poste, section Bureautique"; cat "$travail/v.txt"; fi
jouer > "$travail/r2.txt"; grep -Eq 'changed=0 .*failed=0' "$travail/r2.txt" && ok "second passage sans changement" || ko "second passage"
echo
if [ "$echecs" -eq 0 ]; then echo "Essai bureautique : tous les contrôles sont passés."; else echo "Essai bureautique : $echecs contrôle(s) en échec."; fi
exit "$echecs"
