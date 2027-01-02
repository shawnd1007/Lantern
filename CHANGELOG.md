# Changelog

[Current downloads](README.md#downloads) · [All releases](https://github.com/shawnd1007/Lantern/releases)

## [Android and TV 2.0.0 · Build 51](https://github.com/shawnd1007/Lantern/releases/tag/android-v2.0.0)

- Home has a wide preview, new Live TV shortcut and episode labels where available. Live TV needs a compatible channel add-on.
- Choose Real-Debrid or TorBox for the current profile in Add-ons → Quick Setup. The active debrid setup is replaced when a new one connects. You can also add Newshosting and DrunkenSlug separately with the Usenet option.
- Episode matching can use the same release from a different add-on without replacing your series choice. A failed setup with no working results leaves the current registration in place.
- Usenet playback is experimental. Use the built-in player. A selected NZB may count against your quota. Direct media and supported uncompressed, unencrypted RAR volumes can play. Unsupported archives and missing articles may require another source. No accounts or channels are bundled.

Use only services and media you have permission to access. This Android build uses Media3 and does not include the Apple TV engine or private guide.

## [Windows 2.0.0](https://github.com/shawnd1007/Lantern/releases/tag/v2.0.0)

- Choose Real-Debrid or TorBox in Quick Setup, or use your own add-on links. One managed debrid connection per profile. No accounts or channels are bundled.
- Home shows a wide preview, shortcuts for movies, series, services and Live TV, and episode labels when available. Live TV requires a compatible channel add-on. Choose Home or Watchlist as the start page in Settings.
- Resume or play from the beginning. Episode matching can use another add-on for the same release without changing the series choice.
- Windows keeps compatible embedded captions, prioritizes matching external releases, and corrects timing across frame-rate changes. Automatic matching needs a stretch of clear dialogue. Manual timing remains available.

Install the unsigned x64 setup EXE or use Settings → Updates. The blockmap and latest.yml support automatic updates. This build uses mpv. It does not include the Apple TV engine, private lineup, sports schedule or native Usenet client.

## [Lantern 2.0 for Apple TV · Build 51](tvos/Lantern2)

- **Playback Info** fits the four cards to the screen. Press Down from Info and use Left and Right to reach Audio on narrower layouts.
- **Next episodes** retry the preferred source after a one-episode fallback. This applies to automatic playback and manual episode selection.
- **Quick Setup** opens a separate form for each provider combination. Back discards unfinished edits.
- Internal builds can prompt for a setup code when a profile first opens. The public project includes no household accounts, setup codes or private channels.

## Build 50

Playback now prioritizes active video reads and gives slow connections time to recover. Add-on order is saved per profile. Quick Setup checks discovery before switching an existing hosted connection.

## [Lantern 2.0 for Apple TV · Build 47](tvos/Lantern2)

- **Continue Watching** shows the series name, episode title and progress together on Home and in Library. A series has one card even when more than one service reports it.
- **Playback recovery** gives brief interruptions time to clear. If a stream stops, Lantern tries to resume and keeps your audio language when it can find a matching track.
- **Live TV** saves the included channel list and its private links in this Apple TV’s Keychain. Open build 47 on each TV before moving to a future build that omits the guide. A new TV still needs the lineup supplied once.
- **Live TV and movies** use AetherEngine 8.0.0. Open Playback Statistics from the player controls to check the active engine, source and buffer.
- **Settings → Integrations → Usenet → Enable Usenet** lets you pause Usenet for one profile without deleting providers or indexers. It starts on for existing profiles. Update in place to keep your saved settings. New installations need their own Usenet setup.

## [Lantern 2.0 for iPhone · Build 44](Mobile)

- Build and install directly from Xcode on iOS 17 or newer. This version starts from Emberdeck Mobile and uses the Lantern Apple TV catalogs and guide.
- Open Live TV, search your lineup and see live or upcoming sports. Connect your own playlist in Browse.
- Find Continue Watching and Next Up in Library. View recent activity and choose a sort order for each profile.
- Configure servers and indexers from Quick Setup, see provider errors in the source list and try another eligible source when startup fails.

## [Lantern 2.0 for Apple TV · Source preview](tvos/Lantern2)

- Open **Library → Continue Watching** for a grid ordered by your last viewing. Each show gets one card for the episode to resume or watch next. Home keeps its original row.
- See when you last watched a title, progress and remaining time where available. Select a card to use the same playback or details preference as Home.
- The 2.0 redesign includes a new Home screen, per-profile library sorting and grouping, click-only remote navigation and automatic buffering for compatible streams.
- Apple TV requires tvOS 18 or later. [Read the upgrade notes](tvos/Lantern2/README.md#get-started) before moving from 1.0.

## [Android and TV 0.6.11](https://github.com/shawnd1007/Lantern/releases/tag/android-v0.6.11) · 2026-12-17

- Connect a premium Real-Debrid account on first launch or in **Add-ons → Quick Setup**. Enter your [personal API key](https://real-debrid.com/apitoken) and review the permission to share it with Real-Debrid, Torrentio and ElfHosted AIOStreams.
- On Fire TV and Android TV, use the Fire TV or Google TV app keyboard to enter the key. Phones and tablets can open the key page directly.
- Check each provider’s result and choose **Open Lantern** as soon as one connects. Retry later if a provider is unavailable. **Advanced setup** and manual add-on links remain available.
- Quick Setup stores its configuration encrypted on this device for the current profile. Set it up separately on other devices. Existing add-ons, watch progress and subtitle preferences are preserved.

## [Windows 0.6.7](https://github.com/shawnd1007/Lantern/releases/tag/v0.6.7) · 2026-12-17

- Lantern now compares external SRT and WebVTT subtitle timings with the audio playing on your PC. It can compensate for different playback speeds and recheck the timing after an edit. The first match typically needs about a minute of clear dialogue.
- Options shows when Lantern is matching dialogue and when it has applied a correction. Each subtitle track has its own adjustment. Use the minus and plus buttons for a quarter second, or Shift-click for five seconds. Manual changes stop automatic adjustment until you choose Auto sync again.
- Lantern remembers measured timing near each scene for the same video and subtitle track. The local cache contains fingerprints and timing values. Audio samples and dialogue are never saved to that cache.

## [Windows 0.6.6](https://github.com/shawnd1007/Lantern/releases/tag/v0.6.6) · 2026-12-16

- Choose from 28 subtitle languages in Settings. English forced subtitles are the default. Lantern also checks OpenSubtitles v3 for supported movies and episodes. In Options, switch tracks, adjust subtitle timing and size, or change the picture fit.
- Select Watch while sources load to start an episode once it's ready. Play and Resume start the indicated episode directly. Use Episodes or Escape to return to its row, and press N during playback for the next episode.
- Lantern remembers your source and tries to keep the same edition across episodes. If the saved edition disappears, you can choose another source without losing your place.
- Scroll for more results in Library, Discover, Search and catalogs. Library remembers sorting and collection filters by profile. Press Ctrl+F for Search or right-click a poster for actions.
- Windows starts in OLED Black and keeps your saved Warm choice. All eight tabs fit smaller windows.

## [Android phone and tablet 0.6.10](https://github.com/shawnd1007/Lantern/releases/tag/android-v0.6.10) · 2026-12-16

- Phones now start in OLED Black and keep your existing Warm choice. The bottom bar fits all eight tabs in portrait and landscape.
- Scroll through Library, Discover, Search and catalogs to load more titles. Library remembers sorting and collection filters. Hold a poster for actions and use Back to dismiss the menu.
- Tap Watch while sources load to play the chosen episode once. Episodes returns to the same season and row. Play and Resume on a series start the indicated episode directly.
- Choose among 28 subtitle languages and Forced only, Always or Off in Settings. The built-in player uses English forced subtitles by default and includes OpenSubtitles v3. Use Options in the player to change tracks for the current video.

## [Android and TV 0.6.9](https://github.com/shawnd1007/Lantern/releases/tag/android-v0.6.9) · 2026-12-16

- After you choose a TV episode, **Watch** stays focused while Lantern finds sources. Press Select during the search to start once a source is ready. Choosing **Episodes** returns to the same row.
- On Fire TV and Android TV, **Forced only** now selects translations for foreign dialogue when available. The default language is English. Existing language preferences and an explicit Off setting are preserved.
- In **Settings → Audio & Subtitles**, choose from 28 languages and select **Always** for full subtitles, **Forced only** for translations or **Off**. Your profile remembers the choice. Changes in the player apply to the current video.
- Android now includes [OpenSubtitles v3](https://opensubtitles-v3.strem.io/manifest.json) by default for supported movies and series. Availability depends on the title and language.

## [Android and TV 0.6.8](https://github.com/shawnd1007/Lantern/releases/tag/android-v0.6.8) · 2026-12-16

- Use the D-pad across all eight tabs. In Library, press Down on the last row to return to Continue Watching. Press Select to open it. Back from a title returns to its poster.
- The TV Library now fits two full rows of nine smaller posters on a 16:9 screen when enough titles are available.
- Library remembers your sort order and each collection’s All, Movies or Series filter across restarts for each profile.
- OLED Black is the default TV background. Keep your saved background or choose another in Settings → Appearance → Background.

## Desktop 0.6.4 · 2026-12-13

- Browse by provider logo in **Streaming Services**, then choose Movies or TV Shows.
- Browse New Releases or My Services and switch between Rows, Grid, and List while keeping the selected catalog filters.

## [Windows 0.6.3](https://github.com/shawnd1007/Lantern/releases/tag/v0.6.3) and [Android and TV 0.6.2](https://github.com/shawnd1007/Lantern/releases/tag/android-v0.6.2) · 2026-12-11

- Browse Continue Watching, Watchlist and Playback History in a wrapping poster grid. Tiles show titles, episode details and progress when available.
- Filter movies and series, sort by recent activity or title, and use Manage to remove titles from a collection.
- Return from a title to the same Library tile with the current collection and filters intact.
- The [permanent signed APK download](https://github.com/shawnd1007/Lantern/releases/download/android-stable/Lantern-Player.apk) works across stable Android releases and is independent of earlier previews.

## [Windows 0.6.2](https://github.com/shawnd1007/Lantern/releases/tag/v0.6.2) · 2026-12-10

- Retry playback using the Windows certificate store when the bundled player cannot verify the stream certificate.

## [Android and TV 0.6.1](https://github.com/shawnd1007/Lantern/releases/tag/android-v0.6.1) · 2026-12-10

- Fixed blank search results on Android TV and Fire TV devices with older WebView versions.
- Restored Real-Debrid playback on older Android devices that lack the public certificate root used by its media servers.

## [Windows 0.6.1](https://github.com/shawnd1007/Lantern/releases/tag/v0.6.1) · 2026-12-10

- Search compatible installed catalogs from one field. Exact title matches appear first, with the media type and year when available.
- Open **Show related results** to see other title matches, grouped by media type. Listings that do not match the search title are filtered out.
- **See more** in Genres keeps both the selected streaming service and genre.

## [Android and TV 0.6.0](https://github.com/shawnd1007/Lantern/releases/tag/android-v0.6.0) · 2026-12-10

- Exact title matches appear first with the media type and year. Open **Show related results** to see other matching titles.
- On Android TV and Fire TV, Select opens the search keyboard on release. Left and Right stay within the results row, and Back from a title returns to the selected result.
- **See more** in Genres keeps both the selected streaming service and genre.
- The existing Downloader code **1960712** leads to the same signed APK.

## macOS 0.6.0 Preview 2 · 2026-12-10

- Exact title matches now appear above all other results, with the media type and year on each card. Related titles can be expanded, and listings that do not match the search title are filtered out.

## macOS 0.6.0 Preview 1 · 2026-12-10

- Added an Apple Silicon Mac build with Lantern’s guided setup, streaming-service catalogs, Genres, and local library.
- Play direct MP4 and HLS streams in the app with libmpv. The player supports pausing, seeking, resizing, audio and subtitle controls, and source fallback.
- Search covers compatible installed catalogs, groups results by media type, and puts exact matches first.
- Fixed **See more** on desktop so it keeps the selected genre and streaming service.

## [Android 0.6.0 Preview 9](https://github.com/shawnd1007/Lantern/releases/tag/android-v0.6.0-preview.9) · 2026-12-10

- Added cross-catalog search and improved focus behavior on TV remotes.
- Refreshed the preview asset with the exact-title search improvements before the Android 0.6.0 release.

## [Android 0.6.0 Preview 8](https://github.com/shawnd1007/Lantern/releases/tag/android-v0.6.0-preview.8) · 2026-12-08

- Scaled the Fire TV and Android TV interface to the visible screen so menus, rows, and playback controls stay in proportion at different display densities.
- TV playback starts in **Fit** to show the full picture at its original aspect ratio. Choose another mode from **Aspect ratio** during playback.

## [Android 0.6.0 Preview 7](https://github.com/shawnd1007/Lantern/releases/tag/android-v0.6.0-preview.7) · 2026-12-04

- On Fire TV and Android TV, **Play** and **Resume** on a series page start the selected episode and try another playable source if the first fails. Selecting an episode still opens its source list.
- Android now loads subtitles supplied with the stream and uses available file information to find matching subtitles from installed add-ons.
- Press **Up** during TV playback to focus the timeline. Use **Left** or **Right** to preview a new position and **Select** to jump there.

## [Android 0.6.0 Preview 6](https://github.com/shawnd1007/Lantern/releases/tag/android-v0.6.0-preview.6) · 2026-11-30

- Added **Aspect ratio** to the playback controls. Choose Fit, Zoom, Stretch, 16:9, or 4:3. Lantern saves your choice on the device.
- Added **External player** to title pages and playback controls. Open direct streams in an installed player such as VLC. Use Lantern’s built-in player for sources that require custom request headers.
- On TV, the remote can select an installed player or cancel the chooser and return to the same Lantern control.

## [Android 0.6.0 Preview 5](https://github.com/shawnd1007/Lantern/releases/tag/android-v0.6.0-preview.5) · 2026-11-29

- Added **Genres** and expanded streaming-service catalogs with title search, filters for movies and series, release decades, and a newest-first sort.
- Added TV remote menus for jumping to genres and changing filters. Back restores focus to the control or poster you came from.
- Added IMDb ratings to catalog cards when available and a QR code for opening IMDb user reviews from the TV.
- Fixed catalog pagination when pages overlap, prevented the TV keyboard from opening before you select Search, and refreshed regional listings for HBO Max, Paramount+, Prime Video, and Peacock.

## [Windows 0.6.0](https://github.com/shawnd1007/Lantern/releases/tag/v0.6.0) · 2026-11-29

- Replaced the **Live** tab with **Genres**. Browse by genre and pick a streaming service for each row.
- Added **See more** on streaming-service rows. Open the full catalog to search by title, filter by genre, movies or series, and release decade, and sort by newest.
- Catalog cards show release years and IMDb ratings when available. Title pages link to IMDb user reviews.

## [Android 0.5.0 Preview 4](https://github.com/shawnd1007/Lantern/releases/tag/android-v0.5.0-preview.4) · 2026-11-29

- TV playback starts fullscreen. The player controls appear when you use the remote.
- Replaced the TV audio and subtitle dropdowns with D-pad menus. Back closes the menu and restores focus to its button.
