# Lantern for Apple TV

For the current native app, open the [0.6.9 build 23 project](Native/README.md). It includes the streaming service directory, episode browser and optional Real-Debrid Quick Setup.

## Legacy build 20

Lantern 0.6.4 build 20 brings the [Android TV browsing interface](https://github.com/shawnd1007/Lantern/tree/ae4d5a03bbbee0ddd5bf1229efbb1b3754e015e8) to Apple TV. The tvOS host provides Siri Remote input, the system text editor, add-on networking and full-screen libmpv playback. This build uses the tvOS WebKit runtime for personal sideloading. Apple does not publish a [tvOS web view API](https://developer.apple.com/design/human-interface-guidelines/web-views).

## Add-ons

Fresh tvOS installs start with **no add-ons**, including public catalogs. You can skip guided setup and connect a catalog later in **Add-ons**. Search, genres, related titles and service rows depend on the catalogs you connect. Playback requires a compatible source.

An in-place update keeps saved links, including any public catalogs already saved. Catalogs supplied only by an older build disappear until you add them. Removing the last add-on leaves the list empty.

## Build and install

1. Install Xcode with the tvOS SDK. The project targets tvOS 17 or later. Testing used Xcode 27.2 and the Apple TV 4K simulator on tvOS 27.2.
2. From the repository root, run `python3 tvos/prepare.py --archive /path/to/Lantern-0.6.4-Apple-source.zip` with the [original Apple 0.6.4 source archive](https://github.com/shawnd1007/Lantern/releases/download/apple-preview-v0.6.4/Lantern-0.6.4-Apple-source.zip). Omitting `--archive` downloads that archive. Preparation verifies the SHA-256 checksum, removes the renderer’s built-in add-ons and writes the interface, trust roots, notices, app artwork and test fixtures under `tvos/Prepared`. Repeat this step even if you prepared build 19. Xcode ignores the old `tvos/Fire` directory.
3. Open `tvos/LanternTV.xcodeproj`. Select the **LanternTV** scheme and your Apple TV or a simulator. Xcode resolves MPVKit 1.0.0 using the checked-in package lock.
4. For hardware, choose a development team and provisioning profile covering the device and bundle identifier `org.lanternplayer.tvos` under **Signing & Capabilities**. Run the scheme to install. An already signed IPA can also be installed using **Window → Devices and Simulators → Installed Apps → +** in Xcode.

## Use the Siri Remote

- The white outline follows the remote. The orange tab marks the open page. Move left or right to choose another tab, then press Select to open it.
- In Streaming Services, press Down to reach Movies or TV Shows, then Down again to browse the service tiles. Up from the first row returns to the switch. Press Up again to return to the header.
- Use the directional ring or swipe to move focus. Press the center to open a title or control. Hold the center on a poster to open its menu.
- Select an install-link field to open the system editor. An iPhone Remote keyboard can paste the configured manifest URL. **Done** returns to the form. Choose **Connect** to validate and install the add-on.
- **Play/Pause** controls the video. Up reveals the player controls. Use the timeline, Audio, Subtitles, and Aspect ratio as on Fire TV. **Back** closes the current menu, player, or title. Available VLC and Infuse installations can receive compatible external-player links.
- The video uses the full TV screen from startup. Opening the controls temporarily covers part of the picture. **Fit** preserves the original frame and may leave bars on differently shaped video. **Zoom** fills the screen by cropping the edges. **Stretch** fills it by changing the proportions.
- Under **Settings → Backup**, save on the TV or supply a private HTTPS upload URL that accepts a JSON PUT. Import from a local copy, a private HTTPS download link, or pasted backup JSON. tvOS can reclaim its local cache. Use an off-device destination for a durable backup.
- Lantern saves configured add-ons and other bounded viewer preferences in the tvOS app's preferences. Install updates over the existing app with the same bundle identifier and signing team. Before updating a version that predates this change, export a backup while the old version is still open so its current add-ons can be restored if WebKit storage is cleared during the update.

## Default player

In **Settings → Playback → Default player**, choose **Built-in**, **Infuse** or **VLC**. Built-in is the initial choice. The setting stays on this TV. **External player** still opens the one-time chooser.

Play and individual source selections send the stream URL, which may include temporary access information, to the selected app. Choose only an app you trust. Lantern uses its built-in player if the app is unavailable, opening fails or the stream requires custom request headers. A successful handoff means tvOS opened the app. Lantern cannot detect later playback errors, try another source or track progress in that app. Trailers stay in Lantern.

## Verification

Use a dedicated simulator. Xcode’s **Product → Test** runs the remote and playback tests. The hosted tests use an ephemeral WebKit store and a loopback server. Preparation takes the three media fixtures from `tvos/Tests/Media` in the checksum-pinned source archive. They contain a still frame and a test tone in MKV and HLS formats. Only the test target bundles these files. They cover an empty first launch, adding and removing a catalog, restoring saved links, video sizing across aspect ratios, a failed first source, MKV and HLS playback, subtitle selection, seeking, episode resume, and the saved Library.

The optional network checks use Apple's HLS sample and public catalogs. For the catalog check, set `PUBLIC_TEST_MANIFESTS` to comma-separated public HTTPS manifest URLs supporting title search and Netflix service rows. Leave it empty to skip that check. Use only public test links because test logs may include them.

```sh
TEST_RUNNER_LANTERN_TEST_MANIFESTS="$PUBLIC_TEST_MANIFESTS" TEST_RUNNER_LANTERN_LIVE_CATALOGS=1 xcodebuild \
  -project tvos/LanternTV.xcodeproj -scheme LanternTV \
  -destination "id=$TV_SIMULATOR_ID" -parallel-testing-enabled NO test
```

The build carries the Fire license notices and the Apple TV media-library notices. [Apple TV notices](Notices/Apple-TV.md)
