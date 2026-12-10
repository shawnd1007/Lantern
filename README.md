# Lantern Player

Lantern Player is an open-source media player for Stremio add-ons on Windows, macOS, Android phones and tablets, and Android TV. It brings VortX catalog browsing and ranked playback sources to Windows and macOS with mpv and to Android with Media3. The TV layout supports remote navigation on NVIDIA Shield TV and compatible Android-based Amazon Fire TV devices.

## Download Lantern Player

| Platform | Download |
| --- | --- |
| Windows x64 | [Latest stable Windows release](https://github.com/shawnd1007/Lantern/releases/latest) |
| Android phones, tablets, and TVs | [Signed Android APK](https://github.com/shawnd1007/Lantern/releases/download/android-v0.6.0-preview.8/Lantern-Player-0.6.0-android.8.apk) · [Android preview release notes](https://github.com/shawnd1007/Lantern/releases/tag/android-v0.6.0-preview.8) |

See the [changelog](CHANGELOG.md) for new features and fixes in each recent Windows and Android release.

### Windows x64

Download the Windows x64 `setup.exe` under **Assets** and run it. This installer is unsigned.

If you already use Lantern Player, open **Settings → Updates → Check for updates**. Updates keep your add-ons, settings, Watchlist, and playback history.

### Android phones, tablets, and TVs

Lantern Player requires Android 8.0 or later and an up-to-date Android WebView. On a phone or tablet, open the signed APK from Downloads and allow installation when Android prompts you. The same APK includes the TV layout.

On a TV, open **Lantern Player** from your apps after sideloading. Use the directional pad to browse and the center button to select. Use **Genres → Jump to genre** to skip to a row, or choose **See more** for catalog filters. Press **Back** to close a filter menu and return to its button. In guided setup, scan the QR codes with your phone to open the public configuration pages, then enter the install links with the TV keyboard or a paired keyboard.

For Fire TV, choose an Android-based device running Fire OS 7 or later. Vega OS devices use a separate app format. [Amazon’s device list](https://developer.amazon.com/docs/fire-tv/identify-amazon-fire-tv-devices.html)

To sideload with ADB, connect to the TV and run `adb install -r Lantern-Player-0.6.0-android.8.apk`. Install the new APK over your existing copy to keep your add-ons and settings. [Amazon’s ADB installation guide](https://developer.amazon.com/docs/fire-tv/installing-and-running-your-app.html)

TV verification covers Android TV 9, 11, and 16 emulators.

## Screenshots

### Windows

| Home | Streaming catalog |
| --- | --- |
| [![Lantern 0.6 Home with featured artwork and the Genres tab](docs/screenshots/windows-home.jpg)](docs/screenshots/windows-home.jpg) | [![Windows streaming catalog with service, genre, type, and release filters above the title grid](docs/screenshots/windows-streaming-catalog.jpg)](docs/screenshots/windows-streaming-catalog.jpg) |

### Android TV and Fire TV

| Genre browsing | Remote genre picker |
| --- | --- |
| [![Android TV Genres with streaming service buttons and See more outlined in orange](docs/screenshots/tv-genres.jpg)](docs/screenshots/tv-genres.jpg) | [![Android TV Jump to genre menu with large choices and a visible D-pad focus ring](docs/screenshots/tv-genre-picker.png)](docs/screenshots/tv-genre-picker.png) |

### Android phone

| Genres | Guided setup |
| --- | --- |
| <a href="docs/screenshots/android-genres.png"><img src="docs/screenshots/android-genres.png" width="220" alt="Android phone showing genre rows, streaming services, and title ratings"></a> | <a href="docs/screenshots/android-guided-setup.png"><img src="docs/screenshots/android-guided-setup.png" width="220" alt="Android phone showing the first-launch guide for AIOMetadata and AIOStreams"></a> |

## First launch

New profiles open a guide for two add-ons. Select **Set up later** to browse public Cinemeta and Streaming Services catalogs, then return from **Add-ons → Guided setup** whenever you want. To bring over an existing Lantern setup, import a backup under **Settings → Backup & Restore**.

1. **AIOMetadata** supplies catalogs, posters, and episode details. Open [AIOMetadata on ElfHosted](https://aiometadata.elfhosted.com/configure), choose your catalogs, save your configuration, and copy the install link. Paste it into Lantern and select **Connect**.
2. **AIOStreams** supplies playback sources. Open [AIOStreams on ElfHosted](https://aiostreams.elfhosted.com/stremio/configure), enter your own key under the supported service that issued it, and enable a source in **Add-ons**. Use **Save & Install** to copy the Stremio **Manifest URL**, then paste it into Lantern and select **Connect**.
3. Select **Open Lantern**, choose a title, and press **Watch**. Cinemeta remains available as a built-in catalog fallback. Keep your key and personalized install links private.

## What you can do

- Browse movies and series by genre and streaming service. Open **See more** for more titles, filter by type, or search within a service and narrow results by release decade. Catalog cards show release years and IMDb ratings when available.
- Browse Netflix, HBO Max, Disney+, Paramount+ / CBS, Peacock, Hulu, and more under **Streaming Services** on Home. **All services** lists the built-in services and provider feeds recognized from your installed add-ons. Regional availability listings come from JustWatch, with Cinemeta or the Streaming Catalogs add-on as fallback where available. Playback uses the sources already installed in Lantern. [Streaming Catalogs add-on](https://github.com/rleroi/Stremio-Streaming-Catalogs-Addon)
- Paste a Stremio install link or an HTTPS manifest URL. Add-ons configured with a debrid provider can supply direct playback links.
- Use **Watch** to try ranked sources in order. Lantern advances past unavailable sources and can switch manually with **Next source**.
- Set a sleep timer to close Lantern after a countdown or at the end of the current video.
- Play direct HTTP(S) and HLS streams with fullscreen, seeking, volume, English audio by default when available, and adjustable text subtitles. On a TV, playback starts fullscreen. Press a remote key to bring up the controls.
- On Android, open **Aspect ratio** in the playback controls to choose Fit, Zoom, Stretch, 16:9, or 4:3. On TV, each video starts in Fit, and you can switch modes for that video. Android phones and tablets remember your choice.
- On Android, select **External player** from a title or during playback to open the stream in an installed app such as VLC. The external app manages playback and its own progress. Use Lantern’s built-in player for streams that need custom request headers.
- Open **Library** for your on-device Watchlist, Continue Watching, and Playback History. Completed movies and episodes get a green check. No Trakt account is required.

Torrents, Usenet, Stremio account sync, and built-in debrid account management are outside the scope of Lantern. Add-on requests use HTTPS or local loopback, and playback supports Referer, Origin, and User-Agent hints on HTTPS streams.

## Set up an add-on

1. Open **Add-ons** in Lantern.
2. For a debrid-backed add-on, configure the provider on the add-on's own setup page.
3. Paste the resulting Stremio install link or manifest URL and select **Install**.
4. Open a title from the catalog and choose **Watch** or **Sources**.

Configured links and settings backups can contain credentials. Keep them private and use example URLs when reporting issues.

## Build on Windows x64

Use Node.js 24.22.2 or a compatible version, Corepack, and the 64-bit compiler supplied by Windows .NET Framework 4.x. Run these commands in PowerShell from the repository root.

```powershell
npm ci
Push-Location webapp
corepack npm ci
Pop-Location
.\scripts\Get-Mpv.ps1
npm run build
npm start
```

Run `npm run package:windows` to build an unsigned Windows setup executable in `release/`. The mpv bootstrap checks the downloaded archive against a pinned SHA-256. If that archive has rotated out of mpv's release, obtain a trusted Windows x64 build and place `mpv.exe` and its license in `vendor/mpv/`. [mpv Windows builds](https://mpv.io/installation/#windows)

Run `npm test` for the desktop tests and `npm run test:renderer` for the renderer tests. The end-to-end test uses FFmpeg to generate its own media and opens an isolated Windows profile.

```powershell
.\scripts\Test-Smoke.ps1 -FfmpegPath 'C:\path\to\ffmpeg.exe'
```

## Build the macOS preview

Use an Apple Silicon Mac with Xcode Command Line Tools, Node.js 24 with N-API headers, npm, and Homebrew. Install the local mpv development library with `brew install mpv`. Set up the renderer dependencies as you would for Windows.

```sh
npm ci
(cd webapp && npm ci)
npm run build:macos
npm start
```

Install FFmpeg if you want to run the local playback smoke test. It uses an isolated profile and generated media.

```sh
LANTERN_TEST_PROFILE="$(mktemp -d)" npm start -- --smoke-test
```

Run `npm run package:macos` to create an Apple Silicon disk image and ZIP. The package’s macOS requirement follows the newest minimum version among the bundled libraries. Set `LANTERN_MAC_SIGN_IDENTITY` to select an installed Apple signing identity. Public notarization uses a Developer ID Application identity and electron-builder’s Apple notarization credentials. This preview has no in-app updater.

## Build the Android APK

Start from the `android-v0.6.0-preview.8` tag. In a Git checkout, run the following commands. You can also extract **Source code (zip)** from the Android preview release and open PowerShell in the extracted folder. [Android preview source](https://github.com/shawnd1007/Lantern/tree/android-v0.6.0-preview.8)

```powershell
git fetch origin tag android-v0.6.0-preview.8
git switch --detach android-v0.6.0-preview.8
```

Use JDK 17 or later, Node.js, and Corepack. Install Android SDK Platform 35 and Build Tools 35.0.0 and set `ANDROID_HOME` to the SDK directory. Run these commands in PowerShell from the repository root.

```powershell
Push-Location webapp
corepack npm ci
Pop-Location
Push-Location android
.\gradlew.bat :app:assembleRelease :app:lintRelease
Pop-Location
```

The unsigned APK is `android/app/build/outputs/apk/release/app-release-unsigned.apk`. Sign it with Android SDK `apksigner` and use the same signing key for future updates. To build an APK with the default debug signature for development, run `:app:assembleDebug`.

## Windows updates

The installed Windows app checks this repository's stable GitHub Releases. To publish a Windows version, attach the setup executable, its matching blockmap, and the generated `latest.yml` to the release. Publish those files together so the in-app updater can resolve the installer and use differential downloads when available.

## Upstream and license

Lantern is an independent GPL-3.0 fork of the VortX web client. Its starting point is VortX commit `47a1914`. The Windows shell uses Electron, and a small Win32 host embeds mpv under the app's playback controls. Thanks to the VortX contributors for the interface, add-on client, and ranking logic. [VortX project](https://github.com/VortXTV/VortX) · [Pinned upstream source](https://github.com/VortXTV/VortX/tree/47a19146ace1e821231d577d7b7e95af6e1f1921) · [VortX website](https://vortx.tv/)

See the [GPL-3.0 license](LICENSE), [third-party notices](THIRD-PARTY-NOTICES.md), and [VortX trademark policy](TRADEMARK.md) for attribution and distribution terms.
