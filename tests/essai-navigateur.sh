#!/usr/bin/env bash
# Essai de Chrome seul et du lecteur PDF par défaut (tasks/navigateur.yml) dans un conteneur systemd.
# Faux paquet firefox (installé puis retiré et bloqué), faux Chrome et faux lecteurs PDF (fichiers .desktop) :
# les défauts sont lus comme les lit le bureau (xdg-mime, gio), sous GNOME puis XFCE.
# À lancer depuis postes/poste. Variables : IMAGE_UBUNTU, CA_PROXY, CGROUP_HOTE.
set -euo pipefail
echecs=0
ok() { echo "  OK    $1"; }
ko() { echo "  ÉCHEC $1"; echecs=$((echecs + 1)); }
travail="$(mktemp -d)"
racine="$PWD"
trap 'rm -rf "$travail"; docker rm -f poste-nav >/dev/null 2>&1 || true' EXIT
dans() { docker exec -i poste-nav "$@"; }
image_poste=fullclear/poste-essai
docker build -q -t "$image_poste" --build-arg IMAGE="${IMAGE_UBUNTU:-public.ecr.aws/ubuntu/ubuntu:26.04}" -f tests/Dockerfile.poste-essai tests >/dev/null
docker rm -f poste-nav >/dev/null 2>&1 || true
docker run -d --name poste-nav --privileged --cgroupns=host -v "${CGROUP_HOTE:-/sys/fs/cgroup}:/sys/fs/cgroup:rw" \
  --tmpfs /run --tmpfs /run/lock "$image_poste" >/dev/null
sleep 3
if [ -n "${CA_PROXY:-}" ]; then
  docker cp "$CA_PROXY" poste-nav:/usr/local/share/ca-certificates/proxy-essai.crt; dans update-ca-certificates >/dev/null 2>&1
fi
# Faux firefox (paquet local) et faux Chrome.
mkdir -p "$travail/ff/DEBIAN" "$travail/ff/usr/bin"
printf 'Package: firefox\nVersion: 1:1snap1-0ubuntu99\nArchitecture: all\nMaintainer: essai\nDescription: faux firefox\n' > "$travail/ff/DEBIAN/control"
printf '#!/bin/sh\n' > "$travail/ff/usr/bin/firefox"; chmod 755 "$travail/ff/usr/bin/firefox"
dpkg-deb -b --root-owner-group "$travail/ff" "$travail/firefox.deb" >/dev/null
docker cp "$travail/firefox.deb" poste-nav:/root/firefox.deb
dans bash -c 'dpkg -i /root/firefox.deb >/dev/null
  update-alternatives --install /usr/bin/x-www-browser x-www-browser /usr/bin/firefox 40 >/dev/null
  printf "#!/bin/sh\n" > /usr/bin/google-chrome-stable; chmod 755 /usr/bin/google-chrome-stable
  update-alternatives --install /usr/bin/x-www-browser x-www-browser /usr/bin/google-chrome-stable 200 >/dev/null
  update-alternatives --set x-www-browser /usr/bin/firefox >/dev/null
  printf "[Desktop Entry]\nType=Application\nName=Google Chrome\nExec=/usr/bin/google-chrome-stable %%U\nMimeType=text/html;x-scheme-handler/http;x-scheme-handler/https;\n" > /usr/share/applications/google-chrome.desktop
  printf "[Desktop Entry]\nType=Application\nName=Firefox\nExec=firefox %%u\nMimeType=text/html;x-scheme-handler/http;x-scheme-handler/https;\n" > /usr/share/applications/firefox.desktop
  printf "[Desktop Entry]\nType=Application\nName=Evince\nExec=evince %%U\nMimeType=application/pdf;\n" > /usr/share/applications/org.gnome.Evince.desktop
  # Comme les vrais LibreOffice : chaque .desktop déclare ses formats (sinon le bureau ignore le défaut).
  printf "[Desktop Entry]\nType=Application\nName=LibreOffice Writer\nExec=libreoffice --writer %%U\nMimeType=application/vnd.openxmlformats-officedocument.wordprocessingml.document;application/msword;application/vnd.oasis.opendocument.text;application/rtf;\n" > /usr/share/applications/libreoffice-writer.desktop
  printf "[Desktop Entry]\nType=Application\nName=LibreOffice Calc\nExec=libreoffice --calc %%U\nMimeType=application/vnd.openxmlformats-officedocument.spreadsheetml.sheet;application/vnd.ms-excel;application/vnd.oasis.opendocument.spreadsheet;\n" > /usr/share/applications/libreoffice-calc.desktop
  printf "[Desktop Entry]\nType=Application\nName=LibreOffice Impress\nExec=libreoffice --impress %%U\nMimeType=application/vnd.openxmlformats-officedocument.presentationml.presentation;application/vnd.ms-powerpoint;application/vnd.oasis.opendocument.presentation;\n" > /usr/share/applications/libreoffice-impress.desktop
  printf "[Desktop Entry]\nType=Application\nName=WordCraft\nExec=wordcraft %%U\nMimeType=application/vnd.openxmlformats-officedocument.wordprocessingml.document;application/vnd.oasis.opendocument.text;text/html;\n" > /usr/share/applications/ai.storyteller.wordcraft.desktop
  for b in libreoffice wordcraft evince pdfcraft; do printf "#!/bin/sh\n" > /usr/bin/$b; chmod 755 /usr/bin/$b; done  # le bureau ignore un .desktop sans programme
  update-desktop-database /usr/share/applications  # ce que fait dpkg après chaque installation
  useradd -m testeur; mkdir -p /etc/fullclear'
dans dpkg-query -W -f='${Status}' firefox | grep -q "install ok installed" && ok "faux firefox installé (point de départ)" || ko "faux firefox"

printf '[postes]\nposte-nav ansible_connection=community.docker.docker ansible_python_interpreter=/usr/bin/python3\n' > "$travail/inv.ini"
printf -- '- hosts: postes\n  gather_facts: true\n  tasks:\n    - ansible.builtin.include_role:\n        name: base\n        tasks_from: navigateur.yml\n' > "$travail/jeu.yml"
jouer() { (cd ansible && ANSIBLE_ROLES_PATH=roles ansible-playbook -i "$travail/inv.ini" "$travail/jeu.yml" -e base_racine="$racine" "$@" 2>&1); }

echo "Firefox en snap (faux snap)"
dans tee /usr/bin/snap >/dev/null <<'SH'
#!/bin/bash
case "$1" in
  wait) [ ! -e /root/snap-en-cours ] ;;
  list) [ -e /root/snap-firefox ] ;;
  remove) [ ! -e /root/snap-en-cours ] || { echo 'error: snap "firefox" has "seed" change in progress' >&2; exit 10; }; rm /root/snap-firefox ;;
esac
SH
dans sh -c 'chmod 755 /usr/bin/snap; touch /root/snap-en-cours /root/snap-firefox'
jouer > "$travail/s1.txt" && grep -q "sera retiré à la prochaine mise à jour" "$travail/s1.txt" && ok "premier démarrage, snaps encore en préparation : le rôle continue et le dit" || { ko "snaps en préparation"; grep fatal "$travail/s1.txt" | cut -c1-300; }
dans rm /root/snap-firefox; jouer > "$travail/s2.txt" && grep -q "sera retiré à la prochaine mise à jour" "$travail/s2.txt" && ok "Firefox pas encore visible pendant la préparation : pas pris pour absent" || ko "Firefox pris pour absent"
dans touch /root/snap-firefox; dans rm /root/snap-en-cours
jouer > "$travail/s3.txt" && dans test ! -e /root/snap-firefox && ok "passage suivant : Firefox en snap retiré" || ko "retrait du snap"
dans sh -c 'rm /usr/bin/snap; dpkg -i /root/firefox.deb >/dev/null'   # point de départ remis pour la suite
verif() {  # BUREAU : gnome ou xfce
  docker cp tests/verifier-poste.sh poste-nav:/root/verifier-poste.sh
  dans bash -c "BUREAU=$1 SANS_SSSD=1 bash /root/verifier-poste.sh" > "$travail/verif.txt" 2>&1 || true
  sed -n '/^Navigateur, PDF et raccourcis web$/,/^Nom du PC$/p' "$travail/verif.txt" | grep -v "raccourci " > "$travail/v.txt"
  if grep -q "ÉCHEC" "$travail/v.txt"; then ko "verifier-poste ($1)"; grep "ÉCHEC" "$travail/v.txt"; else ok "verifier-poste ($1) : $(grep -c '  OK' "$travail/v.txt") contrôles navigateur et PDF"; fi
}

echo "GNOME, Chrome seul (défaut)"
jouer > "$travail/r1.txt" && ok "passage" || { ko "passage"; grep -E "fatal|msg" "$travail/r1.txt" | head -5; }
dans sh -c '! dpkg-query -W -f="\${Status}" firefox 2>/dev/null | grep -q "install ok installed"' && ok "firefox retiré" || ko "firefox encore là"
# Le vrai firefox d'Ubuntu (paquet de transition vers le snap) doit être connu d'apt, mais refusé.
dans apt-get update -qq >/dev/null 2>&1 || true
dans apt-cache policy firefox > "$travail/policy.txt" 2>&1 || true
if grep -q "ubuntu" "$travail/policy.txt" && grep -q "Candidate: (none)" "$travail/policy.txt"; then ok "apt connaît firefox d'Ubuntu mais ne l'installera pas (préférence -1)"
else ko "blocage apt de firefox"; cat "$travail/policy.txt"; fi
dans apt-get install -s -qq firefox > "$travail/sim.txt" 2>&1 && ko "apt installerait firefox" || ok "apt-get install firefox refusé"
[ "$(dans readlink -f /etc/alternatives/x-www-browser)" = /usr/bin/google-chrome-stable ] && ok "x-www-browser → Chrome" || ko "x-www-browser"
dans grep -q "^application/pdf=org.gnome.Evince.desktop$" /etc/xdg/mimeapps.list && ok "PDF : Evince sans PdfCraft (repli du bureau)" || ko "PDF repli"
dans sh -c 'printf "base_navigateur_chrome_seul: true\nbase_bureautique_par_defaut: true\nbase_artcraft_par_defaut: true\nbase_claude_bureau: false\n" > /etc/fullclear/poste.yml'
verif gnome
dans bash -c 'printf "[Desktop Entry]\nType=Application\nName=PdfCraft\nExec=pdfcraft %%U\nMimeType=application/pdf;\n" > /usr/share/applications/ai.storyteller.pdfcraft.desktop; update-desktop-database /usr/share/applications'
jouer > "$travail/r2.txt"
dans grep -q "^application/pdf=ai.storyteller.pdfcraft.desktop$" /etc/xdg/mimeapps.list && ok "PDF : PdfCraft dès qu'il est installé" || ko "PDF PdfCraft"
jouer > "$travail/r3.txt"; grep -Eq 'changed=0 .*failed=0' "$travail/r3.txt" && ok "second passage sans changement" || { ko "second passage"; grep -E "^changed" "$travail/r3.txt" | head; }

echo "XFCE (réglages Full Clear lus en premier)"
dans bash -c 'mkdir -p /etc/xdg/xdg-fullclear /etc/xdg/xdg-xubuntu; printf "[Default Applications]\ntext/html=firefox.desktop\nx-scheme-handler/http=firefox.desktop\nx-scheme-handler/https=firefox.desktop\napplication/pdf=atril.desktop\n" > /etc/xdg/xdg-xubuntu/mimeapps.list'
jouer > "$travail/r4.txt" && ok "passage" || ko "passage XFCE"
dans grep -qx "WebBrowser=google-chrome" /etc/xdg/xdg-fullclear/xfce4/helpers.rc && ok "helpers.rc : Chrome" || ko "helpers.rc"
verif xfce

echo "ArtCraft par défaut (formats déclarés), LibreOffice pour le reste et dans « Ouvrir avec »"
dans grep -qx "application/vnd.openxmlformats-officedocument.wordprocessingml.document=ai.storyteller.wordcraft.desktop" /etc/xdg/mimeapps.list \
  && ok "docx : WordCraft (il le déclare)" || ko "docx WordCraft"
dans grep -qx "application/vnd.openxmlformats-officedocument.spreadsheetml.sheet=libreoffice-calc.desktop" /etc/xdg/mimeapps.list \
  && ok "xlsx : LibreOffice Calc (aucun ArtCraft ne le déclare dans cet essai)" || ko "xlsx LibreOffice"
dans grep -qx "application/vnd.openxmlformats-officedocument.wordprocessingml.document=libreoffice-writer.desktop;" /etc/xdg/mimeapps.list \
  && ok "LibreOffice Writer gardé dans « Ouvrir avec » pour docx" || ko "Ouvrir avec"
[ "$(dans grep -c "^text/html=" /etc/xdg/mimeapps.list)" = 1 ] && dans grep -qx "text/html=google-chrome.desktop" /etc/xdg/mimeapps.list \
  && ok "html reste à Chrome (WordCraft le déclare aussi)" || ko "html"

echo "PC installé avant un choix : sa ligne manque dans poste.yml, verifier-poste prend la valeur par défaut du rôle"
python3 -I - tests/verifier-poste.sh ansible/roles/base/defaults/main.yml <<'PY' && ok "valeurs par défaut de verifier-poste identiques à celles du rôle" || ko "valeurs par défaut de verifier-poste"
import re, sys, yaml
choix = set(re.findall(r"\bchoix (base_\w+) (\w+)", open(sys.argv[1], encoding="utf-8").read()))
role = yaml.safe_load(open(sys.argv[2], encoding="utf-8"))
faux = [c for c in choix if role.get(c[0]) is not (c[1] == "true")]
print("       ", len(choix), "choix lus", faux or ""); sys.exit(bool(faux) or len(choix) < 8)
PY
docx() { dans bash -c 'BUREAU=xfce SANS_SSSD=1 bash /root/verifier-poste.sh' 2>&1 | grep "wordprocessingml.document s'ouvre avec" || true; }
dans sed -i '/^base_artcraft_par_defaut/d' /etc/fullclear/poste.yml; verif xfce
docx | grep "OK .*avec ai.storyteller.wordcraft" >/dev/null && ok "ligne absente : WordCraft attendu" || ko "ligne absente ($(docx))"
dans sh -c 'echo "base_artcraft_par_defaut: false" >> /etc/fullclear/poste.yml'
docx | grep "ÉCHEC .*avec libreoffice-writer" >/dev/null && ok "« false » écrit : respecté, WordCraft par défaut est un échec" || ko "« false » ignoré ($(docx))"
dans sed -i '/^base_artcraft_par_defaut/d' /etc/fullclear/poste.yml
jouer -e base_artcraft_par_defaut=false > "$travail/r4b.txt"
dans grep -qx "application/vnd.openxmlformats-officedocument.wordprocessingml.document=libreoffice-writer.desktop" /etc/xdg/mimeapps.list \
  && ok "base_artcraft_par_defaut coupé : docx revient à LibreOffice Writer" || ko "retour en arrière"
docx | grep "ÉCHEC .*avec ai.storyteller.wordcraft" >/dev/null && ok "ligne absente mais LibreOffice vraiment par défaut : échec signalé" || ko "vrai écart pas vu ($(docx))"
jouer > /dev/null

echo "Interrupteurs coupés"
jouer -e base_navigateur_chrome_seul=false -e base_pdf_par_defaut=false -e base_bureautique_par_defaut=false -e base_artcraft_par_defaut=false > "$travail/r5.txt" && ok "passage" || ko "passage coupé"
dans sh -c '! test -e /etc/apt/preferences.d/fullclear-sans-firefox && ! sed -n "/^\[Default Applications\]/,/^\[/p" /etc/xdg/mimeapps.list | grep -q "="' && ok "blocage de Firefox et défauts retirés (LibreOffice reste dans « Ouvrir avec »)" || ko "retrait"
echo
if [ "$echecs" -eq 0 ]; then echo "Essai navigateur : tous les contrôles sont passés."; else echo "Essai navigateur : $echecs contrôle(s) en échec."; fi
exit "$echecs"
