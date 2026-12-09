<div align="center">
  <h1>Take It</h1>
  <p><strong>Video and audio downloader for macOS.</strong></p>
  <p>Source-available code (Apache 2.0 + Commons Clause).</p>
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
  <img src="docs/screenshots/main.png" width="860" alt="Take It window: a completed download with its preview">
</p>

<p align="center">
  <img src="docs/screenshots/guided.png" width="400" align="top" alt="Guided extraction: back, forward and book, the reload arrow, and the detected media list">
  &nbsp;&nbsp;&nbsp;
  <img src="docs/screenshots/images.png" width="400" align="top" alt="Page images bubble with ten images, seven of them selected">
</p>

<p align="center"><sub><b>Guided extraction</b> — detected media from a page session &nbsp;·&nbsp; <b>Page images</b> — preview, multi-select, export</sub></p>

<p align="center"><sub>Screenshots show the real app with a sample download and a demo film page.</sub></p>

## Features

- **Acquisition** — URL field, paste, or drag-and-drop. Take It recognizes direct files, HLS/DASH manifests, web pages, and links that need an extractor. It also accepts `takeit://open?url=<encoded URL>`.
- **yt-dlp coverage** — 1,000+ sites, video and audio, with direct files and HLS/DASH handled as well.
- **Guided extraction** — an integrated WebKit browser with an address bar, back/forward/reload; it detects `video`/`audio` elements, `fetch`/XHR requests, HLS/DASH manifests, and iframes. Back, forward, and the book sit in the left group; the book opens a favorites menu for the current page. The reload arrow sits alone after the address bar. The speaker button mutes the page, and the panel button slides the detected-media column away. While the column is hidden, a downloads button opens the same detected-media list in a bubble, with a red badge for the detected-media count.
- **Page images** — an export bubble with thumbnails, multi-select, and direct download.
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
2. If the page needs a session, open **Extraction guidée** (Guided extraction, `⌘⇧B`), sign in, play the media, and pick it from the **Médias détectés** list. The **book** saves the current page in the favorites menu. **Images de la page** opens the image export bubble; when the media column is hidden, the **downloads** button opens that list in a bubble.
3. Choose a quality if the extractor exposes several.
4. Find finished downloads in the queue or the history.

## What it doesn't do

- **No DRM** — no Widevine, FairPlay, or equivalent.
- **No playlists** — one media at a time (`--no-playlist`).
- **No pause** — cancel and retry instead.
- **No universal binary** — `arm64` by default; change `TARGET` in `build.sh` for Intel.
- **No notarization** — the release is ad-hoc signed; Gatekeeper requires the first-launch override.

## Roadmap

1.2.0 keeps the single-link workflow end to end: extraction, guided sessions, page images, queue and history, format and quality choice, and the network controls needed on restrictive connections. The guided header now includes favorites, a reload island, and media-count badges. The list below is the gap analysis for what comes next. Checked items ship today; unchecked items are candidates, not commitments, and there are no dates.

### Core downloads

- [x] Single video and audio downloads through yt-dlp, plus direct files, HLS and DASH.
- [x] Quality up to 2160p; MP4, MP3, M4A, OPUS, FLAC and WAV, with optional MP4 remux.
- [x] Persistent queue, 1–6 concurrent downloads, cancel, retry and reveal in Finder.
- [ ] Playlists and channels: pick a range, skip items, keep a per-playlist folder.
- [ ] Pause and resume an active download instead of cancelling it.
- [ ] Subtitles: choose languages, download sidecar files, optionally embed them.
- [ ] Audio tracks: pick a language or commentary track; keep every track in MKV.
- [ ] Metadata and artwork: embed title, artist, cover and chapter markers.
- [ ] Direct HTTP resume with `Range` requests; yt-dlp `.part` files already resume.
- [ ] A tunable retry policy (attempts and backoff) exposed in Settings for transient failures.
- [ ] Time-range downloads: keep only a chosen section of a video (for example 02:10–03:40) without re-encoding.

### Workflow

- [x] Guided WebKit extraction with session cookies, media sniffing and bookmarks.
- [x] Page images: thumbnails, multi-select and batch export.
- [x] History kept apart from the queue, with 1/5/15/30-day or indefinite retention.
- [ ] History tools: search, filter, export CSV/JSON and bulk re-download.
- [ ] Batch input: paste several URLs, import a text file, or drop a list.
- [ ] Queue tools: search, filter, drag to reorder, duplicate detection.
- [ ] Per-site presets: quality, container, filename pattern and destination.
- [ ] Notifications and a menu-bar item with progress; optional Dock badge.
- [ ] Clipboard watcher that offers a link when one is copied.
- [ ] Engine diagnostics: detected yt-dlp/ffmpeg versions and a one-click update check.
- [ ] Export a redacted diagnostics log (versions, settings, last error) for bug reports.

### Platform

- [x] macOS 13+, Apple Silicon, ad-hoc signed, no telemetry and no update check.
- [x] Browser cookies, custom User-Agent and headers, HTTP/SOCKS5 proxy, relaxed TLS.
- [ ] English UI and localization; the interface is French today.
- [ ] Universal binary (Intel + Apple Silicon) and notarized releases.
- [ ] Auto-update with Sparkle and a signed appcast.
- [ ] Shortcuts actions, AppleScript and a small CLI for automation.
- [ ] Share extension and a Services menu action.
- [ ] Accessibility audit: VoiceOver labels, keyboard navigation and focus order.

### Exploratory

- [ ] Scheduled downloads and a bandwidth cap.
- [ ] SponsorBlock segments (opt-in) and chapter splitting.
- [ ] Live-stream recording with an automatic remux when the stream ends.
- [ ] Image conversion (WebP, AVIF, HEIC) and size filtering in the export panel.
- [ ] Post-download conversion presets (codec, container, compression).
- [ ] Cookie file import (`cookies.txt`) for sites without a browser session.
- [ ] Test coverage in CI; the current self-test only runs locally.

### Not planned

- **DRM or access-control bypass** — no Widevine, FairPlay, captcha solving or paywall circumvention.
- **Mac App Store** — sandboxing conflicts with running user-installed yt-dlp and ffmpeg.
- **Windows or Linux** — the interface is AppKit.
- **Server-side downloads** — Take It runs locally and has no service.
- **Bundling yt-dlp and ffmpeg** — licensing, size and update cadence; both stay external.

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
