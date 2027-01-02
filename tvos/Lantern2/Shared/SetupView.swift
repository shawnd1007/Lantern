import SwiftUI

struct SetupView: View {
    let profile: String
    var onChange: (Bool) async -> Bool
    var body: some View {
        #if os(tvOS)
        // Each destination owns its draft. Returning from the system picker
        // must never reset the selection or reuse another provider's fields.
        List {
            Section("Choose a connection") {
                ForEach(Choice.allCases, id: \.self) { option in
                    NavigationLink(option.rawValue) {
                        SetupConnectionForm(profile: profile, onChange: onChange, choice: option)
                    }
                    .accessibilityIdentifier("setup.option." + option.rawValue)
                }
            }
        }
        .navigationTitle("Quick Setup")
        #else
        SetupConnectionForm(profile: profile, onChange: onChange)
        #endif
    }

    enum Choice: String, CaseIterable {
        case realdebrid = "Real-Debrid", torbox = "TorBox", news = "Usenet"
        case rdNews = "Real-Debrid + Usenet", tbNews = "TorBox + Usenet"
        var provider: QuickSetup.Provider? {
            switch self {
            case .realdebrid, .rdNews: return .realdebrid
            case .torbox, .tbNews: return .torbox
            case .news: return nil
            }
        }
        var includesNews: Bool { self == .news || self == .rdNews || self == .tbNews }
    }
}

private struct SetupConnectionForm: View {
    let profile: String
    var onChange: (Bool) async -> Bool
    #if os(tvOS)
    let choice: SetupView.Choice
    @Environment(\.dismiss) private var dismiss
    #else
    @State private var choice = SetupView.Choice.realdebrid
    @State private var initialized = false
    #endif
    @State private var key = ""
    @State private var account = NewsAccount()
    @State private var status = ""
    @State private var busy = false
    @State private var connected = [QuickSetup.Provider]()
    @State private var hasNews = false
    @State private var missing = [String]()
    @State private var confirming = false
    @State private var operation: Task<Void, Never>?

    var body: some View {
        Form {
            Section {
                #if os(iOS)
                Picker("Connection", selection: $choice) {
                    ForEach(SetupView.Choice.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                }
                #endif
                if let provider = choice.provider {
                    SecureField("\(provider.name) API key", text: $key)
                        .accessibilityIdentifier("setup.key." + provider.rawValue)
                    Text("Adds AIOMetadata and Cinemeta for titles, plus Torrentio and AIOStreams for playback. Connecting shares your key with \(provider.name), Torrentio, hosted AIOStreams and StremThru.")
                        .font(.footnote).foregroundStyle(.secondary)
                }
                if choice.includesNews {
                    SecureField("Newshosting username", text: $account.user)
                        .accessibilityIdentifier("setup.news.user")
                    SecureField("Newshosting password", text: $account.password)
                        .accessibilityIdentifier("setup.news.password")
                    SecureField("DrunkenSlug API key", text: $account.apiKey)
                        .accessibilityIdentifier("setup.news.apiKey")
                }
                Button {
                    busy = true
                    status = "Testing connection…"
                    operation = Task { await connect() }
                } label: {
                    Label("Connect and install add-ons", systemImage: "bolt.fill")
                }
                .accessibilityIdentifier("setup.connect")
                #if os(tvOS)
                Button("Back") { dismiss() }
                    .accessibilityIdentifier("setup.back")
                if let provider = choice.provider, connected.contains(provider), key.isEmpty {
                    Button("Test and repair " + provider.name + " add-ons with saved key") {
                        busy = true
                        status = "Checking manifests and testing AIOStreams discovery…"
                        operation = Task { await connect(useSavedKey: true) }
                    }
                }
                #else
                if !missing.isEmpty && key.isEmpty {
                    Button("Retry " + missing.joined(separator: " and ") + " with saved key") {
                        busy = true
                        status = "Checking providers…"
                        operation = Task { await connect(useSavedKey: true) }
                    }
                }
                #endif
                if !status.isEmpty { Text(status).font(.callout).accessibilityIdentifier("setup.status") }
            } header: {
                #if os(tvOS)
                Text(choice.rawValue)
                #else
                Text("Sources for this profile")
                #endif
            } footer: {
                Text("Setup creates a separate AIOMetadata configuration without your service keys. Keys are saved in this device’s Keychain. You can disconnect a source here at any time.")
            }
            #if os(iOS)
            Section {
                NavigationLink("Usenet servers and indexers") {
                    PhoneNewsSettings(profile: profile, onChange: onChange)
                }
            }
            #endif
            if !connected.isEmpty || hasNews {
                Section("On this device") {
                    ForEach(connected, id: \.self) { Label($0.name, systemImage: "checkmark.circle.fill") }
                    if hasNews { Label("Usenet", systemImage: "checkmark.circle.fill") }
                    Button("Disconnect preset…", role: .destructive) { confirming = true }
                        .confirmationDialog("Remove saved credentials?", isPresented: $confirming) {
                            ForEach(connected, id: \.self) { provider in
                                Button("Disconnect \(provider.name)", role: .destructive) { remove(provider) }
                            }
                            if hasNews { Button("Remove all indexers and disconnect the preset server", role: .destructive) { remove(nil) } }
                        }
                }
            }
        }
        .textInputAutocapitalization(.never).autocorrectionDisabled()
        .disabled(busy)
        .onAppear {
            refresh()
            #if os(iOS)
            if !initialized {
                initialized = true
                if connected == [.torbox] { choice = .torbox }
            }
            #endif
        }
        #if os(iOS)
        .onChange(of: choice) { _, _ in
            key = ""
            status = ""
            refresh()
        }
        .navigationTitle("Quick Setup")
        #else
        .navigationTitle(choice.rawValue)
        #endif
        .onDisappear { operation?.cancel() }
    }

    private func refresh() {
        connected = []
        missing = []
        for provider in QuickSetup.Provider.allCases {
            guard let saved = try? QuickSetup.read(profile, provider: provider) else { continue }
            connected.append(provider)
            if provider == choice.provider {
                missing = ManagedSource.allCases.filter {
                    $0.provider == provider && !saved.installed.contains($0.alias)
                }.map(\.rawValue)
            }
        }
        hasNews = (try? NewsAccount.isEnabled(profile)) == true
    }

    private func remove(_ provider: QuickSetup.Provider?) {
        do {
            if let provider {
                try QuickSetup.save(nil, profile, provider: provider)
                #if os(tvOS)
                try QuickSetup.save(nil, profile, provider: provider, pending: true)
                #endif
            }
            else { try NewsAccount.save(nil, profile) }
            #if os(tvOS)
            if profile == ProfileSettings.activeProfileScope {
                let removed = Set(provider?.aliases ?? [NewsAccount.alias])
                let preferences = CinemetaCatalogRepository.configuredStreamAddonPreferences.filter { !removed.contains($0.url) }
                CinemetaCatalogRepository.setConfiguredStreamAddonPreferences(preferences)
            }
            #endif
            status = "Disconnected"
            refresh()
            Task { _ = await onChange(false) }
        } catch { status = "Couldn’t remove credentials. Please try again." }
    }

    @MainActor private func connect(useSavedKey: Bool = false) async {
        defer { busy = false }
        var result = [String]()
        do {
            if choice.includesNews && !useSavedKey { try account.validate() }
            if let provider = choice.provider {
                let previous = try QuickSetup.read(profile, provider: provider)
                let input = useSavedKey ? (previous?.key ?? "") : key
                #if os(tvOS)
                let pending = try QuickSetup.read(profile, provider: provider, pending: true)
                #else
                let pending: QuickSetup? = nil
                #endif
                let setup = try await QuickSetup.configure(input, provider: provider, consent: true, previous: previous, pending: pending, request: QuickSetup.send)
                try Task.checkCancellation()
                #if os(tvOS)
                guard profile == ProfileSettings.activeProfileScope else { return }
                // Avoid overwriting a disconnect or a different setup completed while awaiting network I/O.
                let current = try QuickSetup.read(profile, provider: provider)
                let currentPending = try QuickSetup.read(profile, provider: provider, pending: true)
                guard current?.key == previous?.key, current?.installed == previous?.installed,
                      current?.libraryPath == previous?.libraryPath, current?.pendingLibraryPath == previous?.pendingLibraryPath,
                      current?.discoveryEnabled == previous?.discoveryEnabled,
                      currentPending?.key == pending?.key,
                      currentPending?.pendingLibraryPath == pending?.pendingLibraryPath else {
                    status = "This connection changed. Reopen Quick Setup and retry."
                    return
                }
                try QuickSetup.save(setup.pendingConfig, profile, provider: provider, pending: true)
                guard !setup.ready.isEmpty else {
                    status = setup.diagnostic ?? "No add-ons responded. Your saved settings are unchanged."
                    return
                }
                try QuickSetup.save(setup.config, profile, provider: provider)
                key = ""
                refresh()
                status = "Installing add-ons…"
                let metadata = await onChange(true)
                try Task.checkCancellation()
                guard profile == ProfileSettings.activeProfileScope else { return }
                let disabled = CinemetaCatalogRepository.configuredStreamAddonPreferences.filter { !$0.enabled }.map(\.url)
                for source in ManagedSource.allCases where source.provider == provider {
                    if setup.ready.contains(source.alias) {
                        if disabled.contains(source.alias) {
                            result.append(source.rawValue + " is disabled in Add-ons")
                        } else if setup.diagnostic == nil || source == .torrent || source == .torboxTorrent {
                            result.append(source.rawValue + " verified")
                        }
                    } else if setup.config.installed.contains(source.alias) {
                        result.append("Kept previous " + source.rawValue)
                    } else if source == .torrent || source == .torboxTorrent {
                        result.append("Torrentio unavailable. Retry with saved key.")
                    }
                }
                if let warning = setup.diagnostic { result.append(warning) }
                if !metadata { result.append("AIOMetadata unavailable") }
                #else
                guard !setup.ready.isEmpty else {
                    result.append("Torrentio and AIOStreams were unavailable. No changes were made.")
                    status = result.joined(separator: " · ")
                    return
                }
                let config = setup.config
                try QuickSetup.save(config, profile, provider: provider)
                key = ""
                refresh()
                status = "Installing add-ons…"
                let metadata = await onChange(true)
                let names = ManagedSource.allCases.filter { config.installed.contains($0.alias) }.map(\.rawValue)
                result.append("Installed " + ((metadata ? ["AIOMetadata", "Cinemeta"] : ["Cinemeta"]) + names).joined(separator: ", "))
                if !metadata { result.append("AIOMetadata unavailable") }
                if !missing.isEmpty { result.append(missing.joined(separator: ", ") + " unavailable") }
                #endif
            }
            if choice.includesNews && !useSavedKey {
                #if os(tvOS)
                guard UsenetSettings.isEnabled() else {
                    result.append("Usenet is off. To connect, enable it in Settings → Integrations → Usenet.")
                    status = result.joined(separator: " · ")
                    return
                }
                #endif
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
    case torboxTorrent = "Torrentio TB"
    case torboxLibrary = "AIOStreams TB"
    case news = "Usenet"

    var provider: QuickSetup.Provider? {
        switch self {
        case .torrent, .library: return .realdebrid
        case .torboxTorrent, .torboxLibrary: return .torbox
        case .news: return nil
        }
    }

    var alias: String {
        switch self {
        case .torrent: return QuickSetup.torrent
        case .library: return QuickSetup.aio
        case .torboxTorrent: return QuickSetup.torboxTorrent
        case .torboxLibrary: return QuickSetup.torboxLibrary
        case .news: return NewsAccount.alias
        }
    }

    static func enabled(for profile: String) -> [Self] {
        let installed = QuickSetup.Provider.allCases.flatMap { provider in
            (try? QuickSetup.read(profile, provider: provider))?.installed ?? []
        }
        // Keep a failing account visible so the picker can explain a Keychain error.
        let news: Bool
        do { news = try NewsAccount.isEnabled(profile) }
        catch { news = true }
        return allCases.filter { $0 == .news ? news : installed.contains($0.alias) }
    }

    func uninstall(profile: String) throws {
        if self == .news {
            try NewsAccount.save(nil, profile)
        } else if let provider, var config = try QuickSetup.read(profile, provider: provider) {
            config.installed.removeAll { $0 == alias }
            if self == .library || self == .torboxLibrary { config.libraryPath = nil }
            try QuickSetup.save(config.installed.isEmpty ? nil : config, profile, provider: provider)
        }
    }

    func discover(type: String, video: String, profile: String) async -> NewsDiscovery {
        if self == .news { return await NewsAccount.discover(video, profile: profile) }
        let config: QuickSetup
        do {
            guard let provider, let saved = try QuickSetup.read(profile, provider: provider), saved.installed.contains(alias) else {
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
