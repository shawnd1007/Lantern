import XCTest

/// Settings search, opened by the first Select after a launch.
///
/// On tvOS 27.2 the sidebar tab view builds the Settings page again while the
/// system keyboard loads for the first time in the process, right after the
/// search opens. The search kept whether it was open in that page's own state,
/// so it closed again and the focus went to the first category. Every launch
/// is a new process, so this test always opens the search on a first keyboard
/// load.
///
/// Run it on a new install, which opens the guest profile with tvOS's own
/// sidebar. It skips rather than choose a profile or change a setting.
@MainActor
final class SettingsSearchUITests: XCTestCase {
    func testBuildChangesAppearOnceAndReturnFocusToHome() throws {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["-nuvio.auth.skippedLogin", "YES"]
        app.launch()
        let button = app.buttons["lantern-changes-close"]
        XCTAssertTrue(button.waitForExistence(timeout: 25), "Use a fresh build 51 installation.")
        XCTAssertTrue(waitForFocus(within: button, timeout: 5))
        for title in ["Playback info", "Next episodes", "Quick Setup"] {
            XCTAssertTrue(app.staticTexts[title].exists)
        }
        attachScreenshot(named: "Lantern 51 changes")
        XCUIRemote.shared.press(.select)
        XCTAssertTrue(button.waitForNonExistence(timeout: 5))
        try openTab("Library", in: app)
        app.terminate()
        app.launch()
        XCTAssertTrue(app.collectionViews["Sidebar"].waitForExistence(timeout: 20))
        XCTAssertFalse(button.waitForExistence(timeout: 4))
    }

    func testQuickSetupProviderFormsAndBack() throws {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["-nuvio.auth.skippedLogin", "YES"]
        app.launch()
        try openSettings(in: app)
        for title in ["Integrations", "Manage Add-ons", "Quick Setup"] {
            let button = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", title)).firstMatch
            XCTAssertTrue(button.waitForExistence(timeout: 10))
            selectTVElement(button, in: app)
        }
        for name in ["Real-Debrid", "TorBox", "Usenet", "Real-Debrid + Usenet", "TorBox + Usenet"] {
            // SwiftUI lists focus the containing cell, not its nested button.
            let option = app.cells.containing(.button, identifier: "setup.option." + name).firstMatch
            XCTAssertTrue(option.waitForExistence(timeout: 5))
            selectTVElement(option, in: app)
            let fields = app.descendants(matching: .any)
            if name != "Usenet" {
                let provider = name.hasPrefix("TorBox") ? "torbox" : "realdebrid"
                XCTAssertTrue(fields.matching(identifier: "setup.key." + provider).firstMatch.waitForExistence(timeout: 5))
            }
            if name.contains("Usenet") {
                for field in ["user", "password", "apiKey"] {
                    XCTAssertTrue(fields.matching(identifier: "setup.news." + field).firstMatch.waitForExistence(timeout: 5))
                }
            }
            selectTVElement(app.cells.containing(.button, identifier: "setup.connect").firstMatch, in: app)
            let expected = name.contains("Usenet") ? "Newshosting" : name
            let message = app.staticTexts.matching(NSPredicate(
                format: "identifier == 'setup.status' AND label CONTAINS %@", expected
            )).firstMatch
            XCTAssertTrue(message.waitForExistence(timeout: 5))
            if name == "TorBox" {
                selectTVElement(app.cells.containing(.button, identifier: "setup.back").firstMatch, in: app)
            } else {
                XCUIRemote.shared.press(.menu)
            }
            XCTAssertTrue(option.waitForExistence(timeout: 5))
            XCTAssertTrue(waitForFocus(within: option, timeout: 5))
        }
    }

    func testUsenetConfigurationEditors() throws {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["-nuvio.auth.skippedLogin", "YES"]
        app.launch()
        try openSettings(in: app)
        let category = app.buttons["Integrations"]
        XCTAssertTrue(category.waitForExistence(timeout: 10))
        selectTVElement(category, in: app)
        func action(_ title: String) -> XCUIElement {
            app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", title)).firstMatch
        }
        XCTAssertTrue(action("Test All").waitForExistence(timeout: 10))
        for (title, field) in [("Add Server", "Host"), ("Add Indexer", "API Endpoint")] {
            let row = action(title)
            XCTAssertTrue(row.waitForExistence(timeout: 10))
            selectTVElement(row, in: app)
            XCTAssertTrue(app.staticTexts[field].waitForExistence(timeout: 10))
            XCUIRemote.shared.press(.menu)
            XCTAssertTrue(row.waitForExistence(timeout: 10))
            XCTAssertTrue(waitForFocus(within: row, timeout: 5))
        }
    }

    func testClickOnlySearchReturnsToKeyboardAndSidebar() throws {
        try exerciseClickOnlySearch(style: "Netflix", resultPrefix: "netflix-search-result-grid:")
    }

    func testClickOnlyNativeSearchReturnsToKeyboardAndSidebar() throws {
        try exerciseClickOnlySearch(style: "Native", resultPrefix: "native-search-result-")
    }

    private func exerciseClickOnlySearch(style: String, resultPrefix: String) throws {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["-nuvio.auth.skippedLogin", "YES", "-nuvio.tv.settings.layout.searchStyle", style]
        app.launch()
        let setting = try openRemoteSetting(in: app)
        if (setting.value as? String) == "Off" { selectTVElement(setting, in: app) }
        XCTAssertEqual(setting.value as? String, "On")
        try openTab("Search", in: app)
        let keyboard = app.keyboards.firstMatch
        if !hasFocus(within: keyboard) {
            XCUIRemote.shared.press(.up)
        }
        XCTAssertTrue(waitForFocus(within: keyboard, timeout: 10))
        // On a fresh English tvOS simulator, Up from the first Discover filter
        // lands on Space in the linear keyboard. Enter "ab" with clicks.
        XCUIRemote.shared.press(.right)
        XCUIRemote.shared.press(.select)
        XCUIRemote.shared.press(.right)
        XCUIRemote.shared.press(.select)
        let result = app.buttons.matching(
            NSPredicate(format: "identifier BEGINSWITH %@", resultPrefix)
        ).firstMatch
        XCTAssertTrue(result.waitForExistence(timeout: 30), "Search should return a title.")
        selectTVElement(result, in: app)
        let addToLibrary = app.buttons.matching(
            NSPredicate(format: "label CONTAINS[c] %@", "Add to library")
        ).firstMatch
        XCTAssertTrue(addToLibrary.waitForExistence(timeout: 15))
        selectTVElement(addToLibrary, in: app)
        XCUIRemote.shared.press(.menu)
        XCTAssertTrue(waitForFocus(within: result, timeout: 10), "Returning from details should restore the result.")
        XCUIRemote.shared.press(.menu)
        let returnedToKeyboard = waitForFocus(within: keyboard, timeout: 10)
        if !returnedToKeyboard {
            attachScreenshot(named: "search-back-focus")
            print(app.debugDescription)
        }
        XCTAssertTrue(returnedToKeyboard, "Back from a result should reach the keyboard.")
        XCUIRemote.shared.press(.menu)
        XCTAssertTrue(waitForFocus(within: app.collectionViews["Sidebar"], timeout: 10), "Back from the keyboard should reach navigation.")
    }

    /// Private preset, English tvOS simulator. Select only tabs and category filters.
    func testLanternLiveGrid() throws {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["-nuvio.auth.skippedLogin", "YES"]
        app.launch()
        try openTab("Home", in: app)
        let live = app.collectionViews["Sidebar"].cells.containing(NSPredicate(format: "label == %@", "Live TV")).firstMatch
        if !live.waitForExistence(timeout: 3) { throw XCTSkip("Requires the private preset.") }
        try openTab("Live TV", in: app)

        let count = app.staticTexts["lantern.live.count"]
        let all = app.buttons["lantern.live.group.0"]
        let entertainment = app.buttons["lantern.live.group.1"]
        let first = app.buttons["lantern.live.channel.0"]
        let focusedCard = app.buttons.matching(NSPredicate(
            format: "identifier BEGINSWITH %@ AND hasFocus == true", "lantern.live.channel."
        )).firstMatch

        XCTAssertTrue(count.waitForExistence(timeout: 20))
        XCTAssertEqual(count.label, "275 channels")
        XCTAssertTrue(first.waitForExistence(timeout: 10))
        XCTAssertFalse(first.label.isEmpty)
        XCTAssertTrue(all.exists)
        XCTAssertEqual(all.label, "All")
        XCTAssertTrue(entertainment.exists)
        XCTAssertTrue(entertainment.label.contains("Entertainment"))
        attachScreenshot(named: "lantern-live-275")

        selectTVElement(entertainment, in: app)
        XCTAssertTrue(count.wait(for: \.label, toEqual: "119 channels", timeout: 5))
        XCUIRemote.shared.press(.down)
        XCTAssertTrue(focusedCard.waitForExistence(timeout: 5))
        let start = focusedCard.identifier
        XCUIRemote.shared.press(.right)
        XCTAssertTrue(focusedCard.waitForExistence(timeout: 5))
        XCTAssertNotEqual(focusedCard.identifier, start)
        let next = focusedCard.identifier
        XCUIRemote.shared.press(.down)
        XCTAssertTrue(focusedCard.waitForExistence(timeout: 5))
        XCTAssertNotEqual(focusedCard.identifier, next)
        attachScreenshot(named: "lantern-live-entertainment")

        XCUIRemote.shared.press(.up)
        XCUIRemote.shared.press(.up)
        selectTVElement(all, in: app)
        XCTAssertTrue(count.wait(for: \.label, toEqual: "275 channels", timeout: 5))
        XCUIRemote.shared.press(.down)
        XCTAssertTrue(focusedCard.waitForExistence(timeout: 5))
        let firstRowID = focusedCard.identifier
        for _ in 0..<7 { XCUIRemote.shared.press(.down) }
        XCTAssertTrue(focusedCard.waitForExistence(timeout: 5))
        XCTAssertNotEqual(focusedCard.identifier, firstRowID)
        XCTAssertTrue(app.frame.contains(CGPoint(x: focusedCard.frame.midX, y: focusedCard.frame.midY)))
        attachScreenshot(named: "lantern-live-scrolled")
    }

    func testLibrarySortSurvivesRelaunch() throws {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["-nuvio.auth.skippedLogin", "YES"]
        app.launch()
        try openTab("Library", in: app)
        let sort = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "Sort:")).firstMatch
        XCTAssertTrue(sort.waitForExistence(timeout: 10))
        selectTVElement(sort, in: app)
        let title = app.buttons.matching(NSPredicate(format: "label == %@", "Title A-Z")).firstMatch
        XCTAssertTrue(title.waitForExistence(timeout: 5))
        XCUIRemote.shared.press(.down)
        XCTAssertTrue(waitForFocus(within: title, timeout: 5))
        XCUIRemote.shared.press(.select)
        XCTAssertTrue(app.buttons["Sort: Title A-Z"].waitForExistence(timeout: 5))
        app.terminate()
        app.launch()
        try openTab("Library", in: app)
        XCTAssertTrue(app.buttons["Sort: Title A-Z"].waitForExistence(timeout: 10))
    }

    func testClickOnlyRemoteSettingSurvivesRelaunch() throws {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["-nuvio.auth.skippedLogin", "YES"]
        app.launch()

        var setting = try openRemoteSetting(in: app)
        XCTAssertEqual(setting.value as? String, "Off")
        selectTVElement(setting, in: app)
        XCTAssertEqual(setting.value as? String, "On")
        app.terminate()
        app.launch()
        setting = try openRemoteSetting(in: app)
        XCTAssertEqual(setting.value as? String, "On")
    }

    func testSearchOpenedByFirstSelectStaysOpen() throws {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["-nuvio.auth.skippedLogin", "YES"]
        app.launch()

        try openSettings(in: app)

        let field = app.buttons["settings-search-field"]
        XCTAssertTrue(field.waitForExistence(timeout: 10), "Settings should show its search field.")
        selectTVElement(field, in: app)

        // The open search covers the categories column, the field included, and
        // its keyboard takes the focus once it has loaded.
        let keyboard = app.keyboards.firstMatch
        XCTAssertTrue(waitForFocus(within: keyboard, timeout: 10), "The search should open with focus on its keyboard.")
        XCTAssertFalse(field.exists, "The search should cover the categories column.")
        _ = XCTWaiter.wait(for: [XCTestExpectation(description: "hold")], timeout: 2)
        XCTAssertTrue(hasFocus(within: keyboard), "The keyboard should keep the focus.")
        XCTAssertFalse(field.exists, "The search should stay open.")
        attachScreenshot(named: "settings-search-open")
    }

    /// Left from Home's content moves the focus to tvOS's sidebar, whose tabs
    /// are cells; Down moves it to Settings.
    private func openSettings(in app: XCUIApplication) throws {
        try openTab("Settings", in: app)
    }

    private func openRemoteSetting(in app: XCUIApplication) throws -> XCUIElement {
        try openSettings(in: app)
        let appearance = app.buttons["Appearance"]
        XCTAssertTrue(appearance.waitForExistence(timeout: 10))
        selectTVElement(appearance, in: app)
        let setting = app.buttons.matching(
            NSPredicate(format: "label CONTAINS %@", "Click-Only Remote Navigation")
        ).firstMatch
        XCTAssertTrue(setting.waitForExistence(timeout: 10))
        return setting
    }

    private func openTab(_ name: String, in app: XCUIApplication) throws {
        let changes = app.buttons["lantern-changes-close"]
        let sidebar = app.collectionViews["Sidebar"]
        let profilePicker = app.staticTexts.matching(
            NSPredicate(format: "label BEGINSWITH[c] %@ AND label CONTAINS[c] %@", "Who", "watching")
        ).firstMatch
        let shown = XCTNSPredicateExpectation(
            predicate: NSPredicate { _, _ in sidebar.exists || profilePicker.exists || changes.exists },
            object: nil
        )
        _ = XCTWaiter.wait(for: [shown], timeout: 20)
        if changes.waitForExistence(timeout: 2) {
            XCUIRemote.shared.press(.menu)
            XCTAssertTrue(sidebar.waitForExistence(timeout: 10))
        }
        if profilePicker.exists {
            throw XCTSkip("The app asks who's watching; run on a new install, which opens the guest profile.")
        }
        guard sidebar.exists else {
            throw XCTSkip("tvOS's sidebar isn't shown; turn off the Nuvio Icon Sidebar and the top navigation.")
        }
        let target = sidebar.cells.containing(NSPredicate(format: "label == %@", name)).firstMatch
        let focusedTab = sidebar.cells.matching(NSPredicate(format: "hasFocus == true")).firstMatch
        for _ in 0..<12 {
            if target.hasFocus {
                XCUIRemote.shared.press(.select)
                return
            }
            if focusedTab.exists {
                let direction: XCUIRemote.Button = target.exists && target.frame.midY < focusedTab.frame.midY ? .up : .down
                XCUIRemote.shared.press(direction)
            } else {
                XCUIRemote.shared.press(.left)
            }
            _ = XCTWaiter.wait(for: [XCTestExpectation(description: "focus moves")], timeout: 0.6)
        }
        XCTFail("The focus did not reach \(name) in the sidebar.")
    }

    /// The element or one of its descendants, such as a key, has the focus.
    private func hasFocus(within element: XCUIElement) -> Bool {
        element.exists && (element.hasFocus
            || element.descendants(matching: .any).matching(NSPredicate(format: "hasFocus == true")).firstMatch.exists)
    }

    private func waitForFocus(within element: XCUIElement, timeout: TimeInterval) -> Bool {
        let focused = XCTNSPredicateExpectation(
            predicate: NSPredicate { _, _ in self.hasFocus(within: element) },
            object: nil
        )
        return XCTWaiter.wait(for: [focused], timeout: timeout) == .completed
    }

    private func attachScreenshot(named name: String) {
        let attachment = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }
}
