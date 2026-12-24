#!/usr/bin/env bash
# Panne des dépôts qui ne sont pas d'Ubuntu (tasks/depots-tiers.yml, cle-depot.yml) : Chrome et Tailscale, avec leurs
# vrais dépôts, leurs vraies tâches et un poste déjà équipé (Claude : essai-claude-bureau.sh, même mécanisme).
# Une panne ne désinstalle et n'arrête rien, surtout pas le VPN ; une panne d'Ubuntu, elle, arrête toujours le rôle.
# À lancer depuis postes/poste. Variables : IMAGE_UBUNTU, CA_PROXY, CGROUP_HOTE.
set -euo pipefail
echecs=0
ok() { echo "  OK    $1"; }
ko() { echo "  ÉCHEC $1"; echecs=$((echecs + 1)); }
travail="$(mktemp -d)"
racine="$PWD"
trap 'rm -rf "$travail"; docker rm -f poste-dt >/dev/null 2>&1 || true' EXIT
dans() { docker exec -i poste-dt "$@"; }
image_poste=fullclear/poste-essai
docker build -q -t "$image_poste" --build-arg IMAGE="${IMAGE_UBUNTU:-public.ecr.aws/ubuntu/ubuntu:26.04}" -f tests/Dockerfile.poste-essai tests >/dev/null
docker rm -f poste-dt >/dev/null 2>&1 || true
docker run -d --name poste-dt --privileged --cgroupns=host -v "${CGROUP_HOTE:-/sys/fs/cgroup}:/sys/fs/cgroup:rw" \
  --tmpfs /run --tmpfs /run/lock "$image_poste" >/dev/null
sleep 3
if [ -n "${CA_PROXY:-}" ]; then
  docker cp -q "$CA_PROXY" poste-dt:/usr/local/share/ca-certificates/proxy-essai.crt; dans update-ca-certificates >/dev/null 2>&1
fi
dans mkdir -p /etc/fullclear
printf '[postes]\nposte-dt ansible_connection=community.docker.docker ansible_python_interpreter=/usr/bin/python3\n' > "$travail/inv.ini"
# Même ordre que le rôle : question aux dépôts, une tâche apt d'Ubuntu qui relit les listes, Chrome et le VPN, puis la remise
# des sources (« always » de site.yml, poste-local.yml et poste-pull.yml), même après un échec.
cat > "$travail/jeu.yml" <<'JEU'
- hosts: postes
  gather_facts: true
  tasks:
    - block:
        - ansible.builtin.include_role: { name: base, tasks_from: depots-tiers.yml }
        - name: Couper un dépôt après la question
          ansible.builtin.shell: "echo '127.0.0.1 {{ coupe_apres }}' >> /etc/hosts"
          when: coupe_apres | default('') | length > 0
        - name: Installer un paquet Ubuntu, listes relues
          ansible.builtin.apt: { name: tree, update_cache: true, update_cache_retries: 2 }
          when: coupe_apres | default('') | length == 0
          changed_when: false
        - name: Noter les sources pendant le passage
          ansible.builtin.shell: "cd /etc/apt/sources.list.d; grep -H '^Enabled' google-chrome.sources tailscale.sources > /run/pendant; true"
          changed_when: false
        - name: Échouer après la pause
          ansible.builtin.fail: { msg: "échec voulu" }
          when: echec_voulu | default(false) | bool
        - ansible.builtin.include_role: { name: base, tasks_from: chrome.yml }
        - ansible.builtin.include_role: { name: base, tasks_from: vpn.yml }
        - ansible.builtin.include_role: { name: base, tasks_from: depots-bilan.yml }
      always:
        - ansible.builtin.include_role: { name: base, tasks_from: depots-remise.yml }
JEU
jouer() { (cd ansible && ANSIBLE_ROLES_PATH=roles ansible-playbook -i "$travail/inv.ini" "$travail/jeu.yml" -e base_racine="$racine" -e base_claude_bureau=false \
  -e base_vpn_serveur=https://vpn.essai.invalid "$@" 2>&1); }
couper() { dans sh -c "echo '127.0.0.1 $1' >> /etc/hosts"; }
retablir() { dans sh -c 'sed "/^127.0.0.1 [a-z.]*\.\(com\|be\)$/d" /etc/hosts > /run/h && cat /run/h > /etc/hosts'; }
pendant() { dans grep -q "^$1.sources:Enabled: no" /run/pendant; }
en_pause() { dans grep -qs "^Enabled: no" /etc/apt/sources.list.d/google-chrome.sources /etc/apt/sources.list.d/tailscale.sources; }
listes() { dans sh -c "ls /var/lib/apt/lists/ | grep -q '^$1.*Packages'"; }
active() { dans sed -n 's/^Enabled: //p' "/etc/apt/sources.list.d/$1.sources"; }
pose() { dans sh -c 'for p in google-chrome-stable tailscale; do dpkg-query -W -f="\${Status} \${Version}\n" $p; done; sha256sum /usr/share/keyrings/google-chrome.gpg /usr/share/keyrings/tailscale-archive-keyring.gpg; systemctl is-enabled tailscaled fullclear-vpn-inscription fullclear-vpn-controle.timer; systemctl show -p MainPID --value tailscaled' 2>&1; }
telecharge() { grep -A1 "Télécharger la clé du dépôt ($2)" "$1" | grep "^ok:" >/dev/null; }
verifier() { docker cp -q tests/verifier-poste.sh poste-dt:/root/verifier-poste.sh; dans bash -c 'SANS_SSSD=1 bash /root/verifier-poste.sh' > "$1" 2>&1 || true; }
erreur() { grep -E "fatal|msg" "$1" | head -4 | cut -c1-300 || true; }

echo "Poste neuf, les deux dépôts en panne"
couper dl.google.com; couper pkgs.tailscale.com
jouer > "$travail/n1.txt" && dans dpkg -s tree >/dev/null 2>&1 && dans sh -c '! dpkg -s google-chrome-stable && ! command -v tailscale && ! ls /etc/apt/sources.list.d/google-chrome.sources /etc/apt/sources.list.d/tailscale.sources' >/dev/null 2>&1 \
  && ok "le rôle va au bout, les deux logiciels attendent, aucune source à moitié posée" || { ko "poste neuf en panne"; erreur "$travail/n1.txt"; }
# « -e base_claude_bureau=false » donne du texte, pas un booléen.
grep "Demander au dépôt" "$travail/n1.txt" | grep "(claude)" >/dev/null && ko "logiciel coupé (« false » en texte) : son dépôt est quand même interrogé" || ok "logiciel coupé (« false » en texte) : son dépôt n'est pas interrogé"
retablir
echo "Retour des dépôts"
jouer > "$travail/n2.txt" && pose > "$travail/avant.txt" && [ "$(grep -c "install ok installed" "$travail/avant.txt")" = 2 ] && ok "Chrome et Tailscale installés au passage suivant" || { ko "installation"; erreur "$travail/n2.txt"; }
jouer > "$travail/n3.txt"; grep -Eq 'changed=0 .*failed=0' "$travail/n3.txt" && ok "second passage sans changement" || { ko "second passage"; grep -B3 "^changed" "$travail/n3.txt" | head; }
# Le paquet de Tailscale apporte la même clé, datée de 2023 : relue une fois (passage ci-dessus), puis plus.
jouer > "$travail/n4.txt"; grep -q "Télécharger la clé du dépôt (chrome)" "$travail/n4.txt" || ko "tâche de la clé introuvable"
telecharge "$travail/n4.txt" chrome || telecharge "$travail/n4.txt" tailscale && ko "clés retéléchargées" || ok "clés en place : pas retéléchargées"

for cas in "dl.google.com google-chrome Chrome chrome" "pkgs.tailscale.com tailscale Tailscale tailscale"; do
  # shellcheck disable=SC2086
  set -- $cas; echo "Panne de $1, poste déjà équipé"
  pose > "$travail/avant.txt"; couper "$1"
  jouer > "$travail/p.txt" && ok "le rôle va au bout" || { ko "rôle arrêté"; erreur "$travail/p.txt"; }
  pendant "$2" && ! en_pause && [ "$(dans cat /run/fullclear/depots-muets)" = "$4" ] && ok "source en pause pendant le passage seulement, dépôt muet noté" || ko "pause ($(dans cat /run/pendant /run/fullclear/depots-muets))"
  pose > "$travail/apres.txt"; cmp -s "$travail/avant.txt" "$travail/apres.txt" && ok "rien de désinstallé ni d'arrêté : versions, clés, services du VPN et tailscaled (même processus) inchangés" || { ko "état changé"; diff "$travail/avant.txt" "$travail/apres.txt"; }
  listes "$1" && ko "témoin : listes encore là, la suite ne prouverait rien" || true
  jouer -e echec_voulu=true > "$travail/p2.txt" && ko "échec voulu" || { pendant "$2" && ! en_pause && ok "rôle en échec après la pause : source remise aussi" || ko "source en pause après un échec"; }
  retablir
  dans sh -c 'printf "APT::Periodic::Enable \"1\";\nAPT::Periodic::Update-Package-Lists \"1\";\n" > /etc/apt/apt.conf.d/zz-essai; rm -f /var/lib/apt/periodic/*; systemctl start apt-daily.service' >/dev/null 2>&1 || true
  listes "$1" && ok "dépôt revenu : repris par les mises à jour quotidiennes d'Ubuntu (apt-daily), sans nouveau passage" || ko "apt-daily ne reprend pas $1"
  dans sh -c 'printf "base_vpn_actif: true\n" > /etc/fullclear/poste.yml'
  dans touch -d "9 days ago" "/var/lib/fullclear/depots-tiers/$4"; verifier "$travail/v.txt"
  grep "ÉCHEC dépôt de $3 pas lu depuis 9 jours" "$travail/v.txt" >/dev/null && [ "$(sed -n '/^Dépôts tiers$/,/^Google Chrome$/p' "$travail/v.txt" | grep -c ÉCHEC)" = 1 ] && ok "verifier-poste : dépôt pas lu depuis plus de 7 jours, un échec" || { ko "verifier-poste (7 jours)"; sed -n '/^Dépôts tiers$/,/^Google Chrome$/p' "$travail/v.txt"; }
  dans sed -i 's/^Enabled: .*/Enabled: no/' "/etc/apt/sources.list.d/$2.sources"; dans grep -q '^Enabled: no' "/etc/apt/sources.list.d/$2.sources" || dans sed -i '0,/^Types:/s//Enabled: no\nTypes:/' "/etc/apt/sources.list.d/$2.sources"
  verifier "$travail/v.txt"; grep "ÉCHEC source de $3 en pause" "$travail/v.txt" >/dev/null && ok "verifier-poste : source restée en pause (passage coupé net), un échec" || ko "verifier-poste (pause)"
  jouer > "$travail/p3.txt" && ! en_pause && listes "$1" && verifier "$travail/v.txt" && ! sed -n '/^Dépôts tiers$/,/^Google Chrome$/p' "$travail/v.txt" | grep ÉCHEC >/dev/null && ok "passage suivant : source remise, dépôt lu, plus d'échec" || { ko "retour"; erreur "$travail/p3.txt"; }
done
jouer > "$travail/p4.txt"; grep -Eq 'changed=0 .*failed=0' "$travail/p4.txt" && ok "ensuite, passage sans changement" || { ko "passage final"; grep -B3 "^changed" "$travail/p4.txt" | head; }

echo "Coupure d'un instant : pas une panne"
couper dl.google.com; (sleep 25; retablir) & remise=$!
jouer > "$travail/b.txt" && grep "FAILED - RETRYING" "$travail/b.txt" >/dev/null && ! pendant google-chrome && ! dans grep -q chrome /run/fullclear/depots-muets && ok "coupure de 25 s : dépôt redemandé, lu, pas écarté" || { ko "coupure d'un instant"; erreur "$travail/b.txt"; }
wait "$remise" || true

echo "Dépôt qui lâche entre la question et l'installation"
jouer -e coupe_apres=dl.google.com > "$travail/l.txt" && dans dpkg -s google-chrome-stable >/dev/null 2>&1 && dans grep -q chrome /run/fullclear/depots-muets && ! en_pause && ok "traité comme une panne, le rôle va au bout" || { ko "panne en cours de route"; erreur "$travail/l.txt"; }
retablir; jouer > /dev/null || ko "passage après la panne en cours de route"

echo "Sous-clé nouvelle : trousseau en place sans la clé qui signe aujourd'hui"
trousseau=/usr/share/keyrings/google-chrome.gpg; dans cp "$trousseau" /run/bonne.gpg
dans sh -c 'export GNUPGHOME=/run/v; rm -rf $GNUPGHOME; mkdir -m 700 $GNUPGHOME; gpg -q --import /run/bonne.gpg; gpg --export-filter "drop-subkey=key_algo -gt 0" --export > /usr/share/keyrings/google-chrome.gpg' >/dev/null 2>&1
dans sh -c 'LC_ALL=C apt-get update 2>&1 | grep -q "NO_PUBKEY"' && ok "témoin : apt refuse la signature avec l'ancien trousseau" || ko "témoin de la sous-clé"
jouer > "$travail/s.txt" && dans sh -c 'LC_ALL=C apt-get update 2>&1 | grep -c "NO_PUBKEY" | grep -qx 0' && ! dans grep -q chrome /run/fullclear/depots-muets && ok "clé relue tout de suite (elle avait moins de 30 jours) : le passage va au bout" || { ko "sous-clé nouvelle"; erreur "$travail/s.txt"; }

echo "Dépôt altéré : pas une panne"
# Faux dl.google.com dans le conteneur, avec une autorité d'essai : vrai InRelease modifié, puis vrai InRelease et listes fausses.
dans sh -c 'cd /run; openssl req -x509 -newkey rsa:2048 -nodes -days 2 -subj "/CN=dl.google.com" -addext "subjectAltName=DNS:dl.google.com" -addext "keyUsage=critical,keyCertSign,digitalSignature" -keyout f.key -out f.crt 2>/dev/null; cp f.crt /usr/local/share/ca-certificates/faux.crt; update-ca-certificates >/dev/null 2>&1
  python3 -c "import urllib.request; open(\"/run/InRelease\",\"wb\").write(urllib.request.urlopen(\"https://dl.google.com/linux/chrome-stable/deb/dists/stable/InRelease\").read())"'
dans tee /run/faux.py >/dev/null <<'PY'
import http.server, os, ssl, time
class R(http.server.BaseHTTPRequestHandler):
    protocol_version = "HTTP/1.1"
    def do_GET(self):
        d = None
        if self.path.endswith("/InRelease"):
            d = open("/run/InRelease", "rb").read()
            if os.path.exists("/run/altere"):
                d = d.replace(b"Origin: Google", b"Origin: Gougle", 1)
        elif "/binary-" in self.path:
            d = b"listes fausses\n"
        self.send_response(200 if d else 404); self.send_header("Content-Length", str(len(d or b""))); self.end_headers()
        if self.command != "GET": return
        if d and os.path.exists("/run/goutte"):
            try:
                for o in d: self.wfile.write(bytes([o])); time.sleep(5)
            except OSError: pass
            return
        self.wfile.write(d or b"")
    do_HEAD = do_GET
    def log_message(self, *a): pass
c = ssl.SSLContext(ssl.PROTOCOL_TLS_SERVER); c.load_cert_chain("/run/f.crt", "/run/f.key")
s = http.server.ThreadingHTTPServer(("127.0.0.1", 443), R); s.socket = c.wrap_socket(s.socket, server_side=True); s.serve_forever()
PY
docker exec -d poste-dt python3 /run/faux.py; couper dl.google.com; sleep 2
dans python3 -c 'import urllib.request as u; u.urlopen("https://dl.google.com/linux/chrome-stable/deb/dists/stable/InRelease").read()' 2>/dev/null && ok "témoin : le faux dépôt répond" || ko "faux dépôt en panne"
# Un octet toutes les 5 s : jamais silencieux, donc aucun délai d'apt ne se déclenche.
somme() { dans sh -c 'cd /var/lib/apt/lists; ls dl.google.com*InRelease dl.google.com*Packages* && cat dl.google.com*InRelease dl.google.com*Packages* | sha256sum'; }
programmes_apt() { dans ps -eo user,pid,args | grep -E "[ /](apt-get |apt/methods/)" || true; }
# D'abord la commande du rôle seule, arrêtée après 20 s au lieu de 300 : ce que laisse un arrêt.
lecture="$(python3 -I -c 'import re, sys; print(re.search(r"\$\((timeout -k 10 300 apt-get update .*?) 2>&1\)", open(sys.argv[1], encoding="utf-8").read(), re.S).group(1)
  .replace(" 300 ", " 20 ").replace("{{ base_depot_source }}", "/etc/apt/sources.list.d/google-chrome.sources"))' ansible/roles/base/tasks/depot-lire.yml)"
avant="$(somme)" || ko "témoin : listes de Chrome absentes"
dans touch /run/goutte; r=0; dans bash -c "$lecture" > "$travail/g0.txt" 2>&1 || r=$?
[ "$r" = 124 ] && ok "un octet toutes les 5 s : apt arrêté par la durée maximale" || ko "apt pas arrêté par la durée maximale (code $r)"
[ "$(somme)" = "$avant" ] && ok "apt arrêté : anciennes listes intactes" || ko "listes changées par l'arrêt"
[ -z "$(programmes_apt)" ] && dans flock -n /var/lib/apt/lists/lock true && dans apt-get check >/dev/null 2>&1 && ok "apt arrêté : aucun programme d'apt ne reste, aucun verrou, apt sain" || { ko "reste d'apt après l'arrêt"; programmes_apt; }
debut=$(date +%s)
if (export -f jouer; export travail racine; timeout 500 bash -c jouer) > "$travail/g.txt"; then
  ok "goutte-à-goutte : le passage va au bout en $(( $(date +%s) - debut )) s"
  pendant google-chrome && ! en_pause && dans grep -q chrome /run/fullclear/depots-muets && dans test ! -e /run/fullclear/depots-refuses && ok "goutte-à-goutte : traité comme une panne, source en pause pendant le passage seulement" || ko "goutte-à-goutte : état du dépôt"
else ko "goutte-à-goutte : passage bloqué"; erreur "$travail/g.txt"; dans pkill -x apt-get || true; fi
dans rm -f /run/goutte
for cas in "signature invalide:touch /run/altere:signatures were invalid|BADSIG" "fichier altéré:rm -f /run/altere /var/lib/apt/lists/dl.google.com*:Hash Sum mismatch|unexpected size"; do
  IFS=: read -r quoi prepa attendu <<< "$cas"; dans sh -c "$prepa"
  if jouer > "$travail/a.txt"; then ko "$quoi : pris pour une panne"
  elif grep -E "^fatal.*un dépôt a été refusé.*chrome : .*($attendu)" "$travail/a.txt" >/dev/null && dans grep -Eq "^chrome : .*($attendu)" /run/fullclear/depots-refuses && ! en_pause && pendant google-chrome \
    && grep -A1 "Écrire le serveur du VPN" "$travail/a.txt" | grep "^ok:" >/dev/null && dans dpkg -s google-chrome-stable >/dev/null 2>&1; then ok "$quoi : dépôt écarté pendant le passage, le reste du rôle appliqué, puis échec avec le message d'apt ; source remise, Chrome gardé"
  else ko "$quoi"; erreur "$travail/a.txt"; dans cat /run/pendant; fi
done
dans pkill -f faux.py || true; retablir; dans sh -c 'rm /usr/local/share/ca-certificates/faux.crt; update-ca-certificates --fresh' >/dev/null 2>&1
jouer > /dev/null && ok "dépôt normal de nouveau : passage réussi" || ko "après le dépôt altéré"

echo "Panne des dépôts d'Ubuntu : jamais masquée"
sources() { dans sh -c 'cat /etc/apt/sources.list /etc/apt/sources.list.d/ubuntu.sources 2>/dev/null | sha256sum'; }
avant="$(sources)"; couper archive.ubuntu.com; couper security.ubuntu.com
dans rm -f /var/lib/apt/periodic/update-success-stamp
jouer > "$travail/u.txt" && ko "panne d'Ubuntu passée sous silence" || ok "le rôle s'arrête"
[ "$(sources)" = "$avant" ] && ! dans grep -qs "^Enabled: no" /etc/apt/sources.list.d/ubuntu.sources /etc/apt/sources.list.d/google-chrome.sources /etc/apt/sources.list.d/tailscale.sources && ok "aucune source mise en pause à sa place" || ko "source en pause pendant une panne d'Ubuntu"
# Même panne, mais vue par la tâche qui installe Chrome (secours de depot-tiers-echec.yml).
jouer -e coupe_apres=archive.ubuntu.com > "$travail/u2.txt" && ko "panne d'Ubuntu prise pour une panne de Chrome" || { ! dans grep -q "^Enabled: no" /etc/apt/sources.list.d/google-chrome.sources && ok "pas prise pour une panne de Chrome" || ko "Chrome mis en pause pour une panne d'Ubuntu"; }
retablir

echo "Clé d'une autre empreinte, et clé attendue cachée comme sous-clé dans celle d'un intrus"
for cas in "chrome google-chrome google-chrome EB4C1BFD4F042F6DDDCCEC917721F63BD38B4796" "vpn tailscale-archive-keyring tailscale 2596A99EAAB33821893C0A79458CA832957F5868"; do
  set -- $cas; trousseau="/usr/share/keyrings/$2.gpg"; source_="/etc/apt/sources.list.d/$3.sources"
  dans cp "$trousseau" /run/bonne.gpg; dans cat "$trousseau" > "$travail/bonne.gpg"
  python3 tests/cle-piegee.py "$travail/bonne.gpg" "$travail/piege.gpg"; dans tee /run/piege.gpg < "$travail/piege.gpg" >/dev/null
  python3 tests/cle-piegee.py - "$travail/intrus.gpg"
  dans tee /run/intrus.gpg < "$travail/intrus.gpg" >/dev/null
  dans gpg --show-keys --with-colons /run/piege.gpg 2>/dev/null > "$travail/piege.txt" || true
  [ "$(grep -c "^pub:" "$travail/piege.txt")" = 1 ] && grep -q "^fpr:::::::::$4:" "$travail/piege.txt" && ok "$1, témoin : la clé piégée affiche bien l'empreinte attendue" || ko "clé piégée mal fabriquée ($1)"
  # Même règle dans la fabrication de l'ISO (outils/preparer-paquets.sh), sa vraie fonction.
  (eval "$(grep "cle_attendue() {" outils/preparer-paquets.sh)"; dans gpg --show-keys --with-colons /run/bonne.gpg 2>/dev/null > "$travail/bonne.txt" || true; cle_attendue "$travail/bonne.txt" "$4" && ! cle_attendue "$travail/piege.txt" "$4") \
    && ok "$1, fabrication de l'ISO : bonne clé acceptée, clé piégée refusée" || ko "fabrication de l'ISO ($1)"
  for k in intrus piege; do
    dans rm -f /run/fullclear/depots-refuses
    # Source retirée avec la clé : poste neuf.
    dans rm -f "$trousseau" "$source_"
    if jouer -e "base_$1_cle_url=file:///run/$k.gpg" > "$travail/i.txt"; then ko "clé $k acceptée ($1)"
    elif dans test ! -e "$trousseau" && dans test ! -e "$source_" && dans grep -q "clé d'une autre empreinte" /run/fullclear/depots-refuses && grep "^fatal.*un dépôt a été refusé" "$travail/i.txt" >/dev/null; then ok "$1, clé « $k » : refusée, ni clé ni source posées, le reste appliqué, puis échec"
    else ko "refus de la clé $k ($1)"; erreur "$travail/i.txt"; fi
  done
  # Clé piégée déjà en place : verifier-poste la voit, le rôle la remplace.
  dans cp /run/piege.gpg "$trousseau"; verifier "$travail/v.txt"
  grep "ÉCHEC clé du dépôt" "$travail/v.txt" >/dev/null && ok "$1 : clé piégée en place, verifier-poste le dit" || ko "clé piégée en place non vue ($1)"
  jouer > "$travail/i.txt" && dans cmp -s /run/bonne.gpg "$trousseau" && ok "$1 : clé piégée en place, remplacée par la bonne" || { ko "clé piégée en place ($1)"; erreur "$travail/i.txt"; }
done

echo
if [ "$echecs" -eq 0 ]; then echo "Essai dépôts tiers : tous les contrôles sont passés."; else echo "Essai dépôts tiers : $echecs contrôle(s) en échec."; fi
exit "$echecs"
