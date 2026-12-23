#!/usr/bin/env bash
# Essai des téléchargements du rôle (sans conteneur) : un serveur lent ou en erreur un instant n'arrête plus tout le rôle.
#  1. chaque get_url du rôle a un délai allongé (timeout) et de nouveaux essais (until, retries, delay) ;
#  2. les vraies tâches get_url du rôle, face à un serveur qui coupe la connexion, répond 503, puis répond après 15 s
#     (l'ancien délai d'Ansible était de 10 s) ; une mauvaise empreinte reste refusée ;
#  3. le curl des applications ArtCraft (logiciels/fullclear-logiciels), puis celui de l'archive (installer-poste.sh).
# L'attente entre deux essais est ramenée à 1 s ici. À lancer depuis postes/poste.
set -euo pipefail
echecs=0
ok() { echo "  OK    $1"; }
ko() { echo "  ÉCHEC $1"; echecs=$((echecs + 1)); }
travail="$(mktemp -d)"; serveur=""
trap '[ -z "$serveur" ] || kill "$serveur" 2>/dev/null; rm -rf "$travail"' EXIT
export ANSIBLE_LOCALHOST_WARNING=false ANSIBLE_INVENTORY_UNPARSED_WARNING=false no_proxy=127.0.0.1 NO_PROXY=127.0.0.1

echo "1. Réglages de chaque get_url, et tâches tirées du rôle"
python3 -I - ansible/roles/base/tasks "$travail" <<'PY' && ok "tous les get_url : timeout 60 s, 4 nouveaux essais, 15 s entre deux" || ko "get_url sans nouvel essai"
import pathlib, sys, yaml
taches = []
def parcourir(t):
    if isinstance(t, list):
        for x in t: parcourir(x)
    elif isinstance(t, dict):
        if "ansible.builtin.get_url" in t: taches.append(t)
        for v in t.values(): parcourir(v)
for f in sorted(pathlib.Path(sys.argv[1]).glob("*.yml")): parcourir(yaml.safe_load(f.read_text(encoding="utf-8")))
mauvaises = [t["name"] for t in taches if not (t["ansible.builtin.get_url"].get("timeout", 10) >= 60
             and t.get("retries", 0) >= 3 and t.get("delay", 0) >= 10 and t.get("until") == t.get("register", "?") + " is succeeded")]
for i, t in enumerate(taches):
    t = {k: v for k, v in t.items() if k != "when"}
    t["delay"] = 1
    t["ansible.builtin.get_url"]["url"] = "http://127.0.0.1:18081/tache%d" % i
    t["ansible.builtin.get_url"]["dest"] = sys.argv[2] + "/recu%d" % i
    pathlib.Path(sys.argv[2], "tache%d.yml" % i).write_text(yaml.safe_dump([{"hosts": "localhost", "gather_facts": False, "tasks": [t]}]))
print("       ", len(taches), "téléchargements :", ", ".join(t["name"] for t in taches))
if mauvaises or len(taches) < 4: print("à corriger :", mauvaises); sys.exit(1)
PY

cat > "$travail/serveur.py" <<'PY'
import collections, http.server, socket, time
vus = collections.Counter()
class S(http.server.BaseHTTPRequestHandler):
    def do_GET(self):
        vus[self.path] += 1; n = vus[self.path]
        if n == 1: self.connection.shutdown(socket.SHUT_RDWR); return
        if n == 2: self.send_response(503); self.send_header("Content-Length", "0"); self.end_headers(); return
        if n == 3: time.sleep(15)
        self.send_response(200); self.send_header("Content-Length", "3"); self.end_headers(); self.wfile.write(b"bon")
    def log_message(self, *a): pass
http.server.ThreadingHTTPServer(("127.0.0.1", 18081), S).serve_forever()
PY
python3 -I "$travail/serveur.py" & serveur=$!
sleep 1
bon="$(printf bon | sha256sum | cut -d' ' -f1)"

echo "2. Tâches du rôle, serveur capricieux"
jouer() { ansible-playbook -i localhost, -c local "$1" -e base_rustdesk_sha256="$2" > "$travail/sortie.txt" 2>&1; }
for t in "$travail"/tache*.yml; do
  i="$(basename "$t" .yml)"; nom="$(python3 -I -c 'import sys, yaml; print(yaml.safe_load(open(sys.argv[1]))[0]["tasks"][0]["name"])' "$t")"
  jouer "$t" "$bon" && [ "$(cat "$travail/recu${i#tache}")" = bon ] && ok "$nom : reçu au 3e essai" || { ko "$nom"; tail -5 "$travail/sortie.txt"; }
done
t="$(grep -l base_rustdesk_sha256 "$travail"/tache*.yml)"; rm -f "$travail"/recu*
if jouer "$t" "$(printf autre | sha256sum | cut -d' ' -f1)"; then ko "RustDesk : mauvaise empreinte acceptée"
else grep -qi "checksum" "$travail/sortie.txt" && [ -z "$(ls "$travail"/recu* 2>/dev/null)" ] && ok "RustDesk : mauvaise empreinte toujours refusée, fichier absent" || ko "RustDesk : refus d'empreinte"; fi

echo "3. ArtCraft (curl)"
commande="$(sed -n '/^  if ! curl /,/; then$/p' logiciels/fullclear-logiciels | sed 's/^  if ! //; s/; then$//; s/--retry-delay 10/--retry-delay 1/')"
grep -q "^curl " <<< "$commande" || ko "commande curl introuvable"
(url=http://127.0.0.1:18081/artcraft; deb=artcraft.deb; export travail url deb; bash -c "$commande") 2>/dev/null && [ "$(cat "$travail/artcraft.deb")" = bon ] \
  && ok "application ArtCraft reçue au 3e essai" || ko "curl ArtCraft"

echo "4. Archive de configuration (curl d'installer-poste.sh)"
commande="$(sed -n '/^  \/usr\/bin\/curl .*--connect-timeout/,/<\/dev\/null/p' installer-poste.sh | sed 's/ *\\$/ \\/; s/<\/dev\/null.*/<\/dev\/null/; s/--retry-delay 10/--retry-delay 1/')"
grep -q "/usr/bin/curl" <<< "$commande" || ko "commande curl introuvable"
(archive_url=http://127.0.0.1:18081/config; export travail archive_url; bash -c "$commande") 2>/dev/null && [ "$(cat "$travail/config.tar.gz")" = bon ] \
  && ok "archive reçue au 3e essai" || ko "curl de l'archive"

echo
if [ "$echecs" -eq 0 ]; then echo "Essai téléchargements : tous les contrôles sont passés."; else echo "Essai téléchargements : $echecs contrôle(s) en échec."; fi
exit "$echecs"
