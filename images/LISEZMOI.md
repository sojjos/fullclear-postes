# Images Full Clear

Générées par `outils/generer-images.sh` à partir du set graphique officiel (`marque/` : logos SVG,
`LISEZ-MOI-set-graphique.txt`, `reference-fond-ecran.png`) et des couleurs de la marque (navy `#012C62`, rouge
`#970B13`, police Montserrat). Pour les refaire : `outils/generer-images.sh`, puis commiter les PNG. Outils, sur la
machine qui génère seulement : python3, `rsvg-convert` (paquet `librsvg2-bin`), ImageMagick, police Montserrat
(paquet `fonts-montserrat`). Le résultat est identique d'une fois à l'autre.

| Fichier | Usage | Taille |
|---|---|---|
| `fond-ecran-16x9.png` | fond Full Clear 16:9 : bureau GNOME et XFCE, écran verrouillé, écrans de connexion GDM et LightDM | 3840 x 2160 |
| `fond-ecran-16x10.png` | le même en 16:10 | 2560 x 1600 |
| `fond-ecran-3x2.png` | le même en 3:2 (format de la référence, Surface Laptop Go) | 3000 x 2000 |
| `logo-connexion.png` | logo de l'écran de connexion GDM (logo blanc officiel, fond transparent) | 225 x 120 |
| `icone-odoo.png` | icône du raccourci Odoo : icône générique Full Clear (pas le logo d'Odoo) | 256 x 256 |
| `icone-google-drive.png` | icône du raccourci Google Drive : icône générique Full Clear (pas le logo de Google) | 256 x 256 |
| `icone-assistant-ia.png` | icône du raccourci Assistant IA Full Clear (bulle de dialogue) | 256 x 256 |
| `icone-gmail.png`, `icone-agenda.png`, `icone-meet.png`, `icone-docs.png`, `icone-sheets.png`, `icone-google-maps.png` | icônes des raccourcis Google (enveloppe, calendrier, caméra, page, tableau, repère) : icônes génériques Full Clear, pas les logos de Google | 256 x 256 |

Sur le poste, ils sont copiés dans `/usr/share/fullclear/images/` ; le fond au format de l'écran y est installé sous
le nom `fond-ecran.png`, auquel pointent tous les réglages (`base_fond_ecran_format: auto` : format le plus proche de
la résolution native lue dans `/sys/class/drm`, écran intégré d'abord ; 16:9 si elle est inconnue).

**Fond Full Clear** (`outils/fond-ecran.py`) : fidèle à `marque/reference-fond-ecran.png`, mesures relevées sur la
référence et rapportées à la hauteur de l'écran : fond bleu nuit presque noir, dégradé radial léger (`#0C1320` vers
`#030407`) ; à droite le logo FC officiel (variante couleur dont le bleu devient le blanc officiel : F et trait rouges
`#970B13`, C et ellipse blancs), jamais déformé ; dessous « FULL CLEAR » en Montserrat, capitales espacées gris clair
`#8B93A5`, et un trait rouge court. Marge : le logo est à 0,24 hauteur d'écran du bord droit et à 0,29 du haut, bien
plus que la hauteur du F demandée par le set graphique. Écart voulu avec la référence : blanc officiel `#FFFFFF` au lieu
du blanc cassé `#EEF1F6` de l'image de référence. Aperçu réduit : `docs/apercu-fond-ecran.png`.

`installation-inachevee.png` : fond de l'écran de connexion LightDM quand le premier démarrage n'a pas fini
(`premier-demarrage/installation-inachevee.sh`). Texte en police Inter, couleurs Full Clear.
