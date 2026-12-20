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
| **Windows** | [Download Windows installer](https://github.com/shawnd1007/Lantern/releases/download/v0.6.7/Lantern-Player-0.6.7-windows-x64-setup.exe) · [Release notes](https://github.com/shawnd1007/Lantern/releases/tag/v0.6.7) | Windows x64 |
| **macOS** | [Download Mac preview](https://github.com/shawnd1007/Lantern/releases/download/apple-preview-v0.6.4/Lantern-Player-0.6.4-macOS-arm64-preview.zip) · [Build from source](docs/building.md#macos-on-apple-silicon) | Apple Silicon. The preview is a manual download and requires macOS 27.2 or later. |
| **Android phone and tablet** | [Download signed APK](https://github.com/shawnd1007/Lantern/releases/download/android-v0.6.11/Lantern-Player-0.6.11-android.apk) · [Release notes](https://github.com/shawnd1007/Lantern/releases/tag/android-v0.6.11) | Android 8.0 or later and updated Android System WebView |
| **Android TV and NVIDIA Shield** | [Download signed APK](https://github.com/shawnd1007/Lantern/releases/download/android-stable/Lantern-Player.apk) · [TV setup](docs/getting-started.md#android-tv-and-nvidia-shield) | Android TV 8.0 or later and updated WebView |
| **Amazon Fire TV** | Downloader code [**1999708**](https://aftv.news/1999708) · [Direct APK](https://github.com/shawnd1007/Lantern/releases/download/android-stable/Lantern-Player.apk) · [Fire TV setup](docs/getting-started.md#amazon-fire-tv) | Compatible Android-based Fire TV devices running Fire OS 7 or later |
| **Apple TV** | [Apple TV 0.6.9 (27)](https://github.com/shawnd1007/Lantern/releases/tag/tvos-v0.6.9-build.27) · [Build from source](tvos/Native/README.md) | tvOS 17 or later and device signing for personal sideloading. |
| **iPhone** | [Download unsigned iPhone IPA](https://github.com/shawnd1007/Lantern/releases/download/apple-preview-v0.6.4/Lantern-0.6.4-iPhone-unsigned.ipa) · [Apple source and build guides](https://github.com/shawnd1007/Lantern/releases/download/apple-preview-v0.6.4/Lantern-0.6.4-Apple-source.zip) | iOS 17 or later and device signing for personal sideloading. |

## Screenshots

[![Lantern home on macOS showing featured artwork and streaming-service catalogs](docs/screenshots/macos-home.jpg)](docs/screenshots/macos-home.jpg)

| Windows · Streaming catalog | macOS · Exact-title search |
| --- | --- |
| [![Windows catalog with streaming service and genre filters](docs/screenshots/windows-streaming-catalog.jpg)](docs/screenshots/windows-streaming-catalog.jpg) | [![macOS search showing the original Game of Thrones series as the exact match](docs/screenshots/macos-search.jpg)](docs/screenshots/macos-search.jpg) |

| Android phone · Search | Android TV · Genres |
| --- | --- |
| <a href="docs/screenshots/android-phone-search.jpg"><img src="docs/screenshots/android-phone-search.jpg" width="210" alt="Android phone search for the original Game of Thrones series"></a> | <a href="docs/screenshots/tv-genres.jpg"><img src="docs/screenshots/tv-genres.jpg" width="540" alt="Android TV genres with streaming service filters and remote focus"></a> |

### Library and Watchlist

![Lantern Library showing a saved Watchlist in a multi-row poster grid with sample movies and series](docs/screenshots/windows-library.png)

Choose **Continue Watching**, **Watchlist**, or **Playback History** in Library. Filter to movies or series, sort by recent activity or title, and choose **Manage** to remove titles. On TV, use the D-pad to move between tiles. Back from a title returns to your place.

[More screenshots](docs/screenshots/README.md)

## What Lantern does

- Open **Streaming Services** to choose a provider by logo, then browse movies or TV shows in Rows, Grid, or List. Filter by genre and release decade or combine your picks with **My Services**.
- Search compatible installed catalogs from one field. Android, TV, and the current desktop source put exact titles first and tuck related titles behind **Show related results**.
- On Android and Fire TV, use [Quick Setup](docs/getting-started.md#real-debrid-quick-setup-on-android-and-fire-tv) to connect Real-Debrid. You can also install Stremio-compatible add-ons with their manifest URLs. On Apple TV, browse the public streaming directory, use [Real-Debrid Quick Setup](tvos/Native/README.md#details-setup-and-playback), or add your own catalog and playback providers.
- Select **Watch** to try ranked direct and HLS sources in order. Use the on-device library for Watchlist, Continue Watching, and Playback History.

## Project links

- [Installation and first launch](docs/getting-started.md)
- [Build instructions and platform source](docs/building.md)
- [Release history](CHANGELOG.md)
- [Report an issue](https://github.com/shawnd1007/Lantern/issues)

Lantern is an independent GPL-3.0 fork of the VortX web client. Thanks to the VortX contributors for the interface, add-on client, and source-ranking work. [Upstream project](https://github.com/VortXTV/VortX) · [Starting revision](https://github.com/VortXTV/VortX/tree/47a19146ace1e821231d577d7b7e95af6e1f1921) · [License](LICENSE) · [Third-party notices](THIRD-PARTY-NOTICES.md) · [VortX trademark policy](TRADEMARK.md)
