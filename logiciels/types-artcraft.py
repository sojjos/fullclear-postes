#!/usr/bin/env python3
# Full Clear : formats que les applications ArtCraft installées déclarent VRAIMENT (ligne MimeType de leur .desktop).
# Lancé par Ansible (tasks/navigateur.yml) sur le poste. Argument : JSON {"ordre": [...], "exclus": [...]}.
#   ordre   applications dans l'ordre de préférence (un format déclaré par deux applications va à la première)
#   exclus  formats jamais donnés à ArtCraft (pages web : Chrome)
# Sortie : JSON {"type MIME": "ai.storyteller.<app>.desktop"} trié, sur une ligne.
import json
import os
import sys

reglage = json.loads(sys.argv[1])
dossier = "/usr/share/applications"
defauts = {}
for app in reglage["ordre"]:
    nom = "ai.storyteller.%s.desktop" % app
    chemin = os.path.join(dossier, nom)
    if not os.path.isfile(chemin):
        continue
    types = []
    dans_entree = False
    with open(chemin, encoding="utf-8", errors="replace") as f:
        for ligne in f:
            ligne = ligne.strip()
            if ligne.startswith("["):
                dans_entree = ligne == "[Desktop Entry]"
            elif dans_entree and ligne.startswith("MimeType="):
                types = [t.strip() for t in ligne[len("MimeType="):].split(";") if t.strip()]
    for t in types:
        if t not in reglage["exclus"] and "/" in t and t not in defauts:
            defauts[t] = nom
print(json.dumps(dict(sorted(defauts.items())), ensure_ascii=True))
