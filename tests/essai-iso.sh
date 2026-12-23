#!/usr/bin/env bash
# Essai de outils/preparer-iso.sh.
#  1. Toujours : refus sans TANG_THP ; refus d'un miroir dont SHA256SUMS n'est pas signé par Ubuntu.
#  1b. Toujours, en quelques secondes : outils/controler-autoinstall.py sur les listes de paquets de l'ISO Xubuntu 26.04.1
#     (tests/iso-xubuntu-26.04.1, noms seulement) : rien dans autoinstall.yaml n'a besoin du réseau, et les fautes connues
#     sont refusées (section ssh du 23/12/2026, packages, snaps, apt dans une commande...).
#  2. ISO_REEL=1 : fabrique les deux vraies ISO (Ubuntu et Xubuntu 26.04) et contrôle leur contenu.
#     CACHE_ISO=<dossier> évite de retélécharger les ISO officielles (environ 10,5 Go).
#  3. COMMIT_REEL=1 (avec CACHE_ISO) : fichier COMMIT de l'ISO Xubuntu selon le clone (propre et publié, modifié,
#     commit local non publié).
# À lancer depuis postes/poste.
set -euo pipefail
racine="$PWD"
echecs=0
ok() { echo "  OK    $1"; }
ko() { echo "  ÉCHEC $1"; echecs=$((echecs + 1)); }
travail="$(mktemp -d)"
trap 'rm -rf "$travail"; [ -n "${serveur:-}" ] && kill "$serveur" 2>/dev/null || true' EXIT
THP_ESSAI="EssaiEmpreinteTangFactice0123456789abcd"

echo "1. Refus"
if SORTIE_ISO="$travail/s0" bash outils/preparer-iso.sh >"$travail/r0.txt" 2>&1; then ko "refus sans TANG_THP"; else
  grep -q "TANG_THP manquant" "$travail/r0.txt" && ok "refus sans TANG_THP" || ko "message sans TANG_THP"; fi
if SORTIE_ISO="$travail/s0" TANG_THP="$THP_ESSAI" HORS_LIGNE=peut-etre bash outils/preparer-iso.sh >"$travail/r0b.txt" 2>&1; then ko "refus d'un HORS_LIGNE invalide"; else
  grep -q "HORS_LIGNE vaut oui ou non" "$travail/r0b.txt" && ok "refus d'un HORS_LIGNE invalide" || ko "message HORS_LIGNE"; fi
if SORTIE_ISO="$travail/s0" TANG_THP="$THP_ESSAI" INSTALLATEUR_AUTO=peut-etre bash outils/preparer-iso.sh >"$travail/r0e.txt" 2>&1; then ko "refus d'un INSTALLATEUR_AUTO invalide"; else
  grep -q "INSTALLATEUR_AUTO vaut oui ou non" "$travail/r0e.txt" && ok "refus d'un INSTALLATEUR_AUTO invalide" || ko "message INSTALLATEUR_AUTO"; fi
if SORTIE_ISO="$travail/s0" TANG_THP="$THP_ESSAI" FC_RUSTDESK_SERVEUR=rustdesk.fullclear.be FC_RUSTDESK_CLE_PUBLIQUE=pasunecle bash outils/preparer-iso.sh >"$travail/r0c.txt" 2>&1; then ko "refus d'une clé RustDesk mal formée"; else
  grep -q "FC_RUSTDESK_CLE_PUBLIQUE invalide" "$travail/r0c.txt" && ok "refus d'une clé publique RustDesk mal formée" || ko "message clé RustDesk"; fi
if SORTIE_ISO="$travail/s0" TANG_THP="$THP_ESSAI" FC_RUSTDESK_CLE_PUBLIQUE="$(head -c 32 /dev/urandom | base64)" bash outils/preparer-iso.sh >"$travail/r0d.txt" 2>&1; then ko "refus d'une clé RustDesk sans serveur"; else
  grep -q "FC_RUSTDESK_SERVEUR invalide" "$travail/r0d.txt" && ok "refus d'une clé publique RustDesk sans serveur" || ko "message serveur RustDesk"; fi
mkdir -p "$travail/miroir/iso"; echo factice > "$travail/miroir/iso/LISEZMOI.txt"
xorriso -as mkisofs -quiet -o "$travail/miroir/ubuntu-26.04.1-desktop-amd64.iso" "$travail/miroir/iso"
(cd "$travail/miroir" && sha256sum ubuntu-26.04.1-desktop-amd64.iso | sed 's/  / */' > SHA256SUMS && echo "signature factice" > SHA256SUMS.gpg)
port=18080; (cd "$travail/miroir" && exec python3 -m http.server "$port" --bind 127.0.0.1 >/dev/null 2>&1) & serveur=$!
sleep 1
# Copie avec une clé de signature d'essai (le dépôt de travail n'en a pas ; le dépôt publié, si).
rsync -a --exclude tests/ "$racine/" "$travail/avec-cle/"
ssh-keygen -q -t ed25519 -N "" -C essai -f "$travail/cle-essai" >/dev/null
printf 'essai namespaces="git" %s\n' "$(cut -d' ' -f1,2 "$travail/cle-essai.pub")" >> "$travail/avec-cle/cles/signataires-autorises"
if SORTIE_ISO="$travail/s1" TANG_THP="$THP_ESSAI" SAVEURS=ubuntu MIROIR_UBUNTU="http://127.0.0.1:$port" \
   bash "$travail/avec-cle/outils/preparer-iso.sh" >"$travail/r1.txt" 2>&1; then ko "refus d'un SHA256SUMS non signé par Ubuntu"; else
  grep -q "signature de SHA256SUMS invalide" "$travail/r1.txt" && ok "refus d'un SHA256SUMS non signé par Ubuntu" || { ko "message signature"; tail -3 "$travail/r1.txt"; }; fi
[ -z "$(ls "$travail/s1" 2>/dev/null | grep '\.iso$')" ] && ok "aucune ISO produite après un refus" || ko "ISO produite malgré le refus"
# Garde-fou : une clé privée oubliée dans le dépôt doit bloquer la fabrication, avant tout téléchargement.
rsync -a --exclude tests/ "$racine/" "$travail/copie/"
openssl genpkey -algorithm ed25519 -out "$travail/copie/images/oubli.pem" 2>/dev/null
if SORTIE_ISO="$travail/s2" TANG_THP="$THP_ESSAI" SAVEURS=ubuntu MIROIR_UBUNTU="http://127.0.0.1:$port" \
   bash "$travail/copie/outils/preparer-iso.sh" >"$travail/r3.txt" 2>&1; then ko "refus d'une clé privée dans le contenu"; else
  grep -q "ressemble à un secret" "$travail/r3.txt" && ok "refus d'une clé privée oubliée dans le dépôt" || { ko "message clé privée"; tail -3 "$travail/r3.txt"; }; fi
# Aucune clé de signature autorisée : les postes refuseraient toute mise à jour, l'ISO n'est pas fabriquée.
rm -f "$travail/copie/images/oubli.pem"
printf '# Aucune clé (essai)\n' > "$travail/copie/cles/signataires-autorises"
if SORTIE_ISO="$travail/s3" TANG_THP="$THP_ESSAI" SAVEURS=ubuntu MIROIR_UBUNTU="http://127.0.0.1:$port" \
   bash "$travail/copie/outils/preparer-iso.sh" >"$travail/r4.txt" 2>&1; then ko "refus sans clé de signature"; else
  grep -q "aucune clé publique" "$travail/r4.txt" && ok "refus sans clé de signature autorisée" || { ko "message sans clé de signature"; tail -3 "$travail/r4.txt"; }; fi

echo "1b. autoinstall.yaml : tout paquet demandé est dans l'ISO Xubuntu"
reference=tests/iso-xubuntu-26.04.1
controler() { python3 -I outils/controler-autoinstall.py "$1" "$reference" > "$travail/controle.txt" 2>&1; }
controler autoinstall.yaml && ok "$(cat "$travail/controle.txt")" || { ko "autoinstall.yaml du dépôt"; cat "$travail/controle.txt"; }
refuse() {  # nom, texte attendu, sections YAML ajoutées (une section déjà là est remplacée)
  python3 -I - autoinstall.yaml "$3" > "$travail/faute.yaml" <<'PY'
import sys, yaml
d = yaml.safe_load(open(sys.argv[1], encoding="utf-8"))
d["autoinstall"].update(yaml.safe_load(sys.argv[2]))
print(yaml.safe_dump(d))
PY
  if controler "$travail/faute.yaml"; then ko "accepté : $1"
  else grep -q -- "$2" "$travail/controle.txt" && ok "refusé : $1" || { ko "message : $1"; cat "$travail/controle.txt"; }; fi
}
refuse "section ssh du 23/12/2026 (openssh-server)" "openssh-server demandé" "ssh: {install-server: true, allow-pw: false}"
refuse "packages: curl" "curl demandé" "packages: [curl]"
refuse "noyau absent de l'ISO" "linux-generic-hwe-24.04 demandé" "kernel: {package: linux-generic-hwe-24.04}"
refuse "snaps" "section snaps" "snaps: [{name: hello}]"
refuse "apt sans repli hors ligne" "fallback" "apt: {geoip: false}"
refuse "apt-get dans une commande de fin" "late-commands : « apt-get »" "late-commands: ['curtin in-target -- apt-get install -y curl']"

if [ "${ISO_REEL:-0}" = 1 ]; then
  echo "2. Fabrication des deux ISO réelles"
  sortie="${SORTIE_ESSAI:-$travail/sortie}"
  mkdir -p "$sortie"
  if SORTIE_ISO="$sortie" TANG_THP="$THP_ESSAI" CACHE_ISO="${CACHE_ISO:-$travail/cache}" MOIS=202612 \
     bash outils/preparer-iso.sh > "$travail/r2.txt" 2>&1; then ok "preparer-iso.sh terminé"; else ko "preparer-iso.sh"; tail -15 "$travail/r2.txt"; fi
  grep -E "vérifiés|fabrication" "$travail/r2.txt" | sed 's/^/        /'
  for s in ubuntu xubuntu; do
    iso="$sortie/fullclear-$s-26.04-202612.iso"
    [ -s "$iso" ] && ok "$(basename "$iso") ($(du -h "$iso" | cut -f1))" || { ko "$s : ISO absente"; continue; }
    xorriso -indev "$iso" -find / -type f 2>/dev/null | tr -d "'" | sort > "$travail/$s.txt"
    for f in /autoinstall.yaml /fullclear/poste/installer-poste.sh /fullclear/poste/premier-demarrage/premier-demarrage.sh \
             /fullclear/poste/premier-demarrage/tang.conf /fullclear/poste/ansible/roles/base/tasks/main.yml /fullclear/poste/images/fond-ecran-16x9.png; do
      grep -qx "$f" "$travail/$s.txt" || ko "$s : $f absent"
    done
    ok "$s : autoinstall.yaml, installer-poste.sh, premier démarrage, rôle et images présents"
    grep -qE '^/fullclear/poste/(tests/|ansible/coffre\.yml|ansible/inventaire\.ini)' "$travail/$s.txt" \
      && ko "$s : essais ou fichiers locaux dans l'ISO" || ok "$s : ni essais, ni coffre, ni inventaire dans l'ISO"
    rm -rf "$travail/x-$s"; mkdir -p "$travail/x-$s"
    xorriso -osirrox on -indev "$iso" -extract /fullclear "$travail/x-$s/fullclear" -extract /autoinstall.yaml "$travail/x-$s/autoinstall.yaml" >/dev/null 2>&1
    cmp -s "$travail/x-$s/autoinstall.yaml" autoinstall.yaml && ok "$s : autoinstall.yaml identique à celui du dépôt" || ko "$s : autoinstall.yaml"
    grep -q "TANG_THP=\"$THP_ESSAI\"" "$travail/x-$s/fullclear/poste/premier-demarrage/tang.conf" && ok "$s : empreinte Tang écrite" || ko "$s : tang.conf"
    grep -q 'HORS_LIGNE="non"' "$travail/x-$s/fullclear/poste/premier-demarrage/tang.conf" && [ ! -e "$travail/x-$s/fullclear/paquets" ] \
      && ok "$s : sans HORS_LIGNE, ni mode hors ligne ni pool" || ko "$s : HORS_LIGNE par défaut"
    if grep -rIlE -e '-----BEGIN [A-Z ]*PRIVATE KEY-----' -e '\$6\$[A-Za-z0-9./]{8,}\$' -e 'ssh-(ed25519|rsa) AAAA' "$travail/x-$s" | grep -vE '/(installer-poste\.sh|coffre\.exemple\.yml|defaults/main\.yml)$' | grep -q .; then
      ko "$s : secret trouvé dans l'ISO"
    else ok "$s : aucun secret (clé privée, hachage de mot de passe, clé SSH réelle) dans l'ISO"; fi
    xorriso -indev "$iso" -report_el_torito plain 2>/dev/null | grep -qiE "El Torito boot img|Boot record" && ok "$s : démarrage El Torito conservé" || ko "$s : démarrage"
    if [ "$s" = xubuntu ]; then bash tests/controler-installateur-auto.sh "$iso" || ko "xubuntu : ouverture de l'installateur"; fi
  done
  (cd "$sortie" && sha256sum -c --quiet SHA256SUMS) && ok "SHA256SUMS des deux ISO vérifié" || ko "SHA256SUMS"
fi

if [ "${COMMIT_REEL:-0}" = 1 ]; then
  echo "3. Fichier COMMIT de l'ISO selon le clone"
  g() { git -c user.name=Essai -c user.email=essai@example.invalid -c commit.gpgsign=false "$@"; }
  mkdir -p "$travail/c/src"; rsync -a --exclude tests "$racine/" "$travail/c/src/"
  g -C "$travail/c/src" init -q -b main && g -C "$travail/c/src" add -A && g -C "$travail/c/src" commit -qm essai
  git init -q --bare -b main "$travail/c/origine.git" && g -C "$travail/c/src" push -q "$travail/c/origine.git" main
  git clone -q "$travail/c/origine.git" "$travail/c/clone"
  publie="$(git -C "$travail/c/clone" rev-parse HEAD)"
  commit_iso() {  # cas : fabrique l'ISO Xubuntu depuis le clone, affiche le contenu de /fullclear/poste/COMMIT
    rm -rf "$travail/c/s"; mkdir -p "$travail/c/s"
    (cd "$travail/c/clone" && SORTIE_ISO="$travail/c/s" TANG_THP="$THP_ESSAI" CACHE_ISO="${CACHE_ISO:-$travail/cache}" \
       SAVEURS=xubuntu MOIS=202612 bash outils/preparer-iso.sh) > "$travail/c/$1.txt" 2>&1 || { echo "ÉCHEC_FABRICATION"; return; }
    rm -f "$travail/c/COMMIT"
    xorriso -osirrox on -indev "$travail/c/s/fullclear-xubuntu-26.04-202612.iso" \
      -extract /fullclear/poste/COMMIT "$travail/c/COMMIT" >/dev/null 2>&1 || true
    cat "$travail/c/COMMIT" 2>/dev/null || echo "ABSENT"
  }
  r="$(commit_iso propre)"; [ "$r" = "$publie" ] && ok "clone propre, HEAD publié : COMMIT = $(echo "$r" | cut -c1-12)" || { ko "clone propre ($r)"; tail -5 "$travail/c/propre.txt"; }
  echo modif >> "$travail/c/clone/README.md"
  r="$(commit_iso modifie)"; [ "$r" = ABSENT ] && grep -q "clone modifié" "$travail/c/modifie.txt" && ok "clone modifié : pas de COMMIT, avertissement" || ko "clone modifié ($r)"
  g -C "$travail/c/clone" commit -qam "local"
  r="$(commit_iso local)"; [ "$r" = ABSENT ] && grep -q "n'est pas publié sur origin/main" "$travail/c/local.txt" && ok "commit local non publié : pas de COMMIT, avertissement" || ko "commit local ($r)"
  rm -rf "$travail/c/s"
fi

echo
if [ "$echecs" -eq 0 ]; then echo "Essai ISO : tous les contrôles sont passés."; else echo "Essai ISO : $echecs contrôle(s) en échec."; fi
exit "$echecs"
