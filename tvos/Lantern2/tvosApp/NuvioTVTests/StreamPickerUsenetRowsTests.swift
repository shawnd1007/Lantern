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
