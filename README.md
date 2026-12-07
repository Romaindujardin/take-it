<div align="center">
  <img src="docs/logo.png" width="560" alt="take▸it — Prends. Garde.">
  <h1>Take It</h1>
  <p><strong>Le téléchargeur vidéo Mac qui ne renonce pas quand le lien ne suffit pas.</strong></p>
  <p>Colle une URL. Si le site demande une connexion, un captcha ou un lecteur JavaScript,<br>
  ouvre-le dans Take It, connecte-toi, puis prends le média détecté.</p>
  <p>
    <img alt="macOS 13 ou plus récent" src="https://img.shields.io/badge/macOS-13%2B-0E1B1F?logo=apple&logoColor=white">
    <img alt="Apple Silicon arm64" src="https://img.shields.io/badge/Apple%20Silicon-arm64-176B69">
    <img alt="Swift 5" src="https://img.shields.io/badge/Swift-5-F05138?logo=swift&logoColor=white">
    <img alt="Licence Apache 2.0 + Commons Clause" src="https://img.shields.io/badge/licence-Apache%202.0%20%2B%20Commons%20Clause-E2664A">
    <img alt="Aucune télémétrie" src="https://img.shields.io/badge/t%C3%A9l%C3%A9m%C3%A9trie-aucune-5E6E6B">
  </p>
</div>

---

## Aperçu

<p align="center">
  <img src="docs/social.png" width="900" alt="take▸it — Prends. Garde. Vidéo downloader">
</p>

**Take It** est un téléchargeur vidéo et audio **natif macOS**, **gratuit**, **local** et **sans compte**. Il réunit trois choses : un champ de lien, un navigateur intégré pour les sites qui exigent une session, et une file de téléchargement appuyée sur **yt-dlp**, avec deux filets de sécurité — le téléchargement HTTP direct et **ffmpeg** pour les flux HLS/DASH.

La plupart des téléchargeurs Mac sont payants, par abonnement, ou passent par le cloud. Take It fait le travail **sur ta machine** : pas de pub, pas de compte, pas de télémétrie, pas d'abonnement. Le moteur, c'est [yt-dlp](https://github.com/yt-dlp/yt-dlp), qui couvre plus de 1 000 sites ; l'interface est en Swift/AppKit, native et légère.

> [!NOTE]
> **Version 1.0, code source uniquement.** Pas encore de `.dmg` signé ni de notarisation Apple : la compilation locale est décrite ci-dessous. C'est une limite de distribution, pas une limite de l'app.

## Pourquoi Take It

- **Il ouvre la page quand le lien ne suffit pas.** Les sites qui demandent une connexion, un captcha ou un lecteur JavaScript se traitent dans un navigateur WebKit intégré : la session s'établit, Take It observe le trafic et propose les médias détectés.
- **Il fait le travail en local.** Aucun serveur Take It, aucune télémétrie, aucune analyse d'usage. Les requêtes réseau vont aux sites que tu ouvres et aux extracteurs de yt-dlp. Les cookies de session ne sont jamais écrits dans `queue.json` ni dans `history.json`.
- **Il est gratuit, et il le reste.** La licence Apache 2.0 + Commons Clause interdit la revente et les services payants. Pas de version « Pro », pas de fonctionnalité derrière un abonnement.
- **Il est natif.** Swift/AppKit, pas Electron ; build `arm64` pour Apple Silicon ; macOS 13 Ventura ou plus récent.
- **Il s'appuie sur les meilleurs outils.** yt-dlp pour l'extraction et la couverture des sites, ffmpeg pour les flux HLS/DASH et les conversions.

## Ce qu'il fait

### Acquisition

- **Lien, presse-papiers ou glisser-déposer** : colle une URL, clique **Coller**, ou dépose un lien sur la fenêtre.
- **Détection automatique** : fichier direct, manifeste HLS/DASH, page web ou lien nécessitant une extraction.
- **Extraction guidée** : navigateur intégré avec barre d'adresse, navigation, retour, rechargement ; détection des éléments `video`/`audio`, des requêtes `fetch`/XHR, des manifestes HLS/DASH et des iframes.
- **Mode Sélection** : surligne les éléments cliquables de la page ; un clic ajoute le média exact à la liste.
- **Images de la page** : panneau d'export avec vignettes, sélection multiple et téléchargement direct.
- **URL scheme** : `takeit://open?url=<URL encodée>`.

### Téléchargement

- **File persistante** : de 1 à 6 téléchargements en parallèle ; reprise des `.part` quand le serveur le permet.
- **Qualité** : 2160p, 1440p, 1080p, 720p, 480p, 360p ou meilleure disponible.
- **Audio seul** : MP3, M4A, OPUS, FLAC ou WAV.
- **MP4 forcé** : fusion et remux vers MP4.
- **HLS/DASH** : reconstruction via ffmpeg quand le manifeste est le seul format disponible.
- **Progression lisible** : pourcentage, vitesse, temps restant, octets.
- **Reprise et relance** : annulation, réessai, démarrage manuel, ouverture dans le Finder.
- **Surveillance des blocages** : analyse coupée après 3 minutes ; téléchargement sans progrès déclaré en échec après 10 minutes.
- **Nommage lisible** : titre de page préféré aux hashs ; collisions résolues.

### Confort

- **Historique séparé** : vider la file ne supprime pas l'historique ; conservation de 1 à 30 jours ou indéfiniment.
- **Toast de lancement** : « Téléchargement lancé » avec le domaine.
- **Réglages réseau** : proxy HTTP/SOCKS5, User-Agent, en-têtes, cookies d'un navigateur, TLS relâché en option.
- **Vie privée** : ni compte, ni télémétrie, ni analyse d'usage, ni vérification de mise à jour.

## Ce qu'il ne fait pas

- **Pas de DRM** : aucun support de Widevine, FairPlay ou équivalent.
- **Pas de playlists** : Take It traite un média, pas une collection ou une chaîne (`--no-playlist`).
- **Pas de pause** : une tâche peut être annulée puis relancée, pas mise en pause.
- **Pas de binaire universel** : build `arm64` par défaut ; sur Intel, remplace `TARGET` dans `build.sh`.
- **Pas de `.dmg` signé** : la signature est ad-hoc ; une copie téléchargée est bloquée par Gatekeeper.

## Installation

### Prérequis

| Élément | Version | Rôle | Installation |
|---|---|---|---|
| **macOS** | 13 Ventura ou plus récent | Cible `arm64-apple-macos13.0`. | — |
| **Xcode Command Line Tools** | Courant | Fournit `swiftc` et le SDK. | `xcode-select --install` |
| **yt-dlp** | À jour | Extraction et téléchargement. | `brew install yt-dlp` |
| **ffmpeg** | À jour | Fusion, conversion, HLS/DASH. | `brew install ffmpeg` |

`ffmpeg` est fortement recommandé : sans lui, yt-dlp ne peut ni fusionner les flux séparés, ni appliquer le remux MP4, ni convertir l'audio.

### Compiler

```bash
git clone https://github.com/Romaindujardin/take-it.git
cd take-it
./build.sh
open "build/Take It.app"
```

Pour l'installer :

```bash
cp -R "build/Take It.app" /Applications/
```

Le script compile `Sources/*.swift` en optimisé, assemble le bundle avec `Resources/Info.plist` et l'icône, puis signe en ad-hoc. `build/` est ignoré par Git.

> [!IMPORTANT]
> La signature ad-hoc suffit pour lancer l'app **sur la machine qui l'a compilée**. Une copie téléchargée depuis Internet est mise en quarantaine par macOS et rejetée par Gatekeeper, faute de signature Developer ID et de notarisation.

## Utilisation

1. **Colle un lien** dans la fenêtre principale, clique **Télécharger** (ou Entrée). Take It analyse, affiche le titre et la durée, puis télécharge selon la qualité choisie.
2. **Un site qui demande une session ?** Ouvre **Extraction guidée** (`⌘⇧B`), connecte-toi, lance la lecture, puis prends le média dans **Médias détectés**.
3. **Choisis la qualité** si l'extracteur expose plusieurs hauteurs.
4. **Retrouve un téléchargement** dans la file ou l'historique (flèche circulaire en bas de la fenêtre).

## Licence

**Apache 2.0 + Commons Clause** — voir [LICENSE](LICENSE).

Take It est **gratuit pour un usage personnel et non commercial**. Tu peux lire, modifier et partager le code ; tu ne peux **pas vendre** Take It, l'inclure dans un produit payant ou l'exploiter comme **service payant** sans autorisation écrite du titulaire.

C'est une licence **source-available** : le code est public, mais la clause Commons ajoute une restriction commerciale. Elle n'est donc **pas approuvée par l'OSI** et ce n'est pas de l'open source au sens strict — c'est le prix à payer pour que le projet reste gratuit et ne puisse pas être revendu.

## Crédits

- [yt-dlp](https://github.com/yt-dlp/yt-dlp) — le moteur qui fait le gros du travail. Licence Unlicense ; les binaires PyInstaller `yt-dlp_macos` incluent du code GPLv3+.
- [ffmpeg](https://ffmpeg.org) — fusion, conversion, HLS/DASH. Licence LGPL ou GPL selon le build.
- **Swift, AppKit, WebKit** — fournis par macOS.

Take It n'embarque ni yt-dlp ni ffmpeg : il cherche d'abord le chemin personnalisé défini dans **Réglages → Moteurs**, puis `Contents/Resources/bin`, puis le `PATH`, puis `/opt/homebrew/bin`, `/usr/local/bin`, `/usr/bin` et `/bin`.

## Avertissement

Utilise Take It pour des contenus que tu as le droit de télécharger. Respecte les conditions d'utilisation des sites et le droit d'auteur. Le projet ne fournit aucun moyen de contourner une protection technique, un captcha ou un contrôle d'accès. Aucun code ni aucune ressource de Downie n'est utilisé.

## Contribuer

Les issues et les pull requests sont bienvenues. Pour un bug, indique la version de macOS, la version de yt-dlp (`yt-dlp --version`) et les dernières lignes d'erreur affichées dans la ligne de téléchargement. Pour une fonctionnalité, ouvre une issue avant d'écrire le code.

---

**Take It** — *Prends. Garde.*
