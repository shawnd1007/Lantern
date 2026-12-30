import Foundation
import XCTest
@testable import NuvioTV

final class LanternChannelGuideTests: XCTestCase {
    private let now = Date(timeIntervalSince1970: 1_795_000_000)
    private let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    private let first = LanternGuideFeed.Target(id: "one", name: "Network One", guideID: "broadcaster-1", feedIndex: 0)
    private let other = LanternGuideFeed.Target(id: "two", name: "Network Two", guideID: "broadcaster-1", feedIndex: 1)
    private let either = LanternGuideFeed.Target(id: "three", name: "Network Three", guideID: "broadcaster-3", feedIndex: -1)

    override func setUpWithError() throws {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try FileManager.default.removeItem(at: directory)
    }

    private func feed(_ index: Int = 0) -> LanternGuideFeed {
        LanternGuideFeed(index: index, url: URL(string: "https://example.invalid/fixture-guide")!,
                         targets: [first, other, either], directory: directory)
    }

    private func row(_ title: String, _ start: Double, _ end: Double, channel: String = "broadcaster-1") -> IPTVProgramme {
        IPTVProgramme(channelID: channel, title: title, start: now.addingTimeInterval(start), end: now.addingTimeInterval(end))
    }

    private func current(_ sources: [LanternGuideFeed], offset: Double = 0) -> [String: String] {
        var output = [String: IPTVProgramme]()
        for source in sources { source.collectCurrent(at: now.addingTimeInterval(offset), into: &output) }
        return output.mapValues(\.title)
    }

    func testSameGuideIDsOnDifferentFeedsStayIsolatedAndUnassignedChannelsUsePresetOrder() {
        var primary = feed()
        var secondary = feed(1)
        secondary.accept([row("B", -20, 30), row("Backup", -10, 30, channel: "broadcaster-3")], at: now)
        XCTAssertEqual(current([primary, secondary]), ["two": "B", "three": "Backup"])
        primary.accept([row("A", -20, 30), row("Preferred", -10, 30, channel: "broadcaster-3")], at: now)
        XCTAssertEqual(current([primary, secondary]), ["one": "A", "two": "B", "three": "Preferred"])
    }

    func testBoundariesAndFailedRefreshNeverShowExpiredListings() {
        var primary = feed()
        primary.accept([row("Earlier", -30, 20), row("Later", 20, 40)], at: now)
        primary.accept(nil, at: now)
        XCTAssertEqual(primary.refreshAt, now.addingTimeInterval(120))
        primary.accept([], at: now)
        XCTAssertEqual(primary.refreshAt, now.addingTimeInterval(300))
        XCTAssertEqual(current([primary]), ["one": "Earlier"])
        XCTAssertEqual(current([primary], offset: 20), ["one": "Later"])
        XCTAssertTrue(current([primary], offset: 40).isEmpty)
    }

    func testPartialRefreshRetainsStillValidStationsAndRollsOverToRevisedSchedule() {
        var primary = feed()
        primary.accept([row("Live", -30, 20), row("Other", -30, 40, channel: "broadcaster-3")], at: now)
        primary.accept([row("Revised", 15, 60)], at: now)
        XCTAssertEqual(current([primary]), ["one": "Live", "three": "Other"])
        XCTAssertEqual(current([primary], offset: 15), ["one": "Revised", "three": "Other"])
        XCTAssertEqual(primary.programmes(for: "one").map(\.title), ["Live", "Revised"])
        XCTAssertEqual(primary.programmes(for: "one").first?.end, now.addingTimeInterval(15))
    }

    func testGuideLoadsOnlyThePresetStationsAcrossAFullLineup() async throws {
        let targets = (0..<275).map {
            LanternGuideFeed.Target(id: "station-\($0)", name: "Network \($0)", guideID: "guide-\($0)", feedIndex: 0)
        }
        var primary = LanternGuideFeed(index: 0, url: URL(string: "https://example.invalid/fixture-guide")!,
                                      targets: targets, directory: directory)
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [LanternGuideFixtureProtocol.self]
        let session = URLSession(configuration: configuration)
        defer { session.invalidateAndCancel() }

        let result = try await primary.load(session: session, at: now)
        XCTAssertEqual(result.count, 275)
        primary.accept(result, at: now)
        let playing = current([primary])
        XCTAssertEqual(playing.count, 275)
        XCTAssertEqual(playing["station-274"], "Show 274")
        XCTAssertNil(playing["station-275"])
    }

    func testCachedScheduleContainsNoFeedOrStationIdentifiersAndRejectsChangedLineup() throws {
        var primary = feed()
        primary.accept([row("Live", -30, 2000)], at: now)
        let files = try FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)
        let data = try Data(contentsOf: XCTUnwrap(files.first))
        XCTAssertNil(data.range(of: Data("fixture-guide".utf8)))
        XCTAssertNil(data.range(of: Data("broadcaster-1".utf8)))
        var restored = feed()
        restored.restore(at: now)
        XCTAssertEqual(current([restored]), ["one": "Live"])
        XCTAssertEqual(restored.refreshAt, primary.refreshAt)
        var changed = LanternGuideFeed(index: 0, url: URL(string: "https://example.invalid/fixture-guide")!,
                                     targets: [either], directory: directory)
        changed.restore(at: now)
        XCTAssertTrue(current([changed]).isEmpty)
    }

    func testXMLTVEventMetadataIsBoundedAndLocalToOneProgramme() throws {
        let xml = """
        <tv>
          <programme channel="sport" start="20261118110000 +0000" stop="20261118120000 +0000">
            <title><![CDATA[NFL Football]]></title>
            <sub-title>  Giants &amp; <![CDATA[Bills]]>  </sub-title><live/>
          </programme>
          <programme channel="sport" start="20261118120000 +0000" stop="20261118130000 +0000">
            <title>Highlights</title><sub-title>\(String(repeating: "A", count: 210))</sub-title>
            <previously-shown start="20261117120000 +0000"/>
          </programme>
          <programme channel="sport" start="20261118130000 +0000" stop="20261118140000 +0000">
            <title>News</title><sub-title>   </sub-title>
          </programme>
        </tv>
        """
        let rows = try IPTVXMLTV.parse(Data(xml.utf8), channelIDs: ["sport"],
                                       window: Date.distantPast..<Date.distantFuture)
        XCTAssertEqual(rows.map(\.title), ["NFL Football", "Highlights", "News"])
        XCTAssertEqual(rows.map(\.subtitle), ["Giants & Bills", String(repeating: "A", count: 180), nil])
        XCTAssertEqual(rows.map(\.isLive), [true, nil, nil])
        XCTAssertEqual(rows.map(\.isRepeat), [nil, true, nil])

        let older = Data(#"{"channelID":"sport","title":"News","start":0,"end":60}"#.utf8)
        let cached = try JSONDecoder().decode(IPTVProgramme.self, from: older)
        XCTAssertNil(cached.subtitle)
        XCTAssertNil(cached.isLive)
        XCTAssertNil(cached.isRepeat)
    }

    func testScoresKeepOvernightLiveAndOnlyNext24Hours() throws {
        let clock = try XCTUnwrap(ISO8601DateFormatter().date(from: "2026-07-15T05:00:00Z"))
        func game(_ id: String, _ date: String, _ state: String, _ status: String = "STATUS_SCHEDULED") -> [String: Any] {
            let sides: [[String: Any]] = [
                ["homeAway": "away", "team": ["displayName": "American All-Stars", "logo": "http://example.invalid/a.png"]],
                ["homeAway": "home", "team": ["displayName": "National All-Stars", "logo": "https://example.invalid/n.png"]]
            ]
            let part: [String: Any] = [
                "date": date, "competitors": sides, "type": ["abbreviation": "ALLSTAR"],
                "status": ["type": ["state": state, "name": status]],
                "broadcasts": [["names": ["FOX", "ERADM", "Fox"]]]
            ]
            return ["id": id, "name": "American All-Stars at National All-Stars", "competitions": [part]]
        }
        let games = [
            game("overnight", "2026-07-15T02:00Z", "in", "STATUS_IN_PROGRESS"),
            game("soon", "2026-07-16T04:59Z", "pre"),
            game("soon", "2026-07-16T04:59Z", "pre"),
            game("boundary", "2026-07-16T05:00Z", "pre"),
            game("final", "2026-07-15T02:00Z", "post", "STATUS_FINAL"),
            game("postponed", "2026-07-15T08:00Z", "pre", "STATUS_POSTPONED")
        ]
        let data = try JSONSerialization.data(withJSONObject: ["events": games])
        let scores = LanternScores.parse(data, competition: "MLB", now: clock)
        XCTAssertEqual(scores.map(\.id), ["MLB:overnight", "MLB:soon"])
        XCTAssertEqual(scores.map(\.live), [true, false])
        let firstGame = try XCTUnwrap(scores.first)
        XCTAssertTrue(firstGame.title.contains("All-Star"))
        XCTAssertEqual(firstGame.broadcasts, ["FOX"])
        XCTAssertNil(firstGame.awayLogo)
        XCTAssertEqual(firstGame.homeLogo?.scheme, "https")
    }

    func testEventOrderingKeepsLiveFirstAndJaguarsFirstWithinEachGroup() {
        let clock = Date(timeIntervalSince1970: 1_800_000_000)
        func fixture(_ id: String, _ team: String, _ offset: Double, _ league: String = "NFL") -> LanternFixture {
            LanternFixture(id: id, competition: league, title: "\(team) at Miami", away: team, home: "Miami",
                           awayLogo: nil, homeLogo: nil, start: clock.addingTimeInterval(offset),
                           live: offset < 0, broadcasts: ["CBS"])
        }
        let fixtures = [
            fixture("later", "Jacksonville Jaguars", 7200),
            fixture("other", "Buffalo Bills", -3600),
            fixture("college", "South Alabama Jaguars", 900, "NCAA Football"),
            fixture("first", "Jacksonville Jaguars", -1800),
            fixture("limit", "Jacksonville Jaguars", 86400)
        ]
        let events = LanternEvents.build(fixtures: fixtures, stations: [], listings: [:], now: clock)
        XCTAssertEqual(events.map(\.id), ["first", "other", "later", "college"])
        XCTAssertEqual(events.map(\.followed), [true, false, true, false])
        XCTAssertTrue(events.allSatisfy { $0.broadcasts.isEmpty && $0.stationName == nil })
    }

    func testRegionalGameRequiresMatchingTeamsAndLeagueAndCombinesSimulcasts() throws {
        let clock = Date(timeIntervalSince1970: 1_800_000_000)
        let start = clock.addingTimeInterval(-900)
        let fixture = LanternFixture(id: "game", competition: "NFL", title: "Jacksonville Jaguars at Houston Texans",
                                     away: "Jacksonville Jaguars", home: "Houston Texans", awayLogo: nil,
                                     homeLogo: nil, start: start, live: true, broadcasts: ["CBS"])
        let stations = ["CBS Jacksonville", "CBS", "CBS Houston", "ABC", "FOX"].map {
            LanternStation(id: $0, name: $0, group: nil, logo: nil, stream: URL(string: "https://example.invalid/game")!,
                           guideID: nil, feedIndex: 0, playlistID: nil)
        }
        func listing(_ station: String, _ title: String, _ subtitle: String? = nil) -> IPTVProgramme {
            IPTVProgramme(channelID: station, title: title, start: start, end: clock.addingTimeInterval(3600),
                          subtitle: subtitle, isLive: true)
        }
        let rows = [
            "CBS Jacksonville": [listing("CBS Jacksonville", "NFL Football", fixture.title)],
            "CBS Houston": [listing("CBS Houston", "NFL Football", fixture.title)],
            "CBS": [listing("CBS", "NFL Football · Buffalo Bills at New York Giants")],
            "ABC": [listing("ABC", "MLB Baseball", fixture.title)],
            "FOX": [listing("FOX", "NFL Football", "Jacksonville Jaguars at Miami Dolphins")]
        ]
        let events = LanternEvents.build(fixtures: [fixture, fixture], stations: stations, listings: rows, now: clock)
        let matches = events.filter { $0.id == fixture.id }
        XCTAssertEqual(matches.count, 1)
        XCTAssertEqual(try XCTUnwrap(matches.first).broadcasts.map(\.name), ["CBS Jacksonville", "CBS Houston"])
        let missing = LanternEvents.build(fixtures: [fixture], stations: [stations[1]], listings: [:], now: clock)
        XCTAssertTrue(try XCTUnwrap(missing.first).broadcasts.isEmpty)
    }

    func testGuideOnlyEventsSkipStudiosReplaysAndUnselectedSports() {
        let clock = Date(timeIntervalSince1970: 1_800_000_000)
        let channel = LanternStation(id: "sports", name: "Sports", group: nil, logo: nil,
                                     stream: URL(string: "https://example.invalid/sports")!,
                                     guideID: nil, feedIndex: 0, playlistID: nil)
        func row(_ title: String, _ offset: Double, live: Bool = true, replay: Bool = false) -> IPTVProgramme {
            let start = clock.addingTimeInterval(offset)
            return IPTVProgramme(channelID: channel.id, title: title, start: start, end: start.addingTimeInterval(1200),
                                 isLive: live, isRepeat: replay)
        }
        let schedule = [
            row("Formula E · Monaco E-Prix", -300),
            row("NHRA Drag Racing · Nationals", 1800),
            row("NFL Live", 3600),
            row("NFL Studio Analysis", 5400),
            row("UFC Fight Night", 7200, replay: true),
            row("Formula 1 Highlights", 9000),
            row("NFL Football", 10800, live: false),
            row("NBA Basketball", 12600),
            row("College Football Division II Championship", 14400),
            row("Formula E · London E-Prix", 86400)
        ]
        let events = LanternEvents.build(fixtures: [], stations: [channel], listings: [channel.id: schedule], now: clock)
        XCTAssertEqual(events.map(\.competition), ["Formula E", "NHRA Drag Racing"])
        XCTAssertEqual(events.map(\.isLive), [true, false])
        XCTAssertEqual(events.compactMap(\.stationName), ["Sports", "Sports"])
    }
}

private final class LanternGuideFixtureProtocol: URLProtocol, @unchecked Sendable {
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        let rows = (0..<300).map { index in
            """
            <programme start="20261118110000 +0000" stop="20261118120000 +0000" channel="guide-\(index)">
                <title>Show \(index)</title>
            </programme>
            """
        }
        let response = HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: Data("<tv>\(rows.joined())</tv>".utf8))
        client?.urlProtocolDidFinishLoading(self)
    }

    override func stopLoading() {}
}
