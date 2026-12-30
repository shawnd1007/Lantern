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
