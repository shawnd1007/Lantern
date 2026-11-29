# Lantern Player

Lantern Player is an open-source media player for Stremio add-ons. It brings VortX's catalog browsing and ranked Watch experience to Windows with mpv and Android with Media3.

## Install on Android phones and TVs

Lantern Player for Android requires Android 8.0 or later and an up-to-date Android WebView. Open the signed APK from Downloads and allow installation when Android prompts you. The same APK includes a remote-friendly layout for Android TV, including NVIDIA Shield TV and compatible Android-based Fire TV devices. The TV edition starts with version `0.5.0-android.3`.

The Android preview opens with guided setup for AIOMetadata and AIOStreams. You can connect your own add-ons or select **Set up later** to browse public Cinemeta and Streaming Services catalogs. Paste a Stremio manifest link under **Add-ons** or import a Lantern backup under **Settings → Backup & Restore** at any time.

On a TV, open **Lantern Player** from your apps after sideloading. Use the directional pad to browse and the center button to select. In guided setup, scan the QR codes with your phone to open the public configuration pages. Use the TV keyboard or a paired keyboard to enter the resulting manifest links.

For Fire TV, check the operating system and Android level for your exact model in [Amazon’s device list](https://developer.amazon.com/docs/fire-tv/identify-amazon-fire-tv-devices.html). Choose an Android-based Fire TV with Fire OS 7 or later. Vega OS devices use a separate app format.

To sideload with ADB, connect to the TV and run `adb install -r Lantern-Player-0.5.0-android.3.apk`. TV verification covers Android TV 9, 11, and 16 emulators. [Amazon’s ADB installation guide](https://developer.amazon.com/docs/fire-tv/installing-and-running-your-app.html)

### Build the Android APK

Use JDK 17 or later, Node.js and Corepack, and install Android SDK Platform 35 and Build Tools 35.0.0. Set `ANDROID_HOME` to the SDK directory. Run these commands from the repository root on Windows.

```powershell
Push-Location webapp
corepack npm ci
Pop-Location
Push-Location android
.\gradlew.bat :app:assembleRelease :app:lintRelease
Pop-Location
```

The unsigned APK is `android/app/build/outputs/apk/release/app-release-unsigned.apk`. Sign it with Android SDK `apksigner` and use the same signing key for future updates. To build an APK with the default debug signature for development, run `:app:assembleDebug`.

## Download for Windows

Open [the latest Lantern release](https://github.com/shawnd1007/Lantern/releases/latest) and download the Windows x64 `setup.exe` under **Assets**. This installer is unsigned.

If you already use Lantern Player, open **Settings → Updates → Check for updates**. Updates keep your add-ons, settings, Watchlist, and playback history and open Lantern normally.

## Screenshots

| Home | Discover |
| --- | --- |
| [![Lantern Home with a featured movie and streaming service catalogs](docs/screenshots/home.jpg)](docs/screenshots/home.jpg) | [![Discover with the Series filter selected and a grid of posters](docs/screenshots/discover.jpg)](docs/screenshots/discover.jpg) |
| **Series details** | **Guided setup** |
| [![Breaking Bad series details with playback and Watchlist controls](docs/screenshots/series-details.jpg)](docs/screenshots/series-details.jpg) | [![First-launch guide for connecting AIOMetadata and AIOStreams](docs/screenshots/guided-setup.png)](docs/screenshots/guided-setup.png) |

## First launch

New profiles open a guide for two add-ons. You can use **Set up later** and return from **Add-ons → Guided setup**.

1. **AIOMetadata** supplies catalogs, posters, and episode details. Open [AIOMetadata on ElfHosted](https://aiometadata.elfhosted.com/configure), choose your catalogs, save your configuration, and copy the install link. Paste it into Lantern and select **Connect**.
2. **AIOStreams** supplies playback sources. Open [AIOStreams on ElfHosted](https://aiostreams.elfhosted.com/stremio/configure), enter your own key under the supported service that issued it, and enable a source in **Add-ons**. Use **Save & Install** to copy the Stremio **Manifest URL**, then paste it into Lantern and select **Connect**.
3. Select **Open Lantern**, choose a title, and press **Watch**. Cinemeta remains available as a built-in catalog fallback. Keep your key and personalized install links private.

## What you can do

- Browse movies and series with the built-in Cinemeta catalogs. Install add-ons to bring in more feeds under Home, Discover, and Live.
- Browse Netflix, HBO Max, Disney+, Paramount+ / CBS, Peacock, Hulu, and more under **Streaming Services** on Home. **All services** lists 37 built-in services and provider feeds recognized from your installed add-ons. The [Streaming Catalogs add-on](https://github.com/rleroi/Stremio-Streaming-Catalogs-Addon) supplies the default listings. Playback uses the sources already installed in Lantern.
- Paste a Stremio install link or an HTTPS manifest URL. Add-ons configured with a debrid provider can supply direct playback links.
- Use **Watch** to try ranked sources in order. Lantern advances past unavailable sources and can switch manually with **Next source**.
- Set a sleep timer to close Lantern after a countdown or at the end of the current video.
- Play direct HTTP(S) and HLS streams with fullscreen, seeking, volume, English audio by default when available, and adjustable text subtitles. Fullscreen controls reappear when you move the mouse.
- Open **Library** for your on-device Watchlist, Continue Watching, and Playback History. Completed movies and episodes get a green check. No Trakt account is required.

Torrents, Usenet, Stremio account sync, and built-in debrid account management are outside the scope of Lantern. Add-on requests use HTTPS or local loopback, and playback supports Referer, Origin, and User-Agent hints on HTTPS streams.

## Set up an add-on

1. Open **Add-ons** in Lantern.
2. For a debrid-backed add-on, configure the provider on the add-on's own setup page.
3. Paste the resulting Stremio install link or manifest URL and select **Install**.
4. Open a title or channel from the catalog and choose **Watch** or **Sources**.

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

## Windows updates

The installed Windows app checks this repository's stable GitHub Releases. To publish a Windows version, attach the setup executable, its matching blockmap, and the generated `latest.yml` to the release. Publish those files together so the in-app updater can resolve the installer and use differential downloads when available.

## Upstream and license

Lantern is an independent GPL-3.0 fork of the VortX web client. Its starting point is VortX commit `47a1914`. The Windows shell uses Electron, and a small Win32 host embeds mpv under the app's playback controls. Thanks to the VortX contributors for the interface, add-on client, and ranking logic. [VortX project](https://github.com/VortXTV/VortX) · [Pinned upstream source](https://github.com/VortXTV/VortX/tree/47a19146ace1e821231d577d7b7e95af6e1f1921) · [VortX website](https://vortx.tv/)

See the [GPL-3.0 license](LICENSE), [third-party notices](THIRD-PARTY-NOTICES.md), and [VortX trademark policy](TRADEMARK.md) for attribution and distribution terms.
