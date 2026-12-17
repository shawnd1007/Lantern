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

Download the [signed phone and tablet APK](https://github.com/shawnd1007/Lantern/releases/download/android-v0.6.10/Lantern-Player-0.6.10-android.apk), open it from Downloads, and allow the installation when Android prompts you. Install the update over your existing Lantern app to keep your add-ons, settings, and library.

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

Choose **Set up later** to browse public Cinemeta and Streaming Services catalogs. Return to guided setup from **Add-ons → Guided setup**, or import an existing Lantern backup from **Settings → Backup & Restore**.

1. Configure a catalog add-on, copy its install link, and paste it into Lantern. The guided setup links to AIOMetadata. [AIOMetadata](https://aiometadata.elfhosted.com/configure)
2. Configure a playback add-on and copy its Stremio **Manifest URL** to Lantern. If a provider requires a key, enter it on the add-on’s configuration page. The guided setup links to AIOStreams. [AIOStreams](https://aiostreams.elfhosted.com/stremio/configure)
3. Open a title and select **Watch** to try compatible sources. Select **Sources** to choose one yourself.

Personalized install links and settings backups can contain credentials. Use redacted examples when reporting issues.

Lantern plays direct HTTP(S) and HLS sources supplied by compatible add-ons. Regional streaming-service listings help you browse titles. Playback depends on the sources you connect.
