#!/usr/bin/env python3
"""Refuse un autoinstall.yaml qui aurait besoin du réseau pendant l'installation.

Usage : python3 -I outils/controler-autoinstall.py <autoinstall.yaml> <dossier>

Le dossier contient ce que outils/preparer-iso.sh tire de l'ISO officielle : dists/ (listes des paquets de l'ISO) et
casper/ (install-sources.yaml et *.manifest, paquets du système copié sur le disque).

Pourquoi : le 23/12/2026, « ssh: install-server: true » a arrêté l'installateur Xubuntu sans réseau, disque déjà effacé :
openssh-server est dans l'ISO Ubuntu, pas dans l'ISO Xubuntu. L'installateur (subiquity) n'a que l'ISO officielle : notre
pool (/fullclear/paquets) ne lui sert pas, seul hors-ligne/preparer-cible.sh le lit. Un paquet demandé par une section
d'autoinstall.yaml doit donc être dans l'ISO officielle.

Règles lues dans le code de subiquity (ISO 26.04.1). Pas de contrôle des langues : sans réseau, l'installateur ne demande
que les paquets de langue présents dans l'ISO. Pilotes, codecs et mises à jour : sautés sans réseau.
"""
import pathlib
import re
import sys

import yaml

fichier, dossier = map(pathlib.Path, sys.argv[1:3])
auto = yaml.safe_load(fichier.read_text(encoding="utf-8"))["autoinstall"]
sources = yaml.safe_load((dossier / "casper/install-sources.yaml").read_text(encoding="utf-8"))

# Paquets de l'ISO : son dépôt, et le système installé (couches minimal, minimal.standard : un manifeste par couche,
# en différence avec la précédente, lignes « +paquet version »).
iso = set()
listes = list((dossier / "dists").rglob("Packages"))
for f in listes:
    iso.update(re.findall(r"^Package: (\S+)$", f.read_text(encoding="utf-8"), re.M))
if not iso:
    sys.exit("contrôle d'autoinstall.yaml : aucune liste de paquets dans l'ISO")
source = auto.get("source", {}).get("id")
choix = [s for s in sources["sources"] if (s["id"] == source if source else s.get("default"))]
if len(choix) != 1:
    sys.exit(f"contrôle d'autoinstall.yaml : système à installer introuvable dans l'ISO ({source or 'défaut'})")
couches = choix[0]["path"].removesuffix(".squashfs").split(".")
for n in range(1, len(couches) + 1):
    manifeste = dossier / "casper" / (".".join(couches[:n]) + ".manifest")
    if not manifeste.exists():
        sys.exit(f"contrôle d'autoinstall.yaml : {manifeste.name} absent de l'ISO")
    iso.update(re.findall(r"^\+?([a-z0-9][a-z0-9.+-]+)(?::[a-z0-9]+)?\t", manifeste.read_text(encoding="utf-8"), re.M))

demandes = {}


def demande(origine, *paquets):
    for p in paquets:
        demandes.setdefault(p, origine)


demande("démarrage UEFI", "efibootmgr", "grub-efi-amd64-signed", "shim-signed")
noyau = auto.get("kernel", {})
if "flavor" in noyau:
    demande("section kernel", "linux-" + noyau["flavor"] if noyau["flavor"] != "generic" else "linux-generic")
else:
    demande("section kernel", noyau.get("package") or sources["kernel"]["default"])
demande("section packages", *auto.get("packages", []))
if auto.get("ssh", {}).get("install-server"):
    demande("section ssh (install-server)", "openssh-server")
if "active-directory" in auto:
    demande("section active-directory", "adcli", "realmd", "sssd")
if "wifis" in str(auto.get("network", "")):
    demande("section network (Wi-Fi)", "wpasupplicant")
rangement = auto.get("storage", {}).get("layout", {})
if rangement.get("name") == "lvm":
    demande("section storage (LVM)", "lvm2")
if rangement.get("name") == "zfs":
    demande("section storage (ZFS)", "zfsutils-linux")
if "password" in rangement:
    demande("section storage (chiffrement)", "cryptsetup")

erreurs = [f"{p} demandé par : {origine}, absent de l'ISO officielle" for p, origine in demandes.items() if p not in iso]
if auto.get("snaps"):
    erreurs.append("section snaps : téléchargement depuis internet")
if auto.get("apt", {}).get("fallback") != "offline-install":
    erreurs.append("section apt : « fallback: offline-install » attendu, sinon arrêt sans miroir")
# Commandes de début et de fin : rien qui télécharge. Les paquets passent par hors-ligne/preparer-cible.sh (notre pool).
for section in ("early-commands", "late-commands"):
    for c in auto.get(section, []):
        texte = c if isinstance(c, str) else " ".join(c)
        trouve = re.search(r"(?<![\w./-])(apt|apt-get|aptitude|snap|curl|wget|pip3?|git)(?![\w./-])", texte)
        if trouve:
            erreurs.append(f"{section} : « {trouve.group(1)} » a besoin du réseau : {texte.strip()[:80]}")

if erreurs:
    print("autoinstall.yaml a besoin du réseau : l'installation s'arrêterait, disque déjà effacé.")
    for e in erreurs:
        print(" -", e)
    sys.exit(1)
print(f"autoinstall.yaml : {len(demandes)} paquets demandés, tous dans l'ISO officielle ({', '.join(sorted(demandes))})")
