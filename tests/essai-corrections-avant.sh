#!/usr/bin/env bash
# Essai de l'ordre du rôle : un logiciel tiers qui échoue ne doit pas empêcher nos corrections (mises à jour de sécurité, arrêt
# rapide, accueil, nouvelle version d'Ubuntu, heure, mise à jour signée). L'échec est provoqué : épinglage ArtCraft invalide.
# À lancer depuis postes/poste. Variables : IMAGE_UBUNTU, CA_PROXY, CGROUP_HOTE ; TEMOIN=<dossier du rôle d'avant> : attendu rouge.
set -euo pipefail
echecs=0
ok() { echo "  OK    $1"; }
ko() { echo "  ÉCHEC $1"; echecs=$((echecs + 1)); }
# Conteneur et rôle : comme essai-bureau-xfce.sh, avec ArtCraft en plus.
[ -z "${TEMOIN:-}" ] || cd "$TEMOIN"
eval "$(sed -n '/^travail=/,/^role() {/p' tests/essai-bureau-xfce.sh | grep -v '^role() {')"
passage() { (cd ansible && ansible-playbook -i "$travail/inv.ini" site.yml -e @../tests/coffre.essai.yml -e base_nom_poste_auto=false -e base_sssd=false -e base_vpn_actif=false -e base_chrome=false \
  -e base_claude_bureau=false -e base_logiciels_bureautique=false -e base_rustdesk=false "$@"); }
dans bash -c 'mkdir -p /etc/update-manager; [ -e /etc/update-manager/release-upgrades ] || printf "[DEFAULT]\nPrompt=lts\n" > /etc/update-manager/release-upgrades'   # fichier d'Ubuntu, absent de ce conteneur
if passage -e base_logiciels_artcraft=true -e '{"base_artcraft_applications": [{"nom": "absent", "paquet": "absent", "version": "1", "url": "http://127.0.0.1:9/absent.deb", "sha256": "00"}]}' > "$travail/r1.txt" 2>&1; then ko "témoin : le rôle n'a pas échoué"; else r="$(grep -B40 -E '^(fatal|failed):' "$travail/r1.txt" | grep '^TASK' | tail -1 || true)"
  grep "Vérifier les épinglages" <<< "$r" >/dev/null && ok "témoin : le rôle échoue sur ArtCraft (${r%%]*}])" || ko "témoin : échec ailleurs : ${r:-inconnu} $(grep -E 'ERROR|fatal|failed' "$travail/r1.txt" | head -3)"; fi
for f in /etc/apt/apt.conf.d/50unattended-upgrades /etc/systemd/system.conf.d/90-fullclear-arret.conf /etc/default/grub.d/90-fullclear-console.cfg \
  /etc/skel/.config/gnome-initial-setup-done /etc/update-manager/release-upgrades.d/90-fullclear.cfg /usr/local/sbin/fullclear-ansible-pull /etc/fullclear/poste.yml; do
  dans test -s "$f" && ok "posé malgré l'échec : $f" || ko "absent : $f"
done
dans grep -q "Full Clear\|Écrit par" /etc/apt/apt.conf.d/50unattended-upgrades && ok "mises à jour de sécurité : notre réglage" || ko "mises à jour de sécurité : réglage d'Ubuntu"
dans systemctl is-enabled -q fullclear-ansible-pull.timer && ok "mise à jour signée : timer en marche" || ko "mise à jour signée : timer absent"
[ "$(dans systemctl show -p DefaultTimeoutStopUSec --value)" = 10s ] && ok "systemd a relu nos réglages (arrêt en 10 s)" || ko "systemd n'a pas relu : $(dans systemctl show -p DefaultTimeoutStopUSec --value)"
passage -e base_logiciels_artcraft=false > "$travail/r2.txt" 2>&1 && ok "passage suivant sans l'échec : complet" || { ko "passage suivant"; grep -E "fatal|msg" "$travail/r2.txt" | head -4; }
passage -e base_logiciels_artcraft=false > "$travail/r3.txt" 2>&1; grep -Eq 'changed=0 .*failed=0' "$travail/r3.txt" && ok "encore un passage : sans changement" || { ko "passage de plus"; grep -B3 "^changed:" "$travail/r3.txt" | grep TASK | head -5; }
echo
if [ "$echecs" -eq 0 ]; then echo "Essai de l'ordre du rôle : tous les contrôles sont passés."; else echo "Essai de l'ordre du rôle : $echecs contrôle(s) en échec."; fi
exit "$echecs"
