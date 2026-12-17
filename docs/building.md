# Build Lantern Player

| Platform | Development source | Published source |
| --- | --- | --- |
| Windows x64 | [Default branch](https://github.com/shawnd1007/Lantern/tree/main) | [Windows 0.6.7](https://github.com/shawnd1007/Lantern/tree/v0.6.7) |
| macOS on Apple Silicon | [Default branch](https://github.com/shawnd1007/Lantern/tree/main) | [Source used for the tested Mac package](https://github.com/shawnd1007/Lantern/tree/0abbb0b21b4b0b9e775f33491e3d045a2d2dcaa0) |
| Android phone and tablet | [Android branch](https://github.com/shawnd1007/Lantern/tree/android-public) | [Android 0.6.10](https://github.com/shawnd1007/Lantern/tree/android-v0.6.10) |
| Android TV and Fire TV | [Android branch](https://github.com/shawnd1007/Lantern/tree/android-public) | [Android 0.6.9](https://github.com/shawnd1007/Lantern/tree/android-v0.6.9) |

Use Node.js 24 with npm and run the commands from the root of the platform checkout. The shared renderer pins its own npm version.

## Windows x64

Install the 64-bit compiler supplied by Windows .NET Framework 4.x. In PowerShell, run:

```powershell
npm ci
npx --yes npm@12.2.0 --prefix webapp ci
.\scripts\Get-Mpv.ps1
npm run build
npm start
```

Run `npm run package:windows` to create the setup executable in `release/`. The mpv bootstrap verifies the pinned archive. The [Windows release workflow](../.github/workflows/windows-release.yml) documents the verified fallback when the upstream archive rotates.

Run `npm test` and `npm run test:renderer` for desktop and renderer checks. The local smoke test needs FFmpeg:

```powershell
.\scripts\Test-Smoke.ps1 -FfmpegPath 'C:\path\to\ffmpeg.exe'
```

Publish the setup executable, its matching blockmap, and `latest.yml` together. Keep the Windows release as GitHub’s **Latest** because the Windows updater reads that release.

## macOS on Apple Silicon

Install Xcode Command Line Tools, Homebrew, and a Node.js distribution with N-API headers. The macOS target embeds libmpv.

```sh
brew install mpv
npm ci
npx --yes npm@12.2.0 --prefix webapp ci
npm run build:macos
npm start
```

Run `npm run package:macos` to build an Apple Silicon disk image and ZIP. The system requirement follows the bundled libraries. The tested package requires macOS 27.2 or later. Use `LANTERN_MAC_SIGN_IDENTITY` to select an installed signing identity. Public distribution uses a Developer ID Application certificate and Apple notarization. [Apple’s notarization guide](https://developer.apple.com/documentation/security/notarizing-macos-software-before-distribution)

Install FFmpeg to run the playback smoke test with generated media and a disposable profile.

```sh
LANTERN_TEST_PROFILE="$(mktemp -d)" npm start -- --smoke-test
```

## Android, Android TV, and Fire TV

Switch to the Android source branch before building. Install JDK 17, Android SDK Platform 35, and Build Tools 35.0.0. Set `ANDROID_HOME` to the SDK path.

```sh
git fetch origin android-public
git switch --detach FETCH_HEAD
npx --yes npm@12.2.0 --prefix webapp ci
cd android
./gradlew :app:assembleRelease :app:lintRelease
```

On Windows, use `.\gradlew.bat` instead of `./gradlew`. The output is `android/app/build/outputs/apk/release/app-release-unsigned.apk`. Sign it with Android SDK `apksigner` using the existing production key for APKs that update public installations. Use `:app:assembleDebug` for local debugging.

The [phone and tablet APK](https://github.com/shawnd1007/Lantern/releases/download/android-v0.6.10/Lantern-Player-0.6.10-android.apk) is version 0.6.10. Android TV and Fire TV remain on version 0.6.9. For a shared release, publish the verified signed APK to its versioned release and to the [permanent Android download](https://github.com/shawnd1007/Lantern/releases/download/android-stable/Lantern-Player.apk) using the [Android release procedure](https://github.com/shawnd1007/Lantern/blob/android-public/docs/android-releases.md).


### macOS Quick Setup preview (clean profile)

Use the Quick Setup preview branch and run the commands above. Launch the
built app with a completely empty, isolated Chromium profile. This creates
a new profile each time; it does not migrate any add-ons, history or keys
from an existing installation.

```sh
npm run build:macos
npm start -- --user-data-dir="$(mktemp -d)"
```

For an installed preview app, quit all running copies first, then:

```sh
open -na "/Applications/Lantern Player.app" --args --user-data-dir="$(mktemp -d)"
```

Enter your own premium Real-Debrid API key in Quick Setup and confirm the
provider disclosure. Lantern validates the account, configures Torrentio
and creates an AIOStreams configuration for the account's debrid library
on the public ElfHosted instance. Cinemeta and OpenSubtitles are built-in.
Each playback provider is verified independently; a public instance can
reject automatic configuration or disable its library preset. If only one
connects, you can open Lantern and retry the other later. Advanced setup
remains accessible without requiring any custom links for Quick Setup.

Keys and configured provider URLs are handled by the macOS main process;
the encrypted local file uses Electron safeStorage and the renderer saves
only reserved, credential-free aliases. The third-party services receive
the key when you consent. Never share your key or generated install links.
Use playback sources you are authorized to access. The preview is not a
public release or a notarized distribution.

The first-run and playback smoke test uses a disposable profile and
generated local media; it does not need or send a real Debrid API key.
