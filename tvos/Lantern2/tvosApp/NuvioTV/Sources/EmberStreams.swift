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
                // TorBox redirects may contain signed paths even without a literal
                // account key. Keep them in the same profile-only memory store.
                target = provider == .torbox || row["localPlayerOnly"] as? Bool == true
                    ? LocalPlaybackLink.store(url, profile: profile)
                    : url.absoluteString
            }
            return NuvioStream(url: target, name: row.field("name"), description: row.field("title", "description"),
                               addonName: rawValue, filename: hints?["filename"] as? String,
                               videoSize: (hints?["videoSize"] as? NSNumber)?.int64Value,
                               httpHeaders: Self.playbackHeaders(hints))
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

    // Only normal playback hints can leave the managed provider adapter.
    // Never forward cookies, authorization, or a URL with a signed path/query.
    private static func playbackHeaders(_ hints: Object?) -> [String: String]? {
        guard let proxy = hints?["proxyHeaders"] as? Object,
              let request = proxy["request"] as? Object else { return nil }
        var headers: [String: String] = [:]
        for (name, raw) in request {
            guard let value = raw as? String, !value.isEmpty, value.utf8.count <= 1024,
                  value.rangeOfCharacter(from: .controlCharacters) == nil else { continue }
            switch name.lowercased() {
            case "user-agent":
                headers["User-Agent"] = value
            case "referer", "origin":
                guard let url = URL(string: value), url.scheme == "https", url.host != nil,
                      url.user == nil, url.password == nil, url.query == nil, url.fragment == nil,
                      url.path.isEmpty || url.path == "/" else { continue }
                headers[name.lowercased() == "origin" ? "Origin" : "Referer"] = value
            default: continue
            }
        }
        return headers.isEmpty ? nil : headers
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

    static func isTicket(_ address: String?) -> Bool {
        guard let address, address.contains(domain) else { return false }
        return URL(string: address)?.host == domain
    }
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

// Hosted Quick Setup is independent of the optional on-device Node server.
extension QuickSetup {
    private static func discoveryConfiguration(key: String, provider: Provider) -> Object {
        // Store alone can only match files already in the account. Torz looks up
        // the selected title, using the same provider and no direct P2P links.
        let presets: [Object] = [
            ["type": "stremthruStore", "instanceId": "lantern-library", "enabled": true,
             "options": ["name": "Debrid Library", "resources": ["stream", "catalog", "meta"], "timeout": 7000]],
            ["type": "stremthruTorz", "instanceId": "lantern-discovery", "enabled": true,
             "options": ["name": "StremThru Torz", "services": [provider.rawValue],
                         "resources": ["stream"], "includeP2P": false, "timeout": 7000]]
        ]
        let config: Object = [
            "services": [["id": provider.rawValue, "enabled": true, "credentials": ["apiKey": key]]],
            "presets": presets, "formatter": ["id": "prism"],
            "sortCriteria": ["global": [["key": "cached", "direction": "desc"]]]
        ]
        return ["config": config, "password": UUID().uuidString + UUID().uuidString]
    }

    static func provisionTV(key: String, provider: Provider, previous: Self?, existing: Self?,
                            request: Request) async throws -> Result {
        let torrentAlias = provider == .torbox ? torboxTorrent : torrent
        let libraryAlias = provider == .torbox ? torboxLibrary : aio
        var next = existing ?? Self(key: key, service: provider)
        var ready = [String]()
        func finish(_ diagnostic: String? = nil) -> Result {
            next.installed = provider.aliases.filter { ready.contains($0) || existing?.installed.contains($0) == true }
            if let previous, previous.provider == provider, previous.key != key,
               !Set(previous.installed).isSubset(of: next.installed) {
                return Result(config: previous, ready: [], diagnostic: "The new key could not restore every add-on. Your old connection is unchanged. Retry later.", pendingConfig: next.pendingLibraryPath == nil ? nil : next)
            }
            return Result(config: next, ready: ready, diagnostic: diagnostic, pendingConfig: next.pendingLibraryPath == nil ? nil : next)
        }

        try Task.checkCancellation()
        if let base = next.base(torrentAlias) {
            let (status, manifest) = await request(base + "manifest.json", nil, nil)
            try Task.checkCancellation()
            if status == 200 && valid(manifest, torrentAlias) { ready.append(torrentAlias) }
        }

        // Retry a pending manifest without duplicating a hosted account. Only
        // replace a saved path on explicit rejection, never on network failure.
        var path = next.pendingLibraryPath ?? (next.discoveryEnabled == true ? next.libraryPath : nil)
        for _ in 0..<2 {
            let creating = path == nil
            if creating {
                let (code, response) = await request(hosted + "/api/v1/user", nil,
                                                    discoveryConfiguration(key: key, provider: provider))
                try Task.checkCancellation()
                guard (200..<300).contains(code), response["success"] as? Bool == true,
                      let data = response["data"] as? Object, let id = UUID(uuidString: data.string("uuid")),
                      (1...4096).contains(data.string("encryptedPassword").utf8.count),
                      let encoded = data.string("encryptedPassword").addingPercentEncoding(withAllowedCharacters: .alphanumerics)
                else { return finish(aioFailure("configuration", code)) }
                path = id.uuidString.lowercased() + "/" + encoded
            }
            guard let candidatePath = path else { break }
            var candidate = next
            candidate.libraryPath = candidatePath
            guard let base = candidate.base(libraryAlias) else { break }
            let (code, manifest) = await request(base + "manifest.json", nil, nil)
            try Task.checkCancellation()
            // An unconfigured ElfHosted manifest also returns HTTP 200.
            let needsSetup = (manifest["behaviorHints"] as? Object)?["configurationRequired"] as? Bool == true
            if !creating && ([401, 403, 404, 410].contains(code) || (code == 200 && needsSetup)) {
                path = nil
                next.pendingLibraryPath = nil
                continue
            }
            guard code == 200, !needsSetup, valid(manifest, libraryAlias) else {
                if candidatePath != next.libraryPath { next.pendingLibraryPath = candidatePath }
                return finish(aioFailure("manifest", code))
            }
            // Exercise the same managed adapter as Sources. Never open a result,
            // start a download, send viewing history or surface upstream text.
            let probe = "stream/movie/tt0012349.json" // The Kid (1921)
            let (status, response) = await request(base + probe, nil, nil)
            try Task.checkCancellation()
            if !creating && [401, 403, 410].contains(status) {
                path = nil
                next.pendingLibraryPath = nil
                continue
            }
            let rows = candidate.sanitizedResponse(libraryAlias, path: probe, status: status, data: response)
            guard let streams = rows["streams"] as? [Object] else {
                if candidatePath != next.libraryPath { next.pendingLibraryPath = candidatePath }
                return finish(aioFailure("discovery", status))
            }
            let usable = streams.contains { row in
                guard let url = URL(string: row.string("url")) else { return false }
                return url.scheme == "https" && url.host != nil && url.user == nil && url.password == nil
            }
            if !usable {
                if candidatePath != next.libraryPath { next.pendingLibraryPath = candidatePath }
                return finish("AIOStreams responded but no playable sample link was verified. Retry or test another title later.")
            }
            next.libraryPath = candidatePath
            next.pendingLibraryPath = nil
            next.discoveryEnabled = true
            ready.append(libraryAlias)
            return finish()
        }
        return finish("AIOStreams setup failed. Retry later.")
    }

    private static func aioFailure(_ stage: String, _ code: Int) -> String {
        let detail = code == 0 ? "no response" : "HTTP \(code)"
        return "AIOStreams \(stage) failed (\(detail)). " + (code == 429 ? "Wait before retrying." : "Check your connection and retry.")
    }
}
import CryptoKit
import CommonCrypto

enum HouseholdCode {
    static func key(_ code: String, salt: Data) throws -> SymmetricKey {
        guard code.utf8.count == 4, code.utf8.allSatisfy({ (48...57).contains($0) }),
              salt.count == 16 else { throw CocoaError(.fileReadCorruptFile) }
        var bytes = [UInt8](repeating: 0, count: 32)
        let result = salt.withUnsafeBytes { raw in
            CCKeyDerivationPBKDF(CCPBKDFAlgorithm(kCCPBKDF2), code, 4,
                raw.bindMemory(to: UInt8.self).baseAddress, salt.count,
                CCPseudoRandomAlgorithm(kCCPRFHmacAlgSHA256), 600_000, &bytes, 32)
        }
        guard result == kCCSuccess else { throw CocoaError(.fileReadUnknown) }
        return SymmetricKey(data: bytes)
    }
}

/// The optional resource is supplied only by the internal archive process.
/// A short code selects a household. It cannot secure a publicly distributed binary.
struct HouseholdBundle: Decodable {
    let salt: Data
    let accounts: [Data]
    let guideKey: Data
    let guide: Data
    static let url = Bundle.main.url(forResource: "Household", withExtension: "json")
    static let current: Self? = {
        guard let url, let data = try? Data(contentsOf: url) else { return nil }
        return try? JSONDecoder().decode(Self.self, from: data)
    }()

    func lineup() throws -> LanternLineup {
        let box = try AES.GCM.SealedBox(combined: guide)
        return try LanternLineup.decode(AES.GCM.open(box, using: SymmetricKey(data: guideKey)))
    }

    func select(_ code: String) throws -> HouseholdAccount {
        let key = try HouseholdCode.key(code, salt: salt)
        for data in accounts {
            let box = try AES.GCM.SealedBox(combined: data)
            if let bytes = try? AES.GCM.open(box, using: key) {
                return try JSONDecoder().decode(HouseholdAccount.self, from: bytes)
            }
        }
        throw QuickSetup.SetupError.invalid
    }
}

struct HouseholdAccount: Codable {
    let debrid: String
    let torbox: String
    let news: NewsAccount

    @MainActor func install(profile: String) throws {
        guard profile == ProfileSettings.activeProfileScope, !profile.isEmpty,
              LanternLineup.bundled != nil else { throw NewsError.storage }
        try news.validate()
        let providers = try QuickSetup.Provider.allCases.map { provider in
            let key = try QuickSetup.validatedKey(provider == .torbox ? torbox : debrid, provider: provider)
            let saved = try QuickSetup.read(profile, provider: provider)
            var config = saved.flatMap { $0.key == key ? $0 : nil } ?? QuickSetup(key: key, service: provider)
            let alias = provider == .torbox ? QuickSetup.torboxTorrent : QuickSetup.torrent
            if !config.installed.contains(alias) { config.installed.insert(alias, at: 0) }
            return (provider, config)
        }
        try NewsAccount.save(news, profile)
        for (provider, config) in providers {
            try QuickSetup.save(nil, profile, provider: provider, pending: true)
            try QuickSetup.save(config, profile, provider: provider)
            guard try QuickSetup.read(profile, provider: provider)?.key == config.key else { throw NewsError.storage }
        }
        UsenetSettings.setEnabled(true)
        let sources = ManagedSource.enabled(for: profile)
        guard sources.contains(.torrent), sources.contains(.torboxTorrent), sources.contains(.news)
        else { throw NewsError.storage }
        var rows = TVAddonRegistry.reconcile(CinemetaCatalogRepository.configuredStreamAddonPreferences,
            installed: sources, includeCatalog: !ProfileSettings.current.bool(forKey: SettingsKey.cinemetaDisabled),
            removeMissing: true)
        for index in rows.indices where [QuickSetup.torrent, QuickSetup.torboxTorrent, NewsAccount.alias].contains(rows[index].url) {
            rows[index].enabled = true
        }
        CinemetaCatalogRepository.setConfiguredStreamAddonPreferences(rows)
        LocalPlaybackLink.clear()
        StreamsRepository.shared.resetForProfileChange()
    }
}

import SwiftUI

struct HouseholdSetupView: View {
    let profile: String
    let completed: () -> Void
    @State private var code = ""
    @State private var message = ""
    @State private var working = false

    var body: some View {
        VStack(spacing: 26) {
            Image(systemName: "lock.rectangle").font(.system(size: 60)).foregroundStyle(.orange)
            Text("Set up Lantern").font(.title.bold())
            Text("Enter the four-digit code for this profile.")
            SecureField("Setup code", text: $code)
                .keyboardType(.numberPad)
                .onChange(of: code) { _, value in
                    code = String(value.filter { $0.isASCII && $0.isNumber }.prefix(4))
                }
            Button(working ? "Setting up…" : "Continue") {
                working = true
                let input = code
                code = ""
                Task { @MainActor in
                    defer { working = false }
                    do {
                        guard let bundle = HouseholdBundle.current else { throw NewsError.storage }
                        let account = try await Task.detached { try bundle.select(input) }.value
                        try account.install(profile: profile)
                        completed()
                    } catch QuickSetup.SetupError.invalid {
                        message = "Incorrect code. Try again."
                    } catch {
                        message = "Setup couldn’t finish. Enter your code to retry."
                    }
                }
            }.disabled(working || code.count != 4)
            Text(message).foregroundStyle(.orange)
        }
        .frame(width: 760)
        .padding(60)
        .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 40))
    }
}
