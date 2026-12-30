import XCTest
@testable import NuvioTV

final class LanternLineupTests: XCTestCase {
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

    func testPrivateLineup() throws {
        guard LanternLineup.installed else { throw XCTSkip("Preset supplied only in the private build") }
        let lineup = try XCTUnwrap(LanternLineup.bundled)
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
