import XCTest

final class RemoteTests: XCTestCase {
    @MainActor
    func testRemoteNavigatesTabsOnePressAtATime() throws {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments.append("-LanternUITest")
        // Supply the grid explicitly. Fresh installs have no service catalog.
        let servicesForGrid = "nfx hbm dnp amp atp pmp pcp hlu cru stz act bbc bbo cpd al4 clv crc cts gop iqi itv jhs mgl mp9 mbi nfk nlz vik sha shd sgo sst sonyliv vil zee"
        let manifest: [String: Any] = [
            "id": "pw.ers.netflix-catalog", "name": "Navigation fixture", "version": "1.0.0",
            "types": ["movie"], "resources": ["catalog"],
            "catalogs": servicesForGrid.split(separator: " ").map { ["type": "movie", "id": String($0)] }
        ]
        let fixture = try JSONSerialization.data(withJSONObject: manifest)
        app.launchEnvironment["LANTERN_UI_MANIFEST"] = String(decoding: fixture, as: UTF8.self)
        app.launch()
        let surface = app.descendants(matching: .any).matching(identifier: "LanternRemote").firstMatch
        XCTAssertTrue(surface.waitForExistence(timeout: 25))
        let remote = XCUIRemote.shared
        func expectFocus(_ label: String, page: String? = nil, timeout: TimeInterval = 5) {
            // The accessibility label tracks focus. The value changes when Select opens a page.
            let match = page.map { NSPredicate(format: "label == %@ AND value == %@", label, $0) }
                ?? NSPredicate(format: "label == %@", label)
            expectation(for: match, evaluatedWith: surface)
            waitForExpectations(timeout: timeout)
        }

        let services = "Streaming Services"
        expectFocus("Home", timeout: 25)
        remote.press(.up)
        expectFocus("Home")
        for label in ["Discover", "Genres", services] {
            remote.press(.right)
            expectFocus(label)
        }
        remote.press(.left)
        expectFocus("Genres")
        remote.press(.right)
        expectFocus(services)
        remote.press(.select)
        expectFocus(services, page: services, timeout: 25)
        remote.press(.down)
        expectFocus("Movies", page: services)
        remote.press(.down)
        expectFocus("Netflix", page: services)
        remote.press(.right)
        expectFocus("HBO Max", page: services)
        // Return through the same column, including rows above the viewport.
        for _ in 0..<6 { remote.press(.down) }
        expectFocus("SkyShowtime")
        for _ in 0..<3 { remote.press(.up) }
        expectFocus("Criterion Channel")
        remote.press(.up)
        expectFocus("BBC iPlayer")
        remote.press(.up)
        expectFocus("Peacock")
        remote.press(.up)
        expectFocus("HBO Max")
        remote.press(.up)
        expectFocus("Movies", page: services)
        remote.press(.up)
        expectFocus(services, page: services)

        remote.press(.home)
        XCTAssertTrue(app.wait(for: .runningBackground, timeout: 5) || app.state == .runningBackgroundSuspended)
        app.activate()
        expectFocus(services, page: services)
        remote.press(.right)
        expectFocus("Library", page: services)
        remote.press(.right)
        expectFocus("Search", page: services)
        remote.press(.select)
        expectFocus("Search", page: "Search")
        remote.press(.down)
        expectFocus("Search titles")
        remote.press(.select)
        XCTAssertTrue(app.alerts.firstMatch.waitForExistence(timeout: 5))
        remote.press(.menu)
        XCTAssertTrue(app.alerts.firstMatch.waitForNonExistence(timeout: 5))
        expectFocus("Search titles")
        remote.press(.up)
        expectFocus("Search", page: "Search")
    }

    @MainActor
    func testRemoteOpensSetupFieldsAndReturnsFromKeyboard() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments.append("-LanternSetupTest")
        app.launch()
        let surface = app.descendants(matching: .any).matching(identifier: "LanternRemote").firstMatch
        XCTAssertTrue(surface.waitForExistence(timeout: 25))
        // A fresh store opens guided setup automatically after the manifests load.
        let ready = NSPredicate(format: "value == 'Set up Lantern' AND label == 'Set up later'")
        expectation(for: ready, evaluatedWith: surface)
        waitForExpectations(timeout: 25)
        let remote = XCUIRemote.shared
        func press(_ button: XCUIRemote.Button) {
            remote.press(button)
            RunLoop.current.run(until: Date().addingTimeInterval(0.15))
        }
        func seek(_ labels: [String], moves: [XCUIRemote.Button]) -> Bool {
            for move in moves {
                if labels.contains(surface.label) { return true }
                press(move)
            }
            return labels.contains(surface.label)
        }
        XCTAssertTrue(seek(["AIOMetadata install link","AIOStreams install link"],
                           moves: [.down,.down,.left,.up,.right,.down,.down,.left]), surface.label)
        let first = surface.label
        press(.select)
        XCTAssertTrue(app.alerts.firstMatch.waitForExistence(timeout: 5), first)
        press(.menu)
        XCTAssertTrue(app.alerts.firstMatch.waitForNonExistence(timeout: 5))
        XCTAssertTrue(surface.waitForExistence(timeout: 5))
        XCTAssertEqual(surface.label, first)
        let second = first == "AIOMetadata install link" ? "AIOStreams install link" : "AIOMetadata install link"
        let towardSecond: XCUIRemote.Button = first == "AIOMetadata install link" ? .right : .left
        XCTAssertTrue(seek([second], moves: Array(repeating: towardSecond, count: 4)), surface.label)
        press(.select)
        XCTAssertTrue(app.alerts.firstMatch.waitForExistence(timeout: 5), second)
        press(.menu)
        XCTAssertTrue(app.alerts.firstMatch.waitForNonExistence(timeout: 5))
        XCTAssertEqual(surface.label, second)
        press(.right)
        XCTAssertEqual(surface.label, "Connect")
        let shot = XCTAttachment(screenshot: app.screenshot())
        shot.name = "Apple TV guided setup"; shot.lifetime = .keepAlways; add(shot)
    }
}
