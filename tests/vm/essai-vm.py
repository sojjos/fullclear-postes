#!/usr/bin/env python3
"""Essais du bureau XFCE et du verrou dans une vraie machine virtuelle, écran filmé. Mode d'emploi : tests/vm/LISEZMOI.md.

  essai-vm.py <dossier de la VM> preparer                  une seule fois : shell d'essai et outils dans la VM
  essai-vm.py <dossier> poser                              pose les fichiers XFCE et LightDM de ce dépôt, comme le rôle
  essai-vm.py <dossier> connexions [nombre]                premières connexions de comptes neufs : barre, dock, secours
  essai-vm.py <dossier> veille <cas> [nombre] [secondes]   cas : simple, capture, menu, inactivite, energie
  essai-vm.py <dossier> morts [nombre]                     xfwm4 tué écran verrouillé, écran filmé sans pause
  essai-vm.py <dossier> reverrouillage [nombre]            veille, bon mot de passe, puis 60 s de film
  essai-vm.py <dossier> barre [nombre]                     barre et dock tués écran verrouillé : rien de visible, puis ils reviennent
  essai-vm.py <dossier> plein [nombre] [avant]             veille, dossier de session plein ; « avant » : déjà verrouillé avant la veille
  essai-vm.py <dossier> horloge                            après une veille : heure du lanceur et heure de couverture comparables
  essai-vm.py <dossier> commande '<commande>'              en root dans la VM ; capture <fichier.png> : l'écran
Sortie 0 : aucun échec. Un tour qui n'a pas pu avoir lieu est dit « non compté », jamais réussi.
"""
import base64
import hashlib
import json
import os
import re
import secrets
import shutil
import socket
import subprocess
import sys
import tempfile
import time

ICI = os.path.dirname(os.path.abspath(__file__))
POSTE = os.path.dirname(os.path.dirname(ICI))
ROSE = b"\xff\x00\xff"        # fenêtre d'essai, sous le verrou
BARRE = b"\x01\x16\x33"       # barre et dock Full Clear, #011633

# Clavier belge (celui des postes) : touches QEMU, nommées d'après leur place sur un clavier américain.
DIRECT = {"a": "q", "q": "a", "z": "w", "w": "z", "m": "semicolon", " ": "spc", "\n": "ret", "-": "equal", ";": "comma", "/": None,
          "&": "1", '"': "3", "'": "4", ":": "dot"}
MAJ = {"/": "dot", ".": "comma"}


class VM:
    def __init__(self, dossier):
        self.d = os.path.abspath(dossier)
        self.film = os.path.join(tempfile.mkdtemp(prefix="essai-vm-", dir="/dev/shm" if os.path.isdir("/dev/shm") else None), "e.ppm")
        q = socket.socket(socket.AF_UNIX)
        q.settimeout(60)
        q.connect(self.chemin("qmp"))
        self.qmp = q.makefile("rw")
        self.qmp.readline()
        self.ordre("qmp_capabilities")
        self.serie = None

    def chemin(self, nom):
        return os.path.join(self.d, nom)

    # --- pilotage de QEMU ---
    def ordre(self, nom, **arguments):
        self.qmp.write(json.dumps({"execute": nom, "arguments": arguments}) + "\n")
        self.qmp.flush()
        while True:
            r = json.loads(self.qmp.readline())
            if "return" in r or "error" in r:
                return r

    def touche(self, *noms):
        self.ordre("send-key", keys=[{"type": "qcode", "data": n} for n in noms], **{"hold-time": 60})
        time.sleep(0.13)

    def taper(self, texte):
        for c in texte:
            if c.isdigit():
                k = ["shift", c]
            elif c in MAJ:
                k = ["shift", MAJ[c]]
            else:
                k = [DIRECT.get(c.lower()) or c.lower()]
            self.touche(*(["shift"] + k if c.isalpha() and c.isupper() else k))

    def souris(self, x, y, bouton="left"):
        self.ordre("input-send-event", events=[{"type": "abs", "data": {"axis": a, "value": int(v * 32767)}} for a, v in (("x", x), ("y", y))])
        time.sleep(0.5)
        for bas in (True, False):
            self.ordre("input-send-event", events=[{"type": "btn", "data": {"down": bas, "button": bouton}}])
            time.sleep(0.2)

    def cd(self, fichier):
        self.ordre("eject", device="ide2-cd0", force=True)
        time.sleep(2)
        if fichier:
            self.ordre("blockdev-change-medium", device="ide2-cd0", filename=fichier, format="raw", force=True)
            time.sleep(3)

    # --- écran ---
    def capture(self, fichier):
        self.ordre("screendump", filename=os.path.abspath(fichier), format="png")

    def image(self):
        self.ordre("screendump", filename=self.film)
        with open(self.film, "rb") as f:
            b = f.read()
        l, h = map(int, b.split(b"\n", 2)[1].split())
        return b[-l * h * 3:], l, h

    def session(self):
        """(rose, barre, dock) : ce que l'on voit de la session. Écran couvert : (0, 0, 0)."""
        b, l, h = self.image()
        ligne = [b[y * l * 3:(y + 1) * l * 3] for y in range(0, h, 16)]
        dock = sum(b[(y * l + 3) * 3:(y * l + 3) * 3 + 3] == BARRE for y in range(100, h - 60, 20))
        rose, barre = sum(x.count(ROSE) for x in ligne), b[6 * l * 3:7 * l * 3].count(BARRE)
        return rose if rose > 20 else 0, barre if barre > 100 else 0, dock if dock > 8 else 0

    def visible(self):
        return any(self.session())

    def accueil(self):
        """La boîte grise de l'écran de connexion est-elle dessinée ?"""
        b, l, h = self.image()
        p = [b[(y * l + int(l * 0.29)) * 3:][:3] for y in range(int(h * 0.42), int(h * 0.58), 8)]
        return all(max(c) - min(c) < 4 and 0x1c < c[0] < 0x34 for c in p)

    def filmer(self, duree, pause=0.0, copie=None, fin=None):
        """Filme ; rend (images, pire écart en s, plages visibles [(début, fin)] en heure absolue)."""
        t0 = avant = time.time()
        n, pire, plages, vu = 0, 0.0, [], False
        while time.time() - t0 < duree and not (fin and fin()):
            time.sleep(pause)
            v = self.visible()
            t = time.time()
            n, pire, avant = n + 1, max(pire, t - avant), t
            if v and not vu:
                plages.append([t, t])
                if copie:
                    shutil.copy(self.film, self.chemin("%s-%d.ppm" % (copie, len(plages))))
            if v:
                plages[-1][1] = t
            vu = v
        return n, pire, plages

    # --- shell root dans la VM, par la liaison série USB (service « essai-shell », posé par « preparer ») ---
    def relier(self, limite=240):
        """Vrai si le shell répond. Limite longue : sans KVM, le démarrage peut prendre plusieurs minutes."""
        if self.serie:
            return True
        self.serie, self.recu = socket.socket(socket.AF_UNIX), b""
        self.serie.connect(self.chemin("sh.sock"))
        self.serie.settimeout(0.5)
        fin = time.time() + limite
        while time.time() < fin:
            if self.attendre(self.envoyer("echo pret"), 6) is not None:
                return True
        self.serie.close()
        self.serie = None
        return False

    def envoyer(self, script):
        """Lance un script sans attendre ; rend sa marque, pour attendre()."""
        if not self.relier():
            sys.exit("La VM ne répond pas sur la liaison série : « preparer » fait ? VM démarrée ?")
        marque = "M" + secrets.token_hex(5)
        code = base64.b64encode(script.encode()).decode()
        # « D'' » et « F'' » : l'écho du terminal ne passe pas pour la réponse. Par morceaux : une ligne trop longue serait coupée par la liaison.
        self.serie.sendall(("\n: > /run/%s\n" % marque).encode())
        for i in range(0, len(code), 700):
            self.serie.sendall(("printf %%s '%s' >> /run/%s\n" % (code[i:i + 700], marque)).encode())
        self.serie.sendall(("echo D''%s; base64 -d /run/%s | bash 2>&1; rm -f /run/%s; echo F''%s\n" % ((marque,) * 4)).encode())
        return marque

    def attendre(self, marque, limite):
        fin, debut, bout = time.time() + limite, ("D%s\n" % marque).encode(), ("F%s\n" % marque).encode()
        while bout not in self.recu:
            if time.time() > fin:
                return None
            try:
                self.recu += self.serie.recv(65536).replace(b"\r", b"")
            except socket.timeout:
                pass
        a, self.recu = self.recu.split(bout, 1)
        return a.split(debut, 1)[-1].decode(errors="replace")

    def sh(self, script, limite=60):
        r = self.attendre(self.envoyer(script), limite)
        if r is None:
            sys.exit("Pas de réponse de la VM en %d s : %s" % (limite, script[:80]))
        return r

    # --- comptes et verrou ---
    def mdp(self):
        """Mot de passe des comptes jetables, tiré au hasard, gardé seulement dans le dossier de la VM."""
        f = self.chemin("mdp-essai")
        if not os.path.exists(f):
            with open(os.open(f, os.O_WRONLY | os.O_CREAT, 0o600), "w") as g:
                g.write("Essai-" + "".join(secrets.choice("bcdefghjkn23456789") for _ in range(12)))
        with open(f) as g:
            return g.read()

    def compte(self):
        u = self.sh("loginctl list-sessions --no-legend | awk '$3 ~ /^essai[0-9]+$/ && $4==\"seat0\" {print $3}' | tail -1").strip()
        return u or sys.exit("Aucune session d'essai ouverte : lancer d'abord « connexions 1 ».")

    def etat(self, u):
        return self.sh("enx %s fullclear-verrou etat" % u).strip()

    def ouvrir(self, u):
        """Bon mot de passe si l'écran est verrouillé ; vrai si la session est visible."""
        for _ in range(3):
            if self.etat(u) == "ouvert" and self.visible():
                return True
            self.touche("shift")
            time.sleep(4)
            self.taper(self.mdp() + "\n")
            fin = time.time() + 25
            while time.time() < fin and not self.visible():
                time.sleep(0.5)
        return False

    def fenetres(self, u, plein):
        self.sh("pkill -f fc-essai-rose; sleep 1; systemd-run -q --collect /usr/local/bin/enx %s python3 /usr/local/share/fc-essai-rose.py %s"
                % (u, "plein" if plein else ""))
        fin = time.time() + 60
        while time.time() < fin and not self.session()[0]:
            time.sleep(1)
        return self.session()[0] or sys.exit("La fenêtre rose d'essai ne s'affiche pas : l'écran ne peut pas être jugé.")


DANS_LA_VM = r"""
set -e
cat > /usr/local/bin/enx <<'Y'
#!/bin/bash
# essai : enx COMPTE COMMANDE... : lance la commande dans la session graphique de ce compte
u=$1; shift; mapfile -t X < <(tr "\0" "\n" < /proc/$(pgrep -u $u -x xfce4-session | tail -1)/environ | grep -E "^(DISPLAY|XAUTHORITY|DBUS_SESSION_BUS_ADDRESS|XDG_[A-Z_]*|HOME|LANG|PATH)=")
exec runuser -u $u -- env "${X[@]}" "$@"
Y
chmod 755 /usr/local/bin/enx
cat > /usr/local/share/fc-essai-rose.py <<'Y'
# fenêtre rose vif, facile à repérer sous le verrou ; « plein » : plus une fenêtre plein écran et un faux menu
import sys, gi
gi.require_version("Gtk", "3.0")
from gi.repository import Gtk, Gdk
c = Gtk.CssProvider(); c.load_from_data(b"#r{background:#ff00ff;background-image:none}")
def f(t, genre=Gtk.WindowType.TOPLEVEL):
    w = Gtk.Window(type=genre, title=t); w.set_default_size(700, 450)
    b = Gtk.EventBox(name="r"); b.get_style_context().add_provider(c, 900); w.add(b); return w
f("ROSE").show_all()
if "plein" in sys.argv:
    p = f("PLEIN"); p.fullscreen(); p.show_all()
    m = f("MENU", Gtk.WindowType.POPUP); m.set_type_hint(Gdk.WindowTypeHint.POPUP_MENU); m.resize(300, 300); m.move(800, 300); m.show_all()
Gtk.main()
Y
cat > /usr/local/share/fc-essai-tenu.py <<'Y'
# un programme tient-il le clavier et la souris ?
import ctypes
x = ctypes.CDLL("libX11.so.6"); x.XOpenDisplay.restype = ctypes.c_void_p; d = ctypes.c_void_p(x.XOpenDisplay(None))
x.XDefaultRootWindow.restype = ctypes.c_ulong; r = ctypes.c_ulong(x.XDefaultRootWindow(d)); z = ctypes.c_ulong(0)
k = x.XGrabKeyboard(d, r, 0, 1, 1, z); p = x.XGrabPointer(d, r, 0, 0, 1, 1, z, z, z)
x.XUngrabPointer(d, z); x.XUngrabKeyboard(d, z); x.XSync(d, 0); print("tenus" if k == 1 and p == 1 else "libres")
Y
cat > /root/essai-shell.sh <<'Y'
while sleep 1; do t=$(ls /dev/ttyUSB* 2>/dev/null | tail -1); [ -c "$t" ] && { stty -F $t 115200 raw -echo; HOME=/root PS1= bash --norc < $t > $t 2>/dev/null; }; done
Y
printf '[Unit]\nDescription=Shell root des essais (machine virtuelle seulement)\n[Service]\nExecStart=/bin/bash /root/essai-shell.sh\nKillMode=process\nRestart=always\n[Install]\nWantedBy=multi-user.target\n' > /etc/systemd/system/essai-shell.service
systemctl daemon-reload; systemctl mask -q ModemManager; systemctl enable -q essai-shell; systemctl restart essai-shell
"""


def iso(fichiers):
    """Petite image CD avec ces fichiers {nom: contenu}."""
    t = tempfile.mkdtemp(prefix="essai-cd-")
    os.mkdir(t + "/c")
    for nom, contenu in fichiers.items():
        with open(t + "/c/" + nom, "wb") as f:
            f.write(contenu)
    subprocess.run(["xorriso", "-as", "mkisofs", "-quiet", "-J", "-r", "-o", t + "/cd.iso", t + "/c"], check=True, stderr=subprocess.DEVNULL)
    return t + "/cd.iso"


def preparer(vm):
    admin, mdp = os.environ.get("FC_VM_ADMIN", "install"), os.environ.get("FC_VM_ADMIN_MDP") or sys.exit("FC_VM_ADMIN_MDP manque.")
    vm.cd(iso({"v.sh": DANS_LA_VM.encode()}))
    for facteur in (1, 2, 4):   # pauses doublées si la VM est trop lente pour suivre la saisie
        vm.touche("ctrl", "c")
        vm.touche("ctrl", "alt", "f3")
        time.sleep(6 * facteur)
        for texte, pause in ((admin, 6), (mdp, 20), ("sudo -s", 6), (mdp, 8), ("mount /dev/sr0 /mnt ; bash /mnt/v.sh ; umount /mnt ; exit", 15), ("exit", 3)):
            vm.taper(texte + "\n")
            time.sleep(pause * facteur)
        if vm.relier(30):
            break
    vm.cd(None)
    vm.touche("ctrl", "alt", "f7")
    if not vm.serie:
        sys.exit("Shell d'essai absent : regarder l'écran (capture), puis recommencer.")
    vm.sh("loginctl terminate-user " + admin)
    print("Shell d'essai :", " sur ".join(vm.sh("id -un; hostname").split()))


def poser(vm):
    with open(POSTE + "/ansible/roles/base/tasks/bureau-xfce.yml") as f:
        t = f.read()
    t = t[t.index("Installer les réglages XFCE et LightDM"):]
    t = t[:t.index("loop_control")]
    liste, fichiers, ordres = re.findall(r'src: (\S+), dest: ([^,\s}]+)(?:, mode: "(\d+)")?', t), {}, []
    for i, (src, dest, mode) in enumerate(liste):
        with open(POSTE + "/" + src, "rb") as f:
            fichiers["f%02d" % i] = f.read()
        ordres.append("install -D -o root -g root -m %s $D/f%02d %s && cmp -s $D/f%02d %s && echo bon" % (mode or "0644", i, dest, i, dest))
    vm.cd(iso(fichiers))
    # Rien n'est touché tant que le CD n'est pas lu en entier : « install » efface la destination quand la source manque.
    r = vm.sh("D=$(mktemp -d); for i in $(seq 20); do cp /dev/sr0 /run/pose.iso 2>/dev/null && mount -o loop,ro /run/pose.iso $D && break; sleep 3; done\n"
              "mountpoint -q $D && [ $(ls $D | wc -l) = %d ] || { echo CD illisible, rien posé; exit; }\n%s\numount $D; rmdir $D; rm /run/pose.iso" % (
                  len(liste), "\n".join(ordres)), 240)
    vm.cd(None)
    for src, _, _ in liste:
        if os.path.basename(src) in ("fullclear-verrou", "fullclear-veille", "ecran-couvert", "fullclear-garde-xfwm4", "fullclear-demarrer-xfwm4"):
            with open(POSTE + "/" + src, "rb") as f:
                print(hashlib.sha256(f.read()).hexdigest(), src)
    print(hashlib.sha256(b"".join(fichiers[k] for k in sorted(fichiers))).hexdigest(), "les %d fichiers à la suite" % len(liste))
    bons = r.split().count("bon")
    if bons != len(liste):
        print(r)
    print("%d fichiers sur %d posés et comparés. Redémarrer la VM avant les essais (logind, session)." % (bons, len(liste)))
    return bons != len(liste)


def connexions(vm, nombre):
    dernier = int(vm.sh("ls /home | sed -n 's/^essai\\([0-9]*\\)$/\\1/p' | sort -n | tail -1").strip() or 0)
    echecs = 0
    print("compte    xfwm4 prêt   barre dock  mort secours  constaté")
    for n in range(dernier + 1, dernier + 1 + nombre):
        u = "essai%d" % n
        vm.sh("for x in $(loginctl list-users --no-legend | awk '{print $2}' | grep '^essai'); do loginctl terminate-user $x; done; echo none > /sys/power/pm_test\n"
              "useradd -m -s /bin/bash %s && echo '%s:%s' | chpasswd; systemctl stop lightdm; systemctl reset-failed lightdm; systemctl start lightdm" % (u, u, vm.mdp()), 120)
        fin = time.time() + 400
        pret = False
        while time.time() < fin and not pret:   # sans KVM, l'arrêt de LightDM peut dépasser son délai et annuler le démarrage
            time.sleep(4)
            vm.sh("systemctl is-active -q lightdm || systemctl start lightdm", 120)
            pret = vm.accueil()
        entree = False
        for essai in range(3 if pret else 0):
            time.sleep(8)
            if essai:
                vm.touche("esc")
                time.sleep(5)
            vm.souris(0.38, 0.446)
            time.sleep(2)
            vm.taper(u + "\n")
            time.sleep(20)
            vm.taper(vm.mdp() + "\n")
            fin = time.time() + 60
            while time.time() < fin and not entree:
                time.sleep(4)
                entree = "oui" in vm.sh("loginctl list-sessions --no-legend | grep -q '%s .*seat0' && echo oui" % u)
            if entree:
                break
        if not entree:
            vm.capture(vm.chemin(u + ".png"))
            print(u, ":", "connexion non prise" if pret else "pas d'écran de connexion", ": NON COMPTÉ", flush=True)
            echecs += 1
            continue
        t0 = time.time()
        while time.time() - t0 < 900:   # bureau complet et machine calmée
            time.sleep(5)
            r = vm.sh("ls /home/%s/Bureau 2>/dev/null | wc -l; cut -d. -f1 /proc/loadavg" % u).split()
            v = vm.session()
            if v[1] and v[2] and int(r[0]) >= 5 and int(r[1]) < 10:
                break
        duree = time.time() - t0
        vm.capture(vm.chemin(u + ".png"))
        r = vm.sh("U=$(id -u %s); journalctl -b --no-pager -o cat -t fullclear-xfwm4 _UID=$U; echo BAD=$(grep -ac BadWindow /home/%s/.xsession-errors); echo WM=$(pgrep -u %s -xc xfwm4)" % (u, u, u))
        pret, secours = re.search(r"prêt en (\d+) s", r), len(re.findall(r": relance \d|relance de la barre|abandon", r))
        mort = int(re.search(r"BAD=(\d+)", r)[1]) + len(re.findall("mort avant", r))
        bon = v[1] and v[2] and not mort and not secours and "WM=1" in r
        echecs += not bon
        print("%-9s %-12s %-5s %-5s %-4d %-8s %3.0f s   %s" % (u, (pret[1] if pret else "< 8") + " s", "oui" if v[1] else "NON", "oui" if v[2] else "NON",
                                                                  mort, secours or "non", duree, "bon" if bon else "ÉCHEC"), flush=True)
    return echecs


def dormir(vm, u, cas, delai):
    """Une mise en veille filmée ; rend (compté, bon, texte). Le noyau gèle les programmes 5 s (pm_test) : le PC se réveille seul."""
    if not vm.ouvrir(u):
        return False, False, "session pas rouverte"
    if cas == "menu":
        vm.souris(0.78, 0.87)
        time.sleep(2)
        vm.souris(0.78, 0.81, "right")
        time.sleep(6)
    elif cas in ("capture", "inactivite"):
        vm.sh("systemd-run -q --collect /usr/local/bin/enx %s xfce4-screenshooter -r" % u)
        time.sleep(8)
    if cas in ("menu", "capture", "inactivite") and "tenus" not in vm.sh("enx %s python3 /usr/local/share/fc-essai-tenu.py" % u):
        vm.sh("pkill -f 'xfce4-screenshooter -r'")
        return False, False, "clavier et souris pas tenus par le programme ouvert"
    h = time.time()
    ecart = float(vm.sh("date +%s.%N")) - (h + time.time()) / 2
    demande = {"energie": "enx %s dbus-send --session --print-reply --dest=org.freedesktop.PowerManagement /org/freedesktop/PowerManagement "
                          "org.freedesktop.PowerManagement.Suspend" % u,
               "inactivite": "enx %s xset s activate; sleep %s; systemctl suspend" % (u, delai)}.get(cas, "systemctl suspend")
    t0 = time.time()
    m = vm.envoyer("echo freezer > /sys/power/pm_test; " + demande)
    # Deux images par seconde seulement : filmer sans pause ralentit beaucoup une VM sans KVM et fausse les durées.
    _, _, plages = vm.filmer(float(os.environ.get("FC_FILM_VEILLE", 75)), 0.5, "veille-" + cas)
    vm.attendre(m, 60)
    j = vm.sh("pkill -f 'xfce4-screenshooter -r'; journalctl -b --no-pager -o short-unix --since @%d | grep -E 'will suspend|PM: suspend|retenue|timeout is reached'" % (t0 + ecart - 1))
    heure = lambda motif: next((float(l.split()[0]) - ecart for l in j.splitlines() if motif in l), None)
    couvert, dodo = plages[-1][1] if plages else t0, heure("suspend entry")
    rendue = re.search(r"retenue rendue ([\d.]+) s", j)
    if not dodo:
        return False, False, "le PC ne s'est pas endormi"
    bon = len(plages) <= 1 and couvert < dodo and not vm.visible() and vm.etat(u) == "verrouille"
    return True, bon, "%s ; retenue rendue %s s après l'annonce%s" % (
        "couvert %.1f s avant de dormir" % (dodo - couvert) if couvert < dodo else "ENDORMI ÉCRAN NON COUVERT", rendue[1] if rendue else "?", " ; DÉLAI DE LOGIND ATTEINT" if "timeout is reached" in j else "")


def bilan(quoi, comptes, bons, voulu):
    print("%s : %d bons sur %d comptés, %d voulus" % (quoi, bons, comptes, voulu))
    return comptes < voulu or bons != comptes


def veille(vm, cas, nombre, delai):
    if cas not in ("simple", "capture", "menu", "inactivite", "energie"):
        sys.exit("Cas inconnu : " + cas)
    u = vm.compte()
    vm.ouvrir(u)
    vm.fenetres(u, False)
    print("Délai de logind :", vm.sh("busctl get-property org.freedesktop.login1 /org/freedesktop/login1 org.freedesktop.login1.Manager InhibitDelayMaxUSec").strip())
    comptes = bons = 0
    for i in range(1, nombre + 1):
        c, b, texte = dormir(vm, u, cas, delai)
        comptes, bons = comptes + c, bons + b
        print("%s %d : %s, %s" % (cas, i, "NON COMPTÉ" if not c else "bon" if b else "ÉCHEC", texte), flush=True)
    vm.ouvrir(u)
    vm.sh("echo none > /sys/power/pm_test")
    return bilan("Veille " + cas, comptes, bons, nombre)


def morts(vm, nombre):
    u = vm.compte()
    vm.ouvrir(u)
    vm.fenetres(u, True)
    vm.sh("systemd-run -q --collect /usr/local/bin/enx %s notify-send -u critical -t 0 Essai 'Notification permanente'" % u)
    comptes = bons = 0
    for i in range(1, nombre * 2 + 1):
        if comptes >= nombre:
            break
        # Un seul xfwm4, qui répond. Relancé d'ici après chaque tour : le gardien se limite à 5 relances par session.
        p = vm.sh("for i in $(seq 60); do l=$(ps -C xfwm4 -o pid=,stat= | awk '$2 !~ /Z/ {print $1}'); [ -n \"$l\" ] || { enx %s env -u SESSION_MANAGER setsid xfwm4 >/dev/null 2>&1 & sleep 3; continue; }\n"
                  "[ $(echo $l | wc -w) = 1 ] && enx %s timeout 5 fullclear-sonde-xfwm4 4 && { echo PID=$l; break; }; sleep 1; done" % (u, u), 400)
        p = re.search(r"PID=(\d+)", p)
        if not p or not vm.ouvrir(u):
            print("%d : NON COMPTÉ (xfwm4 pas prêt ou session pas revenue)" % i, flush=True)
            continue
        vm.touche("ctrl", "alt", "l")
        fin = time.time() + 60
        while time.time() < fin and vm.visible():
            time.sleep(0.2)
        time.sleep(2)
        saisie = i % 2 == 0
        if saisie:
            vm.touche("shift")
            time.sleep(1.5)
            vm.taper("ess")
            time.sleep(0.5)
        if vm.visible() or vm.etat(u) != "verrouille":
            print("%d : NON COMPTÉ (écran pas couvert avant la mort)" % i, flush=True)
            continue
        m = vm.envoyer("kill -9 " + p[1])
        n, pire, plages = vm.filmer(10, 0, "mort%d" % i)
        vm.attendre(m, 30)
        if "vit" in vm.sh("kill -0 %s 2>/dev/null && echo vit" % p[1]):
            print("%d : NON COMPTÉ (xfwm4 pas mort)" % i, flush=True)
            continue
        verrou, tard = vm.etat(u), vm.visible()
        if saisie:
            vm.touche("esc")
            time.sleep(1)
        revenu = vm.ouvrir(u)
        bon = not plages and not tard and verrou == "verrouille" and revenu
        comptes, bons = comptes + 1, bons + bon
        print("%d %s : %s, %d images, une toutes les %.0f ms (pire %.0f), %s" % (
            i, "pendant la saisie" if saisie else "écran au repos", "bon" if bon else "ÉCHEC", n, 10000 / n, pire * 1000,
            "VISIBLE %s ms" % [round((b - a) * 1000) for a, b in plages] if plages else "VISIBLE APRÈS LE FILM" if tard else "rien de visible" if revenu else "session pas revenue"), flush=True)
    return bilan("xfwm4 tué écran verrouillé", comptes, bons, nombre)


def barre(vm, nombre):
    u = vm.compte()
    vm.ouvrir(u)
    vm.fenetres(u, False)   # pas de plein écran : la barre et le dock doivent se voir
    seule = "pgrep -u %s -x xfce4-panel -r S,R,D" % u
    comptes = bons = 0
    for i in range(1, nombre + 1):
        p = vm.sh(seule).split()
        if not vm.ouvrir(u) or len(p) != 1 or not all(vm.session()[1:]):
            print("%d : NON COMPTÉ (barre ou session pas prête : %s)" % (i, p), flush=True)
            continue
        vm.touche("ctrl", "alt", "l")
        fin = time.time() + 60
        while time.time() < fin and vm.visible():
            time.sleep(0.2)
        time.sleep(2)
        if vm.visible() or vm.etat(u) != "verrouille":
            print("%d : NON COMPTÉ (écran pas couvert)" % i, flush=True)
            continue
        m = vm.envoyer("kill -9 " + p[0])
        n, pire, plages = vm.filmer(20, 0, "barre%d" % i)
        vm.attendre(m, 30)
        tard, verrou, sous = vm.visible(), vm.etat(u), vm.sh(seule).split()
        t0, revenu = time.time(), vm.ouvrir(u)
        while time.time() - t0 < 240 and not all(vm.session()[1:]):
            time.sleep(2)
        duree, v, apres = time.time() - t0, vm.session(), vm.sh(seule).split()
        bon = not plages and not tard and verrou == "verrouille" and revenu and all(v[1:]) and len(apres) == 1 and p[0] not in apres
        comptes, bons = comptes + 1, bons + bon
        print("%d : %s, %d images (pire trou %.0f ms), %s ; barre relancée sous le verrou : %s ; après le mot de passe : %d barre(s), visible en %.0f s" % (
            i, "bon" if bon else "ÉCHEC", n, pire * 1000, "VISIBLE" if plages or tard else "rien de visible", "oui" if sous else "non", len(apres), duree), flush=True)
    return bilan("Barre tuée écran verrouillé", comptes, bons, nombre)


MESURE = r"""
import time, os, sys
d = sys.argv[1]
lire = lambda f: open(f).read()
depart = int(lire("/proc/self/stat").rsplit(")", 1)[1].split()[19]) / os.sysconf("SC_CLK_TCK")
f = d + "/couvert_le"   # centièmes depuis le démarrage ; un lien dont la cible est ce nombre, ou un fichier
try: couvert = int(os.readlink(f) if os.path.islink(f) else lire(f)) / 100
except OSError: couvert = -1
b, m = time.clock_gettime(time.CLOCK_BOOTTIME), time.clock_gettime(time.CLOCK_MONOTONIC)
print("H", b - m, depart, couvert, b)
"""


def horloge(vm):
    """« deja_servi » compare le départ d'un lanceur et l'heure de couverture : les deux doivent compter le temps de veille."""
    u = vm.compte()
    d = vm.sh("ls -d /run/user/$(id -u %s)/fullclear-verrou*" % u).split()[0]
    mesurer = lambda: [float(x) for x in re.search(r"H (\S+) (\S+) (\S+) (\S+)", vm.sh("cat > /run/fc-h.py <<'Y'\n%sY\npython3 /run/fc-h.py '%s'" % (MESURE, d))).groups()]
    vm.ouvrir(u)
    vm.fenetres(u, False)
    a = mesurer()
    # Dans QEMU, « core », « deep » et « s2idle » s'endorment sans se réveiller (OVMF, pas de cpuidle) : veille « freezer » seulement.
    compte, bonne, texte = dormir(vm, u, "simple", 0)
    if not compte:
        print("NON COMPTÉ :", texte)
        return True
    b = mesurer()
    print("Veille :", texte)
    print("Horloge du noyau arrêtée %.1f s%s" % (b[0] - a[0], "" if b[0] - a[0] > 2 else " : l'effet d'une vraie veille sur l'horloge reste À VOIR SUR LE SURFACE."))
    # Après la veille : un lanceur neuf part après l'heure de couverture, et sur la même horloge que /proc/uptime.
    print("Écran couvert à %.2f s ; lanceur neuf parti à %.2f s ; /proc/uptime : %.2f s." % (b[2], b[1], b[3]))
    memes = bonne and a[3] < b[2] < b[1] and 0 <= b[3] - b[1] < 10
    ouvert = vm.ouvrir(u)
    time.sleep(20)
    reste = vm.etat(u) == "ouvert" and vm.visible()
    # Demande faite après la veille : elle ne doit pas être prise pour une demande déjà servie.
    vm.sh("enx %s fullclear-verrou verrouiller" % u, 60)
    c = mesurer()
    repris = vm.etat(u) == "verrouille" and c[2] > b[1]
    print("Rouvert : %s ; resté ouvert 20 s : %s ; nouvelle demande prise : %s (couvert à %.2f s)" % (ouvert, reste, repris, c[2]))
    vm.ouvrir(u)
    bon = memes and ouvert and reste and repris
    print("Horloge après une veille :", "bon" if bon else "ÉCHEC")
    return not bon


def plein(vm, nombre, avant):
    """/run/user plein : écran couvert avant la veille, puis session rendue au premier bon mot de passe, sans refus de PAM."""
    u = vm.compte()
    vm.ouvrir(u)
    vm.fenetres(u, False)
    comptes = bons = 0
    for i in range(1, nombre + 1):
        d = "/run/user/$(id -u %s)" % u
        pret = vm.ouvrir(u)
        libre = vm.sh("head -c 4G /dev/zero > %s/fc-plein 2>/dev/null; df --output=avail %s | tail -1" % (d, d), 120).split()[-1]
        if not pret or libre != "0":
            print("%d : NON COMPTÉ (session pas prête, ou dossier pas plein : %s Ko libres)" % (i, libre), flush=True)
            vm.sh("rm -f %s/fc-plein" % d)
            continue
        if avant:
            vm.sh("enx %s fullclear-verrou verrouiller" % u, 60)
            time.sleep(3)
        h = time.time()
        ecart = float(vm.sh("date +%s.%N")) - (h + time.time()) / 2
        t0 = time.time()
        m = vm.envoyer("echo freezer > /sys/power/pm_test; systemctl suspend")
        _, _, plages = vm.filmer(75, 0.5, "plein%d" % i)
        if "exit" not in vm.sh("journalctl -b --no-pager --since @%d | grep 'PM: suspend exit'" % (t0 + ecart - 1)):
            plages += vm.filmer(100, 0.5, "plein%d-suite" % i)[2]   # la retenue peut n'être rendue que par logind, à 120 s
        vm.attendre(m, 60)
        j = vm.sh("journalctl -b --no-pager -o short-unix --since @%d | grep -E 'PM: suspend entry|timeout is reached|fullclear-veille|fullclear-verrou'" % (t0 + ecart - 1))
        dodo = next((float(x.split()[0]) - ecart for x in j.splitlines() if "suspend entry" in x), None)
        couvert = plages[-1][1] if plages else t0
        # Mots de passe nécessaires pour retrouver une session qui reste visible 60 s.
        mots, reste = 0, 0.0
        while dodo and mots < 5 and reste < 60:
            if not vm.visible():
                vm.touche("shift")
                time.sleep(4)
                vm.taper(vm.mdp() + "\n")
                mots += 1
                vm.filmer(25, 0.3, fin=vm.visible)
            debut = time.time()
            vm.filmer(70, 0.3, fin=lambda: not vm.visible())
            reste = time.time() - debut
        toujours, refus, poses = vm.sh("df --output=avail %s | tail -1; journalctl -b --no-pager --since @%d | tee /run/fc-j | grep -c 'password check failed';"
                                       "grep -c 'setuid failed' /run/fc-j; rm -f %s/fc-plein /run/fc-j" % (d, t0 + ecart - 1, d)).split()
        if not dodo:
            print("%d : NON COMPTÉ (le PC ne s'est pas endormi)" % i, flush=True)
            continue
        if toujours != "0":   # un fichier effacé entre-temps : le verrou a pu écrire, ce n'est pas le cas voulu
            print("%d : NON COMPTÉ (%s Ko libres à la fin, dossier plus tout à fait plein)" % (i, toujours), flush=True)
            continue
        bon = len(plages) <= 1 and couvert < dodo and mots == 1 and refus == "0" and reste >= 60
        comptes, bons = comptes + 1, bons + bon
        print("%d : %s, %s ; %d saisie(s) du mot de passe, %s refusée(s) par PAM, %s acceptée(s), session visible %.0f s de suite ; %s Ko libres à la fin%s" % (
            i, "bon" if bon else "ÉCHEC", "couvert %.1f s avant de dormir" % (dodo - couvert) if couvert < dodo else "ENDORMI ÉCRAN NON COUVERT",
            mots, refus, poses, reste, toujours, " ; délai de logind atteint" if "timeout is reached" in j else ""), flush=True)
        if not bon:
            print(j)
    vm.sh("echo none > /sys/power/pm_test")
    return bilan("Dossier de session plein" + (", déjà verrouillé avant" if avant else ""), comptes, bons, nombre)


def reverrouillage(vm, nombre):
    u = vm.compte()
    vm.ouvrir(u)
    vm.fenetres(u, False)
    comptes = bons = 0
    for i in range(1, nombre + 1):
        c, b, texte = dormir(vm, u, "inactivite", i % 3)
        if not c:
            print("%d : NON COMPTÉ, %s" % (i, texte), flush=True)
            continue
        vm.touche("shift")
        time.sleep(4)
        vm.taper(vm.mdp() + "\n")
        t0 = time.time()
        _, _, plages = vm.filmer(75, 0.2)
        bon = b and len(plages) == 1 and plages[0][1] > t0 + 74 and plages[0][1] - plages[0][0] >= 60 and vm.etat(u) == "ouvert"
        comptes, bons = comptes + 1, bons + bon
        print("%d : %s, session visible %s s de suite après le mot de passe ; veille : %s" % (
            i, "bon" if bon else "ÉCHEC", " puis ".join("%.0f" % (y - x) for x, y in plages) or "0", texte), flush=True)
    vm.sh("echo none > /sys/power/pm_test")
    return bilan("Pas de reverrouillage", comptes, bons, nombre)


def main():
    if len(sys.argv) < 3:
        sys.exit(__doc__)
    vm, quoi, a = VM(sys.argv[1]), sys.argv[2], sys.argv[3:]
    nombre = lambda i, defaut: int(a[i]) if len(a) > i else defaut
    if quoi == "preparer":
        return preparer(vm)
    if quoi == "poser":
        return poser(vm)
    if quoi == "connexions":
        return connexions(vm, nombre(0, 1))
    if quoi == "veille" and a:
        return veille(vm, a[0], nombre(1, 1), nombre(2, 2))
    if quoi == "morts":
        return morts(vm, nombre(0, 10))
    if quoi == "reverrouillage":
        return reverrouillage(vm, nombre(0, 3))
    if quoi == "barre":
        return barre(vm, nombre(0, 5))
    if quoi == "plein":
        return plein(vm, nombre(0, 3), "avant" in a)
    if quoi == "horloge":
        return horloge(vm)
    if quoi == "capture" and a:
        return vm.capture(a[0])
    if quoi == "commande" and a:
        return print(vm.sh(a[0], 600), end="")
    sys.exit(__doc__)


if __name__ == "__main__":
    sys.exit(1 if main() else 0)
