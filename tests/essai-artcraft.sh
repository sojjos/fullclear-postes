#!/usr/bin/env bash
# Essai des applications ArtCraft (rôle base, tâches artcraft.yml, script fullclear-logiciels).
# Phase A : faux GitHub local (conteneur « serveur-artcraft ») qui sert, au même chemin que GitHub,
#   <app>/releases/download/v<version>/<app>-<version>-linux-x86_64.deb (petits .deb construits ici) et aussi une
#   « dernière release » piégée : installation aux versions épinglées, second passage, release plus récente non
#   épinglée ignorée, montée de version par épinglage, empreinte différente refusée, .deb absent, épinglage invalide,
#   plus de timer, retrait complet (base_logiciels_artcraft: false).
# Phase B (ARTCRAFT_REEL=1) : les vrais .deb aux versions épinglées dans defaults/main.yml (environ 724 Mo).
# À lancer depuis postes/poste. Variables : IMAGE_UBUNTU, BUREAU_ESSAI (gnome|xfce), CA_PROXY, CGROUP_HOTE.
set -euo pipefail
racine="$PWD"
echecs=0
ok() { echo "  OK    $1"; }
ko() { echo "  ÉCHEC $1"; echecs=$((echecs + 1)); }
travail="$(mktemp -d)"
trap 'rm -rf "$travail"; [ "${GARDER:-0}" = 1 ] || docker rm -f poste-artcraft serveur-artcraft >/dev/null 2>&1 || true' EXIT
dans() { docker exec -i poste-artcraft "$@"; }
APPS="pdfcraft vectorcraft lightcraft designcraft"
www="$travail/www/storytold"

# Petit .deb qui se comporte comme une application ArtCraft : binaire et raccourci de menu.
fabriquer() {  # app version
  local d="$travail/paquet-$1-$2"
  mkdir -p "$d/DEBIAN" "$d/usr/bin" "$d/usr/share/applications"
  printf 'Package: %s\nVersion: %s-1\nArchitecture: amd64\nMaintainer: essai <essai@example.invalid>\nDescription: %s (paquet d essai)\n' "$1" "$2" "$1" > "$d/DEBIAN/control"
  printf '#!/bin/sh\necho "%s %s"\n' "$1" "$2" > "$d/usr/bin/$1"; chmod 755 "$d/usr/bin/$1"
  printf '[Desktop Entry]\nType=Application\nName=%s\nExec=%s\nIcon=applications-graphics\nCategories=Graphics;\n' "$1" "$1" \
    > "$d/usr/share/applications/ai.storyteller.$1.desktop"
  dpkg-deb --root-owner-group -b "$d" "$travail/$1-$2-linux-x86_64.deb" >/dev/null
}
publier() {  # app version [piege] : dépose le .deb au chemin d'une release précise (piege : contenu modifié)
  local dir="$www/$1/releases/download/v$2" deb="$1-$2-linux-x86_64.deb"
  rm -rf "$dir"; mkdir -p "$dir"
  [ -f "$travail/$deb" ] || fabriquer "$1" "$2"
  cp "$travail/$deb" "$dir/"
  [ "${3:-}" = piege ] && printf 'piege' >> "$dir/$deb"
  (cd "$dir" && sha256sum "$deb" > SHA256SUMS.txt)   # l'éditeur publie l'empreinte de SON fichier
}
publier_latest() {  # app version : « dernière release » de l'éditeur, que le poste ne doit jamais lire
  local dir="$www/$1/releases/latest/download" deb="$1-$2-linux-x86_64.deb"
  rm -rf "$dir"; mkdir -p "$dir"
  [ -f "$travail/$deb" ] || fabriquer "$1" "$2"
  cp "$travail/$deb" "$dir/"; (cd "$dir" && sha256sum "$deb" > SHA256SUMS.txt)
}
empreinte() { sha256sum "$travail/$1-$2-linux-x86_64.deb" | cut -d' ' -f1; }
# Épinglages au format JSON pour -e : epingles "app:version[:sha]" ... (sha par défaut : celui du .deb fabriqué ici)
epingles() {
  local sep="" e app v h; printf '{"base_artcraft_applications":['
  for e in "$@"; do
    IFS=: read -r app v h <<< "$e"; [ -f "$travail/$app-$v-linux-x86_64.deb" ] || fabriquer "$app" "$v"
    printf '%s{"nom":"%s","version":"%s","sha256":"%s"}' "$sep" "$app" "$v" "${h:-$(empreinte "$app" "$v")}"; sep=","
  done
  printf ']}'
}
version_installee() { dans dpkg-query -W -f='${Version}' "$1" 2>/dev/null || true; }

echo "Faux GitHub et poste"
for a in $APPS; do publier "$a" 0.1.0; publier_latest "$a" 0.9.0; done
bureau="${BUREAU_ESSAI:-gnome}"
image_poste=fullclear/poste-essai
paquets=""
[ "$bureau" = xfce ] && paquets="xfce4-session xfdesktop4 xfce4-panel xfce4-terminal xfconf lightdm lightdm-gtk-greeter xubuntu-default-settings xdg-user-dirs dbus dbus-x11"
if [ -n "${IMAGE_UBUNTU:-}" ] || [ -n "$paquets" ]; then
  image_poste="fullclear/poste-essai-variante-$bureau"
  docker build -q -t "$image_poste" --build-arg IMAGE="${IMAGE_UBUNTU:-public.ecr.aws/ubuntu/ubuntu:26.04}" \
    --build-arg PAQUETS="$paquets" -f tests/Dockerfile.poste-essai tests >/dev/null
fi
docker network inspect essai-postes >/dev/null 2>&1 || docker network create essai-postes >/dev/null
docker rm -f poste-artcraft serveur-artcraft >/dev/null 2>&1 || true
docker run -d --name serveur-artcraft --network essai-postes -v "$travail/www:/www:ro" fullclear/poste-essai \
  python3 -m http.server 80 -d /www >/dev/null
docker run -d --name poste-artcraft --network essai-postes --privileged --cgroupns=host \
  -v "${CGROUP_HOTE:-/sys/fs/cgroup}:/sys/fs/cgroup:rw" --tmpfs /run --tmpfs /run/lock "$image_poste" >/dev/null
sleep 4
if [ -n "${CA_PROXY:-}" ]; then
  docker cp "$CA_PROXY" poste-artcraft:/usr/local/share/ca-certificates/proxy-essai.crt
  dans update-ca-certificates >/dev/null 2>&1
fi
echo "  bureau : $bureau, image : $image_poste"
printf '[postes]\nposte-artcraft ansible_connection=community.docker.docker ansible_python_interpreter=/usr/bin/python3\n' > "$travail/inventaire.ini"
role() {  # options ansible en plus
  (cd ansible && ansible-playbook -i "$travail/inventaire.ini" site.yml -e @../tests/coffre.essai.yml \
     -e base_chrome=false -e base_logiciels_artcraft=true -e base_artcraft_source=http://serveur-artcraft/storytold "$@")
}
INITIAL="$(epingles pdfcraft:0.1.0 vectorcraft:0.1.0 lightcraft:0.1.0 designcraft:0.1.0)"

echo "Phase A : installation aux versions épinglées"
grep -q 'releases/latest' logiciels/fullclear-logiciels && ko "le script ne lit jamais releases/latest" || ok "le script ne lit jamais releases/latest"
role -e "$INITIAL" > "$travail/role-1.txt" 2>&1 && ok "rôle appliqué" || { ko "rôle appliqué"; grep -E "fatal|msg" "$travail/role-1.txt" | head -5; }
for a in $APPS; do [ "$(version_installee "$a")" = 0.1.0-1 ] && ok "$a 0.1.0 installé (épinglé)" || ko "$a 0.1.0 installé ($(version_installee "$a"))"; done
manque=""; for a in $APPS; do dans test -f "/usr/share/applications/ai.storyteller.$a.desktop" || manque="$manque $a"; done
[ -z "$manque" ] && ok "raccourcis de menu des quatre applications présents" || ko "raccourcis de menu manquants :$manque"
if dans test ! -e /etc/systemd/system/fullclear-logiciels.timer && dans test ! -e /etc/systemd/system/fullclear-logiciels.service \
  && ! dans systemctl list-timers --all --no-legend 2>/dev/null | grep -q fullclear-logiciels; then
  ok "aucune mise à jour automatique (pas de timer ni de service)"
else ko "aucune mise à jour automatique"; fi
role -e "$INITIAL" > "$travail/role-2.txt" 2>&1
grep -Eq 'poste-artcraft +: ok=[0-9]+ +changed=0 .*failed=0' "$travail/role-2.txt" && ok "second passage sans changement (« à jour »)" || { ko "second passage sans changement"; grep -B2 "^changed" "$travail/role-2.txt" | head; }
pris=""; for a in $APPS; do [ "$(version_installee "$a")" = 0.1.0-1 ] || pris="$pris $a"; done
[ -z "$pris" ] && ok "« dernière release » 0.9.0 de l'éditeur, non épinglée : ignorée" || ko "dernière release non épinglée prise :$pris"

echo "Phase A : changement d'épinglage (commit relu)"
publier vectorcraft 0.2.0
publier pdfcraft 0.3.0 piege
fabriquer designcraft 0.3.0   # épinglé mais jamais publié
MAJ="$(epingles pdfcraft:0.3.0 vectorcraft:0.2.0 lightcraft:0.3.0:abc designcraft:0.3.0)"
# pdfcraft : l'éditeur publie un .deb modifié ET son SHA256SUMS.txt à jour ; seule notre empreinte compte.
role -e "$MAJ" > "$travail/role-3.txt" 2>&1 && ko "le rôle aurait dû échouer (épinglage invalide)" || true
grep -q 'Épinglage ArtCraft invalide' "$travail/role-3.txt" && ok "Ansible refuse un épinglage invalide (lightcraft)" || ko "Ansible refuse un épinglage invalide"
[ "$(version_installee lightcraft)" = 0.1.0-1 ] && ok "lightcraft : rien n'est changé après le refus" || ko "lightcraft inchangé"
# Le script seul (épinglage invalide écrit à la main) : refus, mais les autres applications avancent.
dans bash -c "cat > /etc/fullclear/logiciels.conf" <<CONF
BASE="http://serveur-artcraft/storytold"
EPINGLES="pdfcraft 0.3.0 $(empreinte pdfcraft 0.3.0)
vectorcraft 0.2.0 $(empreinte vectorcraft 0.2.0)
lightcraft 0.3.0 abc
designcraft 0.3.0 $(empreinte designcraft 0.3.0)"
CONF
dans /usr/local/sbin/fullclear-logiciels > "$travail/script.txt" 2>&1 && ok "script terminé sans erreur malgré trois échecs" || ko "script sans erreur"
[ "$(version_installee vectorcraft)" = 0.2.0-1 ] && ok "vectorcraft monté en 0.2.0 (épinglage changé)" || ko "vectorcraft 0.2.0 ($(version_installee vectorcraft))"
[ "$(version_installee pdfcraft)" = 0.1.0-1 ] && ok "pdfcraft : .deb modifié refusé malgré le SHA256SUMS.txt de l'éditeur, reste en 0.1.0" || ko "pdfcraft refus"
[ "$(version_installee lightcraft)" = 0.1.0-1 ] && ok "lightcraft : épinglage invalide refusé, reste en 0.1.0" || ko "lightcraft épinglage invalide"
[ "$(version_installee designcraft)" = 0.1.0-1 ] && ok "designcraft : .deb introuvable, reste en 0.1.0" || ko "designcraft introuvable"
dans cat /var/log/fullclear-logiciels.log > "$travail/journal.txt"
grep -q "vectorcraft : installé 0.2.0 (avant : 0.1.0-1)" "$travail/journal.txt" && ok "journal : montée de version notée" || ko "journal montée de version"
grep -q "pdfcraft : REFUS, empreinte SHA256 de pdfcraft-0.3.0-linux-x86_64.deb différente de celle épinglée" "$travail/journal.txt" && ok "journal : refus d'empreinte noté" || ko "journal refus"
grep -q "lightcraft : REFUS, épinglage invalide" "$travail/journal.txt" && ok "journal : épinglage invalide noté" || ko "journal épinglage invalide"
grep -q "designcraft : ÉCHEC, téléchargement" "$travail/journal.txt" && ok "journal : téléchargement impossible noté" || ko "journal téléchargement"
dans grep -q "releases/latest" /var/log/fullclear-logiciels.log && ko "le journal montre un accès à releases/latest" || ok "aucun accès à releases/latest"
docker logs serveur-artcraft 2>&1 | grep -q '/releases/latest/' && ko "le faux GitHub a reçu une requête releases/latest" || ok "le faux GitHub n'a reçu aucune requête releases/latest"
role -e "$INITIAL" > "$travail/role-4.txt" 2>&1 || ko "rôle (retour en 0.1.0)"
[ "$(version_installee vectorcraft)" = 0.1.0-1 ] && ok "retour à l'épinglage 0.1.0 : vectorcraft redescend" || ko "retour en 0.1.0 ($(version_installee vectorcraft))"

echo "Phase A : retrait complet (base_logiciels_artcraft: false)"
role -e base_logiciels_artcraft=false > "$travail/role-5.txt" 2>&1 && ok "rôle appliqué" || ko "rôle (retrait)"
reste=""; for a in $APPS; do if dans dpkg -s "$a" 2>/dev/null | grep -q "Status: install ok installed"; then reste="$reste $a"; fi; done
[ -z "$reste" ] && ok "les quatre applications sont désinstallées" || ko "applications restantes :$reste"
dans test ! -e /usr/local/sbin/fullclear-logiciels && dans test ! -e /etc/fullclear/logiciels.conf \
  && ok "script et configuration retirés" || ko "script et configuration retirés"

if [ "${ARTCRAFT_REEL:-0}" = 1 ]; then
  echo "Phase B : vraies releases GitHub aux versions épinglées (environ 724 Mo)"
  (cd ansible && ansible-playbook -i "$travail/inventaire.ini" site.yml -e @../tests/coffre.essai.yml -e base_chrome=false \
     -e base_logiciels_artcraft=true) > "$travail/role-reel.txt" 2>&1 && ok "rôle appliqué (GitHub)" || { ko "rôle (GitHub)"; grep -E "fatal|msg" "$travail/role-reel.txt" | head; }
  dans grep -E " : (installé|REFUS|ÉCHEC)" /var/log/fullclear-logiciels.log | tail -4 | sed 's/^/        /'
  for a in $APPS; do
    v="$(version_installee "$a")"
    [ -n "$v" ] && dans test -x "/usr/bin/$a" && ok "$a $v installé depuis GitHub (empreinte épinglée vérifiée)" || ko "$a depuis GitHub"
  done
  for a in $APPS; do dans "$a-cli" --version >/dev/null 2>&1 && ok "$a-cli se lance ($(dans "$a-cli" --version 2>&1 | head -1))" || ko "$a-cli se lance"; done
fi

echo
if [ "$echecs" -eq 0 ]; then echo "Essai ArtCraft : tous les contrôles sont passés."; else echo "Essai ArtCraft : $echecs contrôle(s) en échec."; fi
exit "$echecs"
