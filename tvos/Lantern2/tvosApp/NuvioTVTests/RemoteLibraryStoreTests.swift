import Combine
import XCTest
@testable import NuvioTV

final class RemoteLibraryStoreTests: XCTestCase {
    private var testProfileA = ""
    private var testProfileB = ""
    private var previousSettingsProfileID: String?
    private var previousSettingsProfileIsPrimary = false
    private var previousLibraryProfileID: String?

    override func setUp() {
        super.setUp()
        previousSettingsProfileID = ProfileSettings.activeProfileID
        previousSettingsProfileIsPrimary = ProfileSettings.isPrimaryProfileStore(ProfileSettings.current)
        previousLibraryProfileID = LibraryStore.activeProfileId

        testProfileA = "remote-store-a-\(UUID().uuidString)"
        testProfileB = "remote-store-b-\(UUID().uuidString)"

        RemoteLibraryStore.clearAll(for: testProfileA)
        RemoteLibraryStore.clearAll(for: testProfileB)
    }

    override func tearDown() {
        RemoteLibraryStore.clearAll(for: testProfileA)
        RemoteLibraryStore.clearAll(for: testProfileB)
        LibraryStore.eraseProfile(testProfileA)
        LibraryStore.eraseProfile(testProfileB)

        LibraryStore.setActiveProfile(previousLibraryProfileID)
        if let previousSettingsProfileID {
            ProfileSettings.setActiveProfile(previousSettingsProfileID, isPrimary: previousSettingsProfileIsPrimary)
        } else {
            ProfileSettings.clearActiveProfile()
        }

        UserDefaults.standard.removePersistentDomain(forName: "nuvio.tv.profile.settings.\(testProfileA)")
        UserDefaults.standard.removePersistentDomain(forName: "nuvio.tv.profile.settings.\(testProfileB)")
        super.tearDown()
    }

    private func makeItem(id: String, name: String, type: String) -> LibraryStoreItem {
        LibraryStoreItem(meta: NuvioMeta(id: id, name: name, type: type), addedAt: Date())
    }

    func testSaveAndLoadRoundTrip() {
        let items = [
            makeItem(id: "tt0001", name: "Movie 1", type: "movie"),
            makeItem(id: "tt0002", name: "Show 1", type: "series")
        ]

        RemoteLibraryStore.save(items: items, source: .trakt, profileId: testProfileA, accountBindingId: "acc-1")
        let loaded = RemoteLibraryStore.load(source: .trakt, profileId: testProfileA, accountBindingId: "acc-1")

        XCTAssertNotNil(loaded)
        XCTAssertEqual(loaded?.count, 2)
        XCTAssertEqual(loaded?.map { $0.meta.id }, ["tt0001", "tt0002"])
        XCTAssertEqual(loaded?.map { $0.meta.name }, ["Movie 1", "Show 1"])
    }

    func testStoreIsolationAcrossProfilesAndAccounts() {
        let itemA = [makeItem(id: "ttA", name: "Item A", type: "movie")]
        let itemB = [makeItem(id: "ttB", name: "Item B", type: "movie")]
        let itemC = [makeItem(id: "ttC", name: "Item C", type: "movie")]
        let itemD = [makeItem(id: "ttD", name: "Item D", type: "movie")]

        // Profile A, Account 1
        RemoteLibraryStore.save(items: itemA, source: .trakt, profileId: testProfileA, accountBindingId: "acc-1")
        // Profile B, Account 1
        RemoteLibraryStore.save(items: itemB, source: .trakt, profileId: testProfileB, accountBindingId: "acc-1")
        // Profile A, Account 2
        RemoteLibraryStore.save(items: itemC, source: .trakt, profileId: testProfileA, accountBindingId: "acc-2")
        // Profile A, Account 1 under Simkl
        RemoteLibraryStore.save(items: itemD, source: .simkl, profileId: testProfileA, accountBindingId: "acc-1")

        XCTAssertEqual(RemoteLibraryStore.load(source: .trakt, profileId: testProfileA, accountBindingId: "acc-1")?.map { $0.meta.id }, ["ttA"])
        XCTAssertEqual(RemoteLibraryStore.load(source: .trakt, profileId: testProfileB, accountBindingId: "acc-1")?.map { $0.meta.id }, ["ttB"])
        XCTAssertEqual(RemoteLibraryStore.load(source: .trakt, profileId: testProfileA, accountBindingId: "acc-2")?.map { $0.meta.id }, ["ttC"])
        XCTAssertEqual(RemoteLibraryStore.load(source: .simkl, profileId: testProfileA, accountBindingId: "acc-1")?.map { $0.meta.id }, ["ttD"])
    }

    func testApplyMutationAddsAndRemoves() {
        let item1 = makeItem(id: "tt1", name: "One", type: "movie")
        let item2 = makeItem(id: "tt2", name: "Two", type: "series")
        RemoteLibraryStore.save(items: [item1, item2], source: .trakt, profileId: testProfileA, accountBindingId: "acc-1")

        // Add item3
        let meta3 = NuvioMeta(id: "tt3", name: "Three", type: "movie")
        RemoteLibraryStore.applyMutation(
            meta: meta3,
            isInWatchlist: true,
            source: .trakt,
            profileId: testProfileA,
            accountBindingId: "acc-1"
        )

        var loaded = RemoteLibraryStore.load(source: .trakt, profileId: testProfileA, accountBindingId: "acc-1")
        XCTAssertEqual(loaded?.map { $0.meta.id }, ["tt3", "tt1", "tt2"])

        // Remove item1
        RemoteLibraryStore.applyMutation(
            meta: item1.meta,
            isInWatchlist: false,
            source: .trakt,
            profileId: testProfileA,
            accountBindingId: "acc-1"
        )

        loaded = RemoteLibraryStore.load(source: .trakt, profileId: testProfileA, accountBindingId: "acc-1")
        XCTAssertEqual(loaded?.map { $0.meta.id }, ["tt3", "tt2"])
    }

    func testClearSpecificAccountBinding() {
        let item1 = [makeItem(id: "tt1", name: "One", type: "movie")]
        let item2 = [makeItem(id: "tt2", name: "Two", type: "movie")]

        RemoteLibraryStore.save(items: item1, source: .trakt, profileId: testProfileA, accountBindingId: "acc-1")
        RemoteLibraryStore.save(items: item2, source: .trakt, profileId: testProfileA, accountBindingId: "acc-2")

        RemoteLibraryStore.clear(source: .trakt, profileId: testProfileA, accountBindingId: "acc-1")

        let loadedAcc1 = RemoteLibraryStore.load(source: .trakt, profileId: testProfileA, accountBindingId: "acc-1")
        XCTAssertTrue(loadedAcc1 == nil || loadedAcc1!.isEmpty)
        XCTAssertEqual(RemoteLibraryStore.load(source: .trakt, profileId: testProfileA, accountBindingId: "acc-2")?.map { $0.meta.id }, ["tt2"])
    }

    func testClearSourceForProfile() {
        let itemTrakt1 = [makeItem(id: "tt1", name: "One", type: "movie")]
        let itemTrakt2 = [makeItem(id: "tt2", name: "Two", type: "movie")]
        let itemSimkl = [makeItem(id: "tt3", name: "Three", type: "movie")]

        RemoteLibraryStore.save(items: itemTrakt1, source: .trakt, profileId: testProfileA, accountBindingId: "acc-1")
        RemoteLibraryStore.save(items: itemTrakt2, source: .trakt, profileId: testProfileA, accountBindingId: "acc-2")
        RemoteLibraryStore.save(items: itemSimkl, source: .simkl, profileId: testProfileA, accountBindingId: "acc-1")

        RemoteLibraryStore.clear(source: .trakt, profileId: testProfileA)

        let loadedTrakt1 = RemoteLibraryStore.load(source: .trakt, profileId: testProfileA, accountBindingId: "acc-1")
        let loadedTrakt2 = RemoteLibraryStore.load(source: .trakt, profileId: testProfileA, accountBindingId: "acc-2")
        XCTAssertTrue(loadedTrakt1 == nil || loadedTrakt1!.isEmpty)
        XCTAssertTrue(loadedTrakt2 == nil || loadedTrakt2!.isEmpty)
        XCTAssertEqual(RemoteLibraryStore.load(source: .simkl, profileId: testProfileA, accountBindingId: "acc-1")?.map { $0.meta.id }, ["tt3"])
    }

    func testClearAllForProfile() {
        let itemTrakt = [makeItem(id: "tt1", name: "One", type: "movie")]
        let itemSimkl = [makeItem(id: "tt2", name: "Two", type: "movie")]
        let itemProfileB = [makeItem(id: "tt3", name: "Three", type: "movie")]

        RemoteLibraryStore.save(items: itemTrakt, source: .trakt, profileId: testProfileA, accountBindingId: "acc-1")
        RemoteLibraryStore.save(items: itemSimkl, source: .simkl, profileId: testProfileA, accountBindingId: "acc-1")
        RemoteLibraryStore.save(items: itemProfileB, source: .trakt, profileId: testProfileB, accountBindingId: "acc-1")

        RemoteLibraryStore.clearAll(for: testProfileA)

        let loadedTrakt = RemoteLibraryStore.load(source: .trakt, profileId: testProfileA, accountBindingId: "acc-1")
        let loadedSimkl = RemoteLibraryStore.load(source: .simkl, profileId: testProfileA, accountBindingId: "acc-1")
        XCTAssertTrue(loadedTrakt == nil || loadedTrakt!.isEmpty)
        XCTAssertTrue(loadedSimkl == nil || loadedSimkl!.isEmpty)
        XCTAssertEqual(RemoteLibraryStore.load(source: .trakt, profileId: testProfileB, accountBindingId: "acc-1")?.map { $0.meta.id }, ["tt3"])
    }

    @MainActor
    func testLibraryViewModelLoadsCachedRemoteStoreAsynchronously() async throws {
        ProfileSettings.setActiveProfile(testProfileA, isPrimary: false)
        LibraryStore.setActiveProfile(testProfileA)
        ProfileSettings.current.set(TraktLibrarySourceMode.trakt.rawValue,
                                    forKey: SettingsKey.traktLibrarySourceMode)
        ProfileSettings.current.set("client-1", forKey: SettingsKey.traktClientID)
        TraktAuthStore.saveToken(
            TraktTokenResponse(
                accessToken: "token-1",
                tokenType: "Bearer",
                expiresIn: 3600,
                refreshToken: "refresh-1",
                createdAt: Int(Date().timeIntervalSince1970)
            ),
            clientID: "client-1",
            store: ProfileSettings.current
        )

        let accountBinding = try XCTUnwrap(RemoteLibraryStore.accountBindingID(for: .trakt, profileId: testProfileA, in: ProfileSettings.current))
        XCTAssertFalse(accountBinding.isEmpty)

        let initialCached = [
            makeItem(id: "tt100", name: "Cached Movie", type: "movie"),
            makeItem(id: "tt200", name: "Cached Show", type: "series")
        ]
        RemoteLibraryStore.save(items: initialCached, source: .trakt, profileId: testProfileA, accountBindingId: accountBinding)

        let viewModel = LibraryViewModel()
        viewModel.loadLibrary()

        XCTAssertTrue(viewModel.items.isEmpty)
        XCTAssertTrue(viewModel.isLoading)
        await viewModel.loadLibraryAndWait()
        XCTAssertEqual(viewModel.items.map { $0.id }, ["tt100", "tt200"])
        XCTAssertFalse(viewModel.isLoading)
    }

    @MainActor
    func testLibraryViewModelFallsBackToLocalStoreWhenConfiguredProviderIsUnauthenticated() async throws {
        ProfileSettings.setActiveProfile(testProfileA, isPrimary: false)
        LibraryStore.setActiveProfile(testProfileA)
        TraktAuthStore.clearAuth(store: ProfileSettings.current)
        ProfileSettings.current.set(TraktLibrarySourceMode.trakt.rawValue,
                                    forKey: SettingsKey.traktLibrarySourceMode)
        XCTAssertFalse(SelectedLibraryService.isSelectedAndAuthenticated)

        let localItem = makeItem(id: "tt-local-fallback", name: "Local title", type: "movie")
        let remoteItem = makeItem(id: "tt-remote-fallback", name: "Remote title", type: "movie")
        LibraryStore.replaceAll([localItem])
        RemoteLibraryStore.save(
            items: [remoteItem],
            source: .trakt,
            profileId: testProfileA,
            accountBindingId: "cached-account"
        )

        let viewModel = LibraryViewModel()
        viewModel.loadLibrary(forceReload: true)
        XCTAssertTrue(viewModel.isLoading)
        await viewModel.loadLibraryAndWait()

        XCTAssertEqual(viewModel.displayedWatchedContext?.source, .local)
        XCTAssertEqual(viewModel.items.map(\.id), [localItem.meta.id])
    }

    @MainActor
    func testLibrarySortSurvivesModelRecreationAndRefreshWithPopulatedGrid() async {
        ProfileSettings.setActiveProfile(testProfileA, isPrimary: false)
        LibraryStore.setActiveProfile(testProfileA)
        TraktSettingsStore.librarySourceMode = .local
        let titles = [
            NuvioMeta(id: "z", name: "Zulu", type: "movie", year: 2020),
            NuvioMeta(id: "a", name: "alpha", type: "movie", year: 2020),
            NuvioMeta(id: "b", name: "Bravo", type: "movie", year: 2025)
        ]
        LibraryStore.replaceAll(titles.enumerated().map { index, meta in
            LibraryStoreItem(meta: meta, addedAt: Date(timeIntervalSince1970: Double(100 - index)))
        })

        let first = LibraryViewModel()
        await first.loadLibraryAndWait()
        XCTAssertEqual(first.sortedAndGroupedItems["All"]?.map(\.id), ["z", "a", "b"])
        first.sortOption = .title
        XCTAssertEqual(first.sortedAndGroupedItems["All"]?.map(\.id), ["a", "b", "z"])

        let reopened = LibraryViewModel()
        XCTAssertEqual(reopened.sortOption, .title)
        await reopened.refreshSelectedLibrary(force: true)
        XCTAssertEqual(reopened.sortedAndGroupedItems["All"]?.map(\.id), ["a", "b", "z"])
        reopened.sortOption = .year
        reopened.groupOption = .type

        let refreshed = LibraryViewModel()
        await refreshed.loadLibraryAndWait(forceReload: true)
        XCTAssertEqual(refreshed.sortOption, .year)
        XCTAssertEqual(refreshed.groupOption, .type)
        XCTAssertEqual(refreshed.sortedAndGroupedItems["movie"]?.map(\.id), ["b", "a", "z"])
        refreshed.items.reverse()
        XCTAssertEqual(refreshed.sortedAndGroupedItems["movie"]?.map(\.id), ["b", "a", "z"])
    }

    @MainActor
    func testLibraryRestoresProfileSortBeforeLoadingAndKeepsServerSortSeparate() {
        ProfileSettings.setActiveProfile(testProfileA, isPrimary: false)
        LibraryStore.setActiveProfile(testProfileA)
        // A choice saved by the old menu must survive an upgrade.
        ProfileSettings.current.set("Title", forKey: "nuvio.library.savedSort")
        let model = LibraryViewModel()
        XCTAssertEqual(model.sortOption, .title)
        model.groupOption = .type
        let serverA = ServerLibraryViewModel()
        serverA.sortOption = .newest

        ProfileSettings.setActiveProfile(testProfileB, isPrimary: false)
        LibraryStore.setActiveProfile(testProfileB)
        model.loadLibrary()
        XCTAssertEqual(model.sortOption, .dateAdded)
        XCTAssertEqual(model.groupOption, .none)
        XCTAssertEqual(ServerLibraryViewModel().sortOption, .title)
        model.sortOption = .year

        ProfileSettings.setActiveProfile(testProfileA, isPrimary: false)
        LibraryStore.setActiveProfile(testProfileA)
        model.loadLibrary()
        XCTAssertEqual(model.sortOption, .title)
        XCTAssertEqual(model.groupOption, .type)
        let server = ServerLibraryViewModel()
        XCTAssertEqual(server.sortOption, .newest)
        let titles = [
            NuvioMeta(id: "a", name: "Alpha", type: "movie", year: 2020),
            NuvioMeta(id: "z", name: "Zulu", type: "movie", year: 2025)
        ]
        XCTAssertEqual(ServerLibraryViewModel.sorted(titles, by: server.sortOption).map(\.id), ["z", "a"])
        XCTAssertEqual(ProfileSettings.store(for: testProfileB).string(forKey: "nuvio.library.savedSort"), "Year")
    }

    @MainActor
    func testSavedGridRestoresEachProfilesOrderAndStatusOnSwitchAndReload() async {
        let alpha = NuvioMeta(id: "a", name: "Alpha", type: "movie", year: 2020)
        let zulu = NuvioMeta(id: "z", name: "Zulu", type: "movie", year: 2025)
        for profile in [testProfileB, testProfileA] {
            ProfileSettings.setActiveProfile(profile, isPrimary: false)
            LibraryStore.setActiveProfile(profile)
            TraktSettingsStore.librarySourceMode = .local
            LibraryStore.replaceAll([
                LibraryStoreItem(meta: alpha, addedAt: .distantPast,
                                 status: profile == testProfileA ? .completed : .planToWatch),
                LibraryStoreItem(meta: zulu, addedAt: Date(),
                                 status: profile == testProfileA ? .planToWatch : .completed)
            ])
        }
        let model = LibraryViewModel()
        await model.loadLibraryAndWait()
        model.sortOption = .title
        model.statusFilter = .completed
        XCTAssertEqual(model.sortedAndGroupedItems["All"]?.map(\.id), ["a"])

        // The app retains the Saved model across changes of viewer.
        func switchTo(_ profile: String) async {
            let loaded = expectation(description: "Both titles loaded for \(profile)")
            let subscription = model.$items.dropFirst().filter { $0.count == 2 }.first().sink { _ in
                loaded.fulfill()
            }
            ProfileSettings.setActiveProfile(profile, isPrimary: false)
            LibraryStore.setActiveProfile(profile)
            await fulfillment(of: [loaded], timeout: 3)
            withExtendedLifetime(subscription) {}
        }

        await switchTo(testProfileB)
        XCTAssertNil(model.statusFilter)
        model.sortOption = .year
        XCTAssertEqual(model.sortedAndGroupedItems["All"]?.map(\.id), ["z", "a"])
        model.statusFilter = .completed
        await model.refreshSelectedLibrary(force: true)
        XCTAssertEqual(model.sortedAndGroupedItems["All"]?.map(\.id), ["z"])

        await switchTo(testProfileA)
        XCTAssertNil(model.statusFilter)
        XCTAssertEqual(model.sortOption, .title)
        XCTAssertEqual(model.sortedAndGroupedItems["All"]?.map(\.id), ["a", "z"])
        model.statusFilter = .completed
        XCTAssertEqual(model.sortedAndGroupedItems["All"]?.map(\.id), ["a"])

        await switchTo(testProfileB)
        let reopened = LibraryViewModel()
        await reopened.loadLibraryAndWait()
        XCTAssertEqual(reopened.sortOption, .year)
        XCTAssertEqual(reopened.sortedAndGroupedItems["All"]?.map(\.id), ["z", "a"])
    }

    @MainActor
    func testPopulatedServerGridKeepsSortAcrossRefreshAndProfileChanges() async {
        let titles = [
            NuvioMeta(id: "z", name: "Zulu", type: "movie", releaseInfo: "2025-03-01"),
            NuvioMeta(id: "a", name: "Alpha", type: "movie", year: 2020),
            NuvioMeta(id: "b", name: "Bravo", type: "movie")
        ]
        let index = SMBLibraryIndex.shared
        defer {
            for profile in [testProfileA, testProfileB] {
                LargePayloadStore.remove(key: "smbLibraryIndex.\(profile)", directory: "smbLibraryIndex")
            }
            index.reload()
        }
        for profile in [testProfileB, testProfileA] {
            ProfileSettings.setActiveProfile(profile, isPrimary: false)
            index.replace(titles: titles.map {
                SMBIndexedTitle(contentId: $0.id, type: $0.type, year: $0.year, files: [])
            }, forServerID: "local")
        }
        func makeServer() -> ServerLibraryViewModel {
            ServerLibraryViewModel(resolveSMBMeta: { id, _ in titles.first { $0.id == id } })
        }
        let first = makeServer()
        first.sortOption = .newest
        first.sourceFilter = .plex // The old server is no longer present.
        await first.load()
        XCTAssertNil(first.sourceFilter)
        XCTAssertEqual(first.visibleGroups.first?.items.map(\.id), ["z", "a", "b"])
        first.sourceFilter = .smb
        await first.load()
        XCTAssertEqual(first.sourceFilter, .smb)
        XCTAssertEqual(first.visibleGroups.first?.items.map(\.id), ["z", "a", "b"])

        ProfileSettings.setActiveProfile(testProfileB, isPrimary: false)
        let other = makeServer()
        await other.load()
        XCTAssertEqual(other.sortOption, .title)
        XCTAssertEqual(other.visibleGroups.first?.items.map(\.id), ["a", "b", "z"])

        ProfileSettings.setActiveProfile(testProfileA, isPrimary: false)
        index.reload()
        let reopened = makeServer()
        await reopened.load()
        XCTAssertEqual(reopened.sortOption, .newest)
        XCTAssertEqual(reopened.visibleGroups.first?.items.map(\.id), ["z", "a", "b"])
    }

    @MainActor
    func testLibraryViewModelClearsCardsWhenProfileChanges() async throws {
        ProfileSettings.setActiveProfile(testProfileA, isPrimary: false)
        LibraryStore.setActiveProfile(testProfileA)
        TraktSettingsStore.librarySourceMode = .local
        let firstProfileItem = makeItem(id: "tt-first-profile", name: "First", type: "movie")
        LibraryStore.replaceAll([firstProfileItem])

        let viewModel = LibraryViewModel()
        await viewModel.loadLibraryAndWait()
        XCTAssertEqual(viewModel.items.map(\.id), [firstProfileItem.meta.id])

        ProfileSettings.setActiveProfile(testProfileB, isPrimary: false)
        LibraryStore.setActiveProfile(testProfileB)
        TraktSettingsStore.librarySourceMode = .local
        let secondProfileItem = makeItem(id: "tt-second-profile", name: "Second", type: "movie")
        LibraryStore.replaceAll([secondProfileItem])

        let secondProfileLoaded = expectation(description: "new profile snapshot replaces prior cards")
        var didLoadSecondProfile = false
        let subscription = viewModel.$items.sink { items in
            guard !didLoadSecondProfile, items.map(\.id) == [secondProfileItem.meta.id] else { return }
            didLoadSecondProfile = true
            secondProfileLoaded.fulfill()
        }
        viewModel.loadLibrary(forceReload: true)
        XCTAssertTrue(viewModel.items.isEmpty)
        await fulfillment(of: [secondProfileLoaded], timeout: 2)

        XCTAssertEqual(viewModel.items.map(\.id), [secondProfileItem.meta.id])
        withExtendedLifetime(subscription) {}
    }

    @MainActor
    func testLibraryMetadataBatchRejectsStaleProfileContext() {
        ProfileSettings.setActiveProfile(testProfileA, isPrimary: false)
        CinemetaCatalogRepository.clearMetadataCache()
        let staleContext = CinemetaCatalogRepository.metadataCacheContext
        ProfileSettings.setActiveProfile(testProfileB, isPrimary: false)

        let staleMeta = NuvioMeta(id: "tt-library-stale-cache", name: "Old Profile", type: "movie")
        CinemetaCatalogRepository.cacheCatalogMetadata([staleMeta], context: staleContext)

        XCTAssertNil(CinemetaCatalogRepository().cachedMetadata(for: staleMeta.id))
        CinemetaCatalogRepository.clearMetadataCache()
    }

    @MainActor
    func testLibraryViewModelMutationUpdatesRemoteStore() async throws {
        ProfileSettings.setActiveProfile(testProfileA, isPrimary: false)
        LibraryStore.setActiveProfile(testProfileA)
        ProfileSettings.current.set(TraktLibrarySourceMode.trakt.rawValue,
                                    forKey: SettingsKey.traktLibrarySourceMode)
        ProfileSettings.current.set("client-1", forKey: SettingsKey.traktClientID)
        TraktAuthStore.saveToken(
            TraktTokenResponse(
                accessToken: "token-1",
                tokenType: "Bearer",
                expiresIn: 3600,
                refreshToken: "refresh-1",
                createdAt: Int(Date().timeIntervalSince1970)
            ),
            clientID: "client-1",
            store: ProfileSettings.current
        )

        let accountBinding = try XCTUnwrap(RemoteLibraryStore.accountBindingID(for: .trakt, profileId: testProfileA, in: ProfileSettings.current))
        let context = try XCTUnwrap(TraktLibraryMutationContext())

        let item = NuvioMeta(id: "tt999", name: "Mutation Movie", type: "movie")
        let viewModel = LibraryViewModel()
        viewModel.loadLibrary(forceReload: true)

        // Apply mutation
        viewModel.applyTraktMutation(TraktLibraryMutation(meta: item, isInWatchlist: true, context: context))
        await viewModel.loadLibraryAndWait()

        // Check viewModel.items
        XCTAssertEqual(viewModel.items.map { $0.id }, ["tt999"])

        // Check RemoteLibraryStore on disk
        let diskItems = RemoteLibraryStore.load(source: .trakt, profileId: testProfileA, accountBindingId: accountBinding)
        XCTAssertEqual(diskItems?.map { $0.meta.id }, ["tt999"])

        // Remove via mutation
        viewModel.loadLibrary(forceReload: true)
        viewModel.applyTraktMutation(TraktLibraryMutation(meta: item, isInWatchlist: false, context: context))
        await viewModel.loadLibraryAndWait()
        XCTAssertTrue(viewModel.items.isEmpty)
        let diskItemsAfterRemove = RemoteLibraryStore.load(source: .trakt, profileId: testProfileA, accountBindingId: accountBinding)
        XCTAssertTrue(diskItemsAfterRemove == nil || diskItemsAfterRemove!.isEmpty)
    }
}
