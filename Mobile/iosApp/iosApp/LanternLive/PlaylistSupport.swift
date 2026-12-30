// Mobile subset of IPTVChannelGrouping and IPTVCatchupURLBuilder from tvos/Lantern2.
import Foundation
import SwiftUI

/// Normalizes IPTV channel names for cross-source duplicate grouping,
/// EPG `<display-name>` fallback matching, and sports broadcast matching.
enum IPTVChannelNameNormalizer {
    private static let leadingRegionRegex = try! NSRegularExpression(
        pattern: #"^(?:(?:\[[A-Za-z0-9\s/._-]{1,12}\]\s*(?:[:|\-•/]+\s*)?|\([A-Za-z0-9\s/._-]{1,12}\)\s*(?:[:|\-•/]+\s*)?|(?:us|usa|uk|ca|de|fr|es|it|nl|au|nz|in|pt|br|mx|ar|se|no|dk|fi|pl|tr|ae|sa|intl|eu|latam|na|hd|fhd|uhd|4k|sd|vip|raw)\s*[:|\-•/]+\s*))+"#,
        options: [.caseInsensitive]
    )

    private static let trailingQualityRegex = try! NSRegularExpression(
        pattern: #"(?:\s*(?:\[(?:4k|uhd|fhd|hd|sd|hevc|h\.?265|h\.?264|1080[pi]?|720p|60fps|50fps|raw|vip|backup|bk\d*|alt)\]|\((?:4k|uhd|fhd|hd|sd|hevc|h\.?265|h\.?264|1080[pi]?|720p|60fps|50fps|raw|vip|backup|bk\d*|alt)\)))+\s*$"#,
        options: [.caseInsensitive]
    )

    private static let qualityTokenRegex = try! NSRegularExpression(
        pattern: #"\b(?:4k|2160p|uhd|fhd|1080p|1080i|hd|720p|sd|hevc|h265|h264|60fps|50fps|raw|vip|backup|bk)\b"#,
        options: [.caseInsensitive]
    )

    private static let suffixTokenSet: Set<String> = [
        "4k", "2160p", "uhd", "fhd", "1080p", "1080i", "hd", "720p", "sd",
        "hevc", "h265", "h264", "60fps", "50fps", "raw", "vip", "backup", "bk"
    ]

    static func canonicalTokens(for rawName: String) -> [String] {
        var working = rawName
            .folding(options: [.diacriticInsensitive, .caseInsensitive], locale: .current)
            .trimmingCharacters(in: .whitespacesAndNewlines)

        let leadingRange = NSRange(location: 0, length: (working as NSString).length)
        working = leadingRegionRegex.stringByReplacingMatches(in: working, range: leadingRange, withTemplate: "")
            .trimmingCharacters(in: .whitespacesAndNewlines)

        let trailingRange = NSRange(location: 0, length: (working as NSString).length)
        working = trailingQualityRegex.stringByReplacingMatches(in: working, range: trailingRange, withTemplate: "")
            .trimmingCharacters(in: .whitespacesAndNewlines)

        var tokens = working.split { !$0.isLetter && !$0.isNumber }.map { String($0).lowercased() }
        while tokens.count > 1, let last = tokens.last, suffixTokenSet.contains(last) {
            tokens.removeLast()
        }
        return tokens
    }

    static func canonicalKey(for rawName: String) -> String {
        canonicalTokens(for: rawName).joined()
    }

    static func qualityScore(for rawName: String) -> Int {
        let range = NSRange(location: 0, length: (rawName as NSString).length)
        let matches = qualityTokenRegex.matches(in: rawName, range: range).compactMap { match -> String? in
            guard let swiftRange = Range(match.range, in: rawName) else { return nil }
            return rawName[swiftRange].lowercased()
        }
        if matches.contains("4k") || matches.contains("2160p") || matches.contains("uhd") {
            return 4
        }
        if matches.contains("fhd") || matches.contains("1080p") || matches.contains("1080i") {
            return 3
        }
        if matches.contains("hd") || matches.contains("720p") {
            return 2
        }
        if matches.contains("sd") {
            return 0
        }
        return 1
    }

    static func normalizeForEPG(_ rawName: String) -> String {
        canonicalKey(for: rawName)
    }
}
struct IPTVCatchupInfo: Equatable, Hashable, Codable, Sendable {
    enum Mode: String, Codable, Sendable {
        case xtream
        case defaultMode = "default"
        case append
        case shift
        case flussonic
        case custom
    }

    let mode: Mode
    let days: Int
    let sourceTemplate: String?
    let xtreamStreamID: String?

    init(
        mode: Mode,
        days: Int,
        sourceTemplate: String? = nil,
        xtreamStreamID: String? = nil
    ) {
        self.mode = mode
        self.days = max(1, days)
        self.sourceTemplate = sourceTemplate
        self.xtreamStreamID = xtreamStreamID
    }
}

/// Builds timeshift / catch-up replay URLs for Xtream Codes (`tv_archive`)
/// and M3U (`catchup`, `catchup-days`, `catchup-source`, `tvg-rec`) streams.
enum IPTVCatchupURLBuilder {
    static let defaultDays = 7

    static func parseM3U(attributes: [String: String]) -> IPTVCatchupInfo? {
        let rawMode = attributes["catchup"]?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let rawTemplate = attributes["catchup-source"]?.trimmingCharacters(in: .whitespacesAndNewlines)
        let template = (rawTemplate?.isEmpty == false) ? rawTemplate : nil
        let days = parsePositiveInt(attributes["catchup-days"])
            ?? parsePositiveInt(attributes["tvg-rec"])
            ?? parsePositiveInt(attributes["timeshift"])
            ?? ((rawMode != nil || template != nil) ? defaultDays : nil)

        guard let days, days > 0 else { return nil }

        let mode: IPTVCatchupInfo.Mode
        switch rawMode {
        case "append":
            mode = .append
        case "shift", "timeshift":
            mode = .shift
        case "flussonic", "flussonic-hls", "flussonic-ts", "fs":
            mode = .flussonic
        case "default":
            mode = template != nil ? .defaultMode : .shift
        case "xtream", "xc":
            mode = .xtream
        case nil:
            mode = template != nil ? .custom : .shift
        default:
            mode = template != nil ? .custom : .shift
        }

        return IPTVCatchupInfo(
            mode: mode,
            days: days,
            sourceTemplate: template,
            xtreamStreamID: nil
        )
    }

    private static func parsePositiveInt(_ raw: String?) -> Int? {
        guard let trimmed = raw?.trimmingCharacters(in: .whitespacesAndNewlines),
              let value = Int(trimmed), value > 0 else { return nil }
        return value
    }
}
