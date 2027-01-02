# Install and set up Lantern

## Windows

Run the Windows x64 setup executable from the [downloads table](../README.md#downloads). The installer is unsigned. If Lantern is already installed, choose **Settings → Updates → Check for updates**. In-app updates keep your add-ons, settings, and library.

Press **Ctrl+F** to search. On a series page, select **Play** or **Resume** to start the indicated episode, or open an episode to choose a source. If sources are still loading, click **Watch** once. **Episodes** returns to your row.

During playback, press **N** for the next episode or **F** for fullscreen. Open **Options** to change audio, picture fit, or subtitles. Use **Settings → Audio & Subtitles** to save a language and choose **Forced only**, **Always**, or **Off** for future videos. By default, Lantern looks for English translations of foreign dialogue.

For external SRT and WebVTT subtitles, open **Options** to check timing. **Matching dialogue…** means Lantern is measuring the audio on your PC. Allow about a minute of clear dialogue for the first match. **Auto synced** means Lantern has found a match and will keep checking as the video plays.

Use **−** or **+** to move subtitles earlier or later by 0.25 seconds. Shift-click for five seconds. A manual change pauses automatic adjustments for that track. Select **Auto sync** to resume them.

## macOS

Build Lantern on an Apple Silicon Mac using the [macOS build guide](building.md#macos-on-apple-silicon). Press **Command-F** to jump to Search. Public installer signing and notarization are pending.

## Android phone and tablet

Download the [signed phone and tablet APK](https://github.com/shawnd1007/Lantern/releases/download/android-v0.6.11/Lantern-Player-0.6.11-android.apk), open it from Downloads, and allow the installation when Android prompts you. Install the update over your existing Lantern app to keep your add-ons, settings, and library.

## Android TV and NVIDIA Shield

Sideload the signed APK from the [downloads table](../README.md#downloads). On the remote, use the D-pad to browse, **Select** to open a title or the search keyboard, and **Back** to return to the previous control. **Genres → Jump to genre** moves directly to a genre row.

## Amazon Fire TV

On a compatible Android-based Fire TV, open Downloader and enter [**1999708**](https://aftv.news/1999708) or paste the [permanent APK address](https://github.com/shawnd1007/Lantern/releases/download/android-stable/Lantern-Player.apk). Choose **Go**, open the download and install over your existing copy. This address stays the same across stable Android releases. [Amazon Fire TV device list](https://developer.amazon.com/docs/fire-tv/identify-amazon-fire-tv-devices.html)

To install through ADB, connect to the device and run the following command from the folder containing the APK. [Amazon’s ADB guide](https://developer.amazon.com/docs/fire-tv/installing-and-running-your-app.html)

```sh
adb install -r Lantern-Player.apk
```

On TVs, video starts fullscreen in **Fit**. Press a remote key to show playback controls. Android also offers aspect ratio controls and an external player option. Lantern’s built-in player supports streams that need custom request headers.

## First launch

Choose **Set up later** to browse public Cinemeta and Streaming Services catalogs. Import an existing Lantern backup from **Settings → Backup & Restore**.

### Quick Setup on Windows, Android and Fire TV

Choose **Real-Debrid** or **TorBox**. For TorBox, copy your key from [TorBox settings](https://torbox.app/settings), review the named services and choose **Connect & configure**. Each profile has one managed debrid connection. On Android, select **Usenet** to add Newshosting and DrunkenSlug separately. The built-in player supports direct media and some uncompressed archives. Selecting a Usenet release can consume an indexer grab.

### Real-Debrid Quick Setup on Android and Fire TV

1. Open **Add-ons → Quick Setup** or use the welcome screen on a fresh install.
2. Sign in to your premium Real-Debrid account and copy your [personal API key](https://real-debrid.com/apitoken). On TV, open the page on your phone, select the API key field on the TV and enter the key with the Fire TV or Google TV app keyboard.
3. Review the permission to send your key to Real-Debrid, Torrentio and ElfHosted AIOStreams. If you agree, check the box and choose **Connect & configure**.
4. Choose **Open Lantern** when at least one provider connects. If either provider is unavailable, you can retry later with the same key.

Lantern stores the configuration encrypted on this device for the current profile. Repeat setup on each device. Use only sources you have permission to access.

### Manual add-ons

Choose **Advanced setup** on Android or **Add-ons → Guided setup** where available. You can also paste a manifest URL directly in **Add-ons**.

1. Configure a catalog add-on, copy its install link, and paste it into Lantern. The guided setup links to AIOMetadata. [AIOMetadata](https://aiometadata.elfhosted.com/configure)
2. Configure a playback add-on and copy its Stremio **Manifest URL** to Lantern. If a provider requires a key, enter it on the add-on’s configuration page. The guided setup links to AIOStreams. [AIOStreams](https://aiostreams.elfhosted.com/stremio/configure)
3. Open a title and select **Watch** to try compatible sources. Select **Sources** to choose one yourself.

Personalized install links and settings backups can contain credentials. Use redacted examples when reporting issues.

Lantern plays direct HTTP(S) and HLS sources supplied by compatible add-ons. Regional streaming-service listings help you browse titles. Playback depends on the sources you connect.
