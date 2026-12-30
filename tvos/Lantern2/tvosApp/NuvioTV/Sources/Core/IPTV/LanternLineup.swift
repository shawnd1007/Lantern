import Foundation
import SwiftUI

struct LanternStation: Identifiable, Codable, Hashable, Sendable {
    let id: String
    let name: String
    let group: String?
    let logo: URL?
    let stream: URL
    let guideID: String?
    let feedIndex: Int
    let playlistID: String?

    var channel: IPTVBaseChannel {
        IPTVBaseChannel(id: id, sourceID: LanternLineup.sourceID, sourceName: "Live TV",
                        rawChannelID: id, name: name, logoURL: logo, group: group ?? "",
                        category: group ?? "", guideID: guideID,
                        brandColorIndex: IPTVBaseChannel.colorIndex(for: name),
                        logoText: String(name.prefix(4)), streamURL: nil)
    }
}

struct LanternLineup: Codable, Sendable {
    static let sourceID = UUID(uuidString: "4FA03F55-8DBA-474A-A75D-C933D21FF42C")!
    let channels: [LanternStation]
    let groups: [String]
    let feeds: [URL]
    let refreshPlaylist: URL?
    // Only explicitly allowed English broadcasts may be resolved for an
    // event. Supplemental channels are excluded from the regular guide.
    var sportStationIDs: Set<String>? = nil
    var eventStations: [LanternStation]? = nil

    var sportStations: [LanternStation] {
        let allowed = sportStationIDs ?? []
        return channels.filter { allowed.contains($0.id) } + (eventStations ?? [])
    }

    // This target ships with no preset. Use the standard IPTV setup flow.
    static let bundled: LanternLineup? = nil
    static var installed: Bool { bundled != nil }

    static func decode(_ data: Data) throws -> LanternLineup {
        let lineup = try JSONDecoder().decode(Self.self, from: data)
        guard lineup.isValid else { throw CocoaError(.fileReadCorruptFile) }
        return lineup
    }

    var isValid: Bool {
        let groupSet = Set(groups)
        let all = channels + (eventStations ?? [])
        guard (sportStationIDs ?? []).isSubset(of: Set(channels.map(\.id))),
              Set(all.map(\.id)).count == all.count else { return false }
        let urls = feeds + [refreshPlaylist].compactMap { $0 } + all.map(\.stream) + all.compactMap(\.logo)
        return !channels.isEmpty && Set(channels.map(\.id)).count == channels.count &&
            groupSet.count == groups.count && all.allSatisfy {
                !$0.id.isEmpty && !$0.name.isEmpty && feeds.indices.contains($0.feedIndex) &&
                ($0.group.map(groupSet.contains) ?? true)
            } && urls.allSatisfy { $0.scheme == "https" && $0.host != nil && $0.user == nil }
    }

    /// Rotate expiring links only for the fixed selection. A new entry in the
    /// provider playlist must never add a station or redirect an ambiguous ID.
    static func renewedStreams(_ data: Data, allowed: Set<String>) throws -> [String: URL] {
        let streams = try IPTVPlaylistParser(data: data).parse(maximumItems: 10000).flatMap(\.streams)
        let matches = Dictionary(grouping: streams.filter { allowed.contains($0.tvgID ?? "") },
                                 by: { $0.tvgID ?? "" })
        return matches.compactMapValues { values in
            guard values.count == 1, let url = URL(string: values[0].url),
                  url.scheme == "https", url.host != nil, url.user == nil else { return nil }
            return url
        }
    }
}

@MainActor
final class LanternLiveTV {
    static let shared = LanternLiveTV()
    let guide = LanternChannelGuide()
    private var renewed: [String:URL] = [:]
    private var lastRenewal: Date?
    private var recent: [String] = []
    private var currentProfile = ""

    func start(profile: String) async {
        guard let lineup = LanternLineup.bundled else { return }
        if currentProfile != profile {
            currentProfile = profile
            recent = []
        }
        async let rotation: Void = refreshLinks(lineup)
        await guide.run(channels: lineup.channels + (lineup.eventStations ?? []), feeds: lineup.feeds,
                        sportStations: lineup.sportStations)
        _ = await rotation
    }

    private func refreshLinks(_ lineup: LanternLineup) async {
        guard let playlist = lineup.refreshPlaylist else { return }
        let allowed = Set(lineup.channels.compactMap(\.playlistID))
        let config = URLSessionConfiguration.ephemeral
        config.urlCache = nil
        config.timeoutIntervalForResource = 30
        let session = URLSession(configuration: config)
        defer { session.invalidateAndCancel() }
        while !Task.isCancelled {
            if lastRenewal.map({ Date().timeIntervalSince($0) > 1800 }) ?? true {
                do {
                    let (data,response) = try await session.data(from: playlist)
                    guard (response as? HTTPURLResponse)?.statusCode == 200, data.count < 8 * 1024 * 1024 else {
                        throw URLError(.badServerResponse)
                    }
                    let next = try await Task.detached(priority: .utility) {
                        try LanternLineup.renewedStreams(data, allowed: allowed)
                    }.value
                    guard !Task.isCancelled else { return }
                    renewed.merge(next) { _, new in new }
                    if next.count == allowed.count { lastRenewal = Date() }
                } catch { /* Keep the last verified links, including the bundled first launch. */ }
            }
            try? await Task.sleep(for: .seconds(300))
        }
    }

    private func url(for station: LanternStation) -> URL {
        station.playlistID.flatMap { renewed[$0] } ?? station.stream
    }

    private func remember(_ id: String) {
        recent.removeAll { $0 == id }
        recent.insert(id, at: 0)
        recent = Array(recent.prefix(20))
    }

    func play(_ id: String, using present: (URL, NuvioMeta, [String:String], [IPTVProgramme]) -> Void) {
        guard let lineup = LanternLineup.bundled, let station = lineup.channels.first(where: { $0.id == id }) else { return }
        play(station, among: lineup.channels, eventOnly: false, using: present)
    }

    func playBroadcast(_ id: String, for eventID: String,
                       using present: (URL, NuvioMeta, [String:String], [IPTVProgramme]) -> Void) {
        guard let event = guide.event(eventID), event.isLive, event.end > Date(),
              event.broadcasts.contains(where: { $0.id == id }),
              let lineup = LanternLineup.bundled else { return }
        let allowed = Set(event.broadcasts.map(\.id))
        let choices = lineup.sportStations.filter { allowed.contains($0.id) }
        guard let station = choices.first(where: { $0.id == id }) else { return }
        play(station, among: choices, eventOnly: true, using: present)
    }

    private func play(_ station: LanternStation, among stations: [LanternStation], eventOnly: Bool,
                      using present: (URL, NuvioMeta, [String:String], [IPTVProgramme]) -> Void) {
        let id = station.id
        let byID = Dictionary(uniqueKeysWithValues: stations.map { ($0.id, $0) })
        if !eventOnly { remember(id) }
        IPTVLivePlaybackBridge.shared.configure(
            channels: stations.map(\.channel), favoriteChannelIDs: [], recentChannelIDs: eventOnly ? [] : recent,
            currentChannelID: id,
            guideProvider: { [weak self] in self?.guide.programmes(for: $0.id) ?? [] },
            resolveStream: { [weak self] channel, backup, attempt in
                guard let self, backup == 0, attempt == 0, let item = byID[channel.id] else { return nil }
                return IPTVResolvedLiveStream(url: self.url(for: item), headers: [:], channel: channel,
                    backupIndex: 0, addonAttempt: 0, backupLabel: nil, programmes: self.guide.programmes(for: item.id))
            },
            onChannelTuned: { [weak self] in if !eventOnly { self?.remember($0.id) } }
        )
        present(url(for: station), metadata(station), [:], guide.programmes(for: id))
    }

    private func metadata(_ station: LanternStation) -> NuvioMeta {
        let title = guide.nowPlaying[station.id]?.title
        let prefix = "iptv:"
        let logo = station.logo?.absoluteString
        return NuvioMeta(id: prefix + station.id, name: station.name, description: title, posterUrl: logo,
                         backgroundUrl: nil, logoUrl: logo, imdbId: nil, tmdbId: nil, type: "channel",
                         year: nil, genres: station.group.map { [$0] }, rating: nil, releaseInfo: title,
                         runtime: nil, cast: nil, director: nil, writer: nil, certification: nil,
                         country: nil, released: nil, posterShape: "landscape", landscapePosterUrl: logo)
    }

    func homeSection() -> TVHomeSection? {
        let events = guide.events
        guard !events.isEmpty else { return nil }
        let items = events.map { event in
            NuvioMeta(id: IPTVHomeLiveSnapshotStore.homeMetaIDPrefix + event.id, name: event.title,
                      description: event.summary, posterUrl: nil, backgroundUrl: nil, logoUrl: nil,
                      imdbId: nil, tmdbId: nil, type: "sport", year: nil, genres: [event.competition],
                      rating: nil, releaseInfo: event.summary, runtime: nil, cast: nil, director: nil,
                      writer: nil, certification: nil, country: nil, released: nil,
                      posterShape: "landscape", landscapePosterUrl: nil)
        }
        return TVHomeSection(id: TVHomeSection.iptvLiveHomeId, title: "Live Now · Next 24 Hours",
                             items: items, posterShape: "landscape")
    }
}

@MainActor
struct LanternLiveScreen: View {
    @ObservedObject private var guide = LanternLiveTV.shared.guide
    let active: Bool
    let onPlay: (URL, NuvioMeta, [String:String], [IPTVProgramme]) -> Void

    var body: some View {
        if let lineup = LanternLineup.bundled {
            LanternChannelGrid(channels: lineup.channels, groups: lineup.groups, nowPlaying: guide.nowPlaying,
                               onPlay: { LanternLiveTV.shared.play($0.id, using: onPlay) }, isActive: active)
        } else {
            ContentUnavailableView("Channel lineup unavailable", systemImage: "tv",
                                   description: Text("Install the latest Lantern build to restore Live TV."))
        }
    }
}
