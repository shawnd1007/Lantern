# Lantern 2.0 for iPhone

[Lantern](../README.md) · [Apple TV](../tvos/Lantern2) · [Screenshots](../docs/screenshots)

Open **Browse** to pick a genre or streaming service. To show only your favorites, tap **Streaming Services → Choose my services**, make your selections and tap **Done**, then **My Services**.

## Watch and pick up where you left off

- **Library → Continue Watching** uses the same progress as Home. Tap a card to resume or open details according to your preference. Touch and hold for more actions. For Next Up, the timestamp refers to your last viewing.
- **Saved** remembers your sort order by profile. Sorting a connected server shelf changes the preview. The server still controls the order of the full paginated catalog.
- Automatic playback ranks eligible sources, skips known unavailable links and tries alternatives if playback fails to start. Automatic selection limits Usenet requests to two release downloads per queue. Choose manually to try a specific source.
- For **Live TV**, open **Browse → Live TV** and enter your authorized HTTPS M3U playlist. Add an XMLTV guide if the playlist has none. You can filter by group, search by channel or current program, and switch channels during playback. With English sports broadcasts enabled, **Live Now · Next 24 Hours** appears when matching events are available.

## Connect providers

Open **Browse → Add-ons → Quick Setup** for Real-Debrid, Usenet or both. For custom servers or Newznab indexers, select **Usenet servers and indexers**, test each connection, then save. The iPhone uses TLS for news servers. Managed login details, indexer keys and saved playlist URLs stay in the local Keychain for each profile. See the setup screen for which services receive your key.

The source build contains no family lineup, accounts or subscriptions. Use only services and content you have permission to access. The iPhone app has its own storage. Installing it does not import data from Emberdeck, older Lantern builds or Apple TV.

## Build and install directly

Use a Mac with Xcode, the iOS SDK, JDK 17 and an iPhone simulator. Lantern targets iOS 17 or newer. Clone the whole repository so Xcode can follow the relative links to the shared Apple code. Run these commands from the repository root.

```sh
export JAVA_HOME="$(/usr/libexec/java_home -v 17)"
export NUVIO_IOS_DISTRIBUTION=full
./scripts/prepare-ios.sh
xcodebuild -project Mobile/iosApp/iosApp.xcodeproj -scheme iosApp \
  -configuration Debug -destination 'generic/platform=iOS Simulator' build
```

The preparation script downloads NuvioEngine 0.1.6 and checks its SHA-256 digest. Xcode and the Gradle wrapper fetch the remaining dependencies. Allow several minutes for the first Kotlin/Native build.

For a physical iPhone, open **Mobile/iosApp/iosApp.xcodeproj**. Choose your development team under **Signing & Capabilities** for both **iosApp** and **DownloadsWidgetExtension**. Use your own unique bundle ID for the app and the same ID ending in `.DownloadsWidgetExtension` for the widget. Select a paired iPhone with Developer Mode enabled, choose the **iosApp** scheme and run. Development builds need signing again when their profile expires. This iOS version is for direct installation and has no TestFlight release.

## Source and licenses

Lantern iOS builds on [Emberdeck Mobile at 16bb977](https://github.com/shawnd1007/Emberdeck/tree/16bb977da8ef76a789c8c9db9a9655c1bbdf4384/Mobile) and [NuvioMobile](https://github.com/NuvioMedia/NuvioMobile/tree/3cfc311b494f25213f5b95a3afdfa619b83ceb50). The Gradle project includes upstream multiplatform modules. Lantern’s Android release remains separate. The iPhone uses MPVKit, native touch navigation and the shared Lantern catalogs, setup and guide parsers. The Siri Remote and Top Shelf extension are specific to Apple TV.

[Mobile license](LICENSE) · [MPVKit](https://github.com/NuvioMedia/MPVKit/tree/da4b7da256a5d67dee74f576762ceb9067fc7a71) · [NuvioEngine notices](../nuvio-engine/platform/apple/nuvio-engine-apple-0.1.6/THIRD_PARTY_NOTICES.md) · [Lantern license](../LICENSE)
