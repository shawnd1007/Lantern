# Third-party notices

Lantern Player derives its interface and client code from VortX, licensed under GPL-3.0, at commit 47a19146ace1e821231d577d7b7e95af6e1f1921. The source below identifies the upstream project's components. Lantern's desktop build uses Electron and the Windows mpv runtime.

- [VortX source at the pinned revision](https://github.com/VortXTV/VortX/tree/47a19146ace1e821231d577d7b7e95af6e1f1921)
- [Electron source and license](https://github.com/electron/electron/tree/v45.5.0)
- [mpv source at the packaged runtime revision](https://github.com/mpv-player/mpv/tree/33b4c0511)
- [mpv Windows build pipeline for the pinned runtime](https://github.com/mpv-player/mpv/actions/runs/46143193469)

## macOS preview

Lantern’s Mac playback bridge uses libmpv from the installed Homebrew mpv formula. The generated app includes `macos/runtime-sources.json`, which identifies the bundled runtime files and their Homebrew formula versions. See the [mpv license](https://github.com/mpv-player/mpv/blob/master/Copyright), the [Homebrew mpv recipe](https://formulae.brew.sh/formula/mpv), and Lantern’s [runtime build script](scripts/build-mac-player.cjs).

## Lantern 2.0 for Apple TV · build 47

The tvOS app includes [AetherEngine 8.0.0](https://github.com/superuser404notfound/AetherEngine/releases/tag/8.0.0) with local changes. See the [engine license](tvos/Lantern2/Vendor/AetherEngine/LICENSE), [integration notes](tvos/Lantern2/Vendor/README.md) and [package revisions](tvos/Lantern2/tvosApp/.package.resolved). Its playback dependencies include [FFmpegBuild-SPM 4.5.0](https://github.com/superuser404notfound/FFmpegBuild-SPM/tree/4.5.0), LibDovi 2.4.0 and LibTrueHD 3.3.0.

## Upstream VortX notices

VortX builds on the components below. Each is owned by its respective authors and used under its own license. VortX claims no ownership of any of them.

- **stremio-core** (Stremio, MIT). The Rust engine the Apple TV app runs on, compiled into the app. https://github.com/Stremio/stremio-core
- **stremio-web** (Stremio, open-source, see its repository for the license). The web interface the iPhone and iPad app hosts. https://github.com/Stremio/stremio-web
- **server.js**, Stremio's streaming server (Stremio, proprietary). Stremio distributes it for free inside their own apps. It is bundled in the released IPAs unmodified, VortX claims no rights to it, and replacing it with an open-source streaming server is on the roadmap. https://www.stremio.com/
- **MPVKit / mpv / libplacebo / FFmpeg**. The MPVKit-GPL build is used, under the GPL, which is why this project is GPL-3.0. VortX no longer consumes MPVKit's published binaries: it builds them from pinned upstream sources so Dolby Vision Profile 7 enhancement-layer playback works, which needs mpv and libplacebo commits that are not yet in any release. The exact pins (mpv `8c67647b5005`, libplacebo `4c426e4668`, FFmpeg `6e85193417` on `release/9.0`), the build changes, and the script that reproduces the whole thing are in `scripts/build-mpvkit-dvfel.sh` and `scripts/mpvkit-dvfel.patch`. mpv is GPL-2.0-or-later (built with `-Dgpl=true`), libplacebo is LGPL-2.1-or-later, FFmpeg is GPL-2.0-or-later as configured here. https://github.com/mpvkit/MPVKit, https://github.com/mpv-player/mpv, https://code.videolan.org/videolan/libplacebo
- **AetherEngine** (Vincent Herbst, LGPL-3.0 with an App Store / DRM exception). The optional AetherEngine player on Apple TV (tvOS 18), iPhone and iPad (iOS 18) and Mac (macOS 15), offered for testing under Settings > Playback > Player engine. It is pinned to 7.53.0 and linked only into its own framework (VortXAetherKit), apart from the libmpv player. Its dependencies ship with it: **FFmpegBuild** (dynamic `AetherLib*` frameworks: FFmpeg under LGPL-2.1-or-later, configured without GPL parts; libzvbi under LGPL-2.0-or-later with its `ure.c` under MIT; dav1d under BSD-2-Clause; zimg under WTFPL; the license texts are in that repository's `LICENSES` folder), **LibDovi** (MIT), and **SMBClient** (Kishikawa Katsumi, MIT). https://github.com/superuser404notfound/AetherEngine, https://github.com/superuser404notfound/FFmpegBuild, https://github.com/superuser404notfound/LibDovi, https://github.com/kishikawakatsumi/SMBClient
- **nodejs-mobile** (MIT, plus the Node.js license). The embedded runtime that hosts the streaming server. https://github.com/nodejs-mobile/nodejs-mobile
- **Coil** (Apache-2.0). Image loading for the Android app's poster/backdrop art (`io.coil-kt.coil3`). https://github.com/coil-kt/coil
- **Lora** (SIL Open Font License 1.1). The bundled serif typeface for the Android app's hero/screen-title
  type and wordmark (`android/app/src/main/res/font/`), standing in for the Apple apps' New York/Iowan Old
  Style serif — the closest OFL match available for bundling. https://fonts.google.com/specimen/Lora,
  full license text: https://openfontlicense.org/
- **libmpv-android** (Jarne Demeulemeester, MIT). The Android libmpv JNI glue (`android/mpv-seam/`)
  is forked from this project at tag v1.0.0 and patched to carry `mpv_event_end_file` reason/error
  to Kotlin (audit W1-B); the fork's provenance and exact deltas are documented in
  `android/mpv-seam/README.md`, and its MIT license text ships as `android/mpv-seam/LICENSE`. The
  heavy mpv/ffmpeg binaries the glue drives still come from the `dev.jdtech.mpv:libmpv` artifact
  built from that same project's buildscripts (GPL, full flavor only). The vendored
  `android/mpv-seam/src/main/cpp/include/mpv/*.h` client-API headers come from mpv v0.41.0 (ISC).
  https://github.com/jarnedemeulemeester/libmpv-android

If you are a rights holder and want something changed or removed, open an issue and it will be handled promptly.
