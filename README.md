<p align="center"><img src="docs/lantern-icon.png" width="84" height="84" alt="Lantern Player icon"></p>

<h1 align="center">Lantern 2.0 for Apple TV</h1>

<p align="center"><strong>Apple TV first. Lantern 2.0 for Android and other platforms is coming soon.</strong></p>

<p align="center">
  <a href="tvos/Lantern2">Apple TV source and setup</a> ·
  <a href="#downloads">Downloads</a> ·
  <a href="#screenshots">Screenshots</a> ·
  <a href="CHANGELOG.md">Changelog</a>
</p>

[![Lantern 2.0 Home on Apple TV with featured artwork and rows of movies and series](docs/screenshots/lantern-2-home.jpg)](docs/screenshots/lantern-2-home.jpg)

## Where did I leave off?

Following 40 shows? Open **Library → Continue Watching**. The show you watched last comes first, even if another series released an episode this morning. Scan the season and episode numbers, spot what’s next, or pick up a movie with a few minutes left.

[![Lantern 2.0 Continue Watching grid with episode numbers, remaining time and recent viewing times](docs/screenshots/lantern-2-library.jpg)](docs/screenshots/lantern-2-library.jpg)

*Apple TV simulator with sample viewing history.*

- **Home** keeps the Continue Watching row for quick access. Use the full Library grid when you want to look further back.
- **Saved** keeps your collection separate from your viewing history. Lantern remembers how you sort and group it for each profile.
- **Remote controls** include a click-only option under Settings → Appearance for people who prefer the directional buttons to swiping.

**Apple TV preview** · The new Library is available in source now. The next TestFlight build is in development. [Build for tvOS 18 or later and read the upgrade notes](tvos/Lantern2/README.md#get-started).

## Downloads

The existing downloads below remain available while Lantern 2.0 rolls out to more platforms.

| Platform | Get Lantern | Requirements |
| --- | --- | --- |
| **Apple TV** | [2.0 source and setup](tvos/Lantern2) · [Previous 0.6.9 build 29](https://github.com/shawnd1007/Lantern/releases/tag/tvos-v0.6.9-build.29) | tvOS 18 or later for 2.0 |
| **Windows** | [Download Windows installer](https://github.com/shawnd1007/Lantern/releases/download/v0.6.7/Lantern-Player-0.6.7-windows-x64-setup.exe) · [Release notes](https://github.com/shawnd1007/Lantern/releases/tag/v0.6.7) | Windows x64 |
| **macOS** | [Download Mac preview](https://github.com/shawnd1007/Lantern/releases/download/apple-preview-v0.6.4/Lantern-Player-0.6.4-macOS-arm64-preview.zip) · [Build from source](docs/building.md#macos-on-apple-silicon) | Apple Silicon. The preview is a manual download and requires macOS 27.2 or later. |
| **Android phone and tablet** | [Download signed APK](https://github.com/shawnd1007/Lantern/releases/download/android-v0.6.18/Lantern-Player-0.6.18-android.apk) · [Release notes](https://github.com/shawnd1007/Lantern/releases/tag/android-v0.6.18) | Android 8.0 or later and updated Android System WebView |
| **Android TV and NVIDIA Shield** | [Download signed APK](https://github.com/shawnd1007/Lantern/releases/download/android-stable/Lantern-Player.apk) · [TV setup](docs/getting-started.md#android-tv-and-nvidia-shield) | Android TV 8.0 or later and updated WebView |
| **Amazon Fire TV** | Downloader code [**1999708**](https://aftv.news/1999708) · [Direct APK](https://github.com/shawnd1007/Lantern/releases/download/android-stable/Lantern-Player.apk) · [Fire TV setup](docs/getting-started.md#amazon-fire-tv) | Compatible Android-based Fire TV devices running Fire OS 7 or later |
| **iPhone** | [Download unsigned iPhone IPA](https://github.com/shawnd1007/Lantern/releases/download/apple-preview-v0.6.4/Lantern-0.6.4-iPhone-unsigned.ipa) · [Apple source and build guides](https://github.com/shawnd1007/Lantern/releases/download/apple-preview-v0.6.4/Lantern-0.6.4-Apple-source.zip) | iOS 17 or later and device signing for personal sideloading. |

## Screenshots

[![Lantern home on macOS showing featured artwork and streaming-service catalogs](docs/screenshots/macos-home.jpg)](docs/screenshots/macos-home.jpg)

| Windows · Streaming catalog | macOS · Exact-title search |
| --- | --- |
| [![Windows catalog with streaming service and genre filters](docs/screenshots/windows-streaming-catalog.jpg)](docs/screenshots/windows-streaming-catalog.jpg) | [![macOS search showing the original Game of Thrones series as the exact match](docs/screenshots/macos-search.jpg)](docs/screenshots/macos-search.jpg) |

| Android phone · Search | Android TV · Genres |
| --- | --- |
| <a href="docs/screenshots/android-phone-search.jpg"><img src="docs/screenshots/android-phone-search.jpg" width="210" alt="Android phone search for the original Game of Thrones series"></a> | <a href="docs/screenshots/tv-genres.jpg"><img src="docs/screenshots/tv-genres.jpg" width="540" alt="Android TV genres with streaming service filters and remote focus"></a> |

### Windows Library and Watchlist

![Lantern Library showing a saved Watchlist in a multi-row poster grid with sample movies and series](docs/screenshots/windows-library.png)

Choose **Continue Watching**, **Watchlist**, or **Playback History** in Library. Filter to movies or series, sort by recent activity or title, and choose **Manage** to remove titles. Back from a title returns to your place.

[More screenshots](docs/screenshots/README.md)

## What Lantern does

- Open **Streaming Services** to choose a provider by logo, then browse movies or TV shows in Rows, Grid, or List. Filter by genre and release decade or combine your picks with **My Services**.
- Search compatible installed catalogs from one field. Android, TV, and the current desktop source put exact titles first and tuck related titles behind **Show related results**.
- On Android and Fire TV, use [Quick Setup](docs/getting-started.md#real-debrid-quick-setup-on-android-and-fire-tv) to connect Real-Debrid. You can also install Stremio-compatible add-ons with their manifest URLs. On Apple TV, browse streaming services and connect your own providers in [Quick Setup](tvos/Lantern2/README.md#get-started).
- Select **Watch** to try ranked direct and HLS sources in order. Use the on-device library for Watchlist, Continue Watching, and Playback History.

## Project links

- [Installation and first launch](docs/getting-started.md)
- [Build instructions and platform source](docs/building.md)
- [Release history](CHANGELOG.md)
- [Report an issue](https://github.com/shawnd1007/Lantern/issues)

[Lantern 2.0 for Apple TV](tvos/Lantern2/README.md#source-and-credits) builds on Emberdeck and NuvioTVOS. The original Lantern web client is an independent GPL-3.0 fork of the VortX web client. Thanks to the VortX contributors for the interface, add-on client, and source-ranking work. [Upstream project](https://github.com/VortXTV/VortX) · [Starting revision](https://github.com/VortXTV/VortX/tree/47a19146ace1e821231d577d7b7e95af6e1f1921) · [License](LICENSE) · [Third-party notices](THIRD-PARTY-NOTICES.md) · [VortX trademark policy](TRADEMARK.md)
