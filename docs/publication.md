# Publication de fullclear-postes : procédure (rien n'est poussé sans le feu vert)

Source : branche `claude/postes-poste` de sojjos/app-fullclear, dossier `postes/poste`.
Dernière version publiée sur fullclear-postes : 6bc8fe0 (= mes commits jusqu'à 38bac76c).
Patch relatif, à régénérer depuis sojjos/app-fullclear (branche `claude/postes-poste`) :
`git format-patch 38bac76c..origin/claude/postes-poste --relative=postes/poste --binary -o patch-publication/`
(vérifié le 19 décembre 2026 sur 8a62e0ed : s'applique sans conflit sur le contenu publié et redonne exactement
`postes/poste` ; seul avertissement, un espace en fin de ligne dans `outils/cles/ubuntu-cdimage.asc`, sans effet).

## 0. Avant de commencer (une fois)

1. Créer la clé de signature des publications, sur la machine qui publie, AVEC phrase de passe :
   `ssh-keygen -t ed25519 -C "publication-postes" -f ~/.ssh/fullclear-postes-publication`
2. Dans le clone de fullclear-postes :
   `git config gpg.format ssh`
   `git config user.signingkey ~/.ssh/fullclear-postes-publication.pub`
   `git config commit.gpgsign true`
3. GitHub, dépôt fullclear-postes, Settings > Rules (ou Branches) : sur `main`, « Block force pushes » et
   « Restrict deletions ». Pas de fusion ni de squash par GitHub : la tête de `main` doit être un commit signé par
   notre clé (GitHub signe avec la sienne, refusée par les postes).

## 1. Fusionner le travail dans fullclear-postes

```bash
cd fullclear-postes && git checkout main && git pull --ff-only
git am --3way /chemin/vers/patch-publication/*.patch          # commits d'origine, non signés : ce n'est pas grave,
                                                        # seul le commit de TÊTE doit être signé
# Ajouter la clé publique (une ligne) :
echo "publication-postes namespaces=\"git\" $(cut -d' ' -f1,2 ~/.ssh/fullclear-postes-publication.pub)" >> cles/signataires-autorises
git add cles/signataires-autorises
git commit -S -m "Clé de signature des publications" -m "Branche: main"
```

Contrôles avant de pousser : `bash -n installer-poste.sh`, `cd ansible && ansible-lint roles/base`,
`git verify-commit HEAD` avec `-c gpg.ssh.allowedSignersFile=cles/signataires-autorises`.

## 2. Figer la version d'installer-poste.sh

L'archive doit exister sur GitHub, donc on pousse d'abord le commit A (étape 1), puis :

```bash
git push origin main                                   # commit A, signé, « Branche: main »
outils/publier-version.sh "$(git rev-parse HEAD)"      # met VERSION_CONFIG=<A> et SHA256 dans installer-poste.sh
git commit -S -am "installer-poste.sh : version $(git rev-parse --short HEAD)" -m "Branche: main"
git push origin main                                   # commit B, signé, descend de A
```

Un PC installé par `curl ... installer-poste.sh | sudo bash` télécharge l'archive de A (empreinte vérifiée), prend A
comme point de départ (identifiant de commit dans l'archive), puis le timer applique B (signé, descendant de A).

## 3. ISO (agent A, conteneur de fabrication)

```bash
git clone https://github.com/sojjos/fullclear-postes.git && cd fullclear-postes   # clone git : COMMIT écrit dans l'ISO
SORTIE_ISO=/srv/iso/AAAAMM TANG_THP=<empreinte tang-show-keys> CACHE_ISO=/srv/iso/cache bash outils/preparer-iso.sh
```

Le script affiche « Commit du dépôt : <sha> (publié sur origin/main) ». S'il affiche ATTENTION, l'ISO n'a pas de
fichier COMMIT (les postes installés avec elle afficheront « commit installé inconnu ») ; trois cas :
- « pas de clone git » : lancé depuis une copie ou une archive, refaire depuis un `git clone` ;
- « clone modifié (git status) » : fichiers changés dans le clone, repartir d'un clone propre ;
- « HEAD (...) n'est pas publié sur origin/main » : commit local non poussé, ou branche différente ; pousser d'abord,
  ou fabriquer depuis `origin/main` (`BRANCHE_ISO` si les postes suivent une autre branche).
Paquets : git curl ca-certificates gnupg xorriso rsync. Sorties : fullclear-ubuntu-26.04-AAAAMM.iso,
fullclear-xubuntu-26.04-AAAAMM.iso, SHA256SUMS.

## 4. Après publication (ThinkPad)

`curl -fsSL https://raw.githubusercontent.com/sojjos/fullclear-postes/main/installer-poste.sh | sudo bash`, puis
`bash outils/tester-compte.sh prenom.nom@fullclear.be`, `systemctl status fullclear-ansible-pull.timer`, et
`sudo systemctl start fullclear-ansible-pull` : `/var/lib/fullclear/dernier-passage` doit dire `resultat=ok`.

## Points à garder en tête

- Aucun PC n'applique rien automatiquement tant que `cles/signataires-autorises` n'a pas de clé (étape 1).
- Chaque publication suivante : commit(s) puis commit de tête signé avec la ligne « Branche: main ». Ne jamais mettre
  cette ligne sur un commit d'une autre branche (cherry-pick, --amend et rebase la recopient).
- Non vérifié ici : vrai installateur de bureau 26.04 avec l'ISO, déverrouillage Tang au démarrage d'un vrai PC.
