#!/usr/bin/env bash
# Essai des applications ArtCraft (rôle base, tâches artcraft.yml, script fullclear-logiciels et son timer).
# Phase A : faux GitHub local (conteneur « serveur-artcraft ») qui sert, au même chemin que GitHub,
#   <app>/releases/latest/download/SHA256SUMS.txt et de petits .deb construits ici : installation, second passage,
#   mise à jour par le service du timer, empreinte fausse, .deb absent, dépôt injoignable, version plus ancienne,
#   retrait complet (base_logiciels_artcraft: false).
# Phase B (ARTCRAFT_REEL=1) : les vrais .deb de la dernière release GitHub (environ 724 Mo).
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
publier() {  # app version [empreinte-fausse|sans-deb]
  local dir="$www/$1/releases/latest/download" deb="$1-$2-linux-x86_64.deb"
  rm -rf "$dir"; mkdir -p "$dir"
  [ -f "$travail/$deb" ] || fabriquer "$1" "$2"
  cp "$travail/$deb" "$dir/"
  case "${3:-}" in
    empreinte-fausse) printf '%064d  %s\n' 0 "$deb" > "$dir/SHA256SUMS.txt" ;;
    sans-deb) printf '%064d  %s-%s-linux-x86_64.AppImage\n' 0 "$1" "$2" > "$dir/SHA256SUMS.txt" ;;
    *) (cd "$dir" && sha256sum "$deb" > SHA256SUMS.txt) ;;
  esac
}
version_installee() { dans dpkg-query -W -f='${Version}' "$1" 2>/dev/null || true; }

echo "Faux GitHub et poste"
for a in $APPS; do publier "$a" 0.1.0; done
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
maj() { dans systemctl start fullclear-logiciels.service; dans systemctl is-failed fullclear-logiciels.service >/dev/null && return 1 || return 0; }

echo "Phase A : installation"
role > "$travail/role-1.txt" 2>&1 && ok "rôle appliqué" || { ko "rôle appliqué"; grep -E "fatal|msg" "$travail/role-1.txt" | head -5; }
for a in $APPS; do [ "$(version_installee "$a")" = 0.1.0-1 ] && ok "$a 0.1.0 installé" || ko "$a 0.1.0 installé ($(version_installee "$a"))"; done
manque=""; for a in $APPS; do dans test -f "/usr/share/applications/ai.storyteller.$a.desktop" || manque="$manque $a"; done
[ -z "$manque" ] && ok "raccourcis de menu des quatre applications présents" || ko "raccourcis de menu manquants :$manque"
dans systemctl is-enabled fullclear-logiciels.timer >/dev/null && dans systemctl is-active fullclear-logiciels.timer >/dev/null \
  && ok "timer hebdomadaire activé ($(dans systemctl show -p TimersCalendar --value fullclear-logiciels.timer | grep -o 'OnCalendar=[^;]*' | head -1))" || ko "timer activé"
role > "$travail/role-2.txt" 2>&1
grep -Eq 'poste-artcraft +: ok=[0-9]+ +changed=0 .*failed=0' "$travail/role-2.txt" && ok "second passage sans changement (« à jour »)" || { ko "second passage sans changement"; grep -B2 "^changed" "$travail/role-2.txt" | head; }

echo "Phase A : mises à jour par le service du timer"
publier vectorcraft 0.2.0
publier pdfcraft 0.3.0 empreinte-fausse
publier lightcraft 0.3.0 sans-deb
rm -rf "$www/designcraft"
maj && ok "service terminé sans erreur malgré trois échecs" || ko "service sans erreur"
[ "$(version_installee vectorcraft)" = 0.2.0-1 ] && ok "vectorcraft mis à jour en 0.2.0" || ko "vectorcraft 0.2.0 ($(version_installee vectorcraft))"
[ "$(version_installee pdfcraft)" = 0.1.0-1 ] && ok "pdfcraft : empreinte fausse refusée, reste en 0.1.0" || ko "pdfcraft refus"
[ "$(version_installee lightcraft)" = 0.1.0-1 ] && ok "lightcraft : pas de .deb, reste en 0.1.0" || ko "lightcraft sans deb"
[ "$(version_installee designcraft)" = 0.1.0-1 ] && ok "designcraft : dépôt injoignable, reste en 0.1.0" || ko "designcraft injoignable"
dans cat /var/log/fullclear-logiciels.log > "$travail/journal.txt"
grep -q "vectorcraft : installé 0.2.0 (avant : 0.1.0-1)" "$travail/journal.txt" && ok "journal : mise à jour notée" || ko "journal mise à jour"
grep -q "pdfcraft : REFUS, empreinte SHA256" "$travail/journal.txt" && ok "journal : refus d'empreinte noté" || ko "journal refus"
grep -q "lightcraft : ÉCHEC, aucun .deb" "$travail/journal.txt" && ok "journal : .deb absent noté" || ko "journal deb absent"
grep -q "designcraft : ÉCHEC, SHA256SUMS.txt introuvable" "$travail/journal.txt" && ok "journal : dépôt injoignable noté" || ko "journal injoignable"
publier vectorcraft 0.1.5
maj; [ "$(version_installee vectorcraft)" = 0.2.0-1 ] && ok "version plus ancienne publiée : pas de retour en arrière" || ko "pas de retour en arrière"

echo "Phase A : retrait complet (base_logiciels_artcraft: false)"
role -e base_logiciels_artcraft=false > "$travail/role-3.txt" 2>&1 && ok "rôle appliqué" || ko "rôle (retrait)"
reste=""; for a in $APPS; do if dans dpkg -s "$a" 2>/dev/null | grep -q "Status: install ok installed"; then reste="$reste $a"; fi; done
[ -z "$reste" ] && ok "les quatre applications sont désinstallées" || ko "applications restantes :$reste"
dans test ! -e /etc/systemd/system/fullclear-logiciels.timer && dans test ! -e /usr/local/sbin/fullclear-logiciels \
  && ok "timer et script retirés" || ko "timer et script retirés"

if [ "${ARTCRAFT_REEL:-0}" = 1 ]; then
  echo "Phase B : vraies releases GitHub (environ 724 Mo)"
  (cd ansible && ansible-playbook -i "$travail/inventaire.ini" site.yml -e @../tests/coffre.essai.yml -e base_chrome=false \
     -e base_logiciels_artcraft=true) > "$travail/role-reel.txt" 2>&1 && ok "rôle appliqué (GitHub)" || { ko "rôle (GitHub)"; grep -E "fatal|msg" "$travail/role-reel.txt" | head; }
  dans grep -E " : (installé|REFUS|ÉCHEC)" /var/log/fullclear-logiciels.log | tail -4 | sed 's/^/        /'
  for a in $APPS; do
    v="$(version_installee "$a")"
    [ -n "$v" ] && dans test -x "/usr/bin/$a" && ok "$a $v installé depuis GitHub (empreinte vérifiée)" || ko "$a depuis GitHub"
  done
  for a in $APPS; do dans "$a-cli" --version >/dev/null 2>&1 && ok "$a-cli se lance ($(dans "$a-cli" --version 2>&1 | head -1))" || ko "$a-cli se lance"; done
fi

echo
if [ "$echecs" -eq 0 ]; then echo "Essai ArtCraft : tous les contrôles sont passés."; else echo "Essai ArtCraft : $echecs contrôle(s) en échec."; fi
exit "$echecs"
