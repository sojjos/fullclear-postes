#!/usr/bin/env bash
# Essai du contrôle de comportement polkit de verifier-poste.sh (section « Polkit (tous les postes) »), dans un
# conteneur Ubuntu 26.04 avec systemd et polkit, NetworkManager installé (ses actions existent) :
#  1. poste normal : le contrôle passe (témoin root autorisé, trois refus pour l'employé) ;
#  2. règle piège (préfixe d'action dans une variable, « sudo || compte de l'employé ») : le contrôle ÉCHOUE ;
#  3. compte de l'employé absent : le contrôle ÉCHOUE (pas de faux vert).
# À lancer depuis postes/poste. Variables : IMAGE_UBUNTU, CA_PROXY, CGROUP_HOTE.
set -euo pipefail
echecs=0
ok() { echo "  OK    $1"; }
ko() { echo "  ÉCHEC $1"; echecs=$((echecs + 1)); }
trap 'docker rm -f poste-pk >/dev/null 2>&1 || true' EXIT
dans() { docker exec -i poste-pk "$@"; }
image=fullclear/poste-essai
docker build -q -t "$image" --build-arg IMAGE="${IMAGE_UBUNTU:-public.ecr.aws/ubuntu/ubuntu:26.04}" -f tests/Dockerfile.poste-essai tests >/dev/null
docker rm -f poste-pk >/dev/null 2>&1 || true
docker run -d --name poste-pk --privileged --cgroupns=host -v "${CGROUP_HOTE:-/sys/fs/cgroup}:/sys/fs/cgroup:rw" \
  --tmpfs /run --tmpfs /run/lock "$image" >/dev/null
sleep 4
[ -z "${CA_PROXY:-}" ] || docker cp "$CA_PROXY" poste-pk:/usr/local/share/ca-certificates/proxy-essai.crt
dans bash -c 'update-ca-certificates >/dev/null 2>&1; apt-get update -qq >/dev/null 2>&1
  DEBIAN_FRONTEND=noninteractive apt-get install -y -qq --no-install-recommends network-manager >/dev/null 2>&1
  printf "[keyfile]\nunmanaged-devices=*\n" > /etc/NetworkManager/conf.d/99-essai.conf; id testeur >/dev/null 2>&1 || useradd -m -s /bin/bash testeur'
# Seulement la section polkit de verifier-poste.sh (avec ses fonctions ok, ko, test_).
debut=$(grep -n '^# Contrôle de COMPORTEMENT' tests/verifier-poste.sh | cut -d: -f1)
# Jusqu'au titre de section suivant, quel qu'il soit : une section ajoutée ensuite ne casse pas l'essai.
fin=$(awk -v d="$debut" 'NR > d && /^echo "[^ ]/ { print NR; exit }' tests/verifier-poste.sh)
[ -n "$debut" ] && [ -n "$fin" ] || { echo "section polkit de verifier-poste introuvable"; exit 1; }
{ sed -n '1,/^test_()/p' tests/verifier-poste.sh | grep -E '^(ok|ko|test_)\(\)|^echecs=|^set '; sed -n "${debut},$((fin - 1))p" tests/verifier-poste.sh; } > /tmp/section-polkit-$$.sh
docker cp /tmp/section-polkit-$$.sh poste-pk:/root/section.sh; rm -f /tmp/section-polkit-$$.sh
grep -q '^test_()' <(dans cat /root/section.sh) || { echo "fonctions de verifier-poste introuvables"; exit 1; }

dans bash /root/section.sh > /tmp/pk1-$$.txt 2>&1 || true
grep -q "ÉCHEC" /tmp/pk1-$$.txt && { ko "poste normal : échec inattendu"; cat /tmp/pk1-$$.txt; } || \
  { [ "$(grep -c 'OK    polkit refuse à un employé' /tmp/pk1-$$.txt)" = 3 ] && ok "poste normal : témoin root, trois refus pour l'employé" || { ko "poste normal : refus manquants"; cat /tmp/pk1-$$.txt; }; }

dans bash -c 'printf "var a = \"org.freedesktop.\";\npolkit.addRule(function(action, subject) { if (action.id.indexOf(a) == 0 && (subject.isInGroup(\"sudo\") || subject.user == \"testeur\")) return polkit.Result.YES; });\n" > /etc/polkit-1/rules.d/99-piege.rules; sleep 2'
dans bash /root/section.sh > /tmp/pk2-$$.txt 2>&1 || true
[ "$(grep -c 'ÉCHEC polkit refuse à un employé' /tmp/pk2-$$.txt)" = 3 ] && ok "règle piège (variable et « ou ») : les trois refus passent en échec" || { ko "règle piège non vue"; cat /tmp/pk2-$$.txt; }
dans rm -f /etc/polkit-1/rules.d/99-piege.rules; sleep 2

dans env FC_COMPTE_EMPLOYE=compte-absent bash /root/section.sh > /tmp/pk3-$$.txt 2>&1 || true
grep -q "ÉCHEC processus de l'employé" /tmp/pk3-$$.txt && ! grep -q "OK    polkit refuse" /tmp/pk3-$$.txt \
  && ok "compte de l'employé absent : échec, aucun faux vert" || { ko "compte absent : faux vert"; cat /tmp/pk3-$$.txt; }
rm -f /tmp/pk1-$$.txt /tmp/pk2-$$.txt /tmp/pk3-$$.txt

echo
if [ "$echecs" -eq 0 ]; then echo "Essai polkit employé : tous les contrôles sont passés."; else echo "Essai polkit employé : $echecs contrôle(s) en échec."; fi
exit "$echecs"
