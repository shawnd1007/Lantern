import ComposeApp
import SwiftUI

struct EmberHub: View {
    @ObservedObject var coordinator: TabNavigationCoordinator
    @ObservedObject var appCoordinator: AppNavigationCoordinator
    @State private var profile = EmberSources.shared.profile

    #if DEBUG && targetEnvironment(simulator)
    @State private var review = ProcessInfo.processInfo.environment["LANTERN_DIRECTORY"]
    #endif
    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    HStack {
                        Image("Ember").resizable().frame(width: 46, height: 46).clipShape(.rect(cornerRadius: 12))
                        Text("Lantern").font(.title.bold())
                    }.padding(.vertical, 12)
                    NavigationLink {
                        PhoneLiveScreen()
                    } label: {
                        tile("Live TV", "play.tv.fill", [.cyan, .indigo])
                    }
                    NavigationLink {
                        EmberDirectory(kind: .genres, profile: profile, open: open)
                    } label: {
                        tile("Genres", "theatermasks.fill", [.purple, .indigo])
                    }
                    NavigationLink {
                        EmberDirectory(kind: .services, profile: profile, open: open)
                    } label: {
                        tile("Streaming Services", "tv.fill", [.orange, .red])
                    }
                    Button {
                        appCoordinator.push(AddonsSettingsRoute(title: "Add-ons"),
                                            from: appCoordinator.settingsCoordinator, launchSingleTop: true)
                    } label: {
                        tile("Add-ons", "puzzlepiece.extension.fill", [.teal, .blue])
                    }
                }.padding(.horizontal, 20)
            }
            .background(Color.charcoal.ignoresSafeArea())
            #if DEBUG && targetEnvironment(simulator)
            .navigationDestination(item: $review) { name in
                if let kind = DirectoryKind(rawValue: name) {
                    EmberDirectory(kind: kind, profile: profile, open: open)
                } else if name == "Live TV" {
                    PhoneLiveScreen()
                }
            }
            #endif
        }
        .id(profile)
        .onAppear { profile = EmberSources.shared.profile }
        .onChange(of: appCoordinator.isAppReady) { _, ready in
            if ready { profile = EmberSources.shared.profile }
        }
        .tint(.ember)
        .fullScreenCover(isPresented: Binding(
            get: { !coordinator.path.isEmpty && appCoordinator.selectedTab == .browse },
            set: { if !$0 { coordinator.popToRoot() } }
        )) {
            // Keep the directory mounted while Nuvio owns the detail and playback stack.
            NavigationStack(path: Binding(
                get: { Array(coordinator.path.dropFirst()) },
                set: { routes in
                    if let root = coordinator.path.first { coordinator.setPath([root] + routes) }
                }
            )) {
                Group {
                    if let root = coordinator.path.first {
                        destination(root)
                            .toolbar {
                                ToolbarItem(placement: .topBarLeading) {
                                    Button("Back", systemImage: "chevron.left") { coordinator.popToRoot() }
                                }
                            }
                    }
                }
                .navigationDestination(for: RouteWrapper.self) { destination($0) }
            }.preferredColorScheme(.dark)
        }
    }

    private func destination(_ route: RouteWrapper) -> some View {
        DetailDestinationView(wrapper: route, coordinator: coordinator, appCoordinator: appCoordinator)
            .id(route.id)
    }

    private func open(_ title: Title) {
        guard profile == EmberSources.shared.profile else { return }
        coordinator.push(DetailRoute(type: title.type, id: title.id, title: title.name), launchSingleTop: true)
    }

    private func tile(_ name: String, _ symbol: String, _ colors: [Color]) -> some View {
        ZStack(alignment: .bottomLeading) {
            LinearGradient(colors: [colors[1].opacity(0.25), colors[0].opacity(0.86)],
                           startPoint: .bottomLeading, endPoint: .topTrailing)
                .overlay(alignment: .trailing) {
                    Image(systemName: symbol).font(.system(size: 123, weight: .bold))
                        .rotationEffect(.degrees(-12)).opacity(0.22).offset(x: 14, y: -12)
                }
            HStack {
                Text(name).font(.title2.bold()).multilineTextAlignment(.leading)
                Spacer()
                Image(systemName: "chevron.right").font(.headline)
            }.padding(22)
        }
        .foregroundStyle(.white)
        .frame(height: 142)
        .clipShape(.rect(cornerRadius: 24))
    }
}

extension Notification.Name {
    static let quickSetupRequested = Notification.Name("Lantern.quickSetup")
}

final class PhoneSources: NSObject, EmberSourceProvider {
    static let prefix = "https://ember-source.invalid/"
    private static let cache: NSCache<NSString, Ticket> = {
        let box = NSCache<NSString, Ticket>()
        box.countLimit = 2048
        return box
    }()

    final class Ticket {
        let profile: String
        let release: NewsRelease?
        let address: String
        init(_ profile: String, _ row: Object) {
            self.profile = profile
            release = row["release"] as? NewsRelease
            address = row.string("url")
        }
    }
    static func ticket(for url: String) -> Ticket? {
        guard let item = cache.object(forKey: url as NSString),
              item.profile == EmberSources.shared.profile else { return nil }
        return item
    }
    @MainActor static func invalidate(installCatalog: Bool) async -> Bool {
        cache.removeAllObjects()
        PlaybackTokens.clear()
        AddonRepository.shared.reconcileQuickSetup(installCatalog: installCatalog)
        StreamsRepository.shared.invalidatePresetResults()
        guard installCatalog else { return false }
        return await installMetadata(explicit: true)
    }

    @MainActor static func installMetadata(explicit: Bool) async -> Bool {
        let profile = EmberSources.shared.profile
        let repository = AddonRepository.shared
        guard !ManagedSource.enabled(for: profile).isEmpty else { return false }
        if repository.hasQuickMetadata() {
            QuickMetadata.markInstalled(profile)
            return true
        }
        guard let url = await QuickMetadata.manifest(profile: profile, explicit: explicit),
              repository.installQuickMetadata(url: url, profile: profile) else { return false }
        QuickMetadata.markInstalled(profile)
        return true
    }
    func openSetup() {
        DispatchQueue.main.async {
            NotificationCenter.default.post(name: .quickSetupRequested, object: nil)
        }
    }
    func available(profile: String) -> [String] {
        ManagedSource.enabled(for: profile).map(\.rawValue)
    }
    func uninstall(profile: String, source: String) -> Bool {
        guard profile == EmberSources.shared.profile, let preset = ManagedSource(rawValue: source) else { return false }
        do {
            try preset.uninstall(profile: profile)
            Self.cache.removeAllObjects()
            PlaybackTokens.clear()
            return true
        } catch { return false }
    }
    func resolve(profile: String, source: String, type: String, video: String,
                 completion: @escaping ([EmberMediaLink], String?) -> Void) {
        guard profile == EmberSources.shared.profile, let preset = ManagedSource(rawValue: source) else { completion([], nil); return }
        #if targetEnvironment(simulator)
        if (try? QuickSetup.read(profile))?.key == "simulator-fixture" { completion([], nil); return }
        #endif
        Task {
            let discovery = await preset.discover(type: type, video: video, profile: profile)
            let rows = discovery.rows
            let result: [EmberMediaLink] = rows.compactMap { row in
                let item = Ticket(profile, row)
                var address = item.address
                guard item.release != nil || URL(string: address)?.scheme == "https" else { return nil }
                if item.release != nil || row["localPlayerOnly"] as? Bool == true {
                    let identity = item.release.map { "usenet:" + $0.id } ?? address
                    address = Self.prefix + PlaybackTokens.token(profile: profile, address: identity)
                    Self.cache.setObject(item, forKey: address as NSString)
                }
                return EmberMediaLink(label: row.field("name"), details: row.field("title", "description"), address: address,
                                      filename: (row["behaviorHints"] as? Object)?["filename"] as? String)
            }
            await MainActor.run { completion(result, discovery.diagnostic) }
        }
    }
}
