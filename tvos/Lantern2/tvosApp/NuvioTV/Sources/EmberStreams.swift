import Foundation

extension ManagedSource {
    static func matching(_ url: URL) -> Self? {
        allCases.first { $0.alias == url.absoluteString }
    }

    // The settings, catalog and stream repositories decode the same local descriptor.
    var manifestData: Data? {
        try? JSONSerialization.data(withJSONObject: [
            "id": "ember." + rawValue.lowercased().replacingOccurrences(of: " ", with: "-"),
            "name": rawValue, "version": "1.0.0", "description": "Quick Setup · Movies and TV",
            "types": ["movie", "series"], "resources": ["stream"], "catalogs": [],
        ] as Object)
    }

    func tvGroup(_ result: NewsDiscovery, addonID: String, profile: String) -> AddonStreamGroup {
        let streams: [NuvioStream] = result.rows.compactMap { row in
            let hints = row["behaviorHints"] as? Object
            let target: String
            if let release = row["release"] as? NewsRelease,
               !release.id.isEmpty, let reference = URL(string: "ember-nzb://release/" + release.id) {
                target = UsenetStreamSpec(nzbURL: reference).url.absoluteString
            } else {
                guard self != .news, let url = URL(string: row.string("url")), url.scheme == "https",
                      url.host != nil, url.user == nil, url.password == nil else { return nil }
                target = row["localPlayerOnly"] as? Bool == true
                    ? LocalPlaybackLink.store(url, profile: profile)
                    : url.absoluteString
            }
            return NuvioStream(url: target, name: row.field("name"), description: row.field("title", "description"),
                               addonName: rawValue, filename: hints?["filename"] as? String,
                               videoSize: (hints?["videoSize"] as? NSNumber)?.int64Value,
                               httpHeaders: (hints?["proxyHeaders"] as? Object)?["request"] as? [String: String])
        }
        let lostRows = streams.isEmpty && (result.rawCount > 0 || !result.rows.isEmpty)
        let state: NewsDiscovery.State = lostRows && result.state == .success ? .error : result.state
        let message = result.diagnostic ?? (lostRows ? "No usable links in the response." : nil)
        var group = AddonStreamGroup(addonId: addonID, displayName: rawValue, streams: streams,
                                     isLoading: false, error: message)
        group.managedStatus = ManagedDiscoveryStatus(state: state, rawCount: result.rawCount,
                                                     parsedCount: result.rows.count, modelCount: streams.count)
        return group
    }
}

/// Local metadata only. The source rows and all request details stop at the adapter.
struct ManagedDiscoveryStatus: Sendable {
    let state: NewsDiscovery.State
    let rawCount: Int
    let parsedCount: Int
    let modelCount: Int
}

// Keep credential-bearing URLs out of saved streams and handoff payloads.
final class LocalPlaybackLink {
    static let domain = "ember-source.invalid"
    private static let links: NSCache<NSString, LocalPlaybackLink> = {
        let cache = NSCache<NSString, LocalPlaybackLink>()
        cache.countLimit = 2048
        return cache
    }()
    private let profile: String
    private let url: URL

    private init(_ url: URL, profile: String) {
        self.url = url
        self.profile = profile
    }

    static func store(_ url: URL, profile: String) -> String {
        let token = "https://" + domain + "/" + PlaybackTokens.token(profile: profile, address: url.absoluteString)
        links.setObject(LocalPlaybackLink(url, profile: profile), forKey: token as NSString)
        return token
    }

    static func resolve(_ token: URL, profile: String) -> URL? {
        guard let item = links.object(forKey: token.absoluteString as NSString),
              item.profile == profile else { return nil }
        return item.url
    }

    static func clear() {
        links.removeAllObjects()
        PlaybackTokens.clear()
    }
}
