import Combine
import CryptoKit
import Foundation

/// One instance for the preset lineup. The grid never waits for a guide download.
@MainActor
final class LanternChannelGuide: ObservableObject {
    @Published private(set) var nowPlaying: [String: IPTVProgramme] = [:]

    private(set) var events: [LanternSportEvent] = []
    func event(_ id: String) -> LanternSportEvent? { events.first { $0.id == id } }

    private var sources: [LanternGuideFeed] = []

    func programmes(for id: String) -> [IPTVProgramme] {
        let now = Date()
        var fallback: [IPTVProgramme] = []
        for source in sources {
            let rows = source.programmes(for: id).filter { $0.end > now }
            if rows.contains(where: { $0.start <= now }) { return rows }
            if fallback.isEmpty { fallback = rows }
        }
        return fallback
    }

    func run(channels: [LanternStation], feeds: [URL], sportStations: [LanternStation] = []) async {
        guard !channels.isEmpty, !feeds.isEmpty else {
            sources = []
            events = []
            nowPlaying = [:]
            return
        }

        let worker = LanternGuideWorker()
        await worker.run(channels: channels, feeds: feeds, sportStations: sportStations) { [weak self] sources, current, events in
            guard !Task.isCancelled, let self else { return }
            self.sources = sources
            if self.nowPlaying != current { self.nowPlaying = current }
            // Guide refreshes for other channels must not replace the focused
            // Home shelf. Publish only when the events themselves change.
            if self.events != events {
                self.events = events
                NotificationCenter.default.post(name: IPTVHomeLiveSnapshotStore.changedNotification, object: nil)
            }
        }
    }
}

private actor LanternGuideWorker {
    typealias Update = @MainActor @Sendable ([LanternGuideFeed], [String: IPTVProgramme], [LanternSportEvent]) -> Void
    private var sources: [LanternGuideFeed] = []

    private var fixtures: [LanternFixture] = []
    private var sports: [LanternStation] = []
    private var events: [LanternSportEvent] = []
    private var refreshEventsAt = Date.distantPast

    private func publish(_ update: Update, refresh: Bool = false) async {
        let now = Date()
        if !sports.isEmpty && (refresh || now >= refreshEventsAt) {
            let ids = Set(sports.map(\.id))
            var listings: [String: [IPTVProgramme]] = [:]
            for source in sources { source.collectSchedules(for: ids, into: &listings) }
            events = LanternEvents.build(fixtures: fixtures, stations: sports, listings: listings, now: now)
            refreshEventsAt = now.addingTimeInterval(30)
        }
        await update(sources, current(), events)
    }

    private let cache = URL.cachesDirectory.appendingPathComponent("LanternSportsSchedule.plist")

    private func recentFixtures() -> [LanternFixture] {
        guard let saved = try? cache.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate,
              (-900...0).contains(saved.timeIntervalSinceNow),
              let data = try? Data(contentsOf: cache), data.count <= 2_000_000,
              let rows = try? PropertyListDecoder().decode([LanternFixture].self, from: data) else { return [] }
        // Refresh live status before allowing a cached game to tune.
        return rows.filter { !$0.live && $0.start > Date() }
    }

    private func updateFixtures(_ update: Update) async {
        guard !sports.isEmpty else { return }
        var lastSuccess = fixtures.isEmpty ? Date.distantPast : Date()
        while !Task.isCancelled {
            let next = await LanternScores.fetch(now: Date())
            guard !Task.isCancelled else { return }
            if !next.isEmpty {
                lastSuccess = Date()
                fixtures = next
                if let encoded = try? PropertyListEncoder().encode(next) {
                    try? encoded.write(to: cache, options: .atomic)
                }
            } else {
                // Briefly keep upcoming listings during outages. Never keep a
                // live badge after the source stops reporting that game live.
                fixtures = fixtures.filter { !$0.live && $0.start > Date() && lastSuccess.timeIntervalSinceNow > -900 }
            }
            await publish(update, refresh: true)
            let imminent = next.contains { $0.live || $0.start.timeIntervalSinceNow < 600 }
            try? await Task.sleep(for: .seconds(imminent ? 120 : 600))
        }
    }

    func run(channels: [LanternStation], feeds: [URL], sportStations: [LanternStation],
             update: @escaping Update) async {
        sports = sportStations
        if !sports.isEmpty { fixtures = recentFixtures() }
        let targets = channels.map {
            LanternGuideFeed.Target(id: $0.id, name: $0.name, guideID: $0.guideID, feedIndex: $0.feedIndex)
        }
        let directory = URL.cachesDirectory.appendingPathComponent("LanternTVGuide", isDirectory: true)
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        for (index, url) in feeds.enumerated() {
            var feed = LanternGuideFeed(index: index, url: url, targets: targets, directory: directory)
            guard !feed.isEmpty else { continue }
            feed.restore(at: Date())
            sources.append(feed)
        }
        await publish(update, refresh: true)
        guard !sources.isEmpty else { return }

        let configuration = URLSessionConfiguration.ephemeral
        configuration.urlCache = nil
        configuration.timeoutIntervalForResource = 120
        let session = URLSession(configuration: configuration)
        defer { session.invalidateAndCancel() }

        // Keep rotating cached programmes while a provider is slow or unavailable.
        async let clock: Void = tick(update: update)
        async let scores: Void = updateFixtures(update)
        while !Task.isCancelled {
            // Serial downloads cap peak memory and temporary disk usage on Apple TV.
            for index in sources.indices where sources[index].refreshAt <= Date() {
                guard !Task.isCancelled else { return }
                let source = sources[index]
                let result = try? await source.load(session: session, at: Date())
                guard !Task.isCancelled else { return }
                sources[index].accept(result, at: Date())
                await publish(update, refresh: true)
            }
            let delay = sources.map(\.refreshAt).min()?.timeIntervalSinceNow ?? 60
            try? await Task.sleep(for: .seconds(max(1, min(60, delay))))
        }
        _ = await (clock, scores)
    }

    private func current() -> [String: IPTVProgramme] {
        let now = Date()
        var result: [String: IPTVProgramme] = [:]
        for source in sources {
            source.collectCurrent(at: now, into: &result)
        }
        return result
    }

    private func tick(update: Update) async {
        while !Task.isCancelled {
            do { try await Task.sleep(for: .seconds(10)) } catch { return }
            await publish(update)
        }
    }
}

/// Each feed has its own cache, backoff and ID namespace. Only stations without
/// a preferred feed may take listings from multiple providers, in preset order.
struct LanternGuideFeed: Sendable {
    struct Target: Sendable {
        let id: String
        let name: String
        let guideID: String?
        let feedIndex: Int
    }

    private struct Snapshot: Codable, Sendable {
        let fingerprint: Data
        let savedAt: Date
        let refreshAt: Date
        // The persisted key is an ordinal, never a provider ID or URL.
        let listings: [Int: [IPTVProgramme]]
    }

    private let url: URL
    private let targets: [Target]
    private let ids: Set<String>
    private let names: [String: [String]]
    private let cacheFile: URL
    private let fingerprint: Data
    private var listings: [Int: [IPTVProgramme]] = [:]
    private var failures = 0
    private(set) var refreshAt = Date.distantPast
    var isEmpty: Bool { targets.isEmpty }

    init(index: Int, url: URL, targets all: [Target], directory: URL) {
        self.url = url
        cacheFile = directory.appendingPathComponent("schedule-\(index).plist")
        targets = all.filter { $0.feedIndex == index || $0.feedIndex < 0 }
        ids = Set(targets.compactMap(\.guideID).filter { !$0.isEmpty })

        var aliases: [String: [String]] = [:]
        var identity = ["sport-details-v1", url.absoluteString]
        for (i, target) in targets.enumerated() {
            let name = IPTVChannelNameNormalizer.normalizeForEPG(target.name)
            if target.guideID?.isEmpty != false, !name.isEmpty {
                aliases[name, default: []].append(Self.alias(i))
            }
            identity += [target.id, target.name, target.guideID ?? ""]
        }
        // Ambiguous station names (e.g. regional variants) require exact IDs.
        names = aliases.filter { $0.value.count == 1 }
        fingerprint = Data(SHA256.hash(data: Data(identity.joined(separator: "\u{0}").utf8)))
    }

    private static func alias(_ index: Int) -> String { "lantern-name:\(index)" }

    func load(session: URLSession, at now: Date) async throws -> [IPTVProgramme] {
        try await IPTVGuideLoader(session: session).load(
            url: url, channelIDs: ids, window: now..<now.addingTimeInterval(30 * 3600),
            channelNamesByID: names
        )
    }

    mutating func restore(at now: Date) {
        guard let data = try? Data(contentsOf: cacheFile, options: .mappedIfSafe),
              data.count <= 12 * 1024 * 1024,
              let snapshot = try? PropertyListDecoder().decode(Snapshot.self, from: data),
              snapshot.fingerprint == fingerprint,
              (-60...86400).contains(now.timeIntervalSince(snapshot.savedAt)) else { return }
        listings = snapshot.listings
        refreshAt = snapshot.refreshAt
    }

    mutating func accept(_ programmes: [IPTVProgramme]?, at now: Date) {
        let byChannel = Dictionary(grouping: (programmes ?? []).filter { $0.end > now }, by: \.channelID)
        var next = now.addingTimeInterval(6 * 3600)
        var changed = false
        for i in targets.indices {
            let direct = targets[i].guideID.flatMap { byChannel[$0] }
            let matches = direct ?? byChannel[Self.alias(i)] ?? []
            guard !matches.isEmpty else { continue }
            let rows = matches.prefix(288).map {
                IPTVProgramme(channelID: String(i), title: String($0.title.prefix(300)), start: $0.start, end: $0.end,
                              subtitle: $0.subtitle, isLive: $0.isLive, isRepeat: $0.isRepeat)
            }
            // An incomplete provider update may begin in the future. Keep the
            // still-airing cached programme until a replacement actually starts.
            var retained: [IPTVProgramme] = []
            if let first = rows.first, first.start > now {
                retained = listings[i]?.compactMap { old in
                    guard old.end > now, old.start < first.start else { return nil }
                    return IPTVProgramme(channelID: old.channelID, title: old.title,
                                         start: old.start, end: min(old.end, first.start),
                                         subtitle: old.subtitle, isLive: old.isLive, isRepeat: old.isRepeat)
                } ?? []
            }
            listings[i] = Array((retained + rows).prefix(288))
            next = min(next, IPTVGuideRefreshPolicy.nextRefresh(after: rows, loadedAt: now))
            changed = true
        }
        guard changed else {
            failures += 1
            refreshAt = IPTVGuideRefreshPolicy.retry(afterFailures: failures, at: now)
            return
        }
        failures = 0
        refreshAt = next
        let snapshot = Snapshot(fingerprint: fingerprint, savedAt: now, refreshAt: next, listings: listings)
        if let data = try? PropertyListEncoder().encode(snapshot), data.count <= 12 * 1024 * 1024 {
            try? data.write(to: cacheFile, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
        }
    }

    func programmes(for id: String) -> [IPTVProgramme] {
        guard let i = targets.firstIndex(where: { $0.id == id }), let rows = listings[i] else { return [] }
        return rows.map { IPTVProgramme(channelID: id, title: $0.title, start: $0.start, end: $0.end,
                              subtitle: $0.subtitle, isLive: $0.isLive, isRepeat: $0.isRepeat) }
    }

    func collectSchedules(for ids: Set<String>, into output: inout [String: [IPTVProgramme]]) {
        for (i, rows) in listings where targets.indices.contains(i) {
            let id = targets[i].id
            if ids.contains(id), output[id] == nil { output[id] = rows }
        }
    }

    func collectCurrent(at now: Date, into output: inout [String: IPTVProgramme]) {
        for (i, schedule) in listings where targets.indices.contains(i) {
            let id = targets[i].id
            guard output[id] == nil, let row = schedule.last(where: { $0.start <= now && now < $0.end }) else { continue }
            output[id] = IPTVProgramme(channelID: id, title: row.title, start: row.start, end: row.end,
                                       subtitle: row.subtitle, isLive: row.isLive, isRepeat: row.isRepeat)
        }
    }
}
