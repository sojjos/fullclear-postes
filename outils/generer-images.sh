#!/usr/bin/env bash
# Génère les images des postes Full Clear à partir du set graphique officiel (marque/, copié de la branche
# « graphique » de fullclear-postes : SVG, LISEZ-MOI-set-graphique.txt) et des couleurs de la marque.
# Reproductible : relancer après un changement de logo ou de couleur, puis commiter les PNG.
# Outils (sur la machine qui génère, PAS sur les postes) : python3, rsvg-convert (paquet librsvg2-bin),
# ImageMagick (convert ou magick), police Montserrat (paquet fonts-montserrat).
#   outils/generer-images.sh            écrit dans images/ (et l'aperçu dans docs/)
#   outils/generer-images.sh <dossier>  écrit ailleurs (aperçus)
set -euo pipefail
racine="$(cd "$(dirname "$0")/.." && pwd)"
sortie="${1:-$racine/images}"
apercu="${1:-$racine/docs}"
src="$racine/marque"
NAVY="#012C62"; ROUGE="#970B13"; BLANC="#FFFFFF"
IM="$(command -v magick || command -v convert)" || { echo "ImageMagick manquant" >&2; exit 1; }
command -v rsvg-convert >/dev/null || { echo "rsvg-convert manquant (paquet librsvg2-bin)" >&2; exit 1; }
fc-match -f '%{family}' Montserrat | grep -q Montserrat || { echo "police Montserrat manquante (paquet fonts-montserrat)" >&2; exit 1; }
t="$(mktemp -d)"; trap 'rm -rf "$t"' EXIT
mkdir -p "$sortie" "$apercu"
png() { "$IM" "$1" -depth 8 -strip -define png:compression-level=9 "$2"; }

# Fond du bureau, de l'écran verrouillé et des écrans de connexion : fidèle à marque/reference-fond-ecran.png
# (voir outils/fond-ecran.py). 16:9 en 3840 x 2160, 16:10 en 2560 x 1600 et 3:2 en 3000 x 2000 (format de la
# référence, Surface Laptop Go) ; le rôle installe l'un des trois sous le nom fond-ecran.png (base_fond_ecran_format). Pas de bruit ajouté : le dégradé reste net et léger.
for format in 16x9:3840:2160 16x10:2560:1600 3x2:3000:2000; do
  IFS=: read -r nom l h <<< "$format"
  python3 "$racine/outils/fond-ecran.py" "$l" "$h" "$src/fullclear_logo_couleur.svg" > "$t/fond-$nom.svg"
  rsvg-convert "$t/fond-$nom.svg" -o "$t/fond-$nom.png"
  png "$t/fond-$nom.png" "$sortie/fond-ecran-$nom.png"
done
# Aperçu réduit (documentation, pas installé sur les postes).
"$IM" "$sortie/fond-ecran-16x9.png" -resize 960x540 -strip "$apercu/apercu-fond-ecran.png"

# Logo de l'écran de démarrage (Plymouth, « watermark.png » du thème fullclear) : logo officiel F rouge, C et ellipse
# blancs (bleu remplacé par le blanc officiel, comme sur le fond), 360 px de large, fond transparent.
sed 's/#012C62/#FFFFFF/' "$src/fullclear_logo_couleur.svg" > "$t/logo-sombre.svg"
rsvg-convert -w 360 "$t/logo-sombre.svg" -o "$t/logo-demarrage.png"
"$IM" "$t/logo-demarrage.png" -strip "$sortie/logo-demarrage.png"

# Logo de l'écran de connexion (GDM) : logo blanc sur fond transparent, l'écran de connexion est sombre.
rsvg-convert -h 120 "$src/fullclear_logo_blanc.svg" -o "$t/logo-connexion.png"
"$IM" "$t/logo-connexion.png" -strip "$sortie/logo-connexion.png"

# Icônes génériques Full Clear (pas de logo de marque tiers) : tuile arrondie à la couleur Full Clear et
# pictogramme blanc simple. Dessinées en 1024 puis réduites en 256 pour des bords nets.
tuile() { "$IM" -size 1024x1024 xc:none -fill "$1" -draw "roundrectangle 32,32 991,991 180,180" "$2"; }
# Odoo (gestion) : grille de quatre cases, comme un menu d'applications.
tuile "$NAVY" "$t/odoo.png"
"$IM" "$t/odoo.png" -fill "$BLANC" \
  -draw "roundrectangle 262,262 482,482 40,40" -draw "roundrectangle 542,262 762,482 40,40" \
  -draw "roundrectangle 262,542 482,762 40,40" -draw "roundrectangle 542,542 762,762 40,40" \
  -resize 256x256 -strip "$sortie/icone-odoo.png"
# Google Drive (documents partagés) : dossier.
tuile "$ROUGE" "$t/drive.png"
"$IM" "$t/drive.png" -fill "$BLANC" \
  -draw "roundrectangle 232,300 520,420 36,36" \
  -draw "roundrectangle 232,360 792,744 44,44" \
  -fill "$ROUGE" -draw "rectangle 232,404 792,420" \
  -resize 256x256 -strip "$sortie/icone-google-drive.png"

# Assistant IA : bulle de dialogue avec trois points.
tuile "$NAVY" "$t/assistant.png"
"$IM" "$t/assistant.png" -fill "$BLANC" \
  -draw "roundrectangle 222,262 802,682 90,90" \
  -draw "polygon 330,660 470,660 300,800" \
  -fill "$ROUGE" -draw "circle 372,472 372,514" -draw "circle 512,472 512,514" -draw "circle 652,472 652,514" \
  -resize 256x256 -strip "$sortie/icone-assistant-ia.png"

for f in fond-ecran-16x9 fond-ecran-16x10 fond-ecran-3x2 logo-demarrage logo-connexion icone-odoo icone-google-drive icone-assistant-ia; do
  printf '%-22s %s\n' "$f.png" "$("$IM" identify -format '%wx%h' "$sortie/$f.png" 2>/dev/null || identify -format '%wx%h' "$sortie/$f.png")"
done
