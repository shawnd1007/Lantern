import Foundation
import Combine
import Security

// Name used by the shared tvOS guide to signal changes to the sports shelf.
enum IPTVHomeLiveSnapshotStore {
    static let changedNotification = Notification.Name("Lantern.sportsChanged")
}

struct PhoneLiveSource: Codable, Sendable {
    let playlist: URL
    let guide: URL?
    let englishSports: Bool

    static func address(_ input: String) -> URL? {
        let value = input.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let url = URL(string: value), url.scheme?.lowercased() == "https",
              url.host?.isEmpty == false, url.user == nil, url.password == nil else { return nil }
        return url
    }

    // Save URLs only, never a provider's whole playlist. Keep them local to this profile and device.
    private static func query(_ profile: String) -> [String: Any] {
        [kSecClass as String: kSecClassGenericPassword,
         kSecAttrService as String: (Bundle.main.bundleIdentifier ?? "Lantern") + ".live",
         kSecAttrAccount as String: profile]
    }

    static func read(_ profile: String) -> Self? {
        var params = query(profile)
        params[kSecReturnData as String] = true
        var item: CFTypeRef?
        guard SecItemCopyMatching(params as CFDictionary, &item) == errSecSuccess,
              let data = item as? Data else { return nil }
        return try? JSONDecoder().decode(Self.self, from: data)
    }

    static func remove(_ profile: String) -> Bool {
        let status = SecItemDelete(query(profile) as CFDictionary)
        return status == errSecSuccess || status == errSecItemNotFound
    }

    func save(_ profile: String) throws {
        let query = Self.query(profile)
        let values = [kSecValueData as String: try JSONEncoder().encode(self),
                      kSecAttrAccessible as String: kSecAttrAccessibleWhenUnlockedThisDeviceOnly] as [String: Any]
        var status = SecItemUpdate(query as CFDictionary, values as CFDictionary)
        if status == errSecItemNotFound {
            status = SecItemAdd(query.merging(values) { _, new in new } as CFDictionary, nil)
        }
        guard status == errSecSuccess else { throw CocoaError(.fileWriteUnknown) }
    }

    static func download(_ url: URL) async throws -> Data {
        let cfg = URLSessionConfiguration.ephemeral
        cfg.urlCache = nil
        cfg.timeoutIntervalForResource = 30
        let session = URLSession(configuration: cfg)
        defer { session.invalidateAndCancel() }
        let (file, response) = try await session.download(from: url)
        defer { try? FileManager.default.removeItem(at: file) }
        guard (response as? HTTPURLResponse)?.statusCode == 200,
              response.url?.scheme == "https",
              let size = try file.resourceValues(forKeys: [.fileSizeKey]).fileSize,
              size <= 16 * 1024 * 1024 else { throw URLError(.badServerResponse) }
        return try Data(contentsOf: file)
    }

    func load() async throws -> LanternLineup {
        let data = try await Self.download(playlist)
        try Task.checkCancellation()
        return try parse(data)
    }

    func parse(_ data: Data) throws -> LanternLineup {
        let lists = try IPTVPlaylistParser(data: data).parse(maximumItems: 10_000)
        var channels = [LanternStation]()
        var groups = [String]()
        var seen = Set<String>()
        var feeds = [URL]()
        for list in lists {
            let declared = [list.tvgURL, list.xTvgURL].compactMap { $0 }.flatMap { $0.components(separatedBy: ",") }
            let feed = guide ?? declared.compactMap(Self.address).first
            if let feed, !feeds.contains(feed), feeds.count < 8 { feeds.append(feed) }
            let index = feed.flatMap { feeds.firstIndex(of: $0) } ?? Int.max
            for stream in list.streams {
                guard let url = Self.address(stream.url) else { continue }
                if let group = stream.groupTitle, !group.isEmpty, seen.insert(group).inserted {
                    groups.append(group)
                }
                channels.append(LanternStation(id: String(channels.count), name: stream.title,
                    group: stream.groupTitle, logo: stream.tvgLogo.flatMap(Self.address),
                    stream: url, guideID: stream.tvgID, feedIndex: index, playlistID: stream.tvgID))
            }
        }
        guard !channels.isEmpty else { throw IPTVPlaylistParser.ParserError.invalidFormat }
        return LanternLineup(channels: channels, groups: groups, feeds: feeds, refreshPlaylist: playlist,
            sportStationIDs: englishSports ? Set(channels.map(\.id)) : [])
    }
}

@MainActor
final class PhoneLiveStore: ObservableObject {
    static let shared = PhoneLiveStore()
    @Published private(set) var lineup: LanternLineup? = LanternLineup.bundled
    @Published private(set) var guide = LanternChannelGuide()
    @Published private(set) var profile = ""
    @Published private(set) var loading = false
    @Published var message: String?
    private var worker: Task<Void, Never>?
    private var renewed = [String: URL]()
    private var generation = UUID()

    func start(profile: String) async {
        if self.profile != profile {
            self.profile = profile
            replace(nil)
        }
        if let preset = LanternLineup.bundled {
            if worker == nil { replace(preset) }
        } else if lineup == nil, let source = PhoneLiveSource.read(profile) {
            await connect(source, save: false)
        }
    }

    func connect(_ source: PhoneLiveSource, save: Bool = true) async {
        guard LanternLineup.bundled == nil, !loading, !profile.isEmpty else { return }
        let id = generation
        message = nil
        loading = true
        defer { if generation == id { loading = false } }
        do {
            let result = try await source.load()
            guard generation == id, !Task.isCancelled else { return }
            if save { try source.save(profile) }
            replace(result)
        } catch {
            guard generation == id, !Task.isCancelled else { return }
            message = "Couldn’t open this playlist. Check your HTTPS link and try again."
        }
    }

    func remove() {
        guard LanternLineup.bundled == nil else { return }
        guard PhoneLiveSource.remove(profile) else {
            message = "Unable to remove this playlist from Keychain."
            return
        }
        replace(nil)
    }

    private func replace(_ next: LanternLineup?) {
        worker?.cancel()
        worker = nil
        loading = false
        message = nil
        generation = UUID()
        renewed.removeAll()
        guide = LanternChannelGuide()
        lineup = next
        guard let next else { return }
        worker = Task { [guide] in
            async let rotation: Void = self.rotate(next)
            await guide.run(channels: next.channels + (next.eventStations ?? []),
                            feeds: next.feeds, sportStations: next.sportStations)
            _ = await rotation
        }
    }

    private func rotate(_ lineup: LanternLineup) async {
        guard let url = lineup.refreshPlaylist else { return }
        let ids = Set((lineup.channels + (lineup.eventStations ?? [])).compactMap(\.playlistID))
        guard !ids.isEmpty else { return }
        var delay = LanternLineup.bundled == nil ? 1_800 : 0
        while !Task.isCancelled {
            do {
                try await Task.sleep(for: .seconds(delay))
                let data = try await PhoneLiveSource.download(url)
                let updates = try await Task.detached(priority: .utility) {
                    try LanternLineup.renewedStreams(data, allowed: ids)
                }.value
                try Task.checkCancellation()
                renewed.merge(updates) { _, new in new }
                delay = ids.count == updates.count ? 1_800 : 300
            } catch {
                delay = 300
            }
        }
    }

    func url(for station: LanternStation) -> URL {
        station.playlistID.flatMap { renewed[$0] } ?? station.stream
    }

    func broadcast(_ id: String, for event: LanternSportEvent) -> LanternStation? {
        guard let current = guide.event(event.id), current.isLive, current.end > Date(),
              current.broadcasts.contains(where: { $0.id == id }) else { return nil }
        return lineup?.sportStations.first { $0.id == id }
    }
}
