#!/usr/bin/env bash
# LibreOffice sur le VRAI système de l'ISO Xubuntu 26.04 (LibreOffice plus ancien que le pool), SANS RÉSEAU :
#  1. tasks/bureautique.yml depuis le pool local : tout LibreOffice à une seule version, rien de cassé ;
#  2. compte neuf, vrai LibreOffice (écran virtuel) : nouveau document enregistré en docx, xlsx, pptx ; un docx modifié
#     s'enregistre sans question ; ni bienvenue, ni nouveautés, ni astuce du jour ; l'employé peut changer le réglage ;
#  3. interrupteur coupé : réglages d'origine.
# À lancer en root depuis postes/poste. Variables :
#   POOL           dossier « paquets » fait par outils/preparer-paquets.sh (obligatoire)
#   IMAGE_XUBUNTU  système de l'ISO en image Docker, faite par essai-xubuntu-iso.sh
#   CAPTURES       dossier où garder les captures d'écran (facultatif)
set -euo pipefail
racine="$PWD"; echecs=0
ok() { echo "  OK    $1"; }
ko() { echo "  ÉCHEC $1"; echecs=$((echecs + 1)); }
IMAGE_XUBUNTU="${IMAGE_XUBUNTU:-fullclear/xubuntu-desktop-iso:26.04.1}"
[ -s "${POOL:?dossier paquets de preparer-paquets.sh}/Packages" ] || { echo "pool absent : $POOL"; exit 2; }
docker image inspect "$IMAGE_XUBUNTU" >/dev/null 2>&1 || { echo "image $IMAGE_XUBUNTU absente (essai-xubuntu-iso.sh)"; exit 2; }
travail="$(mktemp -d)"
trap 'rm -rf "$travail"; [ "${GARDER:-0}" = 1 ] || { docker rm -f poste-lo ecran-lo; docker volume rm ecran-lo; } >/dev/null 2>&1 || true' EXIT
dans() { docker exec -i poste-lo "$@"; }
versions() { dans dpkg-query -W -f='${db:Status-Status} ${source:Package} ${source:Version}\n' | awk '$1 == "installed" && $2 == "libreoffice" { print $3 }' | sort | uniq -c; }

echo "1. Une seule version de LibreOffice, sans réseau"
docker rm -f poste-lo ecran-lo >/dev/null 2>&1 || true
docker run -d --name poste-lo --network none --entrypoint sleep -v ecran-lo:/tmp/.X11-unix -v "$(readlink -f "$POOL"):/pool:ro" "$IMAGE_XUBUNTU" infinity >/dev/null
avant="$(versions)"; echo "        avant : $(echo $avant)"
# apt limité au pool, comme installer-poste.sh --paquets-locaux.
dans bash -c 'mkdir -p /root/apt/listes/partial /root/apt/aucune; echo "deb [trusted=yes] file:/pool ./" > /root/apt/sources.list
  printf "Dir::Etc::SourceList \"/root/apt/sources.list\";\nDir::Etc::SourceParts \"/root/apt/aucune\";\nDir::State::Lists \"/root/apt/listes\";\nAPT::Get::List-Cleanup \"false\";\nAcquire::Languages \"none\";\n" > /root/apt/apt.conf'
printf '[postes]\nposte-lo ansible_connection=community.docker.docker ansible_python_interpreter=/usr/bin/python3\n' > "$travail/inv.ini"
cat > "$travail/jeu.yml" <<'JEU'
- hosts: postes
  gather_facts: false
  environment: { APT_CONFIG: /root/apt/apt.conf }
  tasks:
    - ansible.builtin.include_role: { name: base, tasks_from: bureautique.yml }
JEU
jouer() { (cd ansible && ANSIBLE_BECOME=false ANSIBLE_ROLES_PATH=roles ansible-playbook -i "$travail/inv.ini" "$travail/jeu.yml" -e base_racine="$racine" "$@" 2>&1); }
jouer > "$travail/r1.txt" && ok "bureautique installée depuis le pool" || { ko "tâches"; grep -A3 fatal "$travail/r1.txt" | cut -c1-600; }
apres="$(versions)"; echo "        après : $(echo $apres)"
[ "$(echo "$apres" | wc -l)" = 1 ] && ok "tous les paquets LibreOffice à la même version" || { ko "versions mélangées"; dans dpkg-query -W -f='${source:Package} ${Package} ${Version}\n' | grep '^libreoffice '; }
[ -z "$(dans dpkg --audit)" ] && dans apt-get check -qq >/dev/null 2>&1 && ok "aucun paquet cassé ni à moitié installé" || ko "paquets cassés"
manque="$(dans dpkg-query -W -f='${source:Package} ${Package}\n' | awk '$1 == "libreoffice" { print $2 }' | while read -r p; do grep -qx "Package: $p" "$POOL/Packages" || echo "$p"; done)"
[ -z "$manque" ] && ok "chaque paquet LibreOffice du poste est dans le pool" || ko "absents du pool : $manque"
jouer > "$travail/r2.txt"; grep -Eq 'changed=0 .*failed=0' "$travail/r2.txt" && ok "second passage sans changement" || ko "second passage"

echo "2. Compte neuf, vrai LibreOffice"
# Écran virtuel, gestionnaire de fenêtres et clavier dans un conteneur à part (l'ISO n'a pas Xvfb).
printf 'FROM %s\nRUN apt-get update -qq && apt-get install -y -qq --no-install-recommends xvfb openbox xdotool imagemagick >/dev/null\n' \
  "${IMAGE_UBUNTU:-public.ecr.aws/ubuntu/ubuntu:26.04}" | docker build -q -t fullclear/ecran-essai - >/dev/null
docker run -d --name ecran-lo --network none -v ecran-lo:/tmp/.X11-unix fullclear/ecran-essai \
  bash -c 'rm -f /tmp/.X11-unix/X9; Xvfb :9 -ac -screen 0 1366x768x24 & sleep 2; DISPLAY=:9 openbox' >/dev/null
ecran() { docker exec -e DISPLAY=:9 ecran-lo "$@"; }
sleep 4; ecran xdotool getdisplaygeometry >/dev/null || { ko "écran virtuel"; exit 1; }
dans bash -c 'useradd -m -s /bin/bash employe; mkdir -p /signal; chmod 777 /signal'
cat > "$travail/essai_lo.py" <<'PY'
# Lancé par l'employé : ouvre LibreOffice à l'écran (sans --norestore ni --nologo), lit fenêtres et formats, enregistre.
import os, subprocess, sys, time, uno, zipfile
def pv(n, v): p = uno.createUnoStruct("com.sun.star.beans.PropertyValue"); p.Name, p.Value = n, v; return p
proc = subprocess.Popen(["soffice", "--writer", "--accept=pipe,name=fc;urp;"], stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
res = uno.getComponentContext().ServiceManager.createInstance("com.sun.star.bridge.UnoUrlResolver")
for _ in range(90):
    try: ctx = res.resolve("uno:pipe,name=fc;urp;StarOffice.ComponentContext"); break
    except Exception: time.sleep(1)
else: sys.exit("LibreOffice ne répond pas")
smgr = ctx.ServiceManager; bureau = smgr.createInstanceWithContext("com.sun.star.frame.Desktop", ctx)
time.sleep(12)  # l'astuce du jour et la bienvenue s'ouvrent quelques secondes après la fenêtre
def signal(nom):  # rend la main au script d'essai (capture, clavier), puis attend sa réponse
    open("/signal/" + nom, "w").close()
    for _ in range(60):
        if not os.path.exists("/signal/" + nom): return
        time.sleep(1)
signal("capture-" + sys.argv[1])
gest = smgr.createInstanceWithContext("com.sun.star.frame.ModuleManager", ctx)
conf = smgr.createInstanceWithContext("com.sun.star.configuration.ConfigurationProvider", ctx)
def lire(c): return conf.createInstanceWithArguments("com.sun.star.configuration.ConfigurationAccess", (pv("nodepath", c),))
for usine, service in (("swriter", "text.TextDocument"), ("scalc", "sheet.SpreadsheetDocument"), ("simpress", "presentation.PresentationDocument")):
    print("FORMAT", usine, {p.Name: p.Value for p in gest.getByName("com.sun.star." + service)}["ooSetupFactoryDefaultFilter"])
print("QUESTION", lire("/org.openoffice.Office.Common/Save/Document").getByName("WarnAlienFormat"))
# Un docx existant, modifié, puis Ctrl+S au clavier.
doc = bureau.getCurrentComponent() or bureau.loadComponentFromURL("private:factory/swriter", "_blank", 0, ())
f = "file:///home/employe/devis.docx"
doc.Text.setString("Devis"); doc.storeAsURL(f, (pv("FilterName", "MS Word 2007 XML"),))
doc.Text.setString("Devis modifié"); time.sleep(2)
signal("clavier-" + sys.argv[1])
print("ENREGISTRE", not doc.isModified(), "Devis modifi" in zipfile.ZipFile("/home/employe/devis.docx").read("word/document.xml").decode())
signal("capture-" + sys.argv[1] + "-ctrl-s")
if doc.isModified(): doc.setModified(False); signal("echap-" + sys.argv[1])
if len(sys.argv) > 2 and sys.argv[2] == "changer":
    m = conf.createInstanceWithArguments("com.sun.star.configuration.ConfigurationUpdateAccess", (pv("nodepath", "/org.openoffice.Office.Common/Save/Document"),))
    m.replaceByName("WarnAlienFormat", True); m.commitChanges()
try: bureau.terminate()
except Exception: pass
proc.wait(60)
PY
docker cp -q "$travail/essai_lo.py" poste-lo:/essai_lo.py
mkdir -p "${CAPTURES:-$travail/captures}"
lancer() {
  dans runuser -l employe -c "export DISPLAY=:9 LANG=fr_BE.UTF-8 SAL_USE_VCLPLUGIN=gtk3; timeout 240 dbus-run-session python3 /essai_lo.py $*" & local pid=$! f
  while kill -0 "$pid" 2>/dev/null; do
    for f in $(dans ls /signal); do
      case "$f" in
        capture-*) ecran import -window root png:- > "${CAPTURES:-$travail/captures}/${f#capture-}.png" || true
          ecran xdotool search --onlyvisible --name LibreOffice 2>/dev/null | wc -l > "$travail/fenetres-${f#capture-}" || true ;;
        clavier-*) ecran bash -c 'w=$(xdotool search --onlyvisible --name devis | tail -1); xdotool windowactivate --sync "$w"; sleep 1; xdotool key ctrl+s; sleep 5' || true ;;
        echap-*) ecran xdotool key Escape || true ;;
      esac
      dans rm -f "/signal/$f"
    done
    sleep 1
  done
  wait "$pid"
}
lancer premier changer > "$travail/u1.txt" 2>&1 || { ko "LibreOffice ne démarre pas"; tail -5 "$travail/u1.txt"; }
grep -E "^[A-Z]+ " "$travail/u1.txt" | sed 's/^/        /'  || true
grep -qx "FORMAT swriter MS Word 2007 XML" "$travail/u1.txt" && ok "Writer : docx par défaut" || ko "format de Writer"
grep -qx "FORMAT scalc Calc MS Excel 2007 XML" "$travail/u1.txt" && ok "Calc : xlsx par défaut" || ko "format de Calc"
grep -qx "FORMAT simpress Impress MS PowerPoint 2007 XML" "$travail/u1.txt" && ok "Impress : pptx par défaut" || ko "format d'Impress"
grep -qx "QUESTION False" "$travail/u1.txt" && ok "pas de question sur le format à l'enregistrement" || ko "question sur le format"
n="$(cat "$travail/fenetres-premier" 2>/dev/null || true)"
[ "$n" = 1 ] && ok "première ouverture : une seule fenêtre, ni bienvenue ni astuce du jour" || ko "fenêtres à l'écran : ${n:-?} (voir capture)"
grep -qx "ENREGISTRE True True" "$travail/u1.txt" && ok "docx modifié puis Ctrl+S au clavier : enregistré en docx sans question" || ko "Ctrl+S (voir capture)"
lancer second > "$travail/u2.txt" 2>&1 || true
grep -qx "QUESTION True" "$travail/u2.txt" && ok "choix de l'employé gardé (réglage non verrouillé)" || ko "choix de l'employé perdu"

echo "3. Interrupteur coupé"
jouer -e base_libreoffice_formats_office=false > "$travail/r3.txt" || ko "passage"
dans userdel -r employe >/dev/null 2>&1 || true; dans useradd -m -s /bin/bash employe
lancer origine > "$travail/u3.txt" 2>&1 || true; grep -E "^[A-Z]+ " "$travail/u3.txt" | sed 's/^/        /'  || true
grep -qx "FORMAT swriter writer8" "$travail/u3.txt" && grep -qx "QUESTION True" "$travail/u3.txt" && ok "réglages d'origine revenus (le témoin prouve l'effet du fichier)" || ko "réglages d'origine"
n="$(cat "$travail/fenetres-origine" "$travail/fenetres-origine-ctrl-s" 2>/dev/null | sort -n | tail -1)"
[ "${n:-0}" -gt 1 ] && ok "témoin : sans le fichier, la bienvenue s'ouvre ($n fenêtres)" || ko "témoin de la bienvenue"
echo
if [ "$echecs" -eq 0 ]; then echo "Essai LibreOffice : tous les contrôles sont passés."; else echo "Essai LibreOffice : $echecs contrôle(s) en échec."; fi
exit "$echecs"
