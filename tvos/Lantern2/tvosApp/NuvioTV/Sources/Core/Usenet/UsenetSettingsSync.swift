import Foundation

/// Opt-in profile sync carries provider settings. New exports omit passwords.
/// Existing payloads with passwords are still imported into the local Keychain.
enum UsenetSettingsSync {
    static let featureKey = "tvos_usenet_settings"

    private enum Key {
        static let enabled = "enabled"
        static let servers = "servers"
        static let profile = "profile"
        static let preferOwnServers = "preferOwnServers"
        static let speedLimitMbps = "speedLimitMbps"
    }

    private enum ServerKey {
        static let id = "id"
        static let name = "name"
        static let host = "host"
        static let port = "port"
        static let useSSL = "useSSL"
        static let username = "username"
        static let password = "password"
        static let connections = "connections"
        static let isEnabled = "isEnabled"
        static let priority = "priority"
    }

    /// The feature to write. Never chosen: the account's copy unchanged (nil
    /// when there is none). Off: only the choice. On: everything.
    static func export(
        store: UserDefaults,
        existing: [String: Any]?,
        password _: (String) -> String
    ) -> [String: Any]? {
        switch UsenetSettings.syncChoice(store: store) {
        case nil:
            guard var copy = existing else { return nil }
            if var rows = copy[Key.servers] as? [[String: Any]] {
                for index in rows.indices { rows[index].removeValue(forKey: ServerKey.password) }
                copy[Key.servers] = rows
            }
            return copy
        case false?:
            return [Key.enabled: false]
        case true?:
            let servers: [[String: Any]] = UsenetSettings.servers(store: store).filter {
                UsenetSavedServer.validHost($0.host)
            }.map { server in
                var entry: [String: Any] = [
                    ServerKey.id: server.id,
                    ServerKey.name: server.name,
                    ServerKey.host: server.host,
                    ServerKey.port: server.port,
                    ServerKey.useSSL: server.useSSL,
                    ServerKey.username: server.username,
                    ServerKey.connections: server.connections,
                    ServerKey.isEnabled: server.isEnabled,
                ]
                if let priority = server.priority { entry[ServerKey.priority] = priority }
                return entry
            }
            return [
                Key.enabled: true,
                Key.servers: servers,
                Key.profile: UsenetSettings.profile(store: store).rawValue,
                Key.preferOwnServers: UsenetSettings.prefersOwnServers(store: store),
                Key.speedLimitMbps: UsenetSettings.speedLimitMbps(store: store),
            ]
        }
    }

    /// Preserve local credentials only for unchanged connections. Never send a
    /// saved password to a new host supplied by an incoming settings update.
    static func importPayload(
        _ remote: [String: Any]?,
        store: UserDefaults,
        savePassword: (_ password: String, _ serverID: String) -> Void,
        removePassword: (_ serverID: String) -> Void
    ) {
        guard let remote, let enabled = remote[Key.enabled] as? Bool else { return }
        guard enabled else {
            UsenetSettings.setSyncChoice(false, store: store)
            return
        }
        guard let rawServers = remote[Key.servers] as? [[String: Any]] else { return }
        let servers = rawServers.compactMap(server(from:))
        let local = UsenetSettings.servers(store: store)
        for previous in local where !servers.contains(where: { $0.server.id == previous.id }) {
            removePassword(previous.id)
        }
        var updated: [UsenetSavedServer] = []
        for (incoming, password) in servers {
            var server = incoming
            let old = local.first(where: { $0.id == incoming.id })
            if let password {
                if password.isEmpty { removePassword(incoming.id) }
                else { savePassword(password, incoming.id) }
            } else if let old {
                if old.host == server.host && old.port == server.port &&
                    old.useSSL == server.useSSL && old.username == server.username {
                    server.lastSuccess = old.lastSuccess
                } else {
                    removePassword(server.id)
                }
            }
            updated.append(server)
        }
        store.set(try? JSONEncoder().encode(updated), forKey: UsenetSettings.serversKey)
        if let profile = (remote[Key.profile] as? String).flatMap(UsenetMemoryProfile.init(rawValue:)) {
            UsenetSettings.setProfile(profile, store: store)
        }
        if let prefersOwn = remote[Key.preferOwnServers] as? Bool {
            UsenetSettings.setPrefersOwnServers(prefersOwn, store: store)
        }
        if let speedLimit = remote[Key.speedLimitMbps] as? Int {
            UsenetSettings.setSpeedLimitMbps(speedLimit, store: store)
        }
        UsenetSettings.setSyncChoice(true, store: store)
        // Settings listens on the main thread; the pull runs off it.
        DispatchQueue.main.async {
            NotificationCenter.default.post(name: .usenetServersChanged, object: nil)
        }
    }

    private static func server(from raw: [String: Any]) -> (server: UsenetSavedServer, password: String?)? {
        guard let id = raw[ServerKey.id] as? String, !id.isEmpty,
              let host = raw[ServerKey.host] as? String, UsenetSavedServer.validHost(host),
              let port = raw[ServerKey.port] as? Int, (1...65535).contains(port) else { return nil }
        let server = UsenetSavedServer(
            id: id,
            name: raw[ServerKey.name] as? String ?? "",
            host: host,
            port: port,
            useSSL: raw[ServerKey.useSSL] as? Bool ?? true,
            username: raw[ServerKey.username] as? String ?? "",
            connections: raw[ServerKey.connections] as? Int ?? 10,
            isEnabled: raw[ServerKey.isEnabled] as? Bool ?? true,
            // A copy from a version before priorities has none: the list order gives it.
            priority: (raw[ServerKey.priority] as? Int).map {
                min(UsenetSavedServer.priorities.upperBound, max(UsenetSavedServer.priorities.lowerBound, $0))
            }
        )
        return (server, raw[ServerKey.password] as? String)
    }
}
