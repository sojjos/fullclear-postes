# Images Full Clear

Générées par `outils/generer-images.sh` à partir du logo (`marque/logo-blanc.svg`) et des couleurs de la marque
(navy `#012C62`, rouge `#970B13`). Pour les refaire après un changement de logo ou de couleur :
`outils/generer-images.sh`, puis commiter les PNG. Outils : `rsvg-convert` (paquet `librsvg2-bin`) et ImageMagick.

| Fichier | Usage | Taille |
|---|---|---|
| `fond-ecran.png` | fond du bureau (GNOME, XFCE) et de l'écran de connexion LightDM | 3840 x 2160 |
| `fond-verrouillage.png` | fond de l'écran verrouillé (GNOME) | 3840 x 2160 |
| `logo-connexion.png` | logo de l'écran de connexion GDM (blanc, fond transparent) | 225 x 120 |
| `icone-odoo.png` | icône du raccourci Odoo : icône générique Full Clear (pas le logo d'Odoo) | 256 x 256 |
| `icone-google-drive.png` | icône du raccourci Google Drive : icône générique Full Clear (pas le logo de Google) | 256 x 256 |
| `icone-assistant-ia.png` | icône du raccourci Assistant IA Full Clear (bulle de dialogue) | 256 x 256 |

Sur le poste, ils sont copiés dans `/usr/share/fullclear/images/`.
