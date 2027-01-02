import Foundation

/// A presentation of the profile's existing preferences. Never persist a second
/// order or a second enabled flag, and never identify an add-on by its display name.
enum TVAddonRegistry {
    enum Category: String, CaseIterable {
        case catalogs = "Catalogs & Metadata"
        case streams = "Stream Sources"
        case subtitles = "Subtitles"
        case trailers = "Trailers"
        case other = "Other Integrations"
    }

    enum Origin: Equatable {
        case cinemeta, openSubtitles, metadata, managed(ManagedSource), localAIO, custom

        var badge: String {
            switch self {
            case .cinemeta, .openSubtitles: return "Built-in"
            case .metadata, .managed: return "Quick Setup"
            case .localAIO: return "This Apple TV"
            case .custom: return "Installed"
            }
        }
    }

    /// Resources can be strings or objects, even within the same manifest.
    struct Resource: Decodable {
        let name: String?
        private enum Keys: CodingKey { case name }
        init(from decoder: Decoder) throws {
            if let value = try? decoder.singleValueContainer().decode(String.self) {
                name = value
            } else {
                name = try? decoder.container(keyedBy: Keys.self).decode(String.self, forKey: .name)
            }
        }
    }

    static let subtitlesURL = "https://opensubtitles-v3.strem.io/manifest.json"

    @MainActor static func origin(for url: URL) -> Origin {
        if let source = ManagedSource.matching(url) { return .managed(source) }
        if url.absoluteString == QuickSetup.catalog { return .cinemeta }
        if url.absoluteString == subtitlesURL { return .openSubtitles }
        if QuickMetadata.validURL(url.absoluteString) { return .metadata }
        return .custom
    }

    static func showsLocal(_ category: Category, origins: [Origin], deleted: Set<String>) -> Bool {
        switch category {
        case .catalogs: return !deleted.contains("cinemeta") && !origins.contains(.cinemeta)
        case .subtitles: return !deleted.contains("opensubtitles-v3") && !origins.contains(.openSubtitles)
        case .trailers: return !deleted.contains("youtube")
        default: return false
        }
    }

    static func category(for origin: Origin, resources: Set<String>) -> Category {
        switch origin {
        case .cinemeta, .metadata: return .catalogs
        case .openSubtitles: return .subtitles
        case .managed, .localAIO: return .streams
        case .custom:
            // Multi-purpose providers appear once. Preserve stream priority.
            if resources.contains("stream") { return .streams }
            if !resources.isDisjoint(with: ["catalog", "meta"]) { return .catalogs }
            if resources.contains("subtitles") { return .subtitles }
            return .other
        }
    }

    /// Missing entries can be repaired on launch. A failed Keychain read must
    /// never remove another provider's saved configuration or revive a disabled row.
    static func reconcile(_ preferences: [StreamAddonPreference], installed: [ManagedSource],
                          includeCatalog: Bool, removeMissing: Bool) -> [StreamAddonPreference] {
        let active = Set(installed.map(\.alias))
        let aliases = Set(ManagedSource.allCases.map(\.alias))
        var result = preferences.filter { !removeMissing || !aliases.contains($0.url) || active.contains($0.url) }
        var seen = Set(result.map(\.url))
        if includeCatalog && seen.insert(QuickSetup.catalog).inserted {
            result.insert(StreamAddonPreference(url: QuickSetup.catalog), at: 0)
        }
        for source in installed where seen.insert(source.alias).inserted {
            result.append(StreamAddonPreference(url: source.alias, name: source.rawValue))
        }
        return result
    }
}
