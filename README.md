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

**Source** conserve la définition maximale disponible. À définition et cadence égales, le moteur privilégie une piste H.264. Il vérifie ensuite le codec du fichier reçu avec ffprobe. Il copie la vidéo H.264 et le son AAC déjà compatibles. Pour une autre piste vidéo ou une réduction de résolution nécessaire, il essaie l’encodeur H.264 du Mac puis l’encodeur logiciel si le matériel est indisponible. Les détails de l’opération indiquent le codec reçu et le traitement appliqué. Jusqu’à trois opérations s’exécutent en parallèle, dont une seule vidéo YouTube à la fois. Avec la conservation de l’historique activée, les liens en attente retrouvent leur ordre après réouverture de l’app. Une tâche interrompue en plein transfert peut être relancée depuis l’historique. L’app vérifie les codecs et la durée, puis décode un extrait avant de publier le fichier dans la destination. Elle attribue un nom distinct aux fichiers homonymes.

## Session YouTube

Dans **Réglages → Général → Session YouTube**, sélectionne ton navigateur et clique sur **Ouvrir la session YouTube** pour te connecter dans le profil dédié. Le téléchargement commence en accès public. Si YouTube demande un compte pour une vidéo publique, par exemple pour confirmer l’âge, DownloadVideo réessaie avec la session choisie. Une vidéo identifiée comme privée ou réservée aux membres est écartée. Si YouTube limite les requêtes, la file YouTube attend au moins une heure, ou plus si le moteur communique un délai supérieur. L’app reprend automatiquement tant qu’elle est ouverte, ou à sa prochaine ouverture. Lorsqu’une vérification humaine est demandée, la file attend une reprise manuelle. Les autres sites peuvent continuer. Avec Firefox sélectionné, le moteur utilise directement le profil dédié pour toute vidéo publique qui exige un compte.

Si yt-dlp ne peut pas lire le profil Chrome sur ton Mac et que tu disposes déjà d’un fichier de cookies au format Netscape, sélectionne **Google Chrome → Choisir un fichier…**. Le moteur utilise les entrées YouTube de ce fichier lors du prochain téléchargement qui demande une connexion. Le fichier reste à son emplacement. **Revenir au profil Chrome** retire sa sélection. [Documentation de yt-dlp](https://github.com/yt-dlp/yt-dlp/wiki/FAQ#how-do-i-pass-cookies-to-yt-dlp)

## Glisser un média dans Premiere Pro

Dans Télécharger ou Historique, saisis la vignette du fichier terminé et dépose-la dans un chutier ou sur une timeline. Le geste transmet le fichier local à son emplacement de montage. DownloadVideo affiche **Déposé dans Premiere Pro** lorsque Premiere accepte le dépôt. Le repère appartient à ce téléchargement et reste dans l’historique après relance. Un clic droit sur la ligne permet de l’effacer si tu retires le média du montage.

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

Dans le menu **…** de la ligne, **Modifier l’emplacement…** déplace le fichier vers le dossier choisi. L’historique, la vignette et le Finder utilisent ensuite ce dossier. Un homonyme dans le dossier choisi interrompt le déplacement. Pour un média déjà utilisé dans Premiere, le projet peut demander de relier le fichier.
