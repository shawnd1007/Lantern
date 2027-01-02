import CryptoKit
import Security
import XCTest
@testable import NuvioTV

final class LanternLineupTests: XCTestCase {
    func testHouseholdSelectionSeparatesAccountsAndRejectsBadCodes() throws {
        let salt = Data(repeating: 7, count: 16)
        let shared = NewsAccount(user: "fixture", password: "fictional", apiKey: "fixture-index")
        func seal(_ name: String, _ code: String) throws -> Data {
            let account = HouseholdAccount(debrid: name, torbox: "shared-fixture", news: shared)
            let box = try AES.GCM.seal(JSONEncoder().encode(account), using: HouseholdCode.key(code, salt: salt))
            return try XCTUnwrap(box.combined)
        }
        let bundle = HouseholdBundle(salt: salt, accounts: try [seal("one", "0012"), seal("two", "3456")],
                                     guideKey: Data(), guide: Data())
        XCTAssertThrowsError(try bundle.select("12"))
        XCTAssertThrowsError(try bundle.select("0000"))
        let first = try bundle.select("0012")
        let second = try bundle.select("3456")
        XCTAssertEqual(first.debrid, "one")
        XCTAssertEqual(second.debrid, "two")
        XCTAssertEqual(first.torbox, second.torbox)
        XCTAssertEqual(first.news.apiKey, second.news.apiKey)
    }

    @MainActor
    func testBackAfterClosingPlayerMenuStillProtectsUnfocusedTransitions() {
        func swallowed(_ interval: TimeInterval, noFocus: Bool = false, player: Bool = true) -> Bool {
            BackGuardHostView.shouldSwallow(nothingFocused: noFocus, sincePreviousBack: interval,
                                            sinceLastSwallow: .infinity, allowsAppExit: false,
                                            playerActive: player)
        }
        XCTAssertTrue(swallowed(0.02))
        XCTAssertFalse(swallowed(0.18))
        XCTAssertFalse(swallowed(0.40))
        XCTAssertTrue(swallowed(0.40, noFocus: true))
        XCTAssertTrue(swallowed(0.40, player: false))
    }

    func testSavedGuideSurvivesWithoutBundleAndIgnoresReseeding() throws {
        let store = LanternGuideStore(service: "org.lanternplayer.guide-test." + UUID().uuidString)
        defer {
            SecItemDelete([kSecClass as String: kSecClassGenericPassword,
                           kSecAttrService as String: store.service] as CFDictionary)
        }
        let url = try XCTUnwrap(URL(string: "https://example.org/live"))
        let station = LanternStation(id: "sample", name: "Example", group: nil, logo: nil,
                                     stream: url, guideID: nil, feedIndex: 0, playlistID: nil)
        let sample = LanternLineup(channels: [station], groups: [], feeds: [url], refreshPlaylist: nil)
        var large = sample
        large.eventStations = (0..<800).map { _ in
            LanternStation(id: UUID().uuidString, name: UUID().uuidString, group: nil, logo: nil,
                           stream: url, guideID: nil, feedIndex: 0, playlistID: nil)
        }
        let original = LanternLineup.bundled ?? large
        XCTAssertNil(try store.restore())
        try store.seedIfMissing(original)
        try store.seedIfMissing(sample)
        let reopened = LanternGuideStore(service: store.service)
        let recovered = try XCTUnwrap(reopened.restore())
        XCTAssertTrue(recovered.channels == original.channels)
        XCTAssertTrue(recovered.groups == original.groups && recovered.feeds == original.feeds)
        XCTAssertTrue(recovered.refreshPlaylist == original.refreshPlaylist)
        XCTAssertTrue(recovered.eventStations == original.eventStations)
        XCTAssertTrue(recovered.sportStationIDs == original.sportStationIDs)
    }

    func testPrivateLineup() throws {
        guard LanternLineup.installed else { throw XCTSkip("Preset supplied only in the private build") }
        let lineup = try XCTUnwrap(LanternLineup.current)
        XCTAssertTrue(lineup.isValid)
        XCTAssertEqual(lineup.channels.count, 275)
        XCTAssertEqual(lineup.groups.count, 9)
        let visible = Set(lineup.channels.map(\.id))
        let hidden = Set((lineup.eventStations ?? []).map(\.id))
        XCTAssertFalse(hidden.isEmpty)
        XCTAssertTrue(visible.isDisjoint(with: hidden))
        XCTAssertEqual(Set(lineup.sportStations.map(\.id)), (lineup.sportStationIDs ?? []).union(hidden))
        XCTAssertEqual(lineup.channels.filter { $0.group == nil }.count, 20)
        XCTAssertEqual(lineup.channels.compactMap(\.playlistID).count, 13)
        XCTAssertEqual(lineup.channels.compactMap(\.guideID).count, 275)
        XCTAssertTrue(lineup.channels.allSatisfy { $0.channel.streamURL == nil })
        XCTAssertEqual(lineup.channels.compactMap(\.logo).count, 275)
    }

    func testLinkRenewalCannotExpandLineupOrPickDuplicates() throws {
        let data = Data("""
        #EXTM3U
        #EXTINF:-1 tvg-id="1",First
        https://example.org/one
        #EXTINF:-1 tvg-id="2",Second
        https://example.org/two
        #EXTINF:-1 tvg-id="2",Different
        https://example.org/other
        #EXTINF:-1 tvg-id="3",Third
        https://example.org/three
        #EXTINF:-1 tvg-id="4",Fourth
        http://example.org/four
        """.utf8)
        let links = try LanternLineup.renewedStreams(data, allowed: ["1","2","4"])
        XCTAssertEqual(links, ["1": URL(string:"https://example.org/one")!])
    }

    func testLineupRejectsInvalidFeedAndDuplicateIDs() throws {
        let url = URL(string: "https://example.org/stream")!
        let entry = LanternStation(id:"test", name:"Test", group:nil, logo:nil, stream:url, guideID:"test", feedIndex:0, playlistID:nil)
        let invalidFeed = LanternLineup(channels:[entry], groups:[], feeds:[], refreshPlaylist:nil)
        let duplicateIDs = LanternLineup(channels:[entry, entry], groups:[], feeds:[url], refreshPlaylist:nil)
        let lineup = LanternLineup(channels:[entry], groups:[], feeds:[url], refreshPlaylist:nil)
        let encoder = JSONEncoder()
        XCTAssertEqual(try LanternLineup.decode(encoder.encode(lineup)).channels, [entry])
        XCTAssertThrowsError(try LanternLineup.decode(encoder.encode(invalidFeed)))
        XCTAssertThrowsError(try LanternLineup.decode(encoder.encode(duplicateIDs)))
    }
}

#if targetEnvironment(simulator)
extension LanternLineupTests {
    /// Runs only in a disposable simulator host with a synthetic household fixture.
    @MainActor func testIsolatedHouseholdInstallation() throws {
        guard Bundle.main.url(forResource: "FixtureOnly", withExtension: "txt") != nil else {
            throw XCTSkip("Requires an isolated fixture host")
        }
        let bundle = try XCTUnwrap(HouseholdBundle.current)
        let scope = ProfileSettings.activeProfileScope
        XCTAssertThrowsError(try bundle.select("0000"))
        for code in ["0012", "3456", "3456"] {
            let selected = try bundle.select(code)
            guard selected.debrid == "fixture-personal-" + code,
                  selected.torbox == "fixture-shared-torbox", selected.news.user == "fixture" else {
                return XCTFail("Expected synthetic accounts")
            }
            try selected.install(profile: scope)
            XCTAssertTrue(try QuickSetup.read(scope)?.key == selected.debrid)
            XCTAssertTrue(try QuickSetup.read(scope, provider: .torbox)?.key == selected.torbox)
            XCTAssertTrue(UsenetSettings.isEnabled())
            XCTAssertTrue(try NewsAccount.isEnabled(scope))
            XCTAssertEqual(UsenetSettings.configuredServers().count, 1)
            let sources = ManagedSource.enabled(for: scope)
            XCTAssertEqual(Set(sources), [.torrent, .torboxTorrent, .news])
            let rows = CinemetaCatalogRepository.configuredStreamAddonPreferences
            for source in sources {
                XCTAssertEqual(rows.filter { $0.url == source.alias && $0.enabled }.count, 1)
            }
        }
    }
}
#endif
