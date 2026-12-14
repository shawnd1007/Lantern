# Lantern for Apple TV

Lantern 0.6.4 build 19 brings the [Android TV browsing interface](https://github.com/shawnd1007/Lantern/tree/ae4d5a03bbbee0ddd5bf1229efbb1b3754e015e8) to Apple TV. The tvOS host provides Siri Remote input, the system text editor, add-on networking and full-screen libmpv playback. This build uses the tvOS WebKit runtime for personal sideloading. Apple does not publish a [tvOS web view API](https://developer.apple.com/design/human-interface-guidelines/web-views).

## Build and install

The **prepared tvOS source ZIP** (`Lantern-0.6.4-19-tvOS-source.zip`) already includes `tvos/Fire`. Skip step 2 if you unpacked that ZIP. A Git checkout or a GitHub-generated source archive needs step 2.

1. Install Xcode with the tvOS SDK. The project targets tvOS 17 or later. Testing used Xcode 27.2 and the Apple TV 4K simulator on tvOS 27.2.
2. From the repository root, run `python3 tvos/prepare.py`. It downloads the [original Apple 0.6.4 source archive](https://github.com/shawnd1007/Lantern/releases/download/apple-preview-v0.6.4/Lantern-0.6.4-Apple-source.zip), verifies its SHA-256 checksum and replaces the generated `tvos/Fire` directory with the matching interface, catalog, trust roots and notices. To use a local copy, run `python3 tvos/prepare.py --archive /path/to/Lantern-0.6.4-Apple-source.zip`.
3. Open `tvos/LanternTV.xcodeproj`. Select the **LanternTV** scheme and your Apple TV or a simulator. Xcode resolves MPVKit 1.0.0 using the checked-in package lock.
4. For hardware, choose a development team and provisioning profile covering the device and bundle identifier `org.lanternplayer.tvos` under **Signing & Capabilities**. Run the scheme to install. An already signed IPA can also be installed using **Window → Devices and Simulators → Installed Apps → +** in Xcode.

## Use the Siri Remote

- The white outline follows the remote. The orange tab marks the open page. Move left or right to choose another tab, then press Select to open it.
- In Streaming Services, press Down to reach Movies or TV Shows, then Down again to browse the service tiles. Up from the first row returns to the switch. Press Up again to return to the header.
- Use the directional ring or swipe to move focus. Press the center to open a title or control. Hold the center on a poster to open its menu.
- Select an install-link field to open the system editor. An iPhone Remote keyboard can paste the configured manifest URL. **Done** returns to the form. Choose **Connect** to validate and install the add-on.
- **Play/Pause** controls the video. Up reveals the player controls. Use the timeline, Audio, Subtitles, and Aspect ratio as on Fire TV. **Back** closes the current menu, player, or title. Available VLC and Infuse installations can receive compatible external-player links.
- Under **Settings → Backup**, save on the TV or supply a private HTTPS upload URL that accepts a JSON PUT. Import from a local copy, a private HTTPS download link, or pasted backup JSON. tvOS can reclaim its local cache. Use an off-device destination for a durable backup.
- Lantern saves configured add-ons and other bounded viewer preferences in the tvOS app's preferences. Install updates over the existing app with the same bundle identifier and signing team. Before updating a version that predates this change, export a backup while the old version is still open so its current add-ons can be restored if WebKit storage is cleared during the update.

## Verification

Use a dedicated simulator. Xcode’s **Product → Test** runs the remote and playback tests. The hosted tests use an ephemeral WebKit store and a loopback add-on that serves generated media. They cover a failed first source, MKV and HLS playback, subtitle selection, seeking, episode resume, and the saved Library.

To include live public catalogs and the Apple HLS sample, run the following from the repository root with an installed Apple TV simulator’s identifier.

```sh
TEST_RUNNER_LANTERN_LIVE_CATALOGS=1 xcodebuild \
  -project tvos/LanternTV.xcodeproj -scheme LanternTV \
  -destination "id=$TV_SIMULATOR_ID" -parallel-testing-enabled NO test
```

The build carries the Fire license notices and the Apple TV media-library notices. [Apple TV notices](Notices/Apple-TV.md)
