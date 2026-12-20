# Lantern for Apple TV · 0.6.9 build 29

Open `tvos/Native/LanternTV.xcodeproj` and select the **LanternTV** scheme. This project uses UIKit and the tvOS 17+ SDK. The original project one directory above still uses the web runtime. The native target does not run its preparation script or bundle the renderer.

The Debug app uses `org.lanternplayer.tvos.nativepreview` to isolate it from the installed beta. Release uses `org.lanternplayer.tvos`. Choose your development team in Signing & Capabilities and use an appropriate bundle identifier for your team when signing your own build.

## Search and menus in build 29

- The search field and keyboard stay visible as you type. Press Down to browse the results and Up from the first row to edit. Press Back to access the Search tab and its filters.
- Choose **New search** to start with a blank field. With the keyboard closed and the field empty, move down to run any of your last ten searches. **Recent searches** also lets you clear the list for this profile.
- Back from a title opened in search results returns to that poster. New results can load without moving the poster you are browsing.
- Long menus show your position. Moving down to a short final row and back up restores your column.
- The app retains build 28’s Top Shelf artwork, the existing profile and playback data formats, and the earlier speech and playback features below.

## Changes in build 27

- Select Search once to type or dictate. Results update automatically after speech settles, without a Done step.
- Resume a movie or episode from Continue Watching. Playback History shows episode numbers, saved positions and dates for each local profile.
- Use Mark watched, Mark unwatched or Mark watched through this episode to correct missing history.
- The built-in player offers a six-second countdown before the next episode. Press Back to cancel.
- Infuse 8.4.7 or later can play two episodes in sequence when both sources are available. On return, Lantern saves the position Infuse reports and lets you confirm which episodes you finished.
- Open Watchlist from Home and use Trailer on title pages when YouTube metadata is available.

### Installation and privacy

Requires tvOS 17 or later. The IPA is unsigned and needs your own signing for sideloading. The source ZIP includes the native Xcode project. Use your own provider settings. When you select Infuse, it receives the playback links for queued titles. These may include provider credentials. Choose Built-in if you prefer to keep the links inside Lantern.

## Browsing

- Home has Movies, TV Shows and My Services. Choose Streaming Services beside those buttons to bring a service’s movie and show rows onto Home. Top Picks uses the genres of saved titles when available.
- Streaming Services has 37 built-in services, 35 each for Movies and TV Shows. Choose a service to open its catalog. Hold Select on a tile to add it to My Services, or use Choose my services to change several. Press Back to return to the directory. Open My Services to browse the combined selection.
- Use the controls above results for genre, release order, decade, title search and Grid, Rows or List. Scroll for further pages where supported. Genres includes Jump to genre, service filters and See more. Discover offers named catalogs from connected add-ons. Search remembers up to ten queries per profile. Clear them under Recent searches. Hold Select in details for More Like This, based on genres in loaded catalogs.
- The directory follows the Fire TV definitions in streaming-catalogs.ts and genre-catalogs.ts. Public regional listings use the existing JustWatch transport with the selected filters, region and any in-catalog title search. The app falls back to matching add-ons, the public Streaming Catalogs feed or Cinemeta. These listings do not guarantee regional playback availability. Metadata and playback use connected providers. Service buttons no longer require service tags on titles.

## Details, setup and playback

- From Resume or Watch, press Up to browse episodes. Left and Right change seasons, including Specials. Up and Down move between episodes. Select loads the chosen episode’s sources. Press Back during browsing to return to the selected episode. Another Back returns to the poster.
- Settings includes Preferred quality, presets, resolution and size caps, source order, HDR and AV1 filters, audio language, subtitle size, skip step and word filters. Preferred quality promotes a matching source. Limits remove labeled results above the selected threshold. Quality and size depend on provider labels. The audio, subtitle size and skip preferences apply to the built-in player.
- Quick Setup appears on a fresh installation and under Add-ons. The user can skip it or install manual links. After explicit consent, Lantern checks the Real-Debrid premium account, configures Torrentio and ElfHosted AIOStreams, then adds Cinemeta for catalog data if a stream provider connects. Automatic setup uses device-local Keychain storage per profile. Do not use real credentials for automated tests.
- To check public catalog data with the simulator tests, set `TEST_RUNNER_LANTERN_LIVE_CATALOGS=1` when invoking xcodebuild. Live tests use public listings and Cinemeta without playback providers. The setup test uses generated credentials and simulated provider replies.

## Run the simulator tests

1. The media fixtures are separate from the app source. For the full playback suite, extract the 0.6.9 handoff into `artifacts/tvos-handoff-0.6.9` under the repository root.
2. From the root run `python3 tvos/Native/Tests/serve.py`. This serves the reference images and generated clips on 127.0.0.1 port 39869 with HTTP byte ranges for seeking.
3. Choose a dedicated Apple TV simulator and run Product → Test. The UI tests supply `-SampleLibrary` and use a separate test preferences suite. To navigate the demo manually, add that launch argument to a local Debug run with the fixture server running. Normal launches use the viewer’s saved links and titles. Fixture code is compiled only for Debug on the simulator.
4. Stop the fixture server after testing. Screenshots are attachments in the Xcode test report.

## Scope of this preview

- The remote drives a UIKit responder. The white outline follows focus while orange marks the active selection. Use Select to open, hold Select for actions and Menu to dismiss. During playback, Up opens the timeline, Left and Right preview a seek, Select commits it and Down moves to playback options.
- Two local profiles, Main and Guest, have separate preferences. Main can read build 20's saved local data from `LanternWebPreferences`. The old dictionary stays untouched. A Debug app with a separate bundle ID cannot see the prior app’s preferences on the device.
- The native player uses MPVKit 1.0.0. The Fire resource directory contains trust roots and license notices only. Native requests reuse the transport in `../Sources/Transport.swift`.
- This first pass supports HTTPS manifest links, basic catalog browsing, search, episode metadata and direct HTTPS playback. Account sync, restricted-profile behavior, backup/restore, and full compatibility with configured add-ons still need work. Manual mode starts without configured add-ons. The public service directory remains available. Quick Setup uses the providers named above.
