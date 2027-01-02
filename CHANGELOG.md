# Android and TV 2.0.0 (51)

- Home has a wide preview, new Live TV shortcut and episode labels where available. Live TV needs a compatible channel add-on.
- Choose Real-Debrid or TorBox for the current profile in Add-ons → Quick Setup. The active debrid setup is replaced when a new one connects. You can also add Newshosting and DrunkenSlug separately with the Usenet option.
- Episode matching can use the same release from a different add-on without replacing your series choice. A failed setup with no working results leaves the current registration in place.
- Usenet playback is experimental. Use the built-in player. A selected NZB may count against your quota. Direct media and supported uncompressed, unencrypted RAR volumes can play. Unsupported archives and missing articles may require another source. No accounts or channels are bundled.

Use only services and media you have permission to access. This Android build uses Media3 and does not include the Apple TV engine or private guide.

# Changelog

Record user-visible features and fixes here when pushing them to GitHub. When publishing a build, include the same highlights in its release notes.

## Android and TV 0.6.18 · build 29 · 2026-12-28

- Press Up during Android TV or Fire TV playback to see the recent stream download rate, buffer, available format details, stalls, dropped video frames and audio underruns. The rate includes idle time when the buffer fills.

## Android and TV 0.6.17 · build 28 · 2026-12-28

- Choose Home or Watchlist in Settings → Appearance → Start page. Home remains the default.
- Android TV and Fire TV can buffer up to 90 seconds, subject to memory and bitrate, and refill longer after a stall.

## Android and TV 0.6.16 · build 27 · 2026-12-27

- Choose Play from beginning alongside Resume for movies and episodes with saved progress.
- Android TV buffers more video. After a long pause, Lantern can reconnect at your current position if playback stalls. If buffering repeats during automatic playback, Lantern can try the next eligible source.

## Android and TV 0.6.15 · build 26 · 2026-12-27

- Automatic playback now skips recognized provider error videos, including ElfHosted “Content unavailable” redirects, and tries the next eligible source. Manual source selection still plays only the source you choose.

## Android and TV 0.6.14 · build 25 · 2026-12-26

- Browse seasons, episodes and the selected episode’s description together on Fire TV and Android TV. The white outline follows the remote. Orange marks the selected season and episode.
- From Watch, press Up to browse episodes. Press Right for seasons, Left or Right to switch seasons, then Down to browse. Select or Left returns to Watch. Play/Pause starts the selected episode directly.
- Use Mark watched or Mark unwatched to correct local history. Choose Sources for manual playback, quality and external player options.
- Rapid browsing discards stale source results before they can change the selected stream. TV playback can try another available decoder if initialization fails and uses a smaller buffering target.

## Android and TV 0.6.13 · build 24 · 2026-12-22

- Resume seekable video from the paused position with a fresh connection after a pause of 30 seconds or longer. If the stream disconnects while paused, press Play to reconnect without leaving the player.

## Android and TV 0.6.11 · build 22 · 2026-12-17

- Connect a premium Real-Debrid account on first launch or in **Add-ons → Quick Setup**. Enter your [personal API key](https://real-debrid.com/apitoken) and review the permission to share it with Real-Debrid, Torrentio and ElfHosted AIOStreams.
- On Fire TV and Android TV, use the Fire TV or Google TV app keyboard to enter the key. Phones and tablets can open the key page directly.
- Check each provider’s result and choose **Open Lantern** as soon as one connects. Retry later if a provider is unavailable. **Advanced setup** and manual add-on links remain available.
- Quick Setup stores its configuration encrypted on this device for the current profile. Set it up separately on other devices. Existing add-ons, watch progress and subtitle preferences are preserved.

## Android phone 0.6.10 · build 21

- Phones now start in OLED Black and keep your existing Warm choice. The bottom bar fits all eight tabs in portrait and landscape.
- Scroll through Library, Discover, Search and catalogs to load more titles. Library remembers sorting and collection filters. Hold a poster for actions and use Back to dismiss the menu.
- Tap Watch while sources load to play the chosen episode once. Episodes returns to the same season and row. Play and Resume on a series start the indicated episode directly.
- Choose among 28 subtitle languages and Forced only, Always or Off in Settings. The built-in player uses English forced subtitles by default and includes OpenSubtitles v3. Use Options in the player to change tracks for the current video.

## Android and TV 0.6.9 · 2026-12-16

- After you choose a TV episode, **Watch** stays focused while Lantern finds sources. Press Select during the search to start once a source is ready. Choosing **Episodes** returns to the same row.
- On Fire TV and Android TV, **Forced only** now selects translations for foreign dialogue when available. The default language is English. Existing language preferences and an explicit Off setting are preserved.
- In **Settings → Audio & Subtitles**, choose from 28 languages and select **Always** for full subtitles, **Forced only** for translations or **Off**. Your profile remembers the choice. Changes in the player apply to the current video.
- Android now includes [OpenSubtitles v3](https://opensubtitles-v3.strem.io/manifest.json) by default for supported movies and series. Availability depends on the title and language.

## Android and TV 0.6.8 · 2026-12-16

- Use the D-pad across all eight tabs. In Library, press Down on the last row to return to Continue Watching. Press Select to open it. Back from a title returns to its poster.
- The TV Library now fits two full rows of nine smaller posters on a 16:9 screen when enough titles are available.
- Library remembers your sort order and each collection’s All, Movies or Series filter across restarts for each profile.
- OLED Black is the default TV background. Keep your saved background or choose another in Settings → Appearance → Background.

## Android and TV 0.6.5 · 2026-12-13

- Fire TV and Android TV show Streaming Services in a grid with each provider name wrapped beneath its logo, including at larger app text sizes.

## Android and TV 0.6.4 · 2026-12-13

- Browse by provider logo in **Streaming Services**, then choose Movies or TV Shows.
- Browse New Releases or My Services and switch between Rows, Grid, and List while keeping the selected catalog filters.

## Android and TV 0.6.3 · 2026-12-13

- Fire TV and Android TV keep the remote focused on the selected source when the list redraws.
- A manual source or quality selection on Android plays that stream. If it fails, Lantern lets you go back and pick another. Watch and Resume still try alternatives automatically.

## Android and TV 0.6.2 · 2026-12-11

- Browse Continue Watching, Watchlist and Playback History in a wrapping poster grid. Tiles show titles, episode details and progress when available.
- Filter movies and series, sort by recent activity or title, and use Manage to remove titles from a collection.
- Return from a title to the same Library tile with the current collection and filters intact.
- The [permanent signed APK download](https://github.com/shawnd1007/Lantern/releases/download/android-stable/Lantern-Player.apk) works across stable Android releases and is independent of earlier previews.

## Android and TV 0.6.1 · 2026-12-10

- Fixed a blank Search page on devices with older Android System WebView versions, including some Fire TV and Android TV devices. Search results open the selected title and its playback sources again.
- Restored HTTPS playback for Real-Debrid streams on older Android and Fire TV devices that predate the CDN's public DigiCert certificate authority.

## [Android and TV 0.6.0](https://github.com/shawnd1007/Lantern/releases/tag/android-v0.6.0) · 2026-12-10

- Published the signed Android and TV 0.6.0 release with exact-title search, related results on demand, improved TV remote focus, and the Genres filter fix.
- The existing Fire TV Downloader code **1960712** continues to serve the same signed APK.

## [Android 0.6.0 Preview 9](https://github.com/shawnd1007/Lantern/releases/tag/android-v0.6.0-preview.9) · 2026-12-10

- Exact title matches now appear above all other results, with the media type and year on each card.
- Expand **Show related results** for other title matches. Listings that do not match the search title are filtered out.
- Search checks compatible installed catalogs and groups related results by media type.
- On Fire TV and Android TV, Select opens the search keyboard when you release the button. Left and Right stay within the results row. Back from a title returns to the selected result.
- Fixed **See more** in Genres so it keeps both the selected streaming service and genre.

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
