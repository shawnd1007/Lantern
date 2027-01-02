<p align="center"><img src="docs/lantern-icon.png" width="84" height="84" alt="Lantern icon"></p>

<h1 align="center">Lantern 2.0</h1>

<p align="center">An open-source media player for movies, series and live channels.</p>

<p align="center"><strong><a href="https://github.com/shawnd1007/Lantern/releases/download/android-stable/Lantern-Player.apk">Download Android APK</a> · <a href="https://github.com/shawnd1007/Lantern/releases/download/v2.0.0/Lantern-Player-2.0.0-windows-x64-setup.exe">Download Windows x64</a> · <a href="https://aftv.news/1999708">Downloader code 1999708</a></strong></p>

## Downloads

| Platform | Get Lantern | Requirements |
| --- | --- | --- |
| Google TV, Android TV and NVIDIA Shield | [Signed APK](https://github.com/shawnd1007/Lantern/releases/download/android-stable/Lantern-Player.apk) · [TV setup](docs/getting-started.md#android-tv-and-nvidia-shield) | Android TV 8.0+ with updated WebView |
| Amazon Fire TV | Enter [**1999708**](https://aftv.news/1999708) in Downloader · [Fire TV setup](docs/getting-started.md#amazon-fire-tv) | Android-based Fire TV with Fire OS 7+ |
| Android phones and tablets | [Signed APK](https://github.com/shawnd1007/Lantern/releases/download/android-stable/Lantern-Player.apk) · [Install or update](docs/getting-started.md#android-phone-and-tablet) | Android 8.0+ with updated WebView |
| Windows | [2.0.0 installer](https://github.com/shawnd1007/Lantern/releases/download/v2.0.0/Lantern-Player-2.0.0-windows-x64-setup.exe) · [Setup and subtitles](docs/getting-started.md#windows) | Windows x64, unsigned installer |
| Apple TV | [2.0 build 51 source and setup](tvos/Lantern2) | tvOS 18+ |
| iPhone | [2.0 source and direct installation](Mobile) | iOS 17+ and device signing |
| macOS | [0.6.4 preview](https://github.com/shawnd1007/Lantern/releases/download/apple-preview-v0.6.4/Lantern-Player-0.6.4-macOS-arm64-preview.zip) · [Build guide](docs/building.md#macos-on-apple-silicon) | Apple Silicon with macOS 27.2+ |

**Updating?** Install the same signed APK over your existing Android app to keep your settings and Library. On Windows, choose **Settings → Updates → Check for updates**.

[Android 2.0.0 release notes](https://github.com/shawnd1007/Lantern/releases/tag/android-v2.0.0) · [Windows 2.0.0 release notes](https://github.com/shawnd1007/Lantern/releases/tag/v2.0.0) · [All releases](https://github.com/shawnd1007/Lantern/releases)

## Get started

Lantern includes no subscriptions, accounts or channel lists. Connect services you have permission to use.

1. **Browse first** with **Set up later**, or open **Add-ons → Quick Setup** on Windows and Android.
2. **Connect a provider** with Real-Debrid or TorBox, or install a compatible add-on using its manifest URL. [See setup options](docs/getting-started.md#first-launch).
3. **Pick a title** and choose **Watch** for automatic playback or **Sources** to choose a stream. Find unfinished episodes in **Library → Continue Watching**.

For Apple devices, follow the [Apple TV guide](tvos/Lantern2/README.md#get-started) or [iPhone guide](Mobile/README.md#connect-providers). Live TV and playback features vary by platform.

## Screenshots

| Windows · Home | Apple TV · Continue Watching |
| --- | --- |
| [![Windows Home](docs/screenshots/windows-2-home.png)](docs/screenshots/windows-2-home.png) | [![Apple TV Library](docs/screenshots/lantern-2-library.jpg)](docs/screenshots/lantern-2-library.jpg) |
| **Android TV · Quick Setup** | **Apple TV · Home** |
| [![Android TV setup](docs/screenshots/android-tv-2-setup.png)](docs/screenshots/android-tv-2-setup.png) | [![Apple TV Home](docs/screenshots/lantern-2-tv-home.jpg)](docs/screenshots/lantern-2-tv-home.jpg) |

[View the full gallery, including iPhone and macOS](docs/screenshots/README.md)

## Development

[Build instructions](docs/building.md) · [Android source](https://github.com/shawnd1007/Lantern/tree/android-public) · [Changelog](CHANGELOG.md) · [Report an issue](https://github.com/shawnd1007/Lantern/issues)

When reporting playback problems, include your device, Lantern version and steps to reproduce. Remove API keys, personal links and account details.

## Credits and license

[Lantern for iPhone](Mobile#source-and-licenses) and [Apple TV](tvos/Lantern2/README.md#source-and-credits) build on Emberdeck, NuvioMobile and NuvioTVOS. The original Lantern web client is an independent GPL-3.0 fork of the VortX web client. Thanks to the VortX contributors for the interface, add-on client, and source-ranking work. [Upstream project](https://github.com/VortXTV/VortX) · [Starting revision](https://github.com/VortXTV/VortX/tree/47a19146ace1e821231d577d7b7e95af6e1f1921) · [License](LICENSE) · [Third-party notices](THIRD-PARTY-NOTICES.md) · [VortX trademark policy](TRADEMARK.md)
