# Lantern 2.0 for Apple TV

[Back to Lantern](../../README.md) · [Home](../../docs/screenshots/lantern-2-tv-home.jpg) · [Continue Watching](../../docs/screenshots/lantern-2-library.jpg)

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
