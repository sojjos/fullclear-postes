#!/usr/bin/env bash
# Essai du nom automatique du PC (tasks/nom-poste.yml) et du nom écrit sur le fond (tasks/fond-ecran-nom.yml), dans le
# conteneur d'essai (systemd) : faux numéros de série, machine-id, nom déjà fixé, nom existant, nom invalide ; fond
# refait seulement quand le nom change ; interrupteur coupé.
# À lancer depuis postes/poste. Variables : IMAGE_UBUNTU, CA_PROXY, CGROUP_HOTE.
set -euo pipefail
racine="$PWD"
echecs=0
ok() { echo "  OK    $1"; }
ko() { echo "  ÉCHEC $1"; echecs=$((echecs + 1)); }
travail="$(mktemp -d)"
trap 'rm -rf "$travail"; [ "${GARDER:-0}" = 1 ] || docker rm -f poste-nom >/dev/null 2>&1 || true' EXIT
dans() { docker exec -i poste-nom "$@"; }

image_poste=fullclear/poste-essai
if [ -n "${IMAGE_UBUNTU:-}" ]; then
  image_poste=fullclear/poste-essai-variante-gnome
  docker build -q -t "$image_poste" --build-arg IMAGE="$IMAGE_UBUNTU" --build-arg PAQUETS="" -f tests/Dockerfile.poste-essai tests >/dev/null
fi
docker rm -f poste-nom >/dev/null 2>&1 || true
docker run -d --name poste-nom --hostname ubuntu --privileged --cgroupns=host -v "${CGROUP_HOTE:-/sys/fs/cgroup}:/sys/fs/cgroup:rw" \
  --tmpfs /run --tmpfs /run/lock "$image_poste" >/dev/null
sleep 4
if [ -n "${CA_PROXY:-}" ]; then
  docker cp "$CA_PROXY" poste-nom:/usr/local/share/ca-certificates/proxy-essai.crt; dans update-ca-certificates >/dev/null 2>&1
fi
dans bash -c 'mkdir -p /usr/share/fullclear/images /root/dmi; printf "0123456789abcdef0123456789abcdef\n" > /etc/machine-id'
docker cp images/. poste-nom:/usr/share/fullclear/images/
printf '[postes]\nposte-nom ansible_connection=community.docker.docker ansible_python_interpreter=/usr/bin/python3\n' > "$travail/inv.ini"
cat > "$travail/nom.yml" <<'JEU'
- hosts: postes
  gather_facts: true
  vars:
    base_nom_poste_dmi: /root/dmi/product_serial
  tasks:
    - ansible.builtin.include_role:
        name: base
        tasks_from: nom-poste.yml
    - ansible.builtin.include_role:
        name: base
        tasks_from: fond-ecran-format.yml
    - ansible.builtin.include_role:
        name: base
        tasks_from: fond-ecran-nom.yml
JEU
jouer() { (cd ansible && ANSIBLE_ROLES_PATH=roles ansible-playbook -i "$travail/inv.ini" "$travail/nom.yml" -e base_racine="$racine" "$@" 2>&1); }
nom() { dans sh -c 'tr -d "[:space:]" < /etc/hostname'; }
serie() { printf '%s\n' "$1" | dans tee /root/dmi/product_serial >/dev/null; }
neuf() {  # remet un PC « neuf » : nom par défaut, pas de nom fixé
  dans bash -c "rm -f /etc/fullclear/nom-poste; echo ${1:-ubuntu} > /etc/hostname; hostname ${1:-ubuntu}"
}

echo "Nom automatique"
serie "PF2ABCDE1234"; neuf
jouer > "$travail/r1.txt" && ok "tâches appliquées" || { ko "tâches"; grep -E "fatal|msg" "$travail/r1.txt" | head -5; }
[ "$(nom)" = fc-bcde1234 ] && ok "numéro de série PF2ABCDE1234 → fc-bcde1234 (8 derniers caractères, minuscules)" || ko "numéro de série ($(nom))"
dans grep -qx fc-bcde1234 /etc/fullclear/nom-poste && ok "nom fixé dans /etc/fullclear/nom-poste" || ko "nom fixé"
dans grep -qE '^127\.0\.1\.1 fc-bcde1234$' /etc/hosts && ok "/etc/hosts : 127.0.1.1 fc-bcde1234" || ko "/etc/hosts ($(dans grep 127.0.1.1 /etc/hosts))"
jouer > "$travail/r2.txt"
grep -Eq 'changed=0 .*failed=0' "$travail/r2.txt" && ok "second passage sans changement (fond pas refait)" || ko "second passage ($(grep -E 'ok=' "$travail/r2.txt" | tail -1))"
for s in "To be filled by O.E.M." "Default string" "000000000000" "0123456789" ""; do
  serie "$s"; neuf
  jouer > "$travail/r3.txt"
  [ "$(nom)" = fc-012345 ] && ok "numéro « $s » inutilisable → machine-id : fc-012345" || ko "numéro « $s » ($(nom))"
done
serie "PF2ABCDE1234"; neuf fc-poste-ab12cd
jouer > /dev/null; [ "$(nom)" = fc-bcde1234 ] && ok "nom provisoire de la clé USB (fc-poste-...) remplacé" || ko "nom provisoire ($(nom))"
neuf compta-01
jouer > /dev/null; [ "$(nom)" = compta-01 ] && dans grep -qx compta-01 /etc/fullclear/nom-poste && ok "PC déjà nommé (compta-01) : nom gardé et fixé" || ko "nom existant ($(nom))"
dans bash -c "echo bricole > /etc/hostname; hostname bricole"
jouer > /dev/null; [ "$(nom)" = compta-01 ] && ok "nom changé à la main : remis au nom fixé" || ko "nom remis ($(nom))"
echo "Bad_Name" | dans tee /etc/fullclear/nom-poste >/dev/null
jouer > "$travail/r4.txt" && ko "nom fixé invalide refusé" || { grep -q "nom fixé invalide" "$travail/r4.txt" && ok "nom fixé invalide : arrêt avec message" || ko "message nom invalide"; }

echo "Nom sur le fond d'écran"
echo fc-bcde1234 | dans tee /etc/fullclear/nom-poste >/dev/null
jouer > "$travail/r5.txt" && ok "fond refait pour fc-bcde1234" || ko "fond"
dans grep -q "^v2 fc-bcde1234 16x9 " /usr/share/fullclear/images/fond-ecran.empreinte && ok "empreinte : nom, format 16x9 (pas d'écran), PNG et police" || ko "empreinte ($(dans cat /usr/share/fullclear/images/fond-ecran.empreinte))"
dans grep -q " Montserrat-Regular\.[ot]tf " /usr/share/fullclear/images/fond-ecran.empreinte && ok "police Montserrat Regular" || ko "police ($(dans cat /usr/share/fullclear/images/fond-ecran.empreinte))"
dans identify -format '%wx%h' /usr/share/fullclear/images/fond-ecran.png | grep -qx 3840x2160 && ok "fond 3840x2160" || ko "taille du fond"
docker cp poste-nom:/usr/share/fullclear/images/fond-ecran.png "$travail/fond-nom.png"
python3 -I - "$travail/fond-nom.png" "$racine/images/fond-ecran-16x9.png" <<'PY' && ok "texte en bas à droite, gris clair #C3C9D6, dans la partie visible sur un écran 3:2 ; reste du fond identique au PNG officiel" || ko "contenu du fond"
import sys
from PIL import Image, ImageChops
a = Image.open(sys.argv[1]).convert("RGB"); b = Image.open(sys.argv[2]).convert("RGB")
box = ImageChops.difference(a, b).getbbox()
assert box, "aucune différence"
x0, y0, x1, y1 = box
W, H = a.size
assert x0 > W * 0.75 and y0 > H * 0.9, box          # seulement en bas à droite
px = a.load()
gris = max((px[x, y] for x in range(x0, x1) for y in range(y0, y1)), key=sum)
assert abs(gris[0] - 0xC3) < 12 and abs(gris[2] - 0xD6) < 12, gris
assert x1 < (W + H * 1.5) / 2, "coupé sur un écran 3:2"
print("        zone modifiée", box, "couleur la plus claire", gris)
PY
cp "$travail/fond-nom.png" /tmp/claude-0/s/578326855418/scratchpad/fond-avec-nom.png 2>/dev/null || true
echo fc-autre01 | dans tee /etc/fullclear/nom-poste >/dev/null
jouer > "$travail/r6.txt"
grep -Eq 'changed=[1-9]' "$travail/r6.txt" && [ "$(nom)" = fc-autre01 ] && dans grep -q "^v2 fc-autre01 " /usr/share/fullclear/images/fond-ecran.empreinte \
  && ok "nom changé par l'administrateur : nom du PC et fond refaits" || ko "fond après changement de nom"
# Nom d'inventaire piégé (nom automatique coupé) : ImageMagick lit « @fichier » et « % » ; le nom est filtré avant.
python3 -I - "$travail/nom.yml" "$travail/fond.yml" <<'PY'
import sys
l = open(sys.argv[1]).read().split("    - ansible.builtin.include_role:")
open(sys.argv[2], "w").write("    - ansible.builtin.include_role:".join(x for x in l if "nom-poste.yml" not in x))
PY
(cd ansible && ANSIBLE_ROLES_PATH=roles ansible-playbook -i "$travail/inv.ini" "$travail/fond.yml" -e base_racine="$racine" \
  -e base_nom_poste='Fc@/etc/passwd%w' 2>&1) > "$travail/r6b.txt"
dans grep -q "^v2 fcetcpasswdw " /usr/share/fullclear/images/fond-ecran.empreinte && ! grep -q "root:x:0" "$travail/r6b.txt" \
  && ok "nom piégé « Fc@/etc/passwd%w » filtré avant ImageMagick (écrit : fcetcpasswdw)" || ko "filtre du nom ($(dans cat /usr/share/fullclear/images/fond-ecran.empreinte))"
jouer -e base_fond_nom_poste=false > "$travail/r7.txt"
dans cmp -s /usr/share/fullclear/images/fond-ecran.png /usr/share/fullclear/images/fond-ecran-16x9.png && dans test ! -e /usr/share/fullclear/images/fond-ecran.empreinte \
  && ok "interrupteur coupé : fond officiel sans nom" || ko "interrupteur coupé"

echo "Droits"
dans bash -c 'id testeur >/dev/null 2>&1 || useradd -m testeur'
if dans command -v pkaction >/dev/null 2>&1; then
  dans pkaction --action-id org.freedesktop.hostname1.set-static-hostname --verbose 2>/dev/null | grep -E "implicit (any|inactive|active):" | sed 's/^ */        /'
  dans pkaction --action-id org.freedesktop.hostname1.set-static-hostname --verbose 2>/dev/null | grep -E "implicit active:" | grep -q "auth_admin" \
    && ok "changer le nom du PC demande un administrateur (polkit, hostnamed)" || ko "polkit hostname"
else echo "  INFO  pkaction absent du conteneur : droit polkit contrôlé par verifier-poste sur un vrai poste"; fi

echo
if [ "$echecs" -eq 0 ]; then echo "Essai nom du PC : tous les contrôles sont passés."; else echo "Essai nom du PC : $echecs contrôle(s) en échec."; fi
exit "$echecs"
