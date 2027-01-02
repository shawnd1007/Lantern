import Foundation
import SwiftUI
import Security

/// The curated guide is shared by profiles on this TV. Watch history stays per profile.
/// Keep the complete snapshot together because stream and logo URLs can include account data.
struct LanternGuideStore: Sendable {
    let service: String
    static let device = Self(service: "org.lanternplayer.tvos.live-guide.v1")

    private func query(_ account: String) -> [String: Any] {
        [kSecClass as String: kSecClassGenericPassword,
         kSecAttrService as String: service,
         kSecAttrAccount as String: account,
         kSecAttrSynchronizable as String: false]
    }

    private func read(_ account: String) throws -> Data? {
        var request = query(account)
        request[kSecReturnData as String] = true
        var result: CFTypeRef?
        let status = SecItemCopyMatching(request as CFDictionary, &result)
        if status == errSecItemNotFound { return nil }
        guard status == errSecSuccess, let data = result as? Data else { throw CocoaError(.fileReadUnknown) }
        return data
    }

    private func write(_ data: Data, to account: String) throws {
        let key = query(account)
        let fields: [String: Any] = [kSecValueData as String: data,
                                    kSecAttrAccessible as String: kSecAttrAccessibleWhenUnlockedThisDeviceOnly]
        var status = SecItemAdd(key.merging(fields) { _, new in new } as CFDictionary, nil)
        if status == errSecDuplicateItem {
            status = SecItemUpdate(key as CFDictionary, fields as CFDictionary)
        }
        guard status == errSecSuccess else { throw CocoaError(.fileWriteUnknown) }
    }

    func restore() throws -> LanternLineup? {
        guard let manifest = try read("count") else { return nil }
        guard let count = Int(String(decoding: manifest, as: UTF8.self)), (1...256).contains(count) else {
            throw CocoaError(.fileReadCorruptFile)
        }
        var bytes = Data()
        for i in 0..<count {
            guard let piece = try read("guide-\(i)") else { throw CocoaError(.fileReadCorruptFile) }
            bytes.append(piece)
        }
        return try LanternLineup.decode((bytes as NSData).decompressed(using: .lzfse) as Data)
    }

    /// Only seed an empty store. A failed or interrupted write leaves no published manifest.
    func seedIfMissing(_ lineup: LanternLineup) throws {
        guard try read("count") == nil else { return }
        guard lineup.isValid else { throw CocoaError(.fileReadCorruptFile) }
        let bytes = try (JSONEncoder().encode(lineup) as NSData).compressed(using: .lzfse) as Data
        let size = 3000
        let count = (bytes.count + size - 1) / size
        guard (1...256).contains(count) else { throw CocoaError(.fileWriteOutOfSpace) }
        for i in 0..<count {
            let piece = bytes.subdata(in: (i * size)..<min(bytes.count, (i + 1) * size))
            try write(piece, to: "guide-\(i)")
            guard try read("guide-\(i)") == piece else { throw CocoaError(.fileWriteUnknown) }
        }
        try write(Data(String(count).utf8), to: "count")
    }
}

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

    static let bundled: LanternLineup? = try? HouseholdBundle.current?.lineup()
    static let current: LanternLineup? = {
        if let bundled {
            Task.detached(priority: .utility) {
                try? LanternGuideStore.device.seedIfMissing(bundled)
            }
            return bundled
        }
        return try? LanternGuideStore.device.restore()
    }()
    static var installed: Bool { current != nil }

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
    private var lastRetryRefresh: TimeInterval?
    private var refreshRevision: UInt64 = 0
    private var recent: [String] = []
    private var currentProfile = ""

    func start(profile: String) async {
        guard let lineup = LanternLineup.current else { return }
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
        guard lineup.refreshPlaylist != nil else { return }
        while !Task.isCancelled {
            if lastRenewal.map({ Date().timeIntervalSince($0) > 1800 }) ?? true {
                await renewLinks(lineup, reconnecting: false)
            }
            try? await Task.sleep(for: .seconds(300))
        }
    }

    /// Recheck an expiring link on a playback failure, without delaying ordinary channel changes.
    /// One playlist updates every eligible channel, so simultaneous failures share the cooldown.
    private func renewLinks(_ lineup: LanternLineup, reconnecting: Bool) async {
        guard let playlist = lineup.refreshPlaylist else { return }
        if reconnecting {
            let now = ProcessInfo.processInfo.systemUptime
            if let lastRetryRefresh, now - lastRetryRefresh < 15 { return }
            lastRetryRefresh = now
        }
        refreshRevision &+= 1
        let revision = refreshRevision
        let allowed = Set(lineup.channels.compactMap(\.playlistID))
        let config = URLSessionConfiguration.ephemeral
        config.urlCache = nil
        config.timeoutIntervalForResource = reconnecting ? 5 : 30
        let session = URLSession(configuration: config)
        defer { session.invalidateAndCancel() }
        do {
            let response = try await IPTVBoundedDataDownloader.download(
                URLRequest(url: playlist, cachePolicy: .reloadIgnoringLocalCacheData),
                in: session, maximumBytes: 8 * 1024 * 1024
            )
            guard response.httpResponse.statusCode == 200 else { return }
            let next = try await Task.detached(priority: .utility) {
                try LanternLineup.renewedStreams(response.data, allowed: allowed)
            }.value
            guard !Task.isCancelled, revision == refreshRevision else { return }
            renewed.merge(next) { _, new in new }
            if next.count == allowed.count { lastRenewal = Date() }
        } catch { /* Keep the last verified links, including the bundled first launch. */ }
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
        guard let lineup = LanternLineup.current, let station = lineup.channels.first(where: { $0.id == id }) else { return }
        play(station, among: lineup.channels, eventOnly: false, using: present)
    }

    func playBroadcast(_ id: String, for eventID: String,
                       using present: (URL, NuvioMeta, [String:String], [IPTVProgramme]) -> Void) {
        guard let event = guide.event(eventID), event.isLive, event.end > Date(),
              event.broadcasts.contains(where: { $0.id == id }),
              let lineup = LanternLineup.current else { return }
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
            channels: stations.map(\.channel), favoriteChannelIDs: eventOnly ? [] : Set(stations.map(\.id)), recentChannelIDs: eventOnly ? [] : recent,
            currentChannelID: id,
            guideProvider: { [weak self] in self?.guide.programmes(for: $0.id) ?? [] },
            refreshForRetry: { [weak self] channel in
                guard byID[channel.id]?.playlistID != nil, let lineup = LanternLineup.current else { return }
                await self?.renewLinks(lineup, reconnecting: true)
            },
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
        if let lineup = LanternLineup.current {
            LanternChannelGrid(channels: lineup.channels, groups: lineup.groups, nowPlaying: guide.nowPlaying,
                               onPlay: { LanternLiveTV.shared.play($0.id, using: onPlay) }, isActive: active)
        } else {
            ContentUnavailableView("Channel lineup unavailable", systemImage: "tv",
                                   description: Text("Install the latest Lantern build to restore Live TV."))
        }
    }
}
