import Foundation
import Security

/// A Usenet provider saved in Settings. The password lives in Keychain
/// (`UsenetCredentialStore`), never in UserDefaults or exports.
struct UsenetSavedServer: Codable, Identifiable, Equatable, Hashable {
    var id: String = UUID().uuidString
    var name: String
    var host: String
    var port: Int
    var useSSL: Bool
    var username: String
    var connections: Int
    var isEnabled: Bool = true
    /// 1 (first) to 5. Servers with the same priority share the articles; a lower priority
    /// only gets what the higher ones lack. nil in servers saved before there was this
    /// (`UsenetSettings.servers(store:)` fills it in).
    var priority: Int? = nil
    var lastSuccess: Date? = nil

    static func validHost(_ host: String) -> Bool {
        guard !host.isEmpty, host.utf8.count <= 253,
              host.range(of: #"^[A-Za-z0-9.-]+$"#, options: .regularExpression) != nil,
              !host.contains(".."), !host.hasPrefix("."), !host.hasSuffix(".") else { return false }
        return true
    }

    var displayName: String { name.isEmpty ? host : name }

    static let priorities = 1...5

    func config(password: String) -> UsenetServerConfig {
        UsenetServerConfig(
            host: host,
            port: port,
            useSSL: useSSL,
            username: username.isEmpty ? nil : username,
            password: password.isEmpty ? nil : password,
            maxConnections: connections,
            priority: priority.map { min(Self.priorities.upperBound, max(Self.priorities.lowerBound, $0)) }
        )
    }
}

/// Cancel only Usenet traffic, including a diagnostic that outlived its settings screen.
final class UsenetNetworkLifetime {
    private var observers: [NSObjectProtocol] = []

    init(cancel: @Sendable @escaping () -> Void) throws {
        for name in [UsenetSettings.disabled, ProfileSettings.activeProfileChangedNotification] {
            observers.append(NotificationCenter.default.addObserver(forName: name, object: nil, queue: nil) { _ in cancel() })
        }
        guard UsenetSettings.isEnabled(), !Task.isCancelled else { throw CancellationError() }
    }

    deinit { for observer in observers { NotificationCenter.default.removeObserver(observer) } }
}

enum UsenetSettings {
    // Local profile preference, deliberately outside the credential, preset and sync payloads.
    static let enabledKey = "nuvio.tv.settings.integrations.usenetEnabled"
    static let disabled = Notification.Name("nuvio.usenet.disabled")

    static func isIndexerPlugin(id: String, name: String) -> Bool {
        [id, name].contains { value in
            let normalized = value.lowercased().filter { $0.isLetter || $0.isNumber }
            return normalized.contains("usenetdirect") || normalized.hasPrefix("newznab") || normalized == "usenet"
        }
    }

    static func isEnabled(store: UserDefaults = ProfileSettings.current) -> Bool {
        store.object(forKey: enabledKey) as? Bool ?? true
    }

    @MainActor
    static func setEnabled(_ enabled: Bool, store: UserDefaults = ProfileSettings.current) {
        store.set(enabled, forKey: enabledKey)
        guard store === ProfileSettings.current else { return }
        if !enabled {
            NotificationCenter.default.post(name: disabled, object: nil)
            UsenetAvailabilityChecker.shared.cancelChecks()
            UsenetEngineManager.shared.disable()
        }
        StreamsRepository.shared.resetForProfileChange()
    }

    static func download(_ request: URLRequest) async throws -> (Data, URLResponse) {
        let session = URLSession(configuration: .ephemeral)
        defer { session.invalidateAndCancel() }
        let lifetime = try UsenetNetworkLifetime { session.invalidateAndCancel() }
        defer { withExtendedLifetime(lifetime) {} }
        return try await session.data(for: request)
    }

    static let serversKey = "nuvio.tv.settings.integrations.usenetServers"
    static let profileKey = "nuvio.tv.settings.integrations.usenetProfile"
    static let preferOwnServersKey = "nuvio.tv.settings.integrations.usenetPreferOwnServers"
    static let speedLimitKey = "nuvio.tv.settings.integrations.usenetSpeedLimit"
    /// Whether this profile keeps its Usenet settings, excluding passwords, in
    /// the Nuvio account. Absent until chosen on this device.
    static let syncToAccountKey = "nuvio.tv.settings.integrations.usenetSyncToAccount"
    /// Bumped when a password changes, which the server list alone doesn't show,
    /// so the account sync notices.
    static let credentialsRevisionKey = "nuvio.tv.settings.integrations.usenetCredentialsRevision"

    /// The keys whose changes the account sync watches.
    static let syncObservedKeys = [
        serversKey, profileKey, preferOwnServersKey, speedLimitKey, syncToAccountKey, credentialsRevisionKey,
    ]

    /// Nil: never chosen on this device, so the account's copy is left alone.
    static func syncChoice(store: UserDefaults = ProfileSettings.current) -> Bool? {
        store.object(forKey: syncToAccountKey) as? Bool
    }

    static func setSyncChoice(_ value: Bool, store: UserDefaults = ProfileSettings.current) {
        store.set(value, forKey: syncToAccountKey)
    }

    /// Speed cap choices in Mbit/s; 0 means no cap.
    static let speedLimitOptions = [0, 200, 100, 50, 25]

    static func speedLimitMbps(store: UserDefaults = ProfileSettings.current) -> Int {
        let value = store.integer(forKey: speedLimitKey)
        return speedLimitOptions.contains(value) ? value : 0
    }

    static func setSpeedLimitMbps(_ value: Int, store: UserDefaults = ProfileSettings.current) {
        store.set(speedLimitOptions.contains(value) ? value : 0, forKey: speedLimitKey)
    }

    /// Check Availability on Usenet: how many of the stream list's Usenet streams are checked
    /// by themselves when it opens (`UsenetAvailabilityChecker`). Off by default: each check
    /// downloads the stream's NZB, which counts against the indexer's API and download
    /// limits. Kept on this device only.
    static let autoCheckKey = "nuvio.tv.settings.integrations.usenetAutoCheck"
    /// 0: off, -1: all of them.
    static let autoCheckOptions = [0, 3, 5, 10, -1]

    static func autoCheckCount(store: UserDefaults = ProfileSettings.current) -> Int {
        let value = store.integer(forKey: autoCheckKey)
        return autoCheckOptions.contains(value) ? value : 0
    }

    static func setAutoCheckCount(_ value: Int, store: UserDefaults = ProfileSettings.current) {
        store.set(autoCheckOptions.contains(value) ? value : 0, forKey: autoCheckKey)
    }

    /// Played Releases First: Usenet streams that played on these servers lately go before
    /// the add-on's other streams in the list (`UsenetAvailabilityChecker.ordered`). Off by
    /// default; incomplete ones go last either way. Kept on this device only.
    static let playedFirstKey = "nuvio.tv.settings.integrations.usenetPlayedFirst"

    static func playedFirst(store: UserDefaults = ProfileSettings.current) -> Bool {
        store.bool(forKey: playedFirstKey)
    }

    static func setPlayedFirst(_ value: Bool, store: UserDefaults = ProfileSettings.current) {
        store.set(value, forKey: playedFirstKey)
    }

    /// Automatic Usenet Fallback: when an NZB fails during preparation or playback, try up to
    /// 5 following Usenet sources in displayed order (`UsenetFallbackSession`). Off by default.
    static let autoFallbackKey = "nuvio.tv.settings.integrations.usenetAutoFallback"

    static func autoFallback(store: UserDefaults = ProfileSettings.current) -> Bool {
        store.bool(forKey: autoFallbackKey)
    }

    static func setAutoFallback(_ value: Bool, store: UserDefaults = ProfileSettings.current) {
        store.set(value, forKey: autoFallbackKey)
    }

    static let pipelineKey = "nuvio.tv.settings.integrations.usenetPipeline"
    /// Read-ahead requests on one connection at once; 1 is off (the next one goes after the answer).
    static let pipelineOptions = [1, 2, 4]

    static func pipelineDepth(store: UserDefaults = ProfileSettings.current) -> Int {
        let value = store.integer(forKey: pipelineKey)
        return pipelineOptions.contains(value) ? value : 1
    }

    static func setPipelineDepth(_ value: Int, store: UserDefaults = ProfileSettings.current) {
        store.set(pipelineOptions.contains(value) ? value : 1, forKey: pipelineKey)
    }

    /// The saved servers in their saved order. One saved before servers had a priority gets the
    /// priority of its place in the list (the first 1, the second 2, …, 5 at most): until then
    /// each server only filled in what the ones before it lacked, and it still does.
    static func servers(store: UserDefaults = ProfileSettings.current) -> [UsenetSavedServer] {
        guard let data = store.data(forKey: serversKey),
              let servers = try? JSONDecoder().decode([UsenetSavedServer].self, from: data) else { return [] }
        return withPriorities(servers)
    }

    static func withPriorities(_ servers: [UsenetSavedServer]) -> [UsenetSavedServer] {
        servers.enumerated().map { index, server in
            var server = server
            if server.priority == nil {
                server.priority = min(UsenetSavedServer.priorities.upperBound, index + 1)
            }
            return server
        }
    }

    /// The priority a new server starts with: after every saved one (a backup), 1 for the first.
    static func newServerPriority(store: UserDefaults = ProfileSettings.current) -> Int {
        let highest = servers(store: store).compactMap(\.priority).max() ?? 0
        return min(UsenetSavedServer.priorities.upperBound, highest + 1)
    }

    /// Ordered by priority, the saved order within one priority.
    static func byPriority(_ servers: [UsenetSavedServer]) -> [UsenetSavedServer] {
        servers.enumerated()
            .sorted { ($0.element.priority ?? Int.max, $0.offset) < ($1.element.priority ?? Int.max, $1.offset) }
            .map(\.element)
    }

    static func setServers(_ servers: [UsenetSavedServer], store: UserDefaults = ProfileSettings.current) {
        store.set(try? JSONEncoder().encode(servers), forKey: serversKey)
        DispatchQueue.main.async { NotificationCenter.default.post(name: .usenetServersChanged, object: nil) }
    }

    @discardableResult
    static func upsert(_ server: UsenetSavedServer, password: String?, store: UserDefaults = ProfileSettings.current) -> Bool {
        var all = servers(store: store)
        var updated = server
        let scope = ProfileSettings.credentialScope(for: store)
        if let password {
            guard UsenetCredentialStore.save(password, forServerID: server.id, profileScope: scope) else { return false }
            store.set(store.integer(forKey: credentialsRevisionKey) &+ 1, forKey: credentialsRevisionKey)
            updated.lastSuccess = nil
        }
        if let index = all.firstIndex(where: { $0.id == server.id }) {
            if updated.host != all[index].host || updated.port != all[index].port ||
                updated.useSSL != all[index].useSSL || updated.username != all[index].username {
                updated.lastSuccess = nil
            }
            all[index] = updated
        } else {
            all.append(updated)
        }
        setServers(all, store: store)
        return true
    }

    @discardableResult
    static func remove(_ id: String, store: UserDefaults = ProfileSettings.current) -> Bool {
        guard UsenetCredentialStore.remove(forServerID: id, profileScope: ProfileSettings.credentialScope(for: store)) else {
            return false
        }
        setServers(servers(store: store).filter { $0.id != id }, store: store)
        return true
    }

    // Quick Setup and Settings share one server record. Remember which record
    // belongs to the preset so disconnect never deletes unrelated providers.
    private static let presetIDKey = "lantern.usenet.presetServerID"

    static func savePreset(user: String, password: String, profile: String, replacing: Bool) throws {
        let store = ProfileSettings.store(for: profile == "default" ? nil : profile)
        guard ProfileSettings.credentialScope(for: store) == profile else { throw NewsError.storage }
        let all = servers(store: store)
        let preset = store.string(forKey: presetIDKey)
        guard replacing || preset == nil else { return } // Including a previously deleted preset.
        let host = "news.newshosting.com"
        let matching = all.first { $0.host.lowercased() == host && $0.username == user }
        let previous = all.first { $0.id == preset && $0.host.lowercased() == host }
        var server = matching ?? previous ?? UsenetSavedServer(
            name: "Newshosting", host: host, port: 563, useSSL: true, username: user,
            connections: 5, priority: newServerPriority(store: store)
        )
        if replacing || matching == nil || UsenetCredentialStore.password(forServerID: server.id, profileScope: profile).isEmpty {
            server.username = user
            if replacing {
                server.isEnabled = true
                if !server.useSSL { server.port = 563; server.useSSL = true }
            }
            guard upsert(server, password: password, store: store) else { throw NewsError.storage }
        }
        store.set(server.id, forKey: presetIDKey)
    }

    static func removePreset(profile: String) throws {
        let store = ProfileSettings.store(for: profile == "default" ? nil : profile)
        guard ProfileSettings.credentialScope(for: store) == profile else { throw NewsError.storage }
        if let id = store.string(forKey: presetIDKey),
           servers(store: store).contains(where: { $0.id == id && $0.host.lowercased() == "news.newshosting.com" }),
           !remove(id, store: store) { throw NewsError.storage }
        store.set("", forKey: presetIDKey)
    }

    /// The enabled servers from Settings, by priority (the saved order within one).
    static func configuredServers(store: UserDefaults = ProfileSettings.current) -> [UsenetServerConfig] {
        byPriority(servers(store: store)).filter(\.isEnabled).map {
            $0.config(password: UsenetCredentialStore.password(forServerID: $0.id, profileScope: ProfileSettings.credentialScope(for: store)))
        }
    }

    static func profile(store: UserDefaults = ProfileSettings.current) -> UsenetMemoryProfile {
        store.string(forKey: profileKey).flatMap(UsenetMemoryProfile.init(rawValue:)) ?? .balanced
    }

    static func setProfile(_ profile: UsenetMemoryProfile, store: UserDefaults = ProfileSettings.current) {
        store.set(profile.rawValue, forKey: profileKey)
    }

    /// Read Ahead on Disk: on by default; off keeps the read-ahead in memory only (the
    /// performance profile's size).
    static let diskReadAheadKey = "nuvio.tv.settings.integrations.usenetDiskReadAhead"
    static let diskReadAheadSizeKey = "nuvio.tv.settings.integrations.usenetDiskReadAheadSize"
    /// How much of the disk a stream may use, in MB: most of it for reading ahead, the rest
    /// for what was played. The choices, or any size in the range typed in.
    static let diskReadAheadSizeOptions = [512, 1024, 2048, 4096, 8192]
    static let diskReadAheadSizeRangeMB = 256...65_536
    static let defaultDiskReadAheadSizeMB = 1024

    static func diskReadAhead(store: UserDefaults = ProfileSettings.current) -> Bool {
        store.object(forKey: diskReadAheadKey) == nil ? true : store.bool(forKey: diskReadAheadKey)
    }

    static func setDiskReadAhead(_ value: Bool, store: UserDefaults = ProfileSettings.current) {
        store.set(value, forKey: diskReadAheadKey)
    }

    static func diskReadAheadSizeMB(store: UserDefaults = ProfileSettings.current) -> Int {
        let value = store.integer(forKey: diskReadAheadSizeKey)
        return diskReadAheadSizeRangeMB.contains(value) ? value : defaultDiskReadAheadSizeMB
    }

    static func setDiskReadAheadSizeMB(_ value: Int, store: UserDefaults = ProfileSettings.current) {
        store.set(diskReadAheadSizeRangeMB.contains(value) ? value : defaultDiskReadAheadSizeMB, forKey: diskReadAheadSizeKey)
    }

    /// A size typed in GB ("3", "2.5", "2,5") in MB, within the range; nil when it isn't a number.
    static func diskReadAheadSizeMB(typedGB text: String) -> Int? {
        let cleaned = text.trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: ",", with: ".")
            .replacingOccurrences(of: "GB", with: "", options: .caseInsensitive)
            .trimmingCharacters(in: .whitespaces)
        guard let gigabytes = Double(cleaned), gigabytes.isFinite, gigabytes > 0 else { return nil }
        let megabytes = Int((gigabytes * 1024).rounded())
        return min(max(megabytes, diskReadAheadSizeRangeMB.lowerBound), diskReadAheadSizeRangeMB.upperBound)
    }

    /// A size in MB as GB for the field ("2.5").
    static func diskReadAheadGBText(_ megabytes: Int) -> String {
        let gigabytes = Double(megabytes) / 1024
        let rounded = (gigabytes * 100).rounded() / 100
        return rounded == rounded.rounded() ? String(Int(rounded)) : String(rounded)
    }

    /// The disk a stream may use, nil with Read Ahead on Disk off.
    static func diskReadAheadBytes(store: UserDefaults = ProfileSettings.current) -> Int64? {
        diskReadAhead(store: store) ? Int64(diskReadAheadSizeMB(store: store)) << 20 : nil
    }

    /// When on, your own servers are used even if the add-on sends its own.
    static func prefersOwnServers(store: UserDefaults = ProfileSettings.current) -> Bool {
        store.bool(forKey: preferOwnServersKey)
    }

    static func setPrefersOwnServers(_ value: Bool, store: UserDefaults = ProfileSettings.current) {
        store.set(value, forKey: preferOwnServersKey)
    }

    /// Servers for a stream: the add-on's (unless you prefer your own), then
    /// yours as the fallback for articles the first ones are missing.
    ///
    /// The add-on's servers without a priority come first, each in turn, as they always did.
    /// Those with one (`?priority=N` in their URL) join yours by priority, ahead of yours with
    /// the same one. `UsenetConnectionPool` lets neighbouring servers with the same priority
    /// share the articles.
    static func servers(for spec: UsenetStreamSpec, store: UserDefaults = ProfileSettings.current) -> [UsenetServerConfig] {
        guard isEnabled(store: store) else { return [] }
        if spec.nzbURL.scheme == "ember-nzb" { return configuredServers(store: store) }
        let own = configuredServers(store: store)
        if prefersOwnServers(store: store), !own.isEmpty { return own }
        return merged(addon: spec.servers, own: own)
    }

    static func merged(addon: [UsenetServerConfig], own: [UsenetServerConfig]) -> [UsenetServerConfig] {
        let ownAdded = own.filter { server in
            !addon.contains { $0.host == server.host && $0.username == server.username }
        }
        let ranked = (addon.filter { $0.priority != nil } + ownAdded).enumerated()
            .sorted { ($0.element.priority ?? Int.max, $0.offset) < ($1.element.priority ?? Int.max, $1.offset) }
            .map(\.element)
        return addon.filter { $0.priority == nil } + ranked
    }
}

extension Notification.Name {
    static let usenetServersChanged = Notification.Name("nuvio.usenet.serversChanged")
}

/// Device-local Usenet passwords, one per server per profile (same pattern as
/// `SMBCredentialStore`).
enum UsenetCredentialStore {
    private static let service = "com.nuvio.tv.usenet"

    static func password(forServerID id: String, profileScope: String = ProfileSettings.activeProfileScope) -> String {
        var query = keychainQuery(id, profileScope)
        query[kSecReturnData as String] = kCFBooleanTrue
        query[kSecMatchLimit as String] = kSecMatchLimitOne
        var item: CFTypeRef?
        guard SecItemCopyMatching(query as CFDictionary, &item) == errSecSuccess,
              let data = item as? Data else { return "" }
        return String(data: data, encoding: .utf8) ?? ""
    }

    @discardableResult
    static func save(_ password: String, forServerID id: String, profileScope: String = ProfileSettings.activeProfileScope) -> Bool {
        guard !password.isEmpty else { return remove(forServerID: id, profileScope: profileScope) }
        let data = Data(password.utf8)
        var add = keychainQuery(id, profileScope)
        add[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        add[kSecValueData as String] = data
        let status = SecItemAdd(add as CFDictionary, nil)
        if status == errSecDuplicateItem {
            return SecItemUpdate(keychainQuery(id, profileScope) as CFDictionary,
                                 [kSecValueData as String: data] as CFDictionary) == errSecSuccess
        }
        return status == errSecSuccess
    }

    @discardableResult
    static func remove(forServerID id: String, profileScope: String = ProfileSettings.activeProfileScope) -> Bool {
        let status = SecItemDelete(keychainQuery(id, profileScope) as CFDictionary)
        return status == errSecSuccess || status == errSecItemNotFound
    }

    private static func keychainQuery(_ id: String, _ profileScope: String) -> [String: Any] {
        [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: "\(id).\(profileScope)",
        ]
    }
}

/// Results are deliberately constructed here. Network errors and remote status
/// text can contain credentials and must never be displayed verbatim.
enum UsenetServiceCheck: Equatable, Sendable {
    case idle, testing, success(String), failure(String)

    var succeeded: Bool {
        if case .success = self { return true }
        return false
    }

    var message: String {
        switch self {
        case .idle: return ""
        case .testing: return "Testing…"
        case .success(let text), .failure(let text): return text
        }
    }

    static func provider(_ config: UsenetServerConfig,
                         connect: (UsenetServerConfig) async throws -> Void = open) async -> Self {
        do {
            try await connect(config)
            return .success(config.username == nil ? "Connected without login" : "Login OK")
        } catch let error as UsenetNNTPError {
            switch error {
            case .authenticationFailed(let code):
                return .failure("Login rejected (\(code)). Check your username and password.")
            case .badGreeting(let code):
                return .failure("Connection refused (\(code)). Check your account and connection limit.")
            case .timeout:
                return .failure("Connection timed out. Check the host, port and TLS.")
            case .protocolError:
                return .failure("Unexpected NNTP response. Check the host, port and TLS.")
            default:
                return .failure("Connection failed. Check the host, network, port and TLS.")
            }
        } catch {
            return .failure("Provider unavailable. Check your network and try again.")
        }
    }

    private static func open(_ config: UsenetServerConfig) async throws {
        let connection = UsenetNNTPConnection(config: config)
        do { try await connection.open() }
        catch { await connection.close(); throw error }
        await connection.close()
    }

    static func indexer(_ check: () async throws -> String) async -> Self {
        do { return .success(try await check()) }
        catch let error as NewsError { return .failure(error.rawValue) }
        catch { return .failure("Indexer unavailable. Check the endpoint and try again.") }
    }
}
