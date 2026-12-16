#!/usr/bin/env bash
# Génère les images des postes Full Clear à partir du logo (marque/*.svg) et des couleurs de la marque.
# Reproductible : relancer après un changement de logo ou de couleur, puis commiter les PNG.
# Outils : rsvg-convert (paquet librsvg2-bin) et ImageMagick (convert ou magick).
#   outils/generer-images.sh            écrit dans images/
#   outils/generer-images.sh <dossier>  écrit ailleurs (aperçus)
set -euo pipefail
racine="$(cd "$(dirname "$0")/.." && pwd)"
sortie="${1:-$racine/images}"
src="$racine/marque"
NAVY="#012C62"; NAVY_CLAIR="#0B3F82"; ROUGE="#970B13"; BLANC="#FFFFFF"
IM="$(command -v magick || command -v convert)" || { echo "ImageMagick manquant" >&2; exit 1; }
command -v rsvg-convert >/dev/null || { echo "rsvg-convert manquant (paquet librsvg2-bin)" >&2; exit 1; }
t="$(mktemp -d)"; trap 'rm -rf "$t"' EXIT
mkdir -p "$sortie"

# Fond du bureau : dégradé navy discret, logo blanc au centre. 3840 x 2160 (4K, réduit par GNOME et XFCE).
rsvg-convert -w 1100 "$src/logo-blanc.svg" -o "$t/logo-fond.png"
"$IM" -size 3840x2160 radial-gradient:"$NAVY_CLAIR"-"$NAVY" \
  "$t/logo-fond.png" -gravity center -composite -depth 8 -strip -define png:compression-level=9 "$sortie/fond-ecran.png"

# Fond de l'écran verrouillé : navy uni, logo plus petit et atténué (l'heure s'affiche par-dessus).
rsvg-convert -w 700 "$src/logo-blanc.svg" -o "$t/logo-verrou.png"
"$IM" "$t/logo-verrou.png" -channel A -evaluate multiply 0.35 +channel "$t/logo-verrou-attenue.png"
"$IM" -size 3840x2160 xc:"$NAVY" "$t/logo-verrou-attenue.png" -gravity center -composite -depth 8 -strip -define png:compression-level=9 "$sortie/fond-verrouillage.png"

# Logo de l'écran de connexion (GDM) : logo blanc sur fond transparent, l'écran de connexion est sombre.
rsvg-convert -h 120 "$src/logo-blanc.svg" -o "$t/logo-connexion.png"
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

for f in fond-ecran fond-verrouillage logo-connexion icone-odoo icone-google-drive icone-assistant-ia; do
  printf '%-22s %s\n' "$f.png" "$("$IM" identify -format '%wx%h' "$sortie/$f.png" 2>/dev/null || identify -format '%wx%h' "$sortie/$f.png")"
done
