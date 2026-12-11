<p align="center"><img src="docs/lantern-icon.png" width="84" height="84" alt="Lantern Player icon"></p>

<h1 align="center">Lantern Player</h1>

<p align="center">Browse movies and series by genre or streaming service, search your add-ons, and play the sources you connect.</p>

<p align="center">
  <a href="#downloads">Downloads</a> ·
  <a href="#screenshots">Screenshots</a> ·
  <a href="docs/getting-started.md">Setup guide</a> ·
  <a href="CHANGELOG.md">Changelog</a>
</p>

## Downloads

| Platform | Get Lantern | Requirements |
| --- | --- | --- |
| **Windows** | [Download Windows installer](https://github.com/shawnd1007/Lantern/releases/download/v0.6.1/Lantern-Player-0.6.1-windows-x64-setup.exe) · [Release notes](https://github.com/shawnd1007/Lantern/releases/tag/v0.6.1) | Windows x64 |
| **macOS** | [Build from source](docs/building.md#macos-on-apple-silicon) | Apple Silicon. The tested package requires macOS 27.2 or later. |
| **Android phone and tablet** | [Download signed APK](https://github.com/shawnd1007/Lantern/releases/download/android-v0.6.0/Lantern-Player-0.6.0-android.apk) · [Release notes](https://github.com/shawnd1007/Lantern/releases/tag/android-v0.6.0) | Android 8.0 or later and updated Android System WebView |
| **Android TV and NVIDIA Shield** | [Download signed APK](https://github.com/shawnd1007/Lantern/releases/download/android-v0.6.0/Lantern-Player-0.6.0-android.apk) · [TV setup](docs/getting-started.md#android-tv-and-nvidia-shield) | Android TV 8.0 or later and updated WebView |
| **Amazon Fire TV** | [Downloader **1960712**](https://go.aftvnews.com/1960712) · [Fire TV setup](docs/getting-started.md#amazon-fire-tv) | Compatible Android-based Fire TV devices running Fire OS 7 or later |

## Screenshots

[![Lantern home on macOS showing featured artwork and streaming-service catalogs](docs/screenshots/macos-home.jpg)](docs/screenshots/macos-home.jpg)

| Windows · Streaming catalog | macOS · Exact-title search |
| --- | --- |
| [![Windows catalog with streaming service and genre filters](docs/screenshots/windows-streaming-catalog.jpg)](docs/screenshots/windows-streaming-catalog.jpg) | [![macOS search showing the original Game of Thrones series as the exact match](docs/screenshots/macos-search.jpg)](docs/screenshots/macos-search.jpg) |

| Android phone · Search | Android TV · Genres |
| --- | --- |
| <a href="docs/screenshots/android-phone-search.jpg"><img src="docs/screenshots/android-phone-search.jpg" width="210" alt="Android phone search for the original Game of Thrones series"></a> | <a href="docs/screenshots/tv-genres.jpg"><img src="docs/screenshots/tv-genres.jpg" width="540" alt="Android TV genres with streaming service filters and remote focus"></a> |

[More screenshots](docs/screenshots/README.md)

## What Lantern does

- Browse **Genres** or open a streaming-service catalog. Filter by movie or series, genre, and release decade. Cards show a release year and IMDb rating when available.
- Search compatible installed catalogs from one field. Android, TV, and the current desktop source put exact titles first and tuck related titles behind **Show related results**.
- Connect Stremio-compatible add-ons through guided setup or by pasting their manifest URLs. Lantern browses public catalogs before you connect playback sources.
- Select **Watch** to try ranked direct and HLS sources in order. Use the on-device library for Watchlist, Continue Watching, and Playback History.

## Project links

- [Installation and first launch](docs/getting-started.md)
- [Build instructions and platform source](docs/building.md)
- [Release history](CHANGELOG.md)
- [Report an issue](https://github.com/shawnd1007/Lantern/issues)

Lantern is an independent GPL-3.0 fork of the VortX web client. Thanks to the VortX contributors for the interface, add-on client, and source-ranking work. [Upstream project](https://github.com/VortXTV/VortX) · [Starting revision](https://github.com/VortXTV/VortX/tree/47a19146ace1e821231d577d7b7e95af6e1f1921) · [License](LICENSE) · [Third-party notices](THIRD-PARTY-NOTICES.md) · [VortX trademark policy](TRADEMARK.md)
