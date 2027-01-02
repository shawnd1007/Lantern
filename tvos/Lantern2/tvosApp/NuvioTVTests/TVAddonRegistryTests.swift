import XCTest
@testable import NuvioTV

final class TVAddonRegistryTests: XCTestCase {
    typealias Registry = TVAddonRegistry

    @MainActor func testQuickSetupRoutesHaveFieldsAndRejectBlankCredentials() {
        typealias Choice = SetupView.Choice
        let routes: [(Choice, QuickSetup.Provider?, Bool)] = [
            (.realdebrid, .realdebrid, false), (.torbox, .torbox, false), (.news, nil, true),
            (.rdNews, .realdebrid, true), (.tbNews, .torbox, true)
        ]
        XCTAssertEqual(Set(Choice.allCases), Set(routes.map { $0.0 }))
        for (route, provider, news) in routes {
            XCTAssertEqual(route.provider, provider)
            XCTAssertEqual(route.includesNews, news)
            XCTAssertTrue(route.provider != nil || route.includesNews)
            if let provider {
                XCTAssertThrowsError(try QuickSetup.validatedKey("", provider: provider)) { error in
                    XCTAssertEqual(error as? QuickSetup.SetupError, provider == .torbox ? .torboxInvalid : .invalid)
                }
            }
            if news { XCTAssertThrowsError(try NewsAccount().validate()) }
        }
    }

    @MainActor func testManagedAliasesAndMetadataHaveStableCategoriesBeforeManifestLoads() throws {
        for source in ManagedSource.allCases {
            let origin = Registry.origin(for: try XCTUnwrap(URL(string: source.alias)))
            XCTAssertEqual(origin, .managed(source))
            XCTAssertEqual(Registry.category(for: origin, resources: []), .streams)
        }
        let metadata = QuickMetadata.prefix + UUID().uuidString + "/manifest.json"
        let origin = Registry.origin(for: try XCTUnwrap(URL(string: metadata)))
        XCTAssertEqual(origin, .metadata)
        XCTAssertEqual(Registry.category(for: origin, resources: []), .catalogs)
        XCTAssertEqual(Registry.category(for: .localAIO, resources: []), .streams)
    }

    @MainActor func testOnlyCanonicalManifestSuppressesBuiltInChoices() throws {
        let custom = Registry.origin(for: try XCTUnwrap(URL(string: "https://cinemeta-mirror.example/manifest.json")))
        XCTAssertEqual(custom, .custom)
        XCTAssertTrue(Registry.showsLocal(.catalogs, origins: [custom], deleted: []))
        for (url, category) in [(QuickSetup.catalog, Registry.Category.catalogs), (Registry.subtitlesURL, .subtitles)] {
            let actual = Registry.origin(for: try XCTUnwrap(URL(string: url)))
            XCTAssertEqual(Registry.category(for: actual, resources: []), category)
            XCTAssertFalse(Registry.showsLocal(category, origins: [actual], deleted: []))
        }
        let removed: Set<String> = ["opensubtitles-v3", "youtube", "cinemeta"]
        for category in Registry.Category.allCases {
            XCTAssertFalse(Registry.showsLocal(category, origins: [], deleted: removed))
        }
    }

    func testMixedManifestResourcesGiveOneCategory() throws {
        let data = Data(#"{"resources":["subtitles",{"name":"stream"},null,{"name":"catalog"}]}"#.utf8)
        let manifest = try JSONDecoder().decode(StremioManifest.self, from: data)
        let capabilities = Set(try XCTUnwrap(manifest.resources).compactMap(\.name))
        XCTAssertEqual(capabilities, ["subtitles", "stream", "catalog"])
        XCTAssertEqual(Registry.category(for: .custom, resources: capabilities), .streams)
        XCTAssertEqual(Registry.category(for: .custom, resources: ["meta", "catalog"]), .catalogs)
        XCTAssertEqual(Registry.category(for: .custom, resources: ["subtitles"]), .subtitles)
        XCTAssertEqual(Registry.category(for: .custom, resources: []), .other)
    }

    func testAutomaticRepairKeepsDisabledRowsNamesOrderAndDisconnectedProviders() {
        let old = [
            StreamAddonPreference(url: QuickSetup.torrent, enabled: false, name: "My source"),
            StreamAddonPreference(url: QuickSetup.catalog, enabled: false),
            StreamAddonPreference(url: "https://custom.example/manifest.json"),
            StreamAddonPreference(url: QuickSetup.torboxLibrary)
        ]
        let installed: [ManagedSource] = [.torrent, .library, .library]
        let repaired = Registry.reconcile(old, installed: installed, includeCatalog: true, removeMissing: false)
        XCTAssertEqual(repaired, old + [StreamAddonPreference(url: QuickSetup.aio, name: ManagedSource.library.rawValue)])
        XCTAssertEqual(Registry.reconcile(repaired, installed: installed, includeCatalog: true, removeMissing: false), repaired)
        let disconnected = Registry.reconcile(repaired, installed: installed, includeCatalog: false, removeMissing: true)
        XCTAssertEqual(disconnected, repaired.filter { $0.url != QuickSetup.torboxLibrary })
    }

    func testSetupHonorsRemovedCatalogAndKeepsAliasesAcrossRelaunch() throws {
        let result = Registry.reconcile([], installed: [.torboxTorrent, .news], includeCatalog: false, removeMissing: false)
        XCTAssertEqual(result.map(\.url), [QuickSetup.torboxTorrent, NewsAccount.alias])
        let data = try JSONEncoder().encode(result)
        let restored = try JSONDecoder().decode([StreamAddonPreference].self, from: data)
        XCTAssertEqual(Registry.reconcile(restored, installed: [.news, .torboxTorrent], includeCatalog: false, removeMissing: false), result)
    }

    func testHostedSetupRetainsPendingConfigurationUntilPlayableResult() async throws {
        var creations = 0
        var playable = false
        let request: QuickSetup.Request = { url, _, _ in
            if url == QuickSetup.hosted + "/api/v1/user" {
                creations += 1
                return (200, ["success": true, "data": ["uuid": "12345678-1234-1234-1234-123456789abc", "encryptedPassword": "synthetic"]])
            }
            if url.contains("torrentio.strem.fun") { return (503, [:]) }
            if url.hasSuffix("manifest.json") {
                return (200, ["id": "aiostreams", "name": "AIOStreams", "resources": ["stream"]])
            }
            return (200, ["streams": playable ? [["url": "https://example.com/video"]] : []])
        }
        let old = QuickSetup(key: "old-key", service: .realdebrid, libraryPath: "old/path", installed: [QuickSetup.aio], discoveryEnabled: true)
        let first = try await QuickSetup.provisionTV(key: "new-key", provider: .realdebrid, previous: old, existing: nil, request: request)
        XCTAssertEqual(first.config.libraryPath, old.libraryPath)
        XCTAssertTrue(first.ready.isEmpty)
        let pending = try XCTUnwrap(first.pendingConfig)
        XCTAssertNotNil(pending.pendingLibraryPath)
        playable = true
        let second = try await QuickSetup.provisionTV(key: "new-key", provider: .realdebrid, previous: old, existing: pending, request: request)
        XCTAssertEqual(creations, 1)
        XCTAssertEqual(second.ready, [QuickSetup.aio])
        XCTAssertNotEqual(second.config.libraryPath, old.libraryPath)
        XCTAssertNil(second.pendingConfig)
    }
}
