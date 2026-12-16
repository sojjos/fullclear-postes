#!/usr/bin/env python3
"""Valide autoinstall.yaml avec le schéma JSON de subiquity.

Usage : python3 -I tests/valider-autoinstall.py <autoinstall.yaml> <autoinstall-schema.json>

Le schéma vient du dépôt canonical/subiquity (fichier autoinstall-schema.json) ;
lancer-essais.sh le télécharge. Le schéma accepte les clés inconnues au premier niveau :
on les vérifie donc aussi à part, et on vérifie que chaque fichier copié depuis
/cdrom/fullclear existe dans le dépôt.
"""
import json
import pathlib
import re
import sys

import jsonschema
import yaml

fichier, schema_fichier = map(pathlib.Path, sys.argv[1:3])
racine = fichier.resolve().parent
doc = yaml.safe_load(fichier.read_text(encoding="utf-8"))
schema = json.loads(schema_fichier.read_text(encoding="utf-8"))

erreurs = []
if set(doc) != {"autoinstall"}:
    erreurs.append(f"clé de premier niveau attendue : autoinstall (trouvé {sorted(doc)})")
config = doc.get("autoinstall", {})

for e in jsonschema.Draft7Validator(schema).iter_errors(config):
    erreurs.append(f"schéma : {'/'.join(map(str, e.path)) or '(racine)'} : {e.message}")

inconnues = set(config) - set(schema["properties"])
if inconnues:
    erreurs.append(f"clés inconnues de subiquity : {sorted(inconnues)}")

# Fichiers lus sur la clé : /cdrom/fullclear/X correspond à postes/poste/X
# (sauf le paquet RustDesk, téléchargé par outils/preparer-iso.sh).
for commande in config.get("late-commands", []):
    texte = commande if isinstance(commande, str) else " ".join(commande)
    for chemin in re.findall(r"/cdrom/fullclear/([^\s]+)", texte):
        chemin = chemin.rstrip("/.")
        # /cdrom/fullclear/poste est ce dossier lui-même (copié par outils/preparer-iso.sh).
        if chemin == "poste":
            continue
        if chemin.startswith("poste/"):
            chemin = chemin[len("poste/"):]
        if chemin.startswith("rustdesk/"):
            continue
        if not (racine / chemin).exists():
            erreurs.append(f"fichier absent du dépôt : {chemin}")

if erreurs:
    print("autoinstall.yaml : ÉCHEC")
    for e in erreurs:
        print(" -", e)
    sys.exit(1)
print(f"autoinstall.yaml : conforme au schéma subiquity ({len(config)} sections, {len(config.get('late-commands', []))} commandes de fin)")
