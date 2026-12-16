# Lantern renderer on Android

Lantern packages this TypeScript and Vite renderer into Android WebView. The native shell uses Media3 for playback. The shared renderer provides the catalog, search, title, and library views. A native bridge connects playback and remote navigation.

Use the [Android build guide](https://github.com/shawnd1007/Lantern/blob/main/docs/building.md#android-android-tv-and-fire-tv) to build the APK and test changes to the bridge. See the [desktop renderer guide](https://github.com/shawnd1007/Lantern/blob/main/webapp/README.md) for front-end development.

The renderer derives from the [VortX web client](https://github.com/VortXTV/VortX/tree/47a19146ace1e821231d577d7b7e95af6e1f1921/webapp). See the [license](../LICENSE) and [third-party notices](../THIRD-PARTY-NOTICES.md).

## TV navigation checks

From the repository root, build with `node scripts/build-renderer.cjs --mode android`. Run `node scripts/tv-tabs-smoke.cjs 960` to exercise all eight tabs, both catalog entry points and the Library grid with a simulated remote. The argument sets the viewport width in CSS pixels at 16∶9. The test uses an isolated Chrome profile and sample catalogs. Set `CHROME_PATH` if Chrome is installed outside the standard Windows location.

Run `node scripts/tv-episode-smoke.cjs 960` to check episode focus and playback. Add `--early` to press Watch while sources are loading. Run `node scripts/tv-subtitle-smoke.cjs 960` to check the language picker, saved subtitle settings, the OpenSubtitles default and the native play request.

## Shared renderer checks

The renderer test suite also checks the upstream Cloudflare Pages configuration. The Android build packages its files locally and has no deployment step. For the upstream Pages project, the root is `webapp`, the build command is `corepack install && corepack npm ci && corepack npm run build`, and the output directory is `dist`. The `SKIP_DEPENDENCY_INSTALL=1` variable is a Pages build-system setting. `wrangler.toml` cannot configure those Git-connected build settings.
