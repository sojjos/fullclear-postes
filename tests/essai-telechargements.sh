#!/usr/bin/env bash
# Essai des téléchargements du rôle (sans conteneur) : un serveur lent ou en erreur un instant n'arrête plus tout le rôle.
#  1. chaque get_url du rôle a un délai allongé (timeout) et de nouveaux essais (until, retries, delay) ; la question
#     « le dépôt répond-il ? » (uri) aussi ;
#  2. les vraies tâches get_url du rôle, face à un serveur qui coupe la connexion, répond 503, puis répond après 15 s
#     (l'ancien délai d'Ansible était de 10 s) ; une mauvaise empreinte reste refusée ;
#     un serveur au goutte-à-goutte (un octet toutes les 5 s, jamais silencieux) : la question et la clé d'un dépôt s'arrêtent
#     au « timeout » de la tâche (60 s et 180 s, divisés par 10 ici) ; apt-get update, 300 s (joué dans essai-depots-tiers.sh) ;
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
python3 -I - ansible/roles/base/tasks "$travail" <<'PY' && ok "tous les get_url : timeout 60 s, 4 nouveaux essais, 15 s entre deux ; question aux dépôts : 3 nouveaux essais" || ko "téléchargement ou question sans nouvel essai"
import pathlib, sys, yaml
taches = []
def parcourir(t):
    if isinstance(t, list):
        for x in t: parcourir(x)
    elif isinstance(t, dict):
        if "ansible.builtin.get_url" in t: taches.append(t)
        for v in t.values(): parcourir(v)
for f in sorted(pathlib.Path(sys.argv[1]).glob("*.yml")): parcourir(yaml.safe_load(f.read_text(encoding="utf-8")))
def bonne(t):
    g, r = t["ansible.builtin.get_url"], t.get("register", "?")
    # « checksum_src is defined » : rendu seulement si le fichier est reçu. « is succeeded » ne vaut rien si l'échec est masqué
    # (failed_when, ignore_errors) : la tâche ne réessaierait jamais.
    masque = "failed_when" in t or "ignore_errors" in t
    fin = t.get("until") == r + ".checksum_src is defined" or (t.get("until") == r + " is succeeded" and not masque)
    return g.get("timeout", 10) >= 60 and t.get("retries", 0) >= 3 and t.get("delay", 0) >= 10 and fin
mauvaises = [t["name"] for t in taches if not bonne(t)]
questions = []
def uris(t):
    if isinstance(t, list):
        for x in t: uris(x)
    elif isinstance(t, dict):
        if "ansible.builtin.uri" in t: questions.append(t)
        for v in t.values(): uris(v)
for f in sorted(pathlib.Path(sys.argv[1]).glob("depot*.yml")): uris(yaml.safe_load(f.read_text(encoding="utf-8")))
mauvaises += [t["name"] for t in questions if not (t.get("retries", 0) >= 3 and t.get("delay", 0) >= 10 and "failed_when" not in t
              and t.get("until") == t.get("register", "?") + ".status | default(0) == 200")]
# Durée totale d'un essai bornée par la tâche : les délais des modules ne comptent que le silence.
cles = [t for t in taches if "clé du dépôt" in t["name"]]
mauvaises += [t["name"] + " : sans durée maximale" for t in questions if t.get("timeout") != 60]
mauvaises += [t["name"] + " : sans durée maximale" for t in cles if t.get("timeout") != 180]
if len(cles) != 1: mauvaises.append("%d téléchargements de clé au lieu d'un seul" % len(cles))
if "$(timeout -k 10 300 apt-get update " not in pathlib.Path(sys.argv[1], "depot-lire.yml").read_text(encoding="utf-8"):
    mauvaises.append("lecture d'un dépôt par apt sans durée maximale")
def goutte(t, module, nom):
    t = dict(t, delay=1, **{module: dict(t[module], url="http://127.0.0.1:18081/goutte/" + nom)})
    t.pop("when", None)
    if "dest" in t[module]: t[module]["dest"] = sys.argv[2] + "/recu-goutte"
    if "timeout" in t: t["timeout"] = t["timeout"] // 10
    fin = {"name": "Attendre la fin de l'envoi abandonné", "ansible.builtin.command": "sleep 15"}
    pathlib.Path(sys.argv[2], "goutte-%s.yml" % nom).write_text(yaml.safe_dump([{"hosts": "localhost", "gather_facts": False,
        "tasks": [{"block": [t], "rescue": [{"name": "Secours", "ansible.builtin.debug": {"msg": "secours joué"}}, fin]}]}]))
goutte(questions[0], "ansible.builtin.uri", "question"); goutte(cles[0], "ansible.builtin.get_url", "cle")
if len(questions) != 1: mauvaises.append("%d questions aux dépôts au lieu d'une seule" % len(questions))
for i, t in enumerate(questions):
    t = {k: v for k, v in t.items() if k != "when"}
    t["delay"] = 1
    t["ansible.builtin.uri"]["url"] = "http://127.0.0.1:18081/question%d" % i
    t["ansible.builtin.uri"]["timeout"] = 30
    pathlib.Path(sys.argv[2], "question%d.yml" % i).write_text(yaml.safe_dump([{"hosts": "localhost", "gather_facts": False, "tasks": [t]}]))
for i, t in enumerate(taches):
    t = {k: v for k, v in t.items() if k != "when"}
    t["delay"] = 1
    t["ansible.builtin.get_url"]["url"] = "http://127.0.0.1:18081/tache%d" % i
    t["ansible.builtin.get_url"]["dest"] = sys.argv[2] + "/recu%d" % i
    pathlib.Path(sys.argv[2], "tache%d.yml" % i).write_text(yaml.safe_dump([{"hosts": "localhost", "gather_facts": False, "tasks": [t]}]))
print("       ", len(taches), "téléchargements :", ", ".join(t["name"] for t in taches))
if mauvaises or len(taches) < 2: print("à corriger :", mauvaises); sys.exit(1)
PY

cat > "$travail/serveur.py" <<'PY'
import collections, http.server, socket, time
vus = collections.Counter()
class S(http.server.BaseHTTPRequestHandler):
    def do_GET(self):
        if self.path.startswith("/goutte/"):
            # Question : les en-têtes au goutte-à-goutte. Clé : en-têtes normaux, puis 6 octets, un toutes les 5 s.
            entetes = b"HTTP/1.0 200 OK\r\nContent-Length: 6\r\n\r\n"
            lent = b"goutte" if self.command == "GET" else entetes
            try:
                if self.command == "GET": self.wfile.write(entetes)
                for o in lent: self.wfile.write(bytes([o])); time.sleep(5)
            except OSError: pass
            return
        vus[self.path] += 1; n = vus[self.path]
        if n == 1: self.connection.shutdown(socket.SHUT_RDWR); return
        if n == 2: self.send_response(503); self.send_header("Content-Length", "0"); self.end_headers(); return
        if n == 3: time.sleep(15)
        self.send_response(200); self.send_header("Content-Length", "3"); self.end_headers()
        if self.command == "GET": self.wfile.write(b"bon")
    do_HEAD = do_GET
    def log_message(self, *a): pass
http.server.ThreadingHTTPServer(("127.0.0.1", 18081), S).serve_forever()
PY
python3 -I "$travail/serveur.py" & serveur=$!
sleep 1
bon="$(printf bon | sha256sum | cut -d' ' -f1)"

echo "2. Tâches du rôle, serveur capricieux"
jouer() { ansible-playbook -i localhost, -c local "$1" -e base_rustdesk_sha256="$2" -e depot_nom=essai > "$travail/sortie.txt" 2>&1; }
for t in "$travail"/tache*.yml; do
  i="$(basename "$t" .yml)"; nom="$(python3 -I -c 'import sys, yaml; print(yaml.safe_load(open(sys.argv[1]))[0]["tasks"][0]["name"])' "$t")"
  jouer "$t" "$bon" && [ "$(cat "$travail/recu${i#tache}")" = bon ] && ok "$nom : reçu au 3e essai" || { ko "$nom"; tail -5 "$travail/sortie.txt"; }
done
jouer "$travail/question0.yml" x && ok "le dépôt répond-il ? oui, au 3e essai" || { ko "question au dépôt"; tail -5 "$travail/sortie.txt"; }
for cas in "question:6:la question au dépôt" "cle:18:la clé du dépôt"; do
  IFS=: read -r nom borne quoi <<< "$cas"; debut=$(date +%s)
  if timeout 60 ansible-playbook -i localhost, -c local "$travail/goutte-$nom.yml" -e depot_nom=essai > "$travail/sortie.txt" 2>&1 \
    && grep -q "Timed out after $borne second" "$travail/sortie.txt" && grep -q "secours joué" "$travail/sortie.txt" && ! grep -q RETRYING "$travail/sortie.txt" \
    && [ ! -e "$travail/recu-goutte" ]; then ok "un octet toutes les 5 s : $quoi arrêtée, non refaite, secours joué, aucun fichier déposé après coup"
  else ko "un octet toutes les 5 s : $quoi ($(( $(date +%s) - debut )) s)"; tail -5 "$travail/sortie.txt"; fi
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
