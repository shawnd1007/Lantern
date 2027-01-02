import UIKit
import XCTest
@testable import NuvioTV

/// Settings > Look > Appearance > Nuvio Branding and App Icon.
final class NuvioBrandingTests: XCTestCase {
    func testChristmasUsesLocalMidnightAtBothBoundaries() throws {
        let local = try XCTUnwrap(TimeZone(secondsFromGMT: 3600))
        let formatter = ISO8601DateFormatter()
        for (timestamp, expected) in [
            ("2026-11-30T22:59:59Z", false),
            ("2026-11-30T23:00:00Z", true),
            ("2026-12-25T10:00:00Z", true),
            ("2027-01-06T22:59:59Z", true),
            ("2027-01-06T23:00:00Z", false),
        ] {
            let date = try XCTUnwrap(formatter.date(from: timestamp))
            XCTAssertEqual(NuvioSeason.isChristmas(date, timeZone: local), expected, timestamp)
        }
    }

    /// The sign-in and profile loading screens draw the still wordmark at different sizes.
    func testTheStillWordmarkHatSitsOnTheNAtAnySize() {
        let full = NuvioSeason.wordmarkHatPlacement(in: CGSize(width: 1085, height: 344))
        XCTAssertEqual(full.center.x, 438, accuracy: 0.5)
        XCTAssertEqual(full.center.y, 63, accuracy: 0.5)
        XCTAssertEqual(full.scale, 0.758, accuracy: 0.001)

        let signIn = NuvioSeason.wordmarkHatPlacement(in: CGSize(width: 1085 * 120 / 344, height: 120))
        XCTAssertEqual(signIn.center.x, 438 * 120 / 344, accuracy: 0.5)
        XCTAssertEqual(signIn.center.y, 63 * 120 / 344, accuracy: 0.5)
        XCTAssertEqual(signIn.scale, 0.758 * 120 / 344, accuracy: 0.001)

        // A frame wider than the image centres it, and the hat moves with it.
        let wide = NuvioSeason.wordmarkHatPlacement(in: CGSize(width: 1085, height: 172))
        XCTAssertEqual(wide.center.x, (1085 - 542.5) / 2 + 219, accuracy: 0.5)
        XCTAssertEqual(wide.center.y, 31.5, accuracy: 0.5)
    }

    /// On both still wordmarks the hat sits on the "n" as the hat layer sits on the animation's
    /// "N": centred over the letter's left half, its middle a quarter of the letter above it,
    /// and 1.3 times as wide as the letter.
    func testEachStillWordmarkHasTheHatOnItsN() {
        for hat in [NuvioSeason.WordmarkHat.nuvio, .brand] {
            let n = hat.letter
            let placement = NuvioSeason.wordmarkHatPlacement(hat, in: hat.imageSize)
            XCTAssertEqual(placement.center.x, n.minX + 0.43 * n.width, accuracy: n.width * 0.03)
            XCTAssertEqual(placement.center.y, n.minY - 0.26 * n.height, accuracy: n.height * 0.03)
            XCTAssertEqual(234 * placement.scale, 1.31 * n.width, accuracy: n.width * 0.03)
        }
    }

    /// The default logo, with Nuvio Branding off, gets the hat too.
    func testTheHatShowsInSeasonWithTheSwitchWhateverTheBranding() throws {
        let formatter = ISO8601DateFormatter()
        let december = try XCTUnwrap(formatter.date(from: "2026-12-20T12:00:00Z"))
        let february = try XCTUnwrap(formatter.date(from: "2027-02-20T12:00:00Z"))
        XCTAssertTrue(NuvioSeason.showsHat(enabled: true, date: december))
        XCTAssertFalse(NuvioSeason.showsHat(enabled: false, date: december))
        XCTAssertFalse(NuvioSeason.showsHat(enabled: true, date: february))
    }

    func testSeasonalEffectsIsOnUntilTurnedOff() {
        withSavedValue(for: NuvioSeason.key) { defaults in
            defaults.removeObject(forKey: NuvioSeason.key)
            XCTAssertTrue(NuvioSeason.isEnabled(in: defaults))
            defaults.set(false, forKey: NuvioSeason.key)
            XCTAssertFalse(NuvioSeason.isEnabled(in: defaults))
            defaults.set(true, forKey: NuvioSeason.key)
            XCTAssertTrue(NuvioSeason.isEnabled(in: defaults))
        }
    }

    func testTheLaunchSplashStaysWhileTheAppPreparesTheFirstProfile() {
        XCTAssertFalse(LaunchSplashGate.splashShouldLeave(elapsed: .seconds(1), hold: .seconds(1.5), appIsPreparing: false))
        XCTAssertTrue(LaunchSplashGate.splashShouldLeave(elapsed: .seconds(1.5), hold: .seconds(1.5), appIsPreparing: false))
        XCTAssertFalse(LaunchSplashGate.splashShouldLeave(elapsed: .seconds(3), hold: .seconds(1.5), appIsPreparing: true))
    }

    func testTheLaunchSplashNeverStaysLongerThanItsLimit() {
        XCTAssertTrue(LaunchSplashGate.splashShouldLeave(elapsed: .seconds(6), hold: .seconds(1.5), appIsPreparing: true))
    }

    func testDeviceAppearanceRemainsLocal() {
        // The switch and the icon belong to this Apple TV, not to the synced settings.
        XCTAssertFalse(SettingsKey.all.contains(NuvioBranding.key))
        XCTAssertFalse(SettingsKey.all.contains(NuvioBranding.appIconKey))
        XCTAssertFalse(SettingsKey.all.contains(NuvioBranding.legacyAppIconKey))
    }

    func testAnUnknownSavedIconFallsBackToTheAppsOwnIcon() {
        withSavedValue(for: NuvioBranding.appIconKey) { defaults in
            defaults.set("no-such-icon", forKey: NuvioBranding.appIconKey)
            XCTAssertEqual(NuvioBranding.appIcon, .classic)
            defaults.set(NuvioAppIcon.copper.rawValue, forKey: NuvioBranding.appIconKey)
            XCTAssertEqual(NuvioBranding.appIcon, .copper)
        }
    }

    /// The desktop app's six icons in its order, then Liquid Glass, then the app's own icon.
    func testThePickerListsTheSevenMarksThenTheAppsOwnIcon() {
        XCTAssertEqual(
            NuvioAppIcon.allCases.map(\.label),
            ["Original", "Arctic Blue", "Emerald", "Rose Gold", "Copper", "Graphite", "Liquid Glass", "NuvioTVOS"]
        )
    }

    /// The app's own icon is the primary one, so choosing it clears the alternate icon.
    func testTheAppsOwnIconIsThePrimaryIconAndTheOthersAreAlternates() {
        XCTAssertNil(NuvioAppIcon.classic.homeScreenIconName)
        for icon in NuvioAppIcon.allCases where icon != .classic {
            XCTAssertEqual(icon.homeScreenIconName, icon.alternateIconName, icon.rawValue)
        }
    }

    /// App Icon no longer depends on Nuvio Branding. The first launch after that keeps the icon
    /// that was showing: the app's own where the switch was off, the chosen Nuvio icon otherwise.
    func testTheFirstLaunchKeepsTheIconThatWasShowing() throws {
        func migrated(branding: Any?, legacy: String?, current: String? = nil) throws -> String? {
            let name = "NuvioBrandingTests.\(UUID().uuidString)"
            let defaults = try XCTUnwrap(UserDefaults(suiteName: name))
            defer { defaults.removePersistentDomain(forName: name) }
            if let branding { defaults.set(branding, forKey: NuvioBranding.key) }
            if let legacy { defaults.set(legacy, forKey: NuvioBranding.legacyAppIconKey) }
            if let current { defaults.set(current, forKey: NuvioBranding.appIconKey) }
            NuvioBranding.migrateAppIconIfNeeded(defaults: defaults)
            return defaults.string(forKey: NuvioBranding.appIconKey)
        }
        XCTAssertEqual(try migrated(branding: nil, legacy: nil), "classic")
        XCTAssertEqual(try migrated(branding: false, legacy: "copper"), "classic")
        XCTAssertEqual(try migrated(branding: true, legacy: "copper"), "copper")
        XCTAssertEqual(try migrated(branding: true, legacy: nil), "original")
        XCTAssertEqual(try migrated(branding: true, legacy: "no-such-icon"), "original")
        // A choice made after the change is left alone.
        XCTAssertEqual(try migrated(branding: false, legacy: "copper", current: "emerald"), "emerald")
    }

    func testWantedIconNameFollowsIconAndSeasonalHat() {
        XCTAssertNil(NuvioBranding.wantedIconName(appIcon: .classic, seasonalHat: false))
        // Lantern's primary icon stays in place during seasonal effects.
        XCTAssertNil(NuvioBranding.wantedIconName(appIcon: .classic, seasonalHat: true))
        XCTAssertEqual(
            NuvioBranding.wantedIconName(appIcon: .liquidGlass, seasonalHat: false),
            "NuvioIconLiquidGlass"
        )
        XCTAssertEqual(
            NuvioBranding.wantedIconName(appIcon: .liquidGlass, seasonalHat: true),
            "NuvioIconLiquidGlassSeasonal"
        )
    }

    func testLanternShipsOnlyItsOwnHomeScreenIcon() {
        // The asset catalog compiler lists each alternate icon it built here,
        // from ASSETCATALOG_COMPILER_ALTERNATE_APPICON_NAMES in Project.swift:
        // keyed by name, or as a plain list of names.
        let icons = Bundle.main.object(forInfoDictionaryKey: "CFBundleIcons") as? [String: Any]
        let built: Set<String>
        switch icons?["CFBundleAlternateIcons"] {
        case let names as [String]: built = Set(names)
        case let byName as [String: Any]: built = Set(byName.keys)
        default: built = []
        }
        XCTAssertTrue(built.isEmpty, "Lantern does not ship upstream alternate icons.")
        // The app's own icon stays the primary one.
        let primary = icons?["CFBundlePrimaryIcon"]
        XCTAssertNotNil(primary)
        XCTAssertFalse(String(describing: primary ?? "").contains("NuvioIcon"))
    }

    func testLanternSplashShipsWithoutObsoleteLaunchAssets() {
        for icon in NuvioAppIcon.allCases {
            XCTAssertNotNil(UIImage(named: icon.previewImageName), icon.previewImageName)
        }
        XCTAssertNotNil(UIImage(named: "NuvioWordmark"))
        XCTAssertNotNil(UIImage(named: "Ember"))
        XCTAssertNil(Bundle.main.path(forResource: "NuvioLaunchAnimation", ofType: "json"))
        XCTAssertNil(Bundle.main.path(forResource: "NuvioLaunchBanner", ofType: "png"))
        // The splash drawn over the first second with Nuvio Branding off.
        XCTAssertNotNil(UIImage(named: "SplashScreenLegacy"))
    }

    private func withSavedValue(for key: String, _ body: (UserDefaults) -> Void) {
        let defaults = UserDefaults.standard
        let saved = defaults.object(forKey: key)
        defer {
            if let saved {
                defaults.set(saved, forKey: key)
            } else {
                defaults.removeObject(forKey: key)
            }
        }
        body(defaults)
    }
}
