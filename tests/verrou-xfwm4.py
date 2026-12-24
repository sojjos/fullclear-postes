"""Essai du verrou XFCE (essai-bureau-xfce.sh) : lit en continu l'image de l'écran virtuel (Xvfb -fbdir /dev/shm).

voir : dit si la fenêtre rose et le bureau (barre, dock) sont visibles maintenant.
tuer : tue xfwm4 (compte « employe »), lit l'écran sans pause pendant 8 s, dit ce qui s'est vu et qui a relancé xfwm4.
       autre_que_verrou : durée pendant laquelle autre chose que le verrou (écran noir) était à l'écran ; fin : encore à la fin.
"""
import mmap, os, pwd, signal, struct, sys, time

# Lancé depuis la machine d'essai (FC_RACINE : /proc/<n° du conteneur>/root) pour ne pas partager le processeur limité du conteneur.
RACINE = os.environ.get("FC_RACINE", "")
UID = int(os.environ.get("FC_UID") or pwd.getpwnam("employe").pw_uid)
ROSE, BUREAU = b"\xff\x00\xff", b"\x33\x16\x01"   # bleu, vert, rouge ; BUREAU : #011633, barre et dock Full Clear
f = open(RACINE + "/dev/shm/Xvfb_screen0", "rb")
m = mmap.mmap(f.fileno(), 0, prot=mmap.PROT_READ)
e = struct.unpack(">25I", m[:100])
taille, largeur, hauteur, octets, couleurs = e[0], e[4], e[5], e[12], e[19]
debut = taille + couleurs * 12

def ici(p):   # processus de ce conteneur-là seulement : deux essais en même temps se tuaient l'un l'autre leurs programmes
    return os.stat(f"/proc/{p}").st_uid == UID and os.path.samestat(os.stat(f"/proc/{p}/root"), os.stat(RACINE or "/"))

def xfwm4():
    r = {}
    for p in filter(str.isdigit, os.listdir("/proc")):
        try:
            if ici(p) and open(f"/proc/{p}/comm").read().strip() == "xfwm4":
                s = open(f"/proc/{p}/stat").read().rsplit(")", 1)[1].split()
                if s[0] != "Z": r[int(p)] = int(s[1])
        except OSError: pass
    return r

def ligne(y): return m[debut + y * octets:debut + y * octets + largeur * 4]

def lire():
    rose = any(ligne(y).count(ROSE) > 100 for y in range(260, 760, 50))
    barre = ligne(6).count(BUREAU) > 100
    dock = sum(m[debut + y * octets + 12:debut + y * octets + 15] == BUREAU for y in range(100, hauteur - 50, 20)) > 10
    allumes = sum(any(ligne(y)[::4]) or any(ligne(y)[1::4]) or any(ligne(y)[2::4]) for y in range(0, hauteur, 32))
    return rose, barre or dock, allumes

mot = lambda v: "oui" if v else "non"
if sys.argv[1] == "voir":
    r = lire(); print(f"rose={mot(r[0])} bureau={mot(r[1])} lignes_allumees={r[2]}"); sys.exit()
if sys.argv[1] == "suivre":
    # suivre <programme> : le tue, puis lit l'écran 4 s (FC_DUREE) ; tout changement des couleurs par rapport au verrou, hors saisie.
    def signature(): return frozenset(m[debut + y * octets + x * 4:debut + y * octets + x * 4 + 3] for y in (6, 100, 200, 260, 300, 900, 1000) for x in range(0, largeur, 12))
    ref = signature(); n = 0
    for p in filter(str.isdigit, os.listdir("/proc")):
        try:
            a = open(f"/proc/{p}/cmdline").read().split("\0")
            if ici(p) and any(os.path.basename(x) == sys.argv[2] for x in a[:2]): os.kill(int(p), signal.SIGKILL); n += 1
        except OSError: pass
    t0 = prec = time.monotonic(); tout = trou = 0.0; images = 0
    while time.monotonic() - t0 < float(os.environ.get("FC_DUREE", 4)):
        autre = signature() - ref; t = time.monotonic(); images += 1
        if autre: tout += t - prec
        trou = max(trou, t - prec); prec = t
    print(f"tues={n} images={images} plus_long_trou={trou * 1000:.1f}ms autre_que_verrou={tout * 1000:.1f}ms fin={mot(bool(autre))}"); sys.exit()
avant = xfwm4(); ref = lire()[2]
for p in avant: os.kill(p, signal.SIGKILL)
t0 = time.monotonic(); images = allumes = 0; rose = bureau = False; premier = None; duree = tout = 0.0; prec = t0
while time.monotonic() - t0 < 8:
    r = lire(); images += 1; allumes = max(allumes, r[2]); rose |= r[0]; bureau |= r[1]
    t = time.monotonic()
    if r[0] or r[1]:
        duree += t - prec
        if premier is None: premier = t - t0
    if r[2] > ref: tout += t - prec   # n'importe quel point allumé en plus du verrou
    prec = t
nouveau = {p: pp for p, pp in xfwm4().items() if p not in avant}
parents = {open(f"/proc/{pp}/comm").read().strip() for pp in nouveau.values()}
print(f"rose={mot(rose)} bureau={mot(bureau)} images={images} lignes_allumees={ref}->{allumes}"
      + f" autre_que_verrou={tout * 1000:.1f}ms fin={mot(r[2] > ref)}"
      + (f" vu_a={premier * 1000:.0f}ms duree={duree * 1000:.0f}ms" if premier is not None else "") + f" relance={','.join(sorted(parents)) or 'aucune'}")
