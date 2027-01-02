# Lantern 2.0 for Apple TV

[Back to Lantern](../../README.md) · [Home](../../docs/screenshots/lantern-2-tv-home.jpg) · [Continue Watching](../../docs/screenshots/lantern-2-library.jpg)

## What’s new in 2.0 (51)

- **Playback Info** fits the four cards to the screen. Press Down from Info and use Left and Right to reach Audio on narrower layouts.
- **Next episodes** retry the preferred source after a one-episode fallback. This applies to automatic playback and manual episode selection.
- **Quick Setup** opens a separate form for each provider combination. Back discards unfinished edits.
- Internal builds can prompt for a setup code when a profile first opens. The public project includes no household accounts, setup codes or private channels.

## Build 50

Playback now prioritizes active video reads and gives slow connections time to recover. Add-on order is saved per profile. Quick Setup checks discovery before switching an existing hosted connection.

## Previous changes in 2.0 (47) · test build

- **Continue Watching** shows the series name, episode title and progress together on Home and in Library. A series has one card even when more than one service reports it.
- **Playback recovery** gives brief interruptions time to clear. If a stream stops, Lantern tries to resume and keeps your audio language when it can find a matching track.
- **Live TV** saves the included channel list and its private links in this Apple TV’s Keychain. Open build 47 on each TV before moving to a future build that omits the guide. A new TV still needs the lineup supplied once.
- **Live TV and movies** use AetherEngine 8.0.0. Open Playback Statistics from the player controls to check the active engine, source and buffer.
- **Settings → Integrations → Usenet → Enable Usenet** lets you pause Usenet for one profile without deleting providers or indexers. It starts on for existing profiles. Update in place to keep your saved settings. New installations need their own Usenet setup.

## Previous changes in 2.0 (46)

- **Paused seeking.** Pause a movie or episode, then use Left and Right on the timeline. Press Play to continue from the selected position. Live TV seeking depends on the channel having a rewind window.
- **Playback Statistics.** Select the chart button in the player controls to see the active source, engine, picture, audio and buffering details. Select it again to hide the overlay. Some measurements depend on the player and stream.
- **Live TV.** A later channel selection takes priority over an earlier pending request. If the player reports audio playback without a ready video frame, Lantern checks for a stall before reconnecting.
- **Library and sources.** Switching profiles refreshes Saved filters and watch status. Reopening the source picker retries empty searches and expired temporary links.

## Previous changes in 2.0 (45)

The first visit to Home shows the changes for this build. Press Select or Back to dismiss them. Open **Settings → About → What’s new in Lantern** to read them again.

- **Add-ons → Quick Setup** accepts TorBox or Real-Debrid, alone or with Usenet. Enter your own key and choose **Connect and install add-ons**. The app identifies the services that receive the key before you connect. Keys are saved separately for each provider and profile in the device Keychain.
- **Library → Saved** remembers your sort and grouping for each profile. Server libraries keep a separate sort order.
- If playback stops advancing, Lantern shows buffering and tries to reconnect. It tries to resume the same episode or movie at your last position. Live TV reconnects to the broadcast. When automatic recovery runs out of options, choose Retry or another available source.

## Pick up a series

Open **Library → Continue Watching** and press Down to enter the grid. The first card is the title you watched most recently. Move across a row or down to older shows. A clock under each card tells you when you last watched that title. For **Next Up**, the clock refers to your previous viewing.

![Continue Watching in the Apple TV Library with sample viewing progress](../../docs/screenshots/lantern-2-library.jpg)

Select a card to follow your usual Continue Watching preference. By default, playable titles resume and upcoming episodes open details. Hold Select for more options. Switch back to **Saved** for your collection, including titles you haven’t started. Saving a title alone won’t put it in Continue Watching.

## Live TV

A configured lineup opens directly to a grid of channels. Select a group to narrow the grid or **All** to see every channel. Each tile shows the station logo, current program and elapsed time when the guide has a listing. Press Select to watch, then Back to return to the same tile.

**Live Now · Next 24 Hours** on Home shows sports events, with live matchups first and upcoming start times in local time. Select a future event to see its schedule. A live event opens its confirmed English broadcast or offers a choice when several are available. Additional event feeds are separate from the regular lineup. If there is no confirmed English feed, the card shows the schedule without starting a different program.

The guide caches recent schedules and updates them in the background. A station remains playable when its schedule is missing. Browsing the grid loads artwork and listings without opening video streams.

This repository contains no preset, provider credentials or stream links. A build without a preset retains the manual Live TV setup under **Settings → Layout → Sidebar**. Only use services you are authorized to access.

## Get started

Lantern 2.0 requires **tvOS 18 or later**. This source includes the Library grid and support for a preset Live TV lineup.

If you’re moving from Lantern 1.0, set up your profile and reconnect your providers in **Add-ons → Quick Setup**. Version 2.0 uses separate storage and leaves the old data in place. It does not import 1.0 profiles, providers or viewing history. If you already use 2.0, this update reads the same progress as Home.

## Build on a Mac

Install Xcode with the tvOS SDK and [Tuist](https://tuist.dev/) 4.207.0. The version is pinned in [mise.toml](mise.toml). From the repository root, run the following commands.

```sh
cd tvos/Lantern2
tuist generate --no-open --path tvosApp
open tvosApp/NuvioTV.xcworkspace
```

Select the **NuvioTV** scheme and an Apple TV simulator. Keep simulator signing enabled for Keychain access. The installed app is named **Lantern**. The workspace and generated source files come from [Project.swift](tvosApp/Project.swift).

For your own device, use unique bundle identifiers for the app and its Top Shelf extension. Copy [Signing.local.example.xcconfig](tvosApp/Configurations/Signing.local.example.xcconfig) to `tvosApp/Configurations/Signing.local.xcconfig`, set your development team and regenerate the workspace. Keep signing material and local configuration out of Git. See [signing configuration](tvosApp/Configurations/README.md).

## Source and credits

This Apple TV edition builds on [Emberdeck](https://github.com/shawnd1007/Emberdeck) and [NuvioTVOS tvos-beta-3.6.1](https://github.com/bobsupra/NuvioTVOS/tree/2c41e4f4781ef5fdf384c87d43df97db43f16098). It includes Lantern’s service directory, source setup and playback integration. Thanks to the upstream contributors.

[GPL-3.0](LICENSE) · [Playback dependencies and versions](Vendor/README.md) · [MPVKit](MPVKit/LICENSE) · [AetherEngine](Vendor/AetherEngine/LICENSE) · [FFmpeg notices](Vendor/FFmpegBuild/LICENSES) · [IPTV licenses](ThirdParty) · [Audio licenses](tvosApp/NuvioTV/Resources/AudioLicenses)
