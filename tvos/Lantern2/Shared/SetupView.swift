import SwiftUI

struct SetupView: View {
    let profile: String
    var onChange: (Bool) async -> Bool
    @State private var choice = "Real-Debrid"
    @State private var key = ""
    @State private var account = NewsAccount()
    @State private var status = ""
    @State private var busy = false
    @State private var hasDebrid = false
    @State private var hasNews = false
    @State private var missing = [String]()
    @State private var confirming = false
    @State private var operation: Task<Void, Never>?

    var body: some View {
        Form {
            Section {
                Picker("Connection", selection: $choice) {
                    ForEach(["Real-Debrid", "Usenet", "Both"], id: \.self) { Text($0) }
                }
                if choice != "Usenet" {
                    SecureField("Real-Debrid API key", text: $key)
                    Text("Adds AIOMetadata and Cinemeta for titles, plus Torrentio RD and AIOStreams for playback. Your key is shared with Real-Debrid, Torrentio and hosted AIOStreams.")
                        .font(.footnote).foregroundStyle(.secondary)
                }
                if choice != "Real-Debrid" {
                    SecureField("Newshosting username", text: $account.user)
                    SecureField("Newshosting password", text: $account.password)
                    SecureField("DrunkenSlug API key", text: $account.apiKey)
                }
                Button {
                    busy = true
                    status = "Testing connection…"
                    operation = Task { await connect() }
                } label: {
                    Label("Connect and install add-ons", systemImage: "bolt.fill")
                }
                if !missing.isEmpty && choice == "Real-Debrid" && key.isEmpty {
                    Button("Retry " + missing.joined(separator: " and ") + " with saved key") {
                        busy = true
                        status = "Checking providers…"
                        operation = Task { await connect(useSavedKey: true) }
                    }
                }
                if !status.isEmpty { Text(status).font(.callout) }
            } header: {
                #if os(tvOS)
                Text("Quick Setup")
                #else
                Text("Sources for this profile")
                #endif
            } footer: {
                Text("Setup creates a separate AIOMetadata configuration without your service keys. Keys stay in this device’s Keychain. You can disconnect a source here at any time.")
            }
            #if os(iOS)
            Section {
                NavigationLink("Usenet servers and indexers") {
                    PhoneNewsSettings(profile: profile, onChange: onChange)
                }
            }
            #endif
            if hasDebrid || hasNews {
                Section("On this device") {
                    if hasDebrid { Label("Real-Debrid", systemImage: "checkmark.circle.fill") }
                    if hasNews { Label("Usenet", systemImage: "checkmark.circle.fill") }
                    Button("Disconnect preset…", role: .destructive) { confirming = true }
                        .confirmationDialog("Remove saved credentials?", isPresented: $confirming) {
                            if hasDebrid { Button("Disconnect Real-Debrid", role: .destructive) { remove(true) } }
                            if hasNews { Button("Remove all indexers and disconnect the preset server", role: .destructive) { remove(false) } }
                        }
                }
            }
        }
        .textInputAutocapitalization(.never).autocorrectionDisabled()
        .disabled(busy)
        .onAppear(perform: refresh)
        .onChange(of: choice) { _, _ in status = "" }
        .onDisappear { operation?.cancel() }
        .navigationTitle("Quick Setup")
    }

    private func refresh() {
        let config = try? QuickSetup.read(profile)
        hasDebrid = config != nil
        missing = config.map { saved in
            [ManagedSource.torrent, .library].filter { !saved.installed.contains($0.alias) }.map(\.rawValue)
        } ?? []
        hasNews = (try? NewsAccount.isEnabled(profile)) == true
    }

    private func remove(_ debrid: Bool) {
        do {
            if debrid { try QuickSetup.save(nil, profile) }
            else { try NewsAccount.save(nil, profile) }
            status = "Disconnected"
            refresh()
            Task { _ = await onChange(false) }
        } catch { status = "Couldn’t remove credentials. Please try again." }
    }

    @MainActor private func connect(useSavedKey: Bool = false) async {
        defer { busy = false }
        var result = [String]()
        do {
            if choice != "Real-Debrid" { try account.validate() }
            if choice != "Usenet" {
                let previous = try QuickSetup.read(profile)
                let input = useSavedKey ? (previous?.key ?? "") : key
                let setup = try await QuickSetup.configure(input, consent: true, previous: previous, request: QuickSetup.send)
                try Task.checkCancellation()
                guard !setup.ready.isEmpty else {
                    result.append("Torrentio RD and AIOStreams were unavailable. No changes were made.")
                    status = result.joined(separator: " · ")
                    return
                }
                var config = setup.config
                // A transient outage on retry must not remove a working add-on.
                let keep = previous?.key == config.key ? (previous?.installed ?? []) : []
                config.installed = QuickSetup.aliases.filter { setup.ready.contains($0) || keep.contains($0) }
                try QuickSetup.save(config, profile)
                key = ""
                refresh()
                status = "Installing add-ons…"
                let metadata = await onChange(true)
                let names = [ManagedSource.torrent, .library].filter { config.installed.contains($0.alias) }.map(\.rawValue)
                result.append("Installed " + ((metadata ? ["AIOMetadata", "Cinemeta"] : ["Cinemeta"]) + names).joined(separator: ", "))
                if !metadata { result.append("AIOMetadata unavailable") }
                if !missing.isEmpty { result.append(missing.joined(separator: ", ") + " unavailable") }
            }
            if choice != "Real-Debrid" {
                try await account.check()
                try Task.checkCancellation()
                try NewsAccount.save(account, profile)
                account = NewsAccount()
                refresh()
                let metadata = await onChange(true)
                result.append(metadata ? "Installed AIOMetadata, Cinemeta and Usenet" : "Installed Cinemeta and Usenet · AIOMetadata unavailable")
            }
        } catch let error as QuickSetup.SetupError { result.append(error.rawValue) }
        catch let error as NewsError { result.append(error.rawValue) }
        catch is CancellationError { return }
        catch { result.append("Couldn’t save this connection. Please try again.") }
        status = result.joined(separator: " · ")
    }
}

enum ManagedSource: String, CaseIterable {
    case torrent = "Torrentio RD"
    case library = "AIOStreams"
    case news = "Usenet"

    var alias: String {
        switch self {
        case .torrent: return QuickSetup.torrent
        case .library: return QuickSetup.aio
        case .news: return NewsAccount.alias
        }
    }

    static func enabled(for profile: String) -> [Self] {
        let installed = (try? QuickSetup.read(profile))?.installed ?? []
        // Keep a failing account visible so the picker can explain a Keychain error.
        let news: Bool
        do { news = try NewsAccount.isEnabled(profile) }
        catch { news = true }
        return allCases.filter { $0 == .news ? news : installed.contains($0.alias) }
    }

    func uninstall(profile: String) throws {
        if self == .news {
            try NewsAccount.save(nil, profile)
        } else if var config = try QuickSetup.read(profile) {
            config.installed.removeAll { $0 == alias }
            if self == .library { config.libraryPath = nil }
            try QuickSetup.save(config.installed.isEmpty ? nil : config, profile)
        }
    }

    func discover(type: String, video: String, profile: String) async -> NewsDiscovery {
        if self == .news { return await NewsAccount.discover(video, profile: profile) }
        let config: QuickSetup
        do {
            guard let saved = try QuickSetup.read(profile), saved.installed.contains(alias) else {
                return NewsDiscovery(rows: [], rawCount: 0, diagnostic: "Reconnect in Quick Setup.", state: .skipped)
            }
            config = saved
        } catch {
            return NewsDiscovery(rows: [], rawCount: 0, diagnostic: "Could not read this profile’s connection.", state: .error)
        }
        #if targetEnvironment(simulator)
        if config.key == "simulator-fixture" {
            return NewsDiscovery(rows: [], rawCount: 0, diagnostic: nil, state: .empty)
        }
        #endif
        let addon = Addon(url: alias, manifest: [:], managed: config)
        return Self.debridResult(await addon.request("stream", type, video))
    }

    static func debridResult(_ response: Object) -> NewsDiscovery {
        guard let rows = response["streams"] as? [Object] else {
            let message: String
            switch response["status"] as? Int ?? 0 {
            case 401, 403: message = "Authentication failed. Reconnect in Quick Setup."
            case 429: message = "Request limit reached. Try again later."
            case 200...299: message = "The provider returned an unsupported response."
            default: message = "Could not reach the provider. Refresh to retry."
            }
            return NewsDiscovery(rows: [], rawCount: 0, diagnostic: message, state: .error)
        }
        let count = response["rawCount"] as? Int ?? rows.count
        if count > 0 && rows.isEmpty {
            return NewsDiscovery(rows: [], rawCount: count, diagnostic: "No usable links in the response.", state: .error)
        }
        return NewsDiscovery(rows: rows, rawCount: count, diagnostic: nil, state: rows.isEmpty ? .empty : .success)
    }
}
