# Lantern renderer on Android

Lantern packages this TypeScript and Vite renderer into Android WebView. The native shell uses Media3 for playback. The shared renderer provides the catalog, search, title, and library views. A native bridge connects playback and remote navigation.

Use the [Android build guide](https://github.com/shawnd1007/Lantern/blob/main/docs/building.md#android-android-tv-and-fire-tv) to build the APK and test changes to the bridge. See the [desktop renderer guide](https://github.com/shawnd1007/Lantern/blob/main/webapp/README.md) for front-end development.

The renderer derives from the [VortX web client](https://github.com/VortXTV/VortX/tree/47a19146ace1e821231d577d7b7e95af6e1f1921/webapp). See the [license](../LICENSE) and [third-party notices](../THIRD-PARTY-NOTICES.md).
