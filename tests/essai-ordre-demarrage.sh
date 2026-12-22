#!/usr/bin/env bash
# Essai de l'ordre des unités au démarrage : le service du premier démarrage ne doit pas bloquer l'écran de
# connexion (interblocage vu sur la Surface : premier démarrage After=plymouth-quit-wait, qui attend que l'écran
# de connexion ferme Plymouth, alors que l'écran de connexion attend le premier démarrage).
# Conteneur Ubuntu 26.04 avec systemd : faux plymouth-quit-wait (attend que le « gestionnaire d'affichage » ait
# démarré, comme le vrai attend qu'il ferme Plymouth), faux display-manager, vraie unité du premier démarrage
# (seule la commande est remplacée). On démarre les trois ensemble, comme multi-user.target au démarrage.
# Contrôle témoin : la même chose avec l'ancien ordre (After=plymouth-quit-wait) doit bloquer.
# À lancer depuis postes/poste. Variables : IMAGE_UBUNTU, CGROUP_HOTE.
set -euo pipefail
echecs=0
ok() { echo "  OK    $1"; }
ko() { echo "  ÉCHEC $1"; echecs=$((echecs + 1)); }
travail="$(mktemp -d)"
trap 'rm -rf "$travail"; docker rm -f poste-ordre >/dev/null 2>&1 || true' EXIT
image="fullclear/poste-essai"
docker build -q -t "$image" --build-arg IMAGE="${IMAGE_UBUNTU:-public.ecr.aws/ubuntu/ubuntu:26.04}" -f tests/Dockerfile.poste-essai tests >/dev/null
unite=premier-demarrage/fullclear-premier-demarrage.service

grep -E '^(After|Wants|Requires)=' "$unite" | grep -q 'plymouth-quit-wait' && ko "l'unité attend encore plymouth-quit-wait" || ok "l'unité n'attend pas plymouth-quit-wait"
grep -q '^Before=display-manager.service' "$unite" && ok "toujours avant l'écran de connexion (questions sur la console 8 d'abord)" || ko "Before=display-manager"
grep -q '^ExecStartPre=-/usr/bin/plymouth quit' "$unite" && ok "ferme lui-même l'écran de démarrage" || ko "plymouth quit"
grep -qx 'TTYPath=/dev/tty8' "$unite" && grep -qx 'ExecStartPre=-/usr/bin/chvt 8' "$unite" \
  && ok "écran sur la console 8 (messages du système, cloud-init compris, laissés sur la console 1)" || ko "console du premier démarrage"
# Aucune unité Full Clear placée avant l'écran de connexion ne peut attendre sans fin.
bloquantes=0
for f in $(grep -rlE '^Before=.*(display-manager|gdm|lightdm)' --include='*.service' .); do
  t="$(sed -n 's/^TimeoutStartSec=//p' "$f" | tail -1)"
  case "$t" in ""|infinity|0) ko "$f : avant l'écran de connexion sans délai maximal (TimeoutStartSec=${t:-défaut})"; bloquantes=1 ;; esac
done
[ "$bloquantes" = 0 ] && ok "unités avant l'écran de connexion : toutes avec un délai maximal (TimeoutStartSec)"
grep -q '^Before=' plymouth/fullclear-repli-ecran-demarrage.service hors-ligne/fullclear-finalisation.service pull/fullclear-ansible-pull.service hors-ligne/fullclear-wifi-console.service \
  && ko "un service Full Clear d'arrière-plan passe avant l'écran de connexion" || ok "repli plymouth, finalisation, mise à jour, menu Wi-Fi : jamais avant l'écran de connexion"

docker rm -f poste-ordre >/dev/null 2>&1 || true
docker run -d --name poste-ordre --privileged --cgroupns=host -v "${CGROUP_HOTE:-/sys/fs/cgroup}:/sys/fs/cgroup:rw" \
  --tmpfs /run --tmpfs /run/lock "$image" >/dev/null
sleep 4
docker cp "$unite" poste-ordre:/etc/systemd/system/fullclear-premier-demarrage.service
sed 's/^After=\(.*\)$/After=\1 plymouth-quit-wait.service/' "$unite" > "$travail/ancien.service"
docker cp "$travail/ancien.service" poste-ordre:/root/ancien.service
docker exec -i poste-ordre bash -s <<'SH'
set -e
mkdir -p /etc/fullclear /etc/systemd/system/fullclear-premier-demarrage.service.d
touch /etc/fullclear/premier-demarrage
# Seule la commande change : pas de tty1 ni de Plymouth dans le conteneur.
printf '[Service]\nExecStartPre=\nExecStart=\nExecStart=/bin/true\nStandardInput=null\nStandardOutput=journal\nStandardError=journal\nTTYPath=\n' \
  > /etc/systemd/system/fullclear-premier-demarrage.service.d/essai.conf
printf '[Unit]\nDescription=faux plymouth-quit-wait\n[Service]\nType=oneshot\nExecStart=/bin/sh -c "while [ ! -e /run/ecran-connexion ]; do sleep 1; done"\nTimeoutStartSec=infinity\n' \
  > /etc/systemd/system/plymouth-quit-wait.service
printf '[Unit]\nDescription=faux plymouth-start\n[Service]\nType=oneshot\nExecStart=/bin/true\n' > /etc/systemd/system/plymouth-start.service
printf '[Unit]\nDescription=faux écran de connexion\n[Service]\nType=oneshot\nRemainAfterExit=yes\nExecStart=/bin/touch /run/ecran-connexion\n' \
  > /etc/systemd/system/display-manager.service
printf '[Unit]\nDescription=démarrage simulé\nWants=fullclear-premier-demarrage.service plymouth-quit-wait.service plymouth-start.service display-manager.service\n' \
  > /etc/systemd/system/fc-demarrage.target
systemctl daemon-reload
SH
demarrer() {  # attend au plus 20 s l'écran de connexion
  docker exec poste-ordre bash -c 'rm -f /run/ecran-connexion; systemctl stop display-manager plymouth-quit-wait fullclear-premier-demarrage >/dev/null 2>&1 || true
    systemctl reset-failed >/dev/null 2>&1 || true; touch /etc/fullclear/premier-demarrage
    systemctl start --no-block fc-demarrage.target
    for _ in $(seq 20); do systemctl is-active -q display-manager && exit 0; sleep 1; done; exit 1'
}
if demarrer; then ok "nouvel ordre : l'écran de connexion démarre (premier démarrage passé avant)"; else ko "nouvel ordre : interblocage"; docker exec poste-ordre systemctl list-jobs --no-pager; fi
docker exec poste-ordre bash -c 'systemctl show -p ExecMainExitTimestampMonotonic --value fullclear-premier-demarrage; systemctl show -p ExecMainStartTimestampMonotonic --value display-manager' > "$travail/t.txt"
pd="$(sed -n 1p "$travail/t.txt")"; dm="$(sed -n 2p "$travail/t.txt")"
[ "${pd:-0}" -gt 0 ] && [ "$pd" -le "$dm" ] && ok "premier démarrage avant l'écran de connexion" || ko "ordre premier démarrage / écran de connexion ($pd / $dm)"
# Premier démarrage qui ne finit jamais (personne au clavier, script bloqué) : au bout de TimeoutStartSec (ici 5 s au
# lieu de 60 min), systemd l'arrête et l'écran de connexion démarre quand même.
docker exec poste-ordre bash -c 'printf "[Service]\nExecStart=\nExecStart=/bin/sleep infinity\nTimeoutStartSec=5s\n" > /etc/systemd/system/fullclear-premier-demarrage.service.d/zz-bloque.conf; systemctl daemon-reload'
if demarrer; then ok "premier démarrage bloqué : arrêté au bout du délai, l'écran de connexion démarre quand même"; else ko "premier démarrage bloqué : écran de connexion jamais démarré"; fi
docker exec poste-ordre bash -c 'rm -f /etc/systemd/system/fullclear-premier-demarrage.service.d/zz-bloque.conf; systemctl daemon-reload'
docker exec poste-ordre bash -c 'cp /root/ancien.service /etc/systemd/system/fullclear-premier-demarrage.service; systemctl daemon-reload'
if demarrer; then ko "témoin : l'ancien ordre aurait dû bloquer (l'essai ne prouve rien)"; else ok "témoin : l'ancien ordre bloque bien (interblocage reproduit)"; fi

echo
if [ "$echecs" -eq 0 ]; then echo "Essai ordre de démarrage : tous les contrôles sont passés."; else echo "Essai ordre de démarrage : $echecs contrôle(s) en échec."; fi
exit "$echecs"
