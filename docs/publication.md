# Publication de fullclear-postes : procédure (rien n'est poussé sans le feu vert)

Source : branche `claude/postes-hors-ligne` de sojjos/app-fullclear, dossier `postes/poste`.
Dernière version publiée sur fullclear-postes : c5e784f3 (= e477cc49, plus la nouvelle clé de signature).

Chemin habituel, le script `postes/publication/publier-postes.sh` (dépôt app-fullclear), lancé sur le Mac par la personne
qui publie. Il fait les étapes 1 et 2 ci-dessous et refuse tout contenu autre que celui relu par la sécurité. Voir
`postes/publication/LISEZMOI.md`. Les étapes 1 et 2 à la main restent le repli.

## 0. Avant de commencer (une fois)

1. Créer la clé de signature des publications, sur la machine qui publie, AVEC phrase de passe :
   `ssh-keygen -t ed25519 -C "publication-postes" -f ~/.ssh/fullclear-postes-publication-2`
2. Dans le clone de fullclear-postes :
   `git config gpg.format ssh`
   `git config user.signingkey ~/.ssh/fullclear-postes-publication-2.pub`
   `git config commit.gpgsign true`
3. GitHub, dépôt fullclear-postes, Settings > Rules (ou Branches) : sur `main`, « Block force pushes » et
   « Restrict deletions ». Pas de fusion ni de squash par GitHub : la tête de `main` doit être un commit signé par
   notre clé (GitHub signe avec la sienne, refusée par les postes).

## 1. Fusionner le travail dans fullclear-postes

```bash
cd fullclear-postes && git checkout main && git pull --ff-only
git merge --ff-only origin/publication-3                # branche préparée et relue (postes/publication/LISEZMOI.md)
git commit --allow-empty -S -m "Publication" -m "Branche: main"   # seul le commit de TÊTE doit être signé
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

## 5. Changer de clé de signature

Un poste n'accepte un commit de tête que si la liste **déjà sur le poste** (`/etc/fullclear/signataires-autorises`)
contient la clé qui l'a signé. Il faut donc que la nouvelle clé arrive AVANT de servir. Essayé par `tests/essai-pull.sh`.

D'abord choisir le bon cas :

| Cas | Que faire |
|---|---|
| Changement prévu, la clé actuelle marche | Les deux temps, ci-dessous |
| Clé ou phrase de passe **PERDUE** (personne d'autre ne l'a) | Les deux temps, signés par la clé de secours. Sans clé de secours : reprendre chaque PC à la main |
| Clé **VOLÉE**, ou doute (Mac volé, clé copiée, phrase de passe vue) | « Clé volée », ci-dessous. **Jamais** les deux temps : la clé volée resterait acceptée pendant l'attente |

### Les deux temps (changement prévu, ou clé perdue)

1. Créer la nouvelle clé (étape 0). Dans `cles/signataires-autorises`, **ajouter** sa ligne et garder l'ancienne.
   Commit avec « Branche: main », signé par l'**ANCIENNE** clé (ou par la clé de secours), puis pousser.
2. Attendre que **tous** les PC l'aient appliqué, sans rien signer encore avec la nouvelle clé. Sur chaque PC,
   `sudo cat /etc/fullclear/signataires-autorises` doit montrer la ligne de la nouvelle clé.
3. Retirer la ligne de l'ancienne clé, commit avec « Branche: main », signé par la **NOUVELLE** clé, puis pousser.
4. Refaire l'ISO : une ISO plus ancienne pose l'ancienne liste, et ses postes refuseraient toutes les mises à jour.

Ne pas remplacer la ligne d'un seul coup : le poste applique ce commit, puis le refuse aux passages suivants jusqu'à une
publication signée par la nouvelle clé, et un PC éteint à ce moment-là reste bloqué.

### Clé volée

1. **Tout de suite, couper l'accès à GitHub** : retirer la clé des « Deploy keys » de fullclear-postes, et, si le Mac est
   touché, fermer ses sessions et supprimer ses jetons d'accès au compte GitHub.
2. Regarder les commits de `main`. Un commit inconnu a pu être appliqué en root : ces PC sont à **réinstaller**, pas à
   reprendre.
3. Créer une nouvelle clé sur une machine saine. Dans `cles/signataires-autorises`, **retirer l'ancienne ligne et mettre
   la nouvelle dans le même commit**, signé par la nouvelle clé, puis pousser.
4. Reprendre **chaque** PC à la main (ci-dessous) sans attendre : tant que ce n'est pas fait, il accepte la clé volée.
5. Refaire l'ISO et détruire les anciennes clés USB.

### Reprendre un PC à la main

Pour un PC bloqué (éteint pendant l'attente, ISO ancienne, clé perdue : `/var/lib/fullclear/dernier-passage` dit
`resultat=refus`, et il ne se débloque jamais seul) ou après un vol. **Ne jamais télécharger la liste** : la clé publique
est donnée par la personne qui publie, et son empreinte est lue **de vive voix ou sur papier**, jamais prise sur GitHub
ni dans le même message que la clé. D'abord `sudo -i`, seul, puis :

<!-- essai-pull.sh exécute les deux blocs suivants tels quels, sauf la ligne « cle= ». -->
```bash
cle='ssh-ed25519 AAAA...'
d="$(mktemp -d)"
if [[ "$cle" =~ ^ssh-ed25519\ [A-Za-z0-9+/]{68}$ ]]; then printf '%s\n' "$cle" > "$d/cle.pub"; ssh-keygen -lf "$d/cle.pub"
else echo "REFUS : il faut une seule clé, « ssh-ed25519 » puis 68 caractères, sans rien d'autre."; fi
```

Comparer l'empreinte `SHA256:...` en entier. Différente, ou REFUS : `rm -rf "$d"` et s'arrêter là. Identique :

```bash
[ -s "$d/cle.pub" ] && printf 'publication-postes namespaces="git" %s\n' "$(cat "$d/cle.pub")" > "$d/liste" \
  && install -m 0644 -o root -g root "$d/liste" /etc/fullclear/signataires-autorises
rm -rf "$d"
systemctl start fullclear-ansible-pull; cat /var/lib/fullclear/dernier-passage
```

`resultat=ok` : le PC a repris la liste publiée, clé de secours comprise.

### Clé de secours (« publication-secours »)

Elle évite de reprendre chaque PC si la clé du Mac est perdue. Sa ligne publique est dans la liste, à côté de l'autre ;
sa clé **privée** n'est jamais sur le Mac ni dans GitHub (ni dépôt, ni « Deploy keys »).

1. Sur un ordinateur **débranché du réseau** (session d'essai d'une clé USB Ubuntu, pas le Mac), deux clés USB neuves
   branchées. Phrase de passe différente de celle du Mac, notée sur papier et rangée à part des clés USB :
   `ssh-keygen -t ed25519 -a 100 -C publication-secours -f /media/.../publication-secours`
2. Copier les deux fichiers sur la deuxième clé USB. Ranger les deux clés USB à deux endroits différents, sous clé.
3. Ajouter à `cles/signataires-autorises`, par une publication normale, la seule ligne publique :
   `publication-secours namespaces="git" ssh-ed25519 AAAA...`
4. **Une fois par an**, essayer chaque clé USB sur un ordinateur débranché, par un commit local, jamais poussé :

```bash
c=/media/.../publication-secours; t="$(mktemp -d)"; cd "$t"; git init -q .
printf 'publication-secours namespaces="git" %s\n' "$(cut -d' ' -f1,2 "$c.pub")" > liste
git -c user.name=secours -c user.email=secours@example.invalid -c gpg.format=ssh -c user.signingkey="$c" \
  commit -q -S --allow-empty -m "Essai annuel"
git -c gpg.format=ssh -c gpg.ssh.allowedSignersFile="$t/liste" verify-commit HEAD   # Good "git" signature
```

La ligne publique de `$c.pub` doit être celle de la liste publiée. Clé USB illisible ou phrase oubliée : refaire une clé
de secours, publiée avec la clé du Mac.

Changement du 22 décembre 2026 : ancienne phrase de passe perdue, sans clé de secours ; clé remplacée d'un coup
(c3e5ebc9), publication c5e784f3 signée par la nouvelle clé, `SHA256:zbVeY3Fy3XAPwdRfEoz0ckd9YjS7kGJorYxyYPhnumY`. Un PC,
ou une ISO, qui n'a que l'ancienne clé doit donc être repris à la main.

## Points à garder en tête

- Aucun PC n'applique rien automatiquement tant que `cles/signataires-autorises` n'a pas de clé (étape 1).
- Chaque publication suivante : commit(s) puis commit de tête signé avec la ligne « Branche: main ». Ne jamais mettre
  cette ligne sur un commit d'une autre branche (cherry-pick, --amend et rebase la recopient).
- Non vérifié ici : vrai installateur de bureau 26.04 avec l'ISO, déverrouillage Tang au démarrage d'un vrai PC.
