# DownloadVideo

Application macOS pour télécharger les sources d’un montage depuis un lien ou un passage de script. L’interface est en SwiftUI et AppKit. Un moteur Rust pilote yt-dlp, FFmpeg et ffprobe.

[Télécharger la version macOS Apple Silicon](https://github.com/ArnaudGct/DownloadVideo/releases/latest)

## Depuis le Finder

Décompresse l’archive de la release, puis ouvre **DownloadVideo.app**. La version d’essai cible macOS 14 ou ultérieur sur Apple Silicon. Le bundle porte une signature locale ad hoc. Les moteurs sont installés avec Homebrew dans `/opt/homebrew`.

```sh
brew install yt-dlp ffmpeg deno
```

1. Choisis la **Destination** en haut de la fenêtre.
2. Colle un lien ou un script dans **Sources**. Les adresses répétées sont regroupées. Dans un lot, tu peux décocher des sources et modifier les choix d’une seule ligne.
3. Choisis directement la sortie, le format et la résolution. Le bouton **Télécharger** se trouve sous ces choix. **Entrée** lance les sources cochées. **Maj-Entrée** ajoute une ligne.
4. **Afficher dans le Finder** sélectionne le fichier vérifié. Une ligne en échec peut être corrigée et relancée individuellement.

| Sortie | Choix disponibles |
| --- | --- |
| Vidéo | MP4, MOV ou MKV en H.264 avec son AAC. |
| Audio | WAV PCM 24 bits, M4A AAC, MP3 ou FLAC. |

**Source** conserve la définition maximale disponible. À définition et cadence égales, le moteur privilégie une piste H.264. Il vérifie ensuite le codec du fichier reçu avec ffprobe. Il copie la vidéo H.264 et le son AAC déjà compatibles. Pour une autre piste vidéo ou une réduction de résolution nécessaire, il essaie l’encodeur H.264 du Mac puis l’encodeur logiciel si le matériel est indisponible. Les détails de l’opération indiquent le codec reçu et le traitement appliqué. Jusqu’à trois opérations s’exécutent en parallèle. Les liens suivants restent en attente. L’app vérifie les codecs et la durée, puis décode un extrait avant de publier le fichier dans la destination. Elle attribue un nom distinct aux fichiers homonymes.

## Session YouTube

Dans **Réglages → Général → Session YouTube**, choisis un navigateur installé et clique sur **Ouvrir la session YouTube**. Connecte-toi au compte qui a accès à la vidéo, puis ferme cette fenêtre. L’app réserve un profil distinct à cet usage. Le choix **Sans connexion** utilise l’accès public. Si YouTube indique qu’un compte autorisé est nécessaire pour le lien vidéo, le moteur transmet le nom du navigateur et le chemin de ce profil à yt-dlp. Si yt-dlp signale un problème de compatibilité avec les cookies de Chrome ou Brave, une session Firefox dédiée peut être utilisée. Une vérification humaine ou une limitation du site interrompt la tâche et affiche son motif. [Documentation de yt-dlp](https://github.com/yt-dlp/yt-dlp#filesystem-options)

## Mises à jour

**Application.** DownloadVideo vérifie sa dernière release stable sur GitHub à l’ouverture, puis au plus toutes les six heures en usage normal. **Réglages → Général → Rechercher les mises à jour** lance une vérification immédiate. Le dialogue propose **Télécharger la mise à jour** ou **Plus tard**. Le second choix reporte le rappel de cette version de 24 heures. Le premier ouvre l’archive dans le navigateur. Après téléchargement, quitte l’app, décompresse l’archive et remplace l’ancien bundle. Le profil est stocké séparément dans Application Support.

**Dépôt public ou privé.** Le dépôt public fonctionne sans connexion à GitHub. Si le propriétaire le rend privé, la vérification peut utiliser la CLI `gh` installée dans `/opt/homebrew/bin` ou `/usr/local/bin`, connectée avec `gh auth login` à un compte disposant de l’accès en lecture au dépôt. Le navigateur doit également disposer de cet accès pour télécharger l’archive privée. La CLI gère ses identifiants. [Documentation GitHub Releases](https://docs.github.com/en/rest/releases/releases#get-the-latest-release)

**Moteurs.** Dans **Réglages → Moteurs**, la vérification compare les formules installées au catalogue Homebrew. Tu peux lancer cette vérification ou activer sa répétition automatique. L’installation se lance uniquement en cliquant sur **Mettre à jour les moteurs…**, puis **Installer**. Homebrew met à niveau les formules concernées et leurs dépendances. FFmpeg fournit aussi ffprobe. Ces moteurs sont partagés avec les autres applications du Mac. [Commandes Homebrew](https://docs.brew.sh/Manpage#upgrade-options-outdated_formulaoutdated_cask-)

## Construire et tester

Installe les Command Line Tools de macOS et une chaîne Rust avec Cargo. Depuis la racine du dépôt, lance les commandes suivantes.

```sh
bash scripts/build.sh
bash scripts/test.sh
```

La première commande dépose le bundle signé dans `Essai/DownloadVideo.app`. La seconde teste les modèles Swift, les formats, la lecture de la release, le moteur Rust et la maintenance Homebrew avec un exécutable de test. Pour servir une mire locale, un manifeste DASH et des URL de test, utilise `python3 tests/demo.py`.

La release utilise un tag stable `vX.Y.Z` et une archive nommée `DownloadVideo-X.Y.Z-macOS-arm64.zip` contenant `DownloadVideo.app`. Le bundle embarque la police Outfit et sa licence OFL.
