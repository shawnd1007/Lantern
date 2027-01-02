import XCTest
@testable import NuvioTV

/// The Sources list's Usenet streams, worked out once per list rebuild rather than
/// on every focus move in the overlay's body.
final class StreamPickerUsenetRowsTests: XCTestCase {

    private func usenetURL(_ name: String) -> String {
        UsenetStreamSpec(nzbURL: URL(string: "https://i.example/\(name).nzb")!).url.absoluteString
    }

    func testUsenetRowsFindUsenetStreamsOnceInListOrder() {
        let debrid = NuvioStream(url: "https://debrid.example/1.mkv", name: "Debrid", description: nil, addonName: "A")
        let first = NuvioStream(url: usenetURL("a"), name: "Usenet A", description: nil, addonName: "U")
        let second = NuvioStream(url: usenetURL("b"), name: "Usenet B", description: nil, addonName: "U")
        let third = NuvioStream(url: usenetURL("c"), name: "Usenet C", description: nil, addonName: "U")
        let picker = [first, debrid, second, third]
        let focusIDs = ["r0", "r1", "r2", "r3"]
        // The last-played row (r0) is shown above the list, not among the source rows.
        let rows = StreamPickerUsenetRows(
            pickerStreams: picker,
            pickerRowFocusIDs: focusIDs,
            sourceRows: [debrid, second, third]
        )

        XCTAssertEqual(rows.rowFocusIDs, ["r0", "r2", "r3"])
        XCTAssertEqual(rows.sourceStreams.map(\.name), ["Usenet B", "Usenet C"])
        XCTAssertEqual(rows.firstSpec, UsenetAvailabilityChecker.spec(for: second))
        XCTAssertEqual(rows.streamsToCheck(autoCheckCount: 0).map(\.name), [])
        XCTAssertEqual(rows.streamsToCheck(autoCheckCount: 1).map(\.name), ["Usenet B"])
        XCTAssertEqual(rows.streamsToCheck(autoCheckCount: 5).map(\.name), ["Usenet B", "Usenet C"])
        XCTAssertEqual(rows.streamsToCheck(autoCheckCount: -1).map(\.name), ["Usenet B", "Usenet C"])
    }

    func testUsenetRowsEmptyWithoutUsenet() {
        let debrid = NuvioStream(url: "https://debrid.example/1.mkv", name: "Debrid", description: nil, addonName: "A")
        let rows = StreamPickerUsenetRows(pickerStreams: [debrid], pickerRowFocusIDs: ["r0"], sourceRows: [debrid])
        XCTAssertTrue(rows.rowFocusIDs.isEmpty)
        XCTAssertTrue(rows.sourceStreams.isEmpty)
        XCTAssertNil(rows.firstSpec)
        XCTAssertTrue(StreamPickerUsenetRows.empty.streamsToCheck(autoCheckCount: -1).isEmpty)
    }
}

extension StreamPickerUsenetRowsTests {
    func testManagedRegistrationBeforeSetupAndExplicitExclusion() throws {
        let alias = try XCTUnwrap(URL(string: NewsAccount.alias))
        let enabled = StreamAddonPreference(url: alias.absoluteString)
        let disabled = StreamAddonPreference(url: alias.absoluteString, enabled: false)
        XCTAssertEqual(StreamsRepository.includingManagedSources([], preferences: [], enabled: [.news]), [alias])
        XCTAssertEqual(StreamsRepository.includingManagedSources([alias], preferences: [enabled], enabled: [.news]), [alias])
        XCTAssertEqual(StreamsRepository.includingManagedSources([alias], preferences: [disabled], enabled: [.news]), [])
        XCTAssertEqual(StreamsRepository.includingManagedSources([], preferences: [disabled], enabled: [.news]), [])
        XCTAssertEqual(StreamsRepository.includingManagedSources([], preferences: [], enabled: []), [])
    }

    func testManagedUnsupportedIDSkipsSearchWithoutSilentlySucceeding() async {
        let result = await ManagedSource.news.discover(type: "movie", video: "tmdb:4", profile: "fixture")
        XCTAssertEqual(result.state, .skipped)
        XCTAssertNotNil(result.diagnostic)
        let group = ManagedSource.news.tvGroup(result, addonID: "news", profile: "fixture")
        XCTAssertEqual(StreamPickerListBuilder.filterTitle(for: group, showsCount: true), "Usenet · Skipped")
        XCTAssertEqual(StreamsRepository.emptyReason(for: [group], loading: false), .providerFailure)
    }

    func testManagedDebridFailuresAndGenuineEmptyResponse() {
        for status in [0, 200, 401, 403, 429, 500] {
            let result = ManagedSource.debridResult(["status": status, "error": "private-provider-text"])
            XCTAssertEqual(result.state, .error)
            XCTAssertFalse(result.diagnostic?.contains("private-provider-text") ?? true)
            let group = ManagedSource.torrent.tvGroup(result, addonID: "debrid", profile: "fixture")
            XCTAssertEqual(StreamsRepository.emptyReason(for: [group], loading: false), .providerFailure)
            XCTAssertNil(StreamsRepository.emptyReason(for: [group], loading: true))
        }
        let empty = ManagedSource.debridResult(["streams": [Object]()])
        XCTAssertEqual(empty.state, .empty)
        let group = ManagedSource.torrent.tvGroup(empty, addonID: "debrid", profile: "fixture")
        XCTAssertNil(group.error)
        XCTAssertEqual(StreamsRepository.emptyReason(for: [group], loading: false), .noStreamsFound)
        XCTAssertEqual(ManagedSource.debridResult(["rawCount": 1, "streams": [Object]()]).state, .error)
    }

    func testManagedRowsAndCountsReachBothPickerFilters() throws {
        let result = NewsDiscovery(rows: [
            ["name": "Fixture 1080p", "release": NewsRelease(id: "fixture-id")],
            ["name": "Invalid row"]
        ], rawCount: 3, diagnostic: nil, state: .success)
        let news = ManagedSource.news.tvGroup(result, addonID: "news", profile: "fixture")
        let status = try XCTUnwrap(news.managedStatus)
        XCTAssertEqual(status.rawCount, 3)
        XCTAssertEqual(status.parsedCount, 2)
        XCTAssertEqual(status.modelCount, 1)
        let failed = ManagedSource.torrent.tvGroup(ManagedSource.debridResult(["status": 401]),
                                                  addonID: "debrid", profile: "fixture")
        XCTAssertNil(StreamsRepository.emptyReason(for: [news, failed], loading: false))
        XCTAssertEqual(StreamPickerListBuilder.filterTitle(for: failed, showsCount: true), "Torrentio RD · Failed")
        XCTAssertEqual(StreamPickerListBuilder.filterTitle(for: news, showsCount: true), "Usenet (1)")
        for filter: String? in [nil, "news", "debrid"] {
            let rows = StreamPickerListBuilder.displayedStreams(
                streams: news.streams, groups: [failed, news], selectedAddonId: filter,
                sortOption: .default, includeDebrid: false
            )
            XCTAssertEqual(rows.count, filter == "debrid" ? 0 : 1)
            if let stream = rows.first {
                XCTAssertEqual(stream.addonName, ManagedSource.news.rawValue)
                XCTAssertNotNil(UsenetAvailabilityChecker.spec(for: stream))
            }
        }
    }

    func testManagedRowsDiscardedByAdapterAreNotEmptySuccess() {
        let dropped = NewsDiscovery(rows: [["name": "Invalid row"]], rawCount: 1, diagnostic: nil, state: .success)
        let group = ManagedSource.news.tvGroup(dropped, addonID: "news", profile: "fixture")
        XCTAssertEqual(group.managedStatus?.state, .error)
        XCTAssertNotNil(group.error)
        XCTAssertTrue(group.streams.isEmpty)
    }

    func testManagedLinksAreProfileScopedAndLateProviderCanCompete() throws {
        let result = ManagedSource.debridResult(["streams": [
            ["name": "Fixture 720p", "url": "https://example.invalid/fixture", "localPlayerOnly": true] as Object
        ]])
        let group = ManagedSource.library.tvGroup(result, addonID: "debrid", profile: "one")
        let token = try XCTUnwrap(group.streams.first?.directURL.flatMap(URL.init(string:)))
        XCTAssertEqual(token.host, LocalPlaybackLink.domain)
        XCTAssertNil(LocalPlaybackLink.resolve(token, profile: "two"))
        XCTAssertNotNil(LocalPlaybackLink.resolve(token, profile: "one"))
        let waiting = AddonStreamGroup(addonId: "news", displayName: "Usenet", isLoading: true)
        XCTAssertFalse(StreamsRepository.hasGraceTriggeringStream(in: [group, waiting]))
        XCTAssertTrue(StreamsRepository.hasGraceTriggeringStream(in: [group]))
    }
}

extension StreamPickerUsenetRowsTests {
    func testAuthenticatedSearchFixtureThroughMixedPicker() throws {
        let entry = NewsIndexer(apiKey: "sample-indexer-value")
        let xml = try NewsXML.parse(Data("""
        <rss><channel>
          <item><title>Fixture Episode S03E04 1080p</title><guid>opaque-123</guid></item>
          <item><title>Malformed row</title></item>
          <item><title>sample-indexer-value</title><guid>opaque-456</guid></item>
        </channel></rss>
        """.utf8), nzb: false)
        let parsed = NewsDiscovery.parsed(xml, indexer: entry)
        let mixed = NewsDiscovery.combine([.failure(.quota), parsed])
        let group = ManagedSource.news.tvGroup(mixed, addonID: "news", profile: "fixture")
        XCTAssertEqual(group.managedStatus?.rawCount, 3)
        XCTAssertEqual(group.managedStatus?.parsedCount, 1)
        XCTAssertEqual(group.managedStatus?.modelCount, 1)
        XCTAssertEqual(group.error, NewsError.quota.rawValue)
        XCTAssertEqual(StreamPickerListBuilder.filterTitle(for: group, showsCount: true), "Usenet (1) · Partial")
        let row = try XCTUnwrap(group.streams.first)
        let spec = try XCTUnwrap(UsenetAvailabilityChecker.spec(for: row))
        XCTAssertEqual(spec.nzbURL.lastPathComponent, entry.id.uuidString + ".opaque-123")
        XCTAssertFalse(spec.nzbURL.absoluteString.contains(entry.apiKey))
        XCTAssertFalse(row.name?.contains(entry.apiKey) ?? true)
        let empty = try NewsXML.parse(Data("<rss><channel/></rss>".utf8), nzb: false)
        XCTAssertEqual(NewsDiscovery.parsed(empty, indexer: entry).state, .empty)
        XCTAssertEqual(NewsAccount.parameters("tt1234567:3:4")?["ep"], "4")
        XCTAssertEqual(NewsAccount.parameters("tt1234567:3:4")?["season"], "3")
    }

    func testMissingProfileAndBadCredentialsDoNotLookLikeZeroMatches() async {
        let missing = await NewsAccount.discover("tt1234567", profile: nil)
        XCTAssertEqual(missing.state, .skipped)
        XCTAssertNotNil(missing.diagnostic)
        for cause in [NewsError.key, .quota, .index, .format, .storage] {
            let group = ManagedSource.news.tvGroup(.failure(cause), addonID: "news", profile: "fixture")
            XCTAssertEqual(group.managedStatus?.state, .error)
            XCTAssertEqual(group.error, cause.rawValue)
            XCTAssertEqual(StreamsRepository.emptyReason(for: [group], loading: false), .providerFailure)
        }
    }
}

final class TorBoxQuickSetupTests: XCTestCase {
    func testSignedTorBoxRedirectAndHeadersStayPrivate() throws {
        let signed = "https://example.invalid/signed-path?signature=fixture"
        let request = ["user-agent": "Test/1.0", "Origin": "https://origin.example/",
                       "Authorization": "Bearer fixture", "Cookie": "fixture=1",
                       "Referer": "https://example.invalid/auth/private?access_token=fixture"]
        let hints: Object = ["proxyHeaders": ["request": request]]
        let row: Object = ["name": "Sample", "url": signed, "behaviorHints": hints]
        let result = ManagedSource.debridResult(["streams": [row]])
        for source in [ManagedSource.torboxTorrent, .torboxLibrary] {
            let group = source.tvGroup(result, addonID: "fixture", profile: "one")
            let stream = try XCTUnwrap(group.streams.first)
            let ticket = try XCTUnwrap(stream.directURL.flatMap(URL.init(string:)))
            XCTAssertEqual(ticket.host, LocalPlaybackLink.domain)
            XCTAssertEqual(LocalPlaybackLink.resolve(ticket, profile: "one")?.absoluteString, signed)
            XCTAssertNil(LocalPlaybackLink.resolve(ticket, profile: "two"))
            XCTAssertEqual(stream.httpHeaders, ["User-Agent": "Test/1.0", "Origin": "https://origin.example/"])
        }
        let invalid: Object = ["url": signed, "behaviorHints": ["proxyHeaders": [
            "request": ["User-Agent": "bad\r\nHeader: injected", "Referer": "https://user:pass@example.invalid/"]
        ]]]
        let rejected = ManagedSource.torboxLibrary.tvGroup(
            ManagedSource.debridResult(["streams": [invalid]]), addonID: "fixture", profile: "one")
        XCTAssertNil(try XCTUnwrap(rejected.streams.first).httpHeaders)
    }

    func testDiscoveryReusesPendingAndValidResultsOnly() {
        var snapshot = StreamsDiscoveryState(isAnyLoading: true)
        XCTAssertTrue(StreamsRepository.canReuseDiscovery(snapshot, profile: "one"))
        snapshot.isAnyLoading = false
        snapshot.hasResolvedTargets = true
        snapshot.emptyStateReason = .providerFailure
        XCTAssertFalse(StreamsRepository.canReuseDiscovery(snapshot, profile: "one"))
        snapshot.emptyStateReason = .noStreamsFound
        XCTAssertFalse(StreamsRepository.canReuseDiscovery(snapshot, profile: "one"))
        let row: Object = ["url": "https://example.invalid/fixture"]
        snapshot.emptyStateReason = nil
        snapshot.groups = [ManagedSource.torboxTorrent.tvGroup(
            ManagedSource.debridResult(["streams": [row]]), addonID: "fixture", profile: "one")]
        XCTAssertTrue(StreamsRepository.canReuseDiscovery(snapshot, profile: "one"))
        XCTAssertFalse(StreamsRepository.canReuseDiscovery(snapshot, profile: "two"))
        LocalPlaybackLink.clear()
        XCTAssertFalse(StreamsRepository.canReuseDiscovery(snapshot, profile: "one"))
    }

    func testLastLinkDoesNotReuseAnOpaqueTicketOrEarlierURL() throws {
        let profile = "tickets-\(UUID().uuidString)"
        let id = "test-\(UUID().uuidString)"
        defer { LastPlaybackStreamStore.remove(metaId: id, profileId: profile) }
        LastPlaybackStreamStore.save(metaId: id, url: "https://example.invalid/earlier",
                                     season: nil, episode: nil, profileId: profile)
        XCTAssertNotNil(LastPlaybackStreamStore.load(metaId: id, season: nil, episode: nil, profileId: profile))
        let ticket = LocalPlaybackLink.store(try XCTUnwrap(URL(string: "https://example.invalid/fixture")), profile: profile)
        LastPlaybackStreamStore.save(metaId: id, url: ticket, season: nil, episode: nil, profileId: profile)
        XCTAssertNil(LastPlaybackStreamStore.load(metaId: id, season: nil, episode: nil, profileId: profile))
        // Legacy builds could save the token before the in-memory resolver disappeared.
        let entry: [String: Any] = ["url": ticket, "savedAt": Date().timeIntervalSinceReferenceDate]
        ProfileSettings.store(for: profile).set(try JSONSerialization.data(withJSONObject: entry),
                                                forKey: "nuvio.tv.lastPlaybackStream." + id)
        XCTAssertNil(LastPlaybackStreamStore.load(metaId: id, season: nil, episode: nil, profileId: profile))
    }

    private let key = "synthetic-torbox-fixture"
    private let torrent: Object = ["id": "torrentio", "name": "Torrentio TB", "resources": ["stream"]]
    private let library: Object = ["id": "aiostreams", "name": "AIOStreams", "resources": ["stream"]]

    func testSetupAndRetryKeepCredentialsAndLibrariesSeparate() async throws {
        let profile = UUID().uuidString
        defer {
            try? QuickSetup.save(nil, profile, provider: .torbox)
            try? QuickSetup.save(nil, profile)
        }
        let legacy = try JSONDecoder().decode(QuickSetup.self, from: JSONSerialization.data(withJSONObject: [
            "key": key, "libraryPath": "rd/previous", "installed": QuickSetup.aliases
        ]))
        XCTAssertEqual(legacy.provider, .realdebrid)
        try QuickSetup.save(legacy, profile)
        var requests = 0
        let first = try await QuickSetup.configure(key, provider: .torbox, consent: true, previous: legacy) { url, bearer, body in
            requests += 1
            XCTAssertFalse(url.contains("realdebrid") || url.contains("real-debrid") || url.contains("rd/previous"))
            switch requests {
            case 1:
                XCTAssertEqual(url, "https://api.torbox.app/v1/api/user/me")
                XCTAssertEqual(bearer, self.key)
                return (200, ["success": true, "data": ["id": 123]])
            case 2:
                XCTAssertNil(bearer)
                XCTAssertEqual(url, "https://torrentio.strem.fun/torbox=" + self.key + "/manifest.json")
                return (200, self.torrent)
            case 3:
                XCTAssertEqual(url, QuickSetup.hosted + "/api/v1/user")
                XCTAssertNil(bearer)
                let service = (body?["config"] as? Object)?.rows("services").first
                XCTAssertEqual(service?.string("id"), "torbox")
                XCTAssertEqual((service?["credentials"] as? Object)?.string("apiKey"), self.key)
                return (201, ["success": true, "data": ["uuid": UUID().uuidString, "encryptedPassword": "fixture"]])
            default:
                XCTAssertTrue(url.hasPrefix(QuickSetup.hosted + "/stremio/"))
                return (503, [:])
            }
        }
        XCTAssertEqual(requests, 4)
        XCTAssertEqual(first.config.installed, [QuickSetup.torboxTorrent])
        XCTAssertNil(first.config.base(QuickSetup.torrent))
        let retried = try await QuickSetup.configure(key, provider: .torbox, consent: true, previous: first.config) { url, _, body in
            XCTAssertNil(body)
            if url == QuickSetup.Provider.torbox.accountURL { return (200, ["success": true, "data": ["id": 123]]) }
            if url.contains("torrentio") { return (503, [:]) }
            if url.contains("/stream/movie/") { return (200, ["streams": [["url": "https://example.invalid/sample"]]]) }
            return (200, self.library)
        }
        XCTAssertEqual(retried.ready, [QuickSetup.torboxLibrary])
        XCTAssertEqual(retried.config.installed, QuickSetup.Provider.torbox.aliases)
        try QuickSetup.save(retried.config, profile, provider: .torbox)
        XCTAssertEqual(try QuickSetup.read(profile, provider: .torbox)?.libraryPath, first.config.pendingLibraryPath)
        XCTAssertNil(try QuickSetup.read(profile + "-other", provider: .torbox))
        XCTAssertTrue(ManagedSource.enabled(for: profile).contains(.torboxTorrent))
        try ManagedSource.torboxLibrary.uninstall(profile: profile)
        try ManagedSource.torboxTorrent.uninstall(profile: profile)
        XCTAssertNil(try QuickSetup.read(profile, provider: .torbox))
        XCTAssertEqual(try QuickSetup.read(profile)?.libraryPath, "rd/previous")
    }

    func testFailedTorBoxValidationNeverProvisionsAddons() async {
        for code in [200, 401, 403, 429, 500] {
            do {
                _ = try await QuickSetup.configure(key, provider: .torbox, consent: true, previous: nil) { url, _, _ in
                    XCTAssertEqual(url, QuickSetup.Provider.torbox.accountURL)
                    return (code, ["success": false])
                }
                XCTFail("Expected account validation failure")
            } catch let error as QuickSetup.SetupError {
                XCTAssertFalse(error.rawValue.contains("Real-Debrid"))
                XCTAssertFalse(error.rawValue.contains(key))
            } catch { XCTFail("Unexpected error") }
        }
    }

    func testRealDebridStillUsesOriginalSetup() async throws {
        let setup = try await QuickSetup.configure("synthetic-rd-fixture", consent: true, previous: nil) { url, bearer, _ in
            XCTAssertFalse(url.contains("torbox"))
            if bearer != nil {
                XCTAssertEqual(url, QuickSetup.Provider.realdebrid.accountURL)
                return (200, ["type": "premium", "premium": 1])
            }
            if url.contains("realdebrid=") { return (200, self.torrent) }
            return (503, [:])
        }
        XCTAssertEqual(setup.config.installed, [QuickSetup.torrent])
        XCTAssertNil(setup.config.base(QuickSetup.torboxTorrent))
    }
}

extension TorBoxQuickSetupTests {
    func testHostedDiscoveryBothProvidersAndRelaunch() async throws {
        for provider in QuickSetup.Provider.allCases {
            let profile = UUID().uuidString
            defer { try? QuickSetup.save(nil, profile, provider: provider) }
            var posts = 0, probes = 0
            let request: QuickSetup.Request = { url, bearer, body in
                if url == provider.accountURL {
                    XCTAssertEqual(bearer, self.key)
                    if provider == .torbox { return (200, ["success": true, "data": ["id": 1]]) }
                    return (200, ["type": "premium"])
                }
                XCTAssertNil(bearer)
                if url.contains("torrentio.strem.fun") { return (200, self.torrent) }
                if let body {
                    posts += 1
                    let config = body["config"] as? Object
                    XCTAssertEqual(config?.rows("services").map { $0.string("id") }, [provider.rawValue])
                    let presets = config?.rows("presets") ?? []
                    XCTAssertEqual(presets.map { $0.string("type") }, ["stremthruStore", "stremthruTorz"])
                    XCTAssertEqual((presets.last?["options"] as? Object)?["includeP2P"] as? Bool, false)
                    XCTAssertTrue(JSONSerialization.isValidJSONObject(body))
                    return (201, ["success": true, "data": ["uuid": UUID().uuidString, "encryptedPassword": "fake/+?"]])
                }
                XCTAssertTrue(url.contains("/fake%2F%2B%3F/"))
                if url.hasSuffix("manifest.json") { return (200, self.library) }
                XCTAssertTrue(url.hasSuffix("/stream/movie/tt0012349.json"))
                probes += 1
                return (200, ["streams": [["url": "https://example.invalid/play"]]])
            }
            let fresh = try await QuickSetup.configure(key, provider: provider, consent: true, previous: nil, request: request)
            XCTAssertEqual(fresh.ready, provider.aliases)
            XCTAssertNil(fresh.diagnostic)
            try QuickSetup.save(fresh.config, profile, provider: provider)
            let restored = try QuickSetup.read(profile, provider: provider)
            let retry = try await QuickSetup.configure(key, provider: provider, consent: true, previous: restored, request: request)
            XCTAssertEqual(retry.ready, provider.aliases)
            XCTAssertEqual(posts, 1)
            XCTAssertEqual(probes, 2)
        }
    }

    func testLibraryOnlyUpgradePreservesWorkingAccountUntilDiscoveryResponds() async throws {
        let previous = QuickSetup(key: key, libraryPath: "legacy/path", installed: QuickSetup.aliases)
        var status = 429, posts = 0
        var results = [Object]()
        let request: QuickSetup.Request = { url, bearer, body in
            if bearer != nil { return (200, ["type": "premium"]) }
            if url.contains("torrentio.strem.fun") { return (200, self.torrent) }
            if body != nil {
                posts += 1
                return (201, ["success": true, "data": ["uuid": UUID().uuidString, "encryptedPassword": "private-fixture"]])
            }
            if url.hasSuffix("manifest.json") { return (200, self.library) }
            return (status, ["streams": results, "detail": "private-fixture"])
        }
        let failed = try await QuickSetup.configure(key, consent: true, previous: previous, request: request)
        XCTAssertEqual(failed.ready, [QuickSetup.torrent])
        XCTAssertEqual(failed.config.libraryPath, previous.libraryPath)
        XCTAssertNotNil(failed.config.pendingLibraryPath)
        XCTAssertTrue(failed.diagnostic?.contains("429") == true)
        XCTAssertFalse(failed.diagnostic?.contains("private-fixture") == true)
        status = 200
        let retry = try await QuickSetup.configure(key, consent: true, previous: failed.config, request: request)
        XCTAssertEqual(posts, 1)
        XCTAssertNotNil(retry.diagnostic, "Empty discovery must not claim verified links")
        XCTAssertEqual(retry.ready, [QuickSetup.torrent])
        XCTAssertEqual(retry.config.libraryPath, previous.libraryPath)
        XCTAssertEqual(retry.config.pendingLibraryPath, failed.config.pendingLibraryPath)

        results = [["url": "https://example.invalid/play"]]
        let verified = try await QuickSetup.configure(key, consent: true, previous: retry.config, request: request)
        XCTAssertEqual(posts, 1)
        XCTAssertEqual(verified.ready, QuickSetup.aliases)
        XCTAssertNil(verified.diagnostic)
        XCTAssertEqual(verified.config.libraryPath, failed.config.pendingLibraryPath)
        XCTAssertNil(verified.config.pendingLibraryPath)
    }

    func testRejectedHostedPathRepairsOnceAndInvalidRowsCannotReplaceOldKey() async throws {
        let previous = QuickSetup(key: key, libraryPath: "old/path", installed: QuickSetup.aliases, discoveryEnabled: true)
        var posts = 0
        let request: QuickSetup.Request = { url, bearer, body in
            if bearer != nil { return (200, ["type": "premium"]) }
            if url.contains("torrentio.strem.fun") { return (200, self.torrent) }
            if url.contains("old/path") {
                return (200, ["id": "com.aiostreams.viren070", "name": "AIOStreams | ElfHosted",
                              "resources": [String](), "behaviorHints": ["configurationRequired": true]])
            }
            if body != nil {
                posts += 1
                return (201, ["success": true, "data": ["uuid": UUID().uuidString, "encryptedPassword": "fixture"]])
            }
            if url.hasSuffix("manifest.json") { return (200, self.library) }
            return (200, ["streams": [["url": "http://unusable.invalid"]]])
        }
        let failed = try await QuickSetup.configure(key, consent: true, previous: previous, request: request)
        XCTAssertEqual(posts, 1)
        XCTAssertEqual(failed.config.libraryPath, previous.libraryPath)
        XCTAssertEqual(failed.ready, [QuickSetup.torrent])
        let rotated = try await QuickSetup.configure("different-test-key", consent: true, previous: previous, request: request)
        XCTAssertTrue(rotated.ready.isEmpty)
        XCTAssertEqual(rotated.config.key, previous.key)
        XCTAssertEqual(rotated.config.libraryPath, previous.libraryPath)
    }
}
