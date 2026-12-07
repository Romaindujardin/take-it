<div align="center">
  <img src="docs/logo.png" width="560" alt="take▸it — Take It">
  <h1>Take It</h1>
  <p><strong>Video and audio downloader for macOS.</strong></p>
  <p>Open-source code under a source-available license (Apache 2.0 + Commons Clause).</p>
  <p>Native Swift/AppKit, powered by <a href="https://github.com/yt-dlp/yt-dlp">yt-dlp</a> and <a href="https://ffmpeg.org">ffmpeg</a>.</p>
  <p>
    <img alt="macOS 13 or later" src="https://img.shields.io/badge/macOS-13%2B-0E1B1F?logo=apple&logoColor=white">
    <img alt="Apple Silicon arm64" src="https://img.shields.io/badge/Apple%20Silicon-arm64-176B69">
    <img alt="Swift 5" src="https://img.shields.io/badge/Swift-5-F05138?logo=swift&logoColor=white">
    <img alt="License: Apache 2.0 + Commons Clause" src="https://img.shields.io/badge/license-Apache%202.0%20%2B%20Commons%20Clause-E2664A">
  </p>
  <p>
    <a href="https://github.com/Romaindujardin/take-it/releases/latest"><strong>Download</strong></a> ·
    <a href="#build-from-source">Build from source</a> ·
    <a href="LICENSE">License</a>
  </p>
</div>

---

## Overview

**Take It** is a native macOS downloader for video and audio. Paste a URL, choose a format, and keep the file. It uses yt-dlp for extraction and ffmpeg for merging, remuxing, and HLS/DASH.

For pages that need a session, a captcha, or a JavaScript player, Take It opens the page in an integrated WebKit browser and lists the media it detects. Downloads run locally; the app has no Take It server and no telemetry.

## Preview

<p align="center">
  <img src="docs/social.png" width="720" alt="Take It — Prends. Garde. Video downloader">
</p>

## Features

- **Acquisition** — URL field, paste, or drag-and-drop. Take It recognizes direct files, HLS/DASH manifests, web pages, and links that need an extractor. It also accepts `takeit://open?url=<encoded URL>`.
- **yt-dlp coverage** — 1,000+ sites, video and audio, with direct files and HLS/DASH handled as well.
- **Guided extraction** — an integrated WebKit browser with an address bar, back/forward/reload; it detects `video`/`audio` elements, `fetch`/XHR requests, HLS/DASH manifests, and iframes. **Sélection** highlights the page's clickable elements; one click adds the exact media.
- **Page images** — an export panel with thumbnails, multi-select, and direct download.
- **Formats and quality** — 2160p, 1440p, 1080p, 720p, 480p, 360p, or best available; MP4, MP3, M4A, OPUS, FLAC, WAV; forced MP4 remux; HLS/DASH via ffmpeg.
- **Queue** — 1–6 concurrent downloads, a persistent queue, cancel/retry/manual start/open in Finder, and percentage, speed, ETA, and byte counts. yt-dlp resumes `.part` files when the server allows it; direct HTTP downloads restart.
- **Watchdogs** — a probe still running after 3 minutes is stopped; a download with no progress for 10 minutes is marked failed.
- **History** — kept separately from the queue; clearing the queue does not erase it. Retention is 1, 5, 15, or 30 days, or indefinite.
- **Comfort** — a launch toast with the domain, readable filenames preferred over hashes, and filename collisions resolved.
- **Network controls** — HTTP/SOCKS5 proxy (ffmpeg's HLS/DASH path only supports HTTP), custom User-Agent and headers, browser cookies, optional relaxed TLS.
- **Local by default** — no Take It server, no telemetry, no analytics, no update check. Session cookies are never written to `queue.json` or `history.json`.
- **Source-available** — Apache 2.0 + Commons Clause: free for personal and noncommercial use; resale and paid services are not permitted.

## Install

### Download

[Latest release](https://github.com/Romaindujardin/take-it/releases/latest) for macOS 13+ on Apple Silicon.

Download the zip or the dmg, move `Take It.app` to `/Applications`, and run it. The release is ad-hoc signed and not notarized: on first launch, right-click Take It → **Open**, or use **System Settings → Privacy & Security → Open Anyway**.

Take It does not bundle yt-dlp or ffmpeg: install them with `brew install yt-dlp ffmpeg` (or let the Homebrew cask do it). If you prefer, build from source.

### Homebrew

The cask lives in this repository. Tap it once, trust it, then install:

```bash
brew tap romaindujardin/take-it https://github.com/Romaindujardin/take-it
brew trust --cask romaindujardin/take-it/take-it
brew install --cask take-it
```

Homebrew 6.0.0 and later require the `trust` step; on older versions, skip that line. The cask is self-hosted because the official Homebrew repository requires a Developer ID signature and notarization; this build is ad-hoc. Update it with `brew upgrade --cask take-it`.

### Build from source

Requirements: macOS 13+ and the Xcode Command Line Tools. `yt-dlp` and `ffmpeg` are needed to download, not to build.

```bash
git clone https://github.com/Romaindujardin/take-it.git
cd take-it
./build.sh
open "build/Take It.app"
```

`./build.sh` compiles `Sources/*.swift` for `arm64-apple-macos13.0`, assembles the bundle with `Resources/Info.plist` and the icon, and signs it ad-hoc. `build/` is ignored by Git.

To install the built app:

```bash
cp -R "build/Take It.app" /Applications/
```

## Usage

1. Paste a URL (or drag it onto the window) and press **Télécharger** (Download; or Return).
2. If the page needs a session, open **Extraction guidée** (Guided extraction, `⌘⇧B`), sign in, play the media, and pick it from the **Médias détectés** list. **Sélection** adds the exact element; **Images de la page** exports the page's images.
3. Choose a quality if the extractor exposes several.
4. Find finished downloads in the queue or the history.

## What it doesn't do

- **No DRM** — no Widevine, FairPlay, or equivalent.
- **No playlists** — one media at a time (`--no-playlist`).
- **No pause** — cancel and retry instead.
- **No universal binary** — `arm64` by default; change `TARGET` in `build.sh` for Intel.
- **No notarization** — the release is ad-hoc signed; Gatekeeper requires the first-launch override.

## License

**Apache 2.0 + Commons Clause** — see [LICENSE](LICENSE).

Take It is free for personal and noncommercial use. You can read, modify, and share the code; you may not sell Take It, include it in a paid product, or offer it as a paid service without written permission.

This is a **source-available** license: the code is public, but the Commons Clause adds a commercial restriction. It is not OSI-approved open source — that is the trade-off that keeps the project from being resold.

## Credits

- [yt-dlp](https://github.com/yt-dlp/yt-dlp) — extraction and downloads. Unlicense; PyInstaller `yt-dlp_macos` builds include GPLv3+ code.
- [ffmpeg](https://ffmpeg.org) — merging, conversion, HLS/DASH. LGPL or GPL depending on the build.
- **Swift, AppKit, WebKit** — provided by macOS.

Take It does not bundle yt-dlp or ffmpeg: it looks for a custom path in **Réglages → Moteurs** (Settings → Engines), then `Contents/Resources/bin`, then `PATH`, then `/opt/homebrew/bin`, `/usr/local/bin`, `/usr/bin`, and `/bin`.

## Disclaimer

Use Take It for content you have the right to download. Respect site terms and copyright. The project does not bypass DRM, captchas, or access controls.

## Contributing

Issues and pull requests are welcome. For a bug, include the macOS version, the yt-dlp version (`yt-dlp --version`), and the last error lines from the download row. For a feature, open an issue first.

---

**Take It** — *Prends. Garde.*
