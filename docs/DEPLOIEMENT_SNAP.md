# Publier OMNIA en snap — guide pour Claude Code sur Ubuntu

_Snap Store, nom `omnia-player`, Ubuntu 24.04 — état au 30 décembre 2026. Version PDF : `docs/deploiement-snap-ubuntu.pdf`._

Ce document s'adresse à **Claude Code, sur la machine Ubuntu de Steve**. Il réunit le contexte du projet OMNIA, ce qui ne se négocie pas (la licence), et les étapes pour publier la version Linux sur le Snap Store, afin que `sudo snap install omnia-player` fonctionne. Il a été rédigé sous Windows, sans rien pouvoir construire : le fichier `snap/snapcraft.yaml` est un brouillon, à valider pas à pas.

> **En bref**
>
> - Nom du snap : `omnia-player` (Steve pense l'avoir réservé, à vérifier avec `snapcraft names`).
> - Base `core24` (Ubuntu 24.04), confinement strict, extension GNOME, amd64.
> - FFmpeg et libmpv sont **compilés dans le snap, en LGPL** : jamais la libmpv2 ni le FFmpeg d'Ubuntu.
> - Pas de clé de signature à créer : le Snap Store signe chaque révision envoyée.
> - Steve se connecte lui-même (`snapcraft login`) : aucun mot de passe ne passe par Claude Code.

## 1. Le projet en deux minutes

OMNIA est un lecteur universel — vidéo, musique, PDF, documents texte, images — écrit en Flutter. Deux dépôts publics sur GitHub :

- **Bureau** (Windows et Linux) : `github.com/steve20400/OMNIA-Descktop` — l'orthographe « Descktop » est bien celle du dépôt. C'est lui qui devient le snap.
- **Mobile** (Android) : `github.com/steve20400/OMNIA-MOBILE`.

Les deux applications se parlent par **OMNIA Connect** (port TCP 41530) : appairage par code QR, télécommande, projection (fichier, miroir, écran) et transfert de fichiers, dans tous les sens — téléphone et machine.

| Élément | Valeur |
|---|---|
| Flutter / Dart | 3.44.8 / 3.12 (`FLUTTER_VERSION` dans `.github/workflows/ci.yml`) |
| Lecture | media_kit 1.2.6, media_kit_video 2.0.1 (copie dans `third_party/`), libmpv |
| PDF | pdfrx (PDFium, sous BSD), téléchargé pendant la compilation |
| Binaire, identifiant | `omnia`, `dev.omnia.omnia` (`linux/CMakeLists.txt`) |
| Lanceur, icônes | `linux/dev.omnia.omnia.desktop`, `.svg`, `.png`, `linux/icons/hicolor/` |
| Version | étiquettes git `v0.1.N` posées par la CI ; transmise par `--dart-define=OMNIA_VERSION` (le `pubspec.yaml` reste à 0.1.0+1) |
| Linux aujourd'hui | archive `omnia-<version>-linux-x64.tar.gz` (scripts `install.sh`, `installer-omnia.sh`), qui utilise la libmpv2 du système |

### Règles de travail du projet

- On écrit à Steve **en français** ; les commentaires du code sont en français, les identifiants en anglais.
- Toute action de l'utilisateur passe par le bus de commandes (`PlayerCommandBus`) : l'interface ne touche jamais un contrôleur directement.
- `CHANTIERS.md`, à la racine des deux dépôts, est la référence du travail. Il reste **identique dans les deux dépôts** et se commite avec du code : un envoi qui ne touche que la documentation relance la CI et annule celle en cours.
- La CI (GitHub Actions) compile, teste et publie : c'est elle qui fait foi pour l'application. Ici, sur Ubuntu, on construit seulement le snap.
- Aucun secret dans un fichier commité (identifiants du Snap Store, clés). Aucune donnée personnelle de Steve dans les fichiers ni dans les requêtes.
- Prudence avant tout : vérifier avant d'affirmer. Steve préfère un excès de prudence à une affirmation fausse.
- Les messages de commit suivent la convention du dépôt (voir `git log`).

## 2. Ce qui ne se négocie pas : la licence

OMNIA n'est **pas un logiciel libre** (`LICENSE`, avec un paragraphe d'exception pour les composants sous LGPL). Rien de ce qui est sous GPL ne doit être distribué avec lui. Or un snap **embarque** ses bibliothèques, contrairement à l'archive actuelle qui utilise celles du système.

> **Ne jamais mettre dans le snap**
>
> - La `libmpv2` d'Ubuntu, ni `libavcodec60/61`, `libavfilter`… d'Ubuntu : elles sont construites avec `--enable-gpl`.
> - Le snap `mpv` du Store, par l'interface content ou autrement.
> - Un FFmpeg configuré avec `--enable-gpl` ou `--enable-nonfree` ; un mpv sans `-Dgpl=false`.
> - x264, x265, rubberband, libpostproc : sous GPL.

Le brouillon compile donc **FFmpeg et mpv depuis leurs sources, en LGPL**, comme la libmpv LGPL déjà livrée sous Windows (`CHANTIERS.md`, T.4). Les bibliothèques externes retenues sont sous licences compatibles : dav1d, libvpx, Opus, Vorbis (BSD), LAME, GnuTLS, libplacebo (LGPL), libass (ISC), libxml2, libva, libdrm (MIT).

Conséquence technique à garder en tête : d'après mpv, sa prise en charge de X11 est sous GPL et disparaît avec `-Dgpl=false` — à confirmer dans le résumé qu'affiche meson. OMNIA ne devrait pas en avoir besoin (media_kit dessine la vidéo dans son propre contexte OpenGL, par l'API de rendu de libmpv), mais il faut **l'essayer aussi dans une session X11**, pas seulement sous Wayland. Les décodeurs H.264 et HEVC sont ceux de FFmpeg, sans x264 ni x265 ; l'extraction de clips recopie le flux sans le réencoder (`dump-cache`), et l'extraction du son est écrite en Dart : aucun encodeur vidéo n'est nécessaire.

### Garde-fous du brouillon

- La construction s'arrête si le `config.h` de FFmpeg ne dit pas `LGPL`.
- Elle s'arrête si le `config.h` de mpv ne contient pas `HAVE_GPL 0`.
- Elle s'arrête si le paquet `libavcodec-dev` d'Ubuntu est installé dans l'environnement de construction : mpv risquerait de s'y lier.

### Obligations de la LGPL

- Publier les **sources exactes** de FFmpeg et de mpv utilisées, avec les options de construction (le `snapcraft.yaml`) : par exemple dans une version GitHub « snap-sources-<version> », comme le miroir de Windows (`tool/ci/libmpv_mirror.sh`).
- Garder des bibliothèques partagées (`--enable-shared`), que l'utilisateur peut remplacer.
- Mettre à jour `THIRD_PARTY_NOTICES.md` et `lib/ui/licenses.dart` — **identiques dans les deux dépôts** : ils disent aujourd'hui « Sous Linux, OMNIA utilise la libmpv installée par le système ». Ajouter le cas du snap (FFmpeg et libmpv en LGPL, versions, lien vers les sources).

## 3. Préparer la machine

Ubuntu 24.04 LTS est l'idéal (la base `core24`, c'est 24.04). Ailleurs, la construction se fait de toute façon dans un conteneur LXD. Compter 15 à 20 Go libres et 30 à 60 minutes pour la première construction (FFmpeg est long).

```bash
sudo snap install snapcraft --classic
sudo snap install lxd
sudo lxd init --auto
sudo usermod -aG lxd "$USER"     # puis fermer la session et la rouvrir
sudo apt install -y git

git clone https://github.com/steve20400/OMNIA-Descktop.git
cd OMNIA-Descktop
git fetch --tags                 # la version du snap vient de la dernière étiquette v0.1.N
```

Si une version d'OMNIA a été installée depuis l'archive `.tar.gz`, la retirer avant : sinon deux OMNIA apparaissent dans les menus. Depuis le dossier de l'archive : `./installer-omnia.sh --retirer`.

## 4. Le compte et le nom sur le Snap Store

> **À faire par Steve, pas par Claude Code**
>
> - `snapcraft login` : Steve tape lui-même l'adresse, le mot de passe et le code de son compte Ubuntu One. Claude Code ne les lit pas, ne les tape pas, ne les enregistre pas.
> - Les choix de la fiche publique (texte, adresse de contact) : c'est Steve qui décide de ce qui est montré.

```bash
snapcraft whoami                 # le compte connecté
snapcraft names                  # les noms réservés : omnia-player doit y être
snapcraft register omnia-player  # seulement s'il n'y est pas
```

Un nom de snap s'écrit en minuscules, avec des tirets : « OMNIA Player » devient `omnia-player`. Si le nom appartient à quelqu'un d'autre, en choisir un autre et changer `name:` dans `snap/snapcraft.yaml` ; le message de mise à jour de l'application lit le nom du snap tout seul (`$SNAP_NAME`).

**Signature** : rien à créer. Le Snap Store signe lui-même chaque révision reçue ; il n'y a ni clé ni magasin de clés, contrairement à Android. `snapcraft create-key` ne sert pas ici.

**Fiche du Store** (snapcraft.io, My snaps, omnia-player, Listing) : titre « OMNIA », résumé, description, icône (`linux/dev.omnia.omnia.svg`), au moins une capture d'écran (trois conseillées), catégories « Photo and Video » et « Music and Audio », licence « Proprietary », politique de confidentialité : le fichier `PRIVACY.md` du dépôt.

## 5. Le fichier snap/snapcraft.yaml

Il est dans le dépôt bureau (texte complet en annexe). Trois parties, construites dans l'ordre :

- **ffmpeg** : FFmpeg 7.1.1 en bibliothèques partagées, sans programmes ni GPL.
- **mpv** : libmpv v0.39.0, `-Dgpl=false`, sans le lecteur en ligne de commande.
- **omnia** : Flutter 3.44.8 cloné à la bonne version, `flutter build linux --release`, puis le paquet de l'application dans `omnia/` ; le lanceur est réécrit (`Exec=omnia-player`, icône dans le snap).

| Interface | Pourquoi |
|---|---|
| home | ouvrir les fichiers du dossier personnel |
| removable-media | clés USB, cartes SD, disques externes (à connecter, voir § 7) |
| network, network-bind | OMNIA Connect : il écoute sur le port 41530 |
| audio-playback | le son (PulseAudio ou PipeWire) |
| screen-inhibit-control | empêcher la veille pendant une vidéo ou un son (`lib/core/services/linux_screen_wake.dart`) |
| extension gnome | GTK, OpenGL, Wayland, X11, portails (fichiers, liens, veille) |

### À vérifier en le construisant

- Les noms des paquets d'Ubuntu 24.04 (`libplacebo338`, `libvpx9`, `libdav1d7`, `libasound2t64`…) : si snapcraft en refuse un, chercher le bon avec `apt-cache search`.
- Les versions de FFmpeg et de mpv : prendre les dernières stables compatibles, et remplir `source-checksum`.
- `$CRAFT_ARCH_TRIPLET_BUILD_FOR` dans les paramètres : s'il n'est pas remplacé, écrire `x86_64-linux-gnu`.
- Que libmpv se lie au FFmpeg du snap (contrôles de la section 6).
- Si la partie Flutter bute sur JNI (extension `jni`) : ajouter `openjdk-17-jdk-headless` aux `build-packages` — elle a une solution de repli, ce ne devrait pas être nécessaire.

## 6. Construire, puis vérifier la licence

```bash
snapcraft pack                   # dans LXD ; produit omnia-player_<version>_amd64.snap
# en cas d'échec : snapcraft pack --debug   (ouvre un shell dans le conteneur)
```

Avant toute installation, vérifier ce que contient le snap :

```bash
unsquashfs -d /tmp/omnia-snap omnia-player_*_amd64.snap
cd /tmp/omnia-snap

find . -name 'libavcodec.so*'           # une seule famille : celle construite par le snap
find . -name 'libpostproc*'             # rien (sous GPL)
find . -name 'libmpv.so*'               # usr/lib/x86_64-linux-gnu/libmpv.so.2
strings usr/lib/x86_64-linux-gnu/libavcodec.so.* | grep -m1 'version 2.1 or later'
#   attendu : « LGPL version 2.1 or later » — jamais « GPL version 2 or later »
```

## 7. Installer et essayer

```bash
sudo snap install --dangerous ./omnia-player_*_amd64.snap
sudo snap connect omnia-player:removable-media
omnia-player                     # depuis un terminal : les messages s'y affichent
```

Ce que Steve doit voir marcher, sous Wayland **et** dans une session X11 :

- Une vidéo (mkv, mp4) : image et son ; une musique ; un PDF ; une image ; un document texte.
- Le volume jusqu'à 200 %, sans grésillement.
- « Ouvrir avec OMNIA » depuis le gestionnaire de fichiers ; les fichiers d'une clé USB.
- OMNIA Connect avec le téléphone : code QR, télécommande, projection, transfert. Dans un snap, OMNIA ne voit pas le pare-feu de la machine et ne peut pas le régler : si ufw est actif, Steve lance `sudo ufw allow 41530/tcp`.
- La veille : une vidéo dix minutes sans toucher à rien, l'écran reste allumé ; un son, l'écran peut s'éteindre mais la machine ne s'endort pas.
- Paramètres, mise à jour : le message dit que les mises à jour arrivent par le Snap Store (la mise à jour intégrée est coupée dans un snap, `UpdateService.managedBySnap`).

Pour la veille, pendant la lecture (`b true` attendu ; 8 = inactivité, 4 = mise en veille) :

```bash
busctl --user call org.gnome.SessionManager /org/gnome/SessionManager \
  org.gnome.SessionManager IsInhibited u 8
```

Si quelque chose est refusé par le confinement :

```bash
snap connections omnia-player
sudo snap install snappy-debug && sudo snappy-debug     # affiche les refus d'AppArmor
```

## 8. Publier

```bash
snapcraft upload --release=edge ./omnia-player_*_amd64.snap
sudo snap install omnia-player --edge          # essai sur une machine propre
snapcraft status omnia-player                  # les révisions et les canaux
snapcraft release omnia-player <révision> stable
```

Ensuite, chez tout le monde : `sudo snap install omnia-player`. snapd met l'application à jour tout seul.

- Un snap propriétaire est accepté. Avec des interfaces courantes en confinement strict, la revue automatique passe d'ordinaire ; sinon le Store explique pourquoi.
- `removable-media` ne se connecte pas seule. Pour l'auto-connexion, demander sur forum.snapcraft.io, catégorie « store-requests », en expliquant le besoin (lire les médias d'une clé ou d'une carte SD). En attendant : `sudo snap connect omnia-player:removable-media`.
- À chaque nouvelle version : `git pull --tags`, `snapcraft pack`, puis envoi et publication.

## 9. Facultatif : publier depuis GitHub Actions

Seulement si Steve le veut. Steve crée l'identifiant, le met dans un secret du dépôt, puis supprime le fichier :

```bash
snapcraft export-login --snaps=omnia-player \
  --acls package_access,package_push,package_update,package_release credentials.txt
# GitHub : Settings > Secrets and variables > Actions > SNAPCRAFT_STORE_CREDENTIALS
rm credentials.txt               # ne jamais le commiter
```

```bash
# .github/workflows/snap.yml (esquisse) : sur les étiquettes v0.1.N, à part de la CI
- uses: snapcore/action-build@v1
  id: build
- uses: snapcore/action-publish@v1
  env:
    SNAPCRAFT_STORE_CREDENTIALS: ${{ secrets.SNAPCRAFT_STORE_CREDENTIALS }}
  with:
    snap: ${{ steps.build.outputs.snap }}
    release: edge
```

Compter 40 à 60 minutes par construction : un flux à part, déclenché par les versions, évite de ralentir la CI habituelle.

## 10. Ce que le snap change dans l'application

| Point | État |
|---|---|
| Mise à jour intégrée | coupée dans un snap (`UpdateService.managedBySnap`) : fait |
| Veille | D-Bus (GNOME, économiseur d'écran, portail) : demande `screen-inhibit-control` |
| Pare-feu | invisible depuis le snap : OMNIA le croit ouvert ; ufw à régler à la main |
| « Afficher dans le dossier » | l'appel D-Bus au gestionnaire de fichiers sera sans doute refusé ; `xdg-open` ouvre alors le dossier : acceptable |
| Nouvelle fenêtre | relance le binaire du snap lui-même : devrait marcher, à essayer |
| Données | dans `~/snap/omnia-player/` : réglages et historique séparés de ceux de l'archive .tar.gz |

## 11. Questions encore ouvertes

- Android : la clé de signature est dans le dépôt public mobile (`android/app/omnia_keystore.jks`). Faut-il en créer une nouvelle, gardée dans les secrets de GitHub ? Les utilisateurs devraient alors réinstaller une fois. Décision de Steve.
- Le nom et le contact du mainteneur, pour la fiche du Store (et un éventuel paquet .deb).
- Garder l'archive .tar.gz à côté du snap, ou ne plus proposer que le snap sous Linux.

## Annexe — snap/snapcraft.yaml (brouillon)

Le fichier lui-même est dans le dépôt : `snap/snapcraft.yaml`.
