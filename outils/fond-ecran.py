#!/usr/bin/env python3
"""Écrit le SVG du fond d'écran Full Clear pour une taille donnée (rendu ensuite par outils/generer-images.sh).

Fidèle à marque/reference-fond-ecran.png (1536 x 1024) : fond bleu nuit presque noir, léger dégradé radial ;
à droite, le logo FC officiel (F rouge, C et ellipse blancs : variante couleur dont le bleu devient le blanc de la
variante blanche) ; dessous « FULL CLEAR » en capitales espacées gris clair (Montserrat) et un court trait rouge.
Toutes les mesures sont relevées sur la référence et exprimées en unités u = hauteur / 1024 : le logo garde sa
taille par rapport à la hauteur de l'écran et sa distance au bord droit, quel que soit le format (16:9, 16:10).
Le logo n'est jamais déformé (proportions du viewBox officiel 238 x 127).

Usage : fond-ecran.py <largeur> <hauteur> <logo couleur officiel .svg>  (SVG sur la sortie standard)
Bibliothèque standard seulement.
"""
import re
import sys

NAVY_FONCE_CENTRE = "#0C1320"   # centre du dégradé (relevé sur la référence)
NAVY_FONCE_MILIEU = "#080C14"
NOIR_BLEUTE = "#030407"         # bords
ROUGE = "#970B13"               # rouge de la marque
BLANC = "#FFFFFF"               # blanc de la variante « blanc » du set graphique
GRIS_TEXTE = "#8B93A5"          # « FULL CLEAR » (relevé sur la référence)
BLEU_MARQUE = "#012C62"


def logo_interieur(chemin):
    svg = open(chemin, encoding="utf-8").read()
    vb = re.search(r'viewBox="([0-9. ]+)"', svg).group(1)
    corps = re.search(r"<svg[^>]*>(.*)</svg>", svg, re.S).group(1)
    corps = re.sub(r"<title>.*?</title>", "", corps, flags=re.S)
    # Sur fond sombre : le bleu de la marque devient le blanc officiel ; le rouge reste le rouge de la marque.
    if BLEU_MARQUE not in corps or ROUGE not in corps:
        sys.exit("logo inattendu : couleurs de la marque absentes")
    return vb, corps.replace(BLEU_MARQUE, BLANC)


def main():
    largeur, hauteur, chemin_logo = int(sys.argv[1]), int(sys.argv[2]), sys.argv[3]
    u = hauteur / 1024.0
    vb, logo = logo_interieur(chemin_logo)
    vb_l, vb_h = [float(v) for v in vb.split()[2:4]]
    # Mesures de la référence (1536 x 1024).
    logo_h = 164 * u
    logo_l = logo_h * vb_l / vb_h          # proportions du logo officiel, jamais déformé
    droite = largeur - 246 * u             # bord droit du logo, du texte et du trait
    logo_haut = 299 * u
    taille_texte = 18.6 * u                # capitales de 13 u (hauteur des capitales de Montserrat : 0,70 em)
    espacement = 6.5 * u
    ligne_base = 502 * u
    trait_l, trait_h, trait_haut = 61 * u, 2 * u, 523 * u
    # Dégradé légèrement elliptique (plus court en hauteur, comme la référence).
    centre_x, centre_y, rayon = largeur - 304 * u, 544 * u, 880 * u
    print(f'''<svg xmlns="http://www.w3.org/2000/svg" xmlns:inkscape="http://www.inkscape.org/namespaces/inkscape"
     width="{largeur}" height="{hauteur}" viewBox="0 0 {largeur} {hauteur}">
  <defs>
    <radialGradient id="fond" gradientUnits="userSpaceOnUse" cx="{centre_x:.2f}" cy="{centre_y:.2f}" r="{rayon:.2f}"
        gradientTransform="translate({centre_x:.2f} {centre_y:.2f}) scale(1 0.8) translate({-centre_x:.2f} {-centre_y:.2f})">
      <stop offset="0" stop-color="{NAVY_FONCE_CENTRE}"/>
      <stop offset="0.5" stop-color="{NAVY_FONCE_MILIEU}"/>
      <stop offset="1" stop-color="{NOIR_BLEUTE}"/>
    </radialGradient>
  </defs>
  <rect width="{largeur}" height="{hauteur}" fill="url(#fond)"/>
  <svg x="{droite - logo_l:.2f}" y="{logo_haut:.2f}" width="{logo_l:.2f}" height="{logo_h:.2f}" viewBox="{vb}"
       preserveAspectRatio="xMidYMid meet">{logo}</svg>
  <text x="{droite:.2f}" y="{ligne_base:.2f}" text-anchor="end" fill="{GRIS_TEXTE}"
        font-family="Montserrat" font-weight="400" font-size="{taille_texte:.2f}"
        letter-spacing="{espacement:.2f}">FULL CLEAR</text>
  <rect x="{droite - trait_l:.2f}" y="{trait_haut:.2f}" width="{trait_l:.2f}" height="{trait_h:.2f}" fill="{ROUGE}"/>
</svg>''')


if __name__ == "__main__":
    main()
