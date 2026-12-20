#!/usr/bin/env bash
# Essai de la règle de la clé de secours dans le rôle (chiffrement.yml) : les lignes « base_luks_cle_secours » de
# l'assert sont lues dans le rôle lui-même et évaluées par Ansible (sans conteneur) sur des clés écrites comme dans un
# coffre, dont une en bloc YAML « | » qui finit par un saut de ligne (elle ne doit pas passer : le saut de ligne
# finirait dans le fichier de clé et ne correspondrait plus à la clé tapée).
# Règle : ASCII imprimable, 8 caractères au moins, dont 2 chiffres. À lancer depuis postes/poste.
set -euo pipefail
echecs=0
ok() { echo "  OK    $1"; }
ko() { echo "  ÉCHEC $1"; echecs=$((echecs + 1)); }
travail="$(mktemp -d)"; trap 'rm -rf "$travail"' EXIT
regles="$(grep -E "^      - base_luks_cle_secours (is|\|)" ansible/roles/base/tasks/chiffrement.yml)"
[ "$(printf '%s\n' "$regles" | wc -l)" -ge 3 ] && ok "règles lues dans chiffrement.yml" || { ko "règles introuvables"; exit 1; }
{ printf -- '- hosts: localhost\n  gather_facts: false\n  tasks:\n    - ansible.builtin.assert:\n        that:\n'
  printf '%s\n' "$regles" | sed 's/^      /          /'
  printf '        quiet: true\n'; } > "$travail/regle.yml"
essai() {  # attendu (oui|non), libellé, contenu YAML de la variable
  printf '%s\n' "$3" > "$travail/coffre.yml"
  if ANSIBLE_LOCALHOST_WARNING=false ANSIBLE_INVENTORY_UNPARSED_WARNING=false \
     ansible-playbook -i localhost, -c local "$travail/regle.yml" -e "@$travail/coffre.yml" >"$travail/sortie.txt" 2>&1; then r=oui; else r=non; fi
  [ "$r" = "$1" ] && ok "$2 : $([ "$1" = oui ] && echo acceptée || echo refusée)" || { ko "$2 (attendu $1, obtenu $r)"; tail -3 "$travail/sortie.txt"; }
}
essai oui "« fcposte42 »"                          'base_luks_cle_secours: "fcposte42"'
essai oui "« ab cd 12! » (espace et signe)"         'base_luks_cle_secours: "ab cd 12!"'
essai non "« ab12cde » (7 caractères)"              'base_luks_cle_secours: "ab12cde"'
essai non "« abcdefg1 » (un seul chiffre)"          'base_luks_cle_secours: "abcdefg1"'
essai non "« éteint42 » (accent)"                   'base_luks_cle_secours: "éteint42"'
essai non "« fcposte42 » suivi d'un saut de ligne (bloc YAML |)" "$(printf 'base_luks_cle_secours: |\n  fcposte42')"
essai non "tabulation dans la clé"                  'base_luks_cle_secours: "fcposte\t42"'
echo
if [ "$echecs" -eq 0 ]; then echo "Essai règle de la clé de secours : tous les contrôles sont passés."; else echo "Essai règle de la clé de secours : $echecs contrôle(s) en échec."; fi
exit "$echecs"
