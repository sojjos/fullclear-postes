#!/usr/bin/env bash
# Essai du choix du format du fond d'écran (tasks/fond-ecran-format.yml), sur la machine d'essai elle-même :
# faux dossiers /sys/class/drm (écran intégré, écran externe, aucun écran) et format forcé.
# À lancer depuis postes/poste.
set -euo pipefail
echecs=0
ok() { echo "  OK    $1"; }
ko() { echo "  ÉCHEC $1"; echecs=$((echecs + 1)); }
travail="$(mktemp -d)"; trap 'rm -rf "$travail"' EXIT
cat > "$travail/jeu.yml" <<'JEU'
- hosts: localhost
  gather_facts: false
  tasks:
    - ansible.builtin.include_role:
        name: base
        tasks_from: fond-ecran-format.yml
    - ansible.builtin.debug:
        msg: "RETENU={{ base_fond_ecran_retenu }}"
JEU
ecran() {  # dossier connecteur statut résolution
  mkdir -p "$1/$2"; echo "$3" > "$1/$2/status"; [ -n "${4:-}" ] && printf '%s\n800x600\n' "$4" > "$1/$2/modes" || : > "$1/$2/modes"
}
cas() {  # nom attendu format [préparation...]
  local nom="$1" attendu="$2" format="$3"; shift 3
  n=$((n + 1)); local d="$travail/drm-$n"; mkdir -p "$d"
  while [ $# -gt 0 ]; do ecran "$d" "$1" "$2" "${3:-}"; shift 3; done
  r="$(cd ansible && ANSIBLE_ROLES_PATH=roles ansible-playbook -i localhost, -c local "$travail/jeu.yml" \
        -e base_fond_ecran_format="$format" -e base_fond_ecran_drm="$d" 2>&1 | grep -o 'RETENU=[0-9x]*' | head -1)"
  [ "$r" = "RETENU=$attendu" ] && ok "$nom : $attendu" || ko "$nom : attendu $attendu, obtenu ${r:-rien}"
}
n=0
cas "Surface Laptop Go 1536x1024 (eDP)" 3x2 auto card0-eDP-1 connected 1536x1024
cas "écran 1920x1200 (eDP)" 16x10 auto card0-eDP-1 connected 1920x1200
cas "écran 2560x1600 (eDP)" 16x10 auto card1-eDP-1 connected 2560x1600
cas "écran 1920x1080 (eDP)" 16x9 auto card0-eDP-1 connected 1920x1080
cas "eDP éteint, HDMI 1920x1080 branché" 16x9 auto card0-eDP-1 disconnected "" card0-HDMI-A-1 connected 1920x1080
cas "eDP 3:2 et HDMI 16:9 : l'écran intégré passe d'abord" 3x2 auto card0-HDMI-A-1 connected 1920x1080 card0-eDP-1 connected 2256x1504
cas "aucun écran (conteneur, machine virtuelle)" 16x9 auto
cas "format forcé 16x10 malgré un écran 3:2" 16x10 16x10 card0-eDP-1 connected 1536x1024
echo
if [ "$echecs" -eq 0 ]; then echo "Essai fond d'écran : tous les contrôles sont passés."; else echo "Essai fond d'écran : $echecs contrôle(s) en échec."; fi
exit "$echecs"
