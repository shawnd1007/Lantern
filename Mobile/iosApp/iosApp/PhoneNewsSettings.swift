import SwiftUI
import Security
import ComposeApp

// Adapt the shared Quick Setup store to Mobile's account + profile identity.
enum ProfileSettings {
    static var activeProfileScope: String { EmberSources.shared.profile }
    static func store(for profile: String?) -> String { profile ?? "default" }
}

struct PhoneNewsServer: Codable, Identifiable, Sendable {
    var id = UUID()
    var host = "news.newshosting.com"
    var port: UInt16 = 563
    var user = ""
    var password = ""
    var enabled = true
    var preset = false

    func validate() throws {
        guard port > 0, !host.isEmpty, host.utf8.count < 254,
              host.range(of: #"^[A-Za-z0-9.-]+$"#, options: .regularExpression) != nil,
              [user, password].allSatisfy({ (1...480).contains($0.utf8.count) &&
                  $0.rangeOfCharacter(from: .controlCharacters) == nil }) else { throw NewsError.invalid }
    }

    func test() async throws {
        try validate()
        try await Task.detached {
            let socket = NewsConnection(server: self)
            defer { socket.close() }
            try socket.login(server: self)
        }.value
    }
}

enum UsenetSettings {
    private static func query(_ profile: String) -> Object {
        var q = QuickSetup.query(profile)
        q[kSecAttrService as String] = "lantern.ios.usenet.servers"
        return q
    }
    static func servers(_ profile: String) throws -> [PhoneNewsServer] {
        guard !profile.isEmpty else { throw NewsError.storage }
        var q = query(profile)
        q[kSecReturnData as String] = true
        var result: CFTypeRef?
        let status = SecItemCopyMatching(q as CFDictionary, &result)
        if status == errSecItemNotFound { return [] }
        guard status == errSecSuccess, let data = result as? Data else { throw NewsError.storage }
        return try JSONDecoder().decode([PhoneNewsServer].self, from: data)
    }
    static func configuredServers(store: String) -> [PhoneNewsServer] {
        (try? servers(store).filter(\.enabled)) ?? []
    }
    static func save(_ servers: [PhoneNewsServer], profile: String) throws {
        guard !profile.isEmpty else { throw NewsError.storage }
        for server in servers { try server.validate() }
        let q = query(profile)
        let update: Object = [kSecValueData as String: try JSONEncoder().encode(servers),
                              kSecAttrAccessible as String: kSecAttrAccessibleWhenUnlockedThisDeviceOnly]
        var status = SecItemUpdate(q as CFDictionary, update as CFDictionary)
        if status == errSecItemNotFound {
            status = SecItemAdd(q.merging(update) { _, v in v } as CFDictionary, nil)
        }
        guard status == errSecSuccess else { throw NewsError.storage }
    }
    static func savePreset(user: String, password: String, profile: String, replacing: Bool) throws {
        var entries = try servers(profile)
        if let i = entries.firstIndex(where: \.preset) {
            guard replacing else { return }
            entries.remove(at: i)
        }
        entries.insert(PhoneNewsServer(user: user, password: password, preset: true), at: 0)
        try save(entries, profile: profile)
    }
    static func removePreset(profile: String) throws {
        try save(servers(profile).filter { !$0.preset }, profile: profile)
    }
}

struct PhoneNewsSettings: View {
    let profile: String
    let onChange: (Bool) async -> Bool
    @State private var servers = [PhoneNewsServer]()
    @State private var indexers = [NewsIndexer]()
    @State private var status = ""
    @State private var testing = false

    var body: some View {
        Form {
            Section("Servers · TLS") {
                ForEach($servers) { $server in
                    DisclosureGroup(server.host.isEmpty ? "New server" : server.host) {
                        Toggle("Enabled", isOn: $server.enabled)
                        TextField("Host", text: $server.host).disabled(server.preset)
                        TextField("Port", value: $server.port, format: .number.grouping(.never))
                            .keyboardType(.numberPad)
                        SecureField("Username", text: $server.user)
                        SecureField("Password", text: $server.password)
                        Button("Test login") {
                            let entry = server
                            test { try await entry.test(); return "Server accepted the login." }
                        }
                        Button("Remove server", role: .destructive) { servers.removeAll { $0.id == server.id } }
                    }
                }
                Button("Add server") { servers.append(PhoneNewsServer(host: "")) }
            }
            Section("Newznab indexers") {
                ForEach($indexers) { $entry in
                    DisclosureGroup(entry.name.isEmpty ? "New indexer" : entry.name) {
                        Toggle("Enabled", isOn: $entry.enabled)
                        TextField("Name", text: $entry.name)
                        TextField("HTTPS API endpoint", text: $entry.endpoint).keyboardType(.URL)
                        SecureField("API key", text: $entry.apiKey)
                        Button("Test search") {
                            let snapshot = entry
                            test { try await snapshot.check() }
                        }
                        Button("Remove indexer", role: .destructive) { indexers.removeAll { $0.id == entry.id } }
                    }
                }
                Button("Add indexer") { indexers.append(NewsIndexer(name: "", endpoint: "")) }
            }
            Section {
                if testing { ProgressView() }
                if !status.isEmpty { Text(status) }
                Button("Save for this profile") { save() }
            } footer: {
                Text("Changes, including removals, take effect when saved. Credentials stay in this iPhone’s Keychain.")
            }
        }
        .disabled(testing)
        .navigationTitle("Usenet")
        .autocorrectionDisabled()
        .textInputAutocapitalization(.never)
        .onAppear {
            do {
                indexers = try NewsAccount.indexers(profile)
                servers = try UsenetSettings.servers(profile)
            } catch { status = NewsError.storage.rawValue }
        }
    }
    private func test(_ check: @escaping () async throws -> String) {
        testing = true
        status = "Testing…"
        Task {
            defer { testing = false }
            do { status = try await check() }
            catch { status = (error as? NewsError)?.rawValue ?? "Connection failed." }
        }
    }
    private func save() {
        guard profile == ProfileSettings.activeProfileScope else { return }
        do {
            for entry in indexers { try entry.validate() }
            let previous = try UsenetSettings.servers(profile)
            try UsenetSettings.save(servers, profile: profile)
            do { try NewsAccount.saveIndexers(indexers, profile: profile) }
            catch {
                try UsenetSettings.save(previous, profile: profile)
                throw error
            }
            status = "Saved"
            Task { _ = await onChange(indexers.contains(where: \.enabled)) }
        } catch { status = (error as? NewsError)?.rawValue ?? NewsError.storage.rawValue }
    }
}
