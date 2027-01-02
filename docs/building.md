# Build Lantern Player

| Platform | Development source | Published source |
| --- | --- | --- |
| Windows x64 | [Default branch](https://github.com/shawnd1007/Lantern/tree/main) | [Windows 2.0.0](https://github.com/shawnd1007/Lantern/tree/v2.0.0) |
| macOS on Apple Silicon | [Default branch](https://github.com/shawnd1007/Lantern/tree/main) | [Source used for the tested Mac package](https://github.com/shawnd1007/Lantern/tree/0abbb0b21b4b0b9e775f33491e3d045a2d2dcaa0) |
| Android phone and tablet | [Android branch](https://github.com/shawnd1007/Lantern/tree/android-public) | [Android 2.0.0](https://github.com/shawnd1007/Lantern/tree/android-v2.0.0) |
| Android TV and Fire TV | [Android branch](https://github.com/shawnd1007/Lantern/tree/android-public) | [Android 2.0.0](https://github.com/shawnd1007/Lantern/tree/android-v2.0.0) |

For Apple TV and iPhone, follow the [tvOS build guide](../tvos/Lantern2/README.md#build-on-a-mac) or the [iOS build guide](../Mobile/README.md#build-and-install-directly).

For the desktop and Android builds, use Node.js 24 with npm and run the commands from the root of the platform checkout. The shared renderer pins its own npm version.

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

The [phone and tablet APK](https://github.com/shawnd1007/Lantern/releases/download/android-v2.0.0/Lantern-Player-2.0.0-android.apk) also runs on Android TV and Fire TV. For a shared release, publish the verified signed APK to its versioned release and to the [permanent Android download](https://github.com/shawnd1007/Lantern/releases/download/android-stable/Lantern-Player.apk) using the [Android release procedure](https://github.com/shawnd1007/Lantern/blob/android-public/docs/android-releases.md).
