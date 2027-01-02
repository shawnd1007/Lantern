import SwiftUI
import UIKit
import os

private let brandingLog = Logger(subsystem: "org.lanternplayer.tvos", category: "branding")

enum NuvioBranding {
    static let key = "nuvio.tv.device.nuvioBranding"
    /// The icon chosen under App Icon.
    static let appIconKey = "nuvio.tv.device.appIcon.v2"
    /// Where the icon was stored while App Icon depended on the switch.
    static let legacyAppIconKey = "nuvio.tv.device.appIcon"
    /// Alternate primary watermark icon wearing the Christmas hat in season.
    static let brandSeasonalIconName = "BrandIconSeasonal"

    /// App Icon used to work only while Nuvio Branding was on. The first launch without that
    /// rule keeps the icon that was showing: the app's own icon where the switch was off, the
    /// chosen Nuvio icon otherwise.
    static func migrateAppIconIfNeeded(defaults: UserDefaults = .standard) {
        guard defaults.object(forKey: appIconKey) == nil else { return }
        let saved = defaults.string(forKey: legacyAppIconKey).flatMap(NuvioAppIcon.init(rawValue:))
        let icon: NuvioAppIcon = defaults.bool(forKey: key) ? (saved ?? .original) : .classic
        defaults.set(icon.rawValue, forKey: appIconKey)
    }

    static var appIcon: NuvioAppIcon {
        NuvioAppIcon(rawValue: UserDefaults.standard.string(forKey: appIconKey) ?? "") ?? .classic
    }

    static func wantedIconName(appIcon: NuvioAppIcon, seasonalHat: Bool) -> String? {
        appIcon == .classic ? nil : (seasonalHat ? appIcon.seasonalHomeScreenIconName : appIcon.homeScreenIconName)
    }

    /// Puts the Home Screen icon in line with the chosen icon and Seasonal Effects.
    /// tvOS shows its own notice when the icon changes.
    @MainActor
    static func applyIcon(date: Date = Date()) {
        let app = UIApplication.shared
        guard app.supportsAlternateIcons else { return }
        let seasonalHat = NuvioSeason.showsHat(enabled: NuvioSeason.isEnabled(), date: date)
        let wanted = wantedIconName(appIcon: appIcon, seasonalHat: seasonalHat)
        guard app.alternateIconName != wanted else { return }
        app.setAlternateIconName(wanted) { error in
            if let error {
                brandingLog.error("App icon change failed: \(error.localizedDescription, privacy: .public)")
            }
        }
    }
}

/// The app icons: the six the desktop app offers, Liquid Glass, and the app's
/// own icon. The first seven are alternate icons; the app's own stays the
/// primary one.
enum NuvioAppIcon: String, CaseIterable, Identifiable {
    case original
    case arcticBlue = "arctic_blue"
    case emerald
    case roseGold = "rose_gold"
    case copper
    case graphite
    case liquidGlass = "liquid_glass"
    /// The app's own icon, last in the picker: the one icon that is not a Nuvio mark.
    case classic

    var id: String { rawValue }

    var label: String {
        switch self {
        case .original: return L10n.string("tvos_app_icon_original", fallback: "Original")
        case .arcticBlue: return L10n.string("tvos_app_icon_arctic_blue", fallback: "Arctic Blue")
        case .emerald: return L10n.string("tvos_app_icon_emerald", fallback: "Emerald")
        case .roseGold: return L10n.string("tvos_app_icon_rose_gold", fallback: "Rose Gold")
        case .copper: return L10n.string("tvos_app_icon_copper", fallback: "Copper")
        case .graphite: return L10n.string("tvos_app_icon_graphite", fallback: "Graphite")
        case .liquidGlass: return L10n.string("tvos_app_icon_liquid_glass", fallback: "Liquid Glass")
        case .classic: return "NuvioTVOS"
        }
    }

    private var assetSuffix: String {
        switch self {
        case .original: return "Original"
        case .arcticBlue: return "ArcticBlue"
        case .emerald: return "Emerald"
        case .roseGold: return "RoseGold"
        case .copper: return "Copper"
        case .graphite: return "Graphite"
        case .liquidGlass: return "LiquidGlass"
        case .classic: return "Classic"
        }
    }

    /// The icon's name in the asset catalog. Project.swift lists every name in
    /// `ASSETCATALOG_COMPILER_ALTERNATE_APPICON_NAMES`.
    var alternateIconName: String { "NuvioIcon\(assetSuffix)" }

    /// What `setAlternateIconName` takes for this icon: nil for the app's own, the primary icon.
    var homeScreenIconName: String? { self == .classic ? nil : alternateIconName }

    /// What `setAlternateIconName` takes while Seasonal Effects wears the hat.
    var seasonalHomeScreenIconName: String {
        self == .classic ? NuvioBranding.brandSeasonalIconName : "\(alternateIconName)Seasonal"
    }

    var previewImageName: String { "NuvioIconPreview\(assetSuffix)" }
}

/// What the launch splash waits for. The app sets `appIsPreparing` while it covers Home to
/// prepare the first profile; the splash stays up over that cover and fades once it has
/// lifted, so nothing else is seen between the launch animation and Home, the profile
/// picker or the sign-in screen.
@MainActor @Observable
final class LaunchSplashGate {
    static let shared = LaunchSplashGate()
    var appIsPreparing = false

    /// The splash never stays longer than this, whatever the app is doing.
    nonisolated static let longestStay: Duration = .seconds(6)
    /// After the app's own cover has lifted, the splash waits for that cover's fade to end.
    nonisolated static let settleAfterCover: Duration = .milliseconds(300)

    /// The splash goes once its own time is up and the app is not preparing a profile, or when
    /// it has stayed its longest.
    nonisolated static func splashShouldLeave(elapsed: Duration, hold: Duration, appIsPreparing: Bool) -> Bool {
        if elapsed >= longestStay { return true }
        return elapsed >= hold && !appIsPreparing
    }
}

/// The launch cover uses the same local Lantern mark in every profile.
struct LaunchSplashOverlay: View {
    @State private var visible = true
    @State private var hasAppliedLaunchIcon = false
    @Environment(\.scenePhase) private var scenePhase

    var body: some View {
        Group {
            if visible {
                Group {
                    ZStack {
                        Color.black
                        VStack(spacing: 6) {
                            Image("Ember").resizable().frame(width: 210, height: 210)
                            Text("Lantern").font(.system(size: 84, weight: .bold, design: .rounded))
                        }
                    }
            }
            .ignoresSafeArea()
            .allowsHitTesting(false)
            .accessibilityHidden(true)
            .transition(.opacity)
            .task {
                let clock = ContinuousClock()
                let start = clock.now
                let hold = Duration.milliseconds(1200)
                var waitedForApp = false
                while !LaunchSplashGate.splashShouldLeave(
                    elapsed: clock.now - start,
                    hold: hold,
                    appIsPreparing: LaunchSplashGate.shared.appIsPreparing
                ) {
                    if clock.now - start >= hold { waitedForApp = true }
                    do { try await Task.sleep(for: .milliseconds(50)) } catch { return }
                }
                if waitedForApp { try? await Task.sleep(for: LaunchSplashGate.settleAfterCover) }
                withAnimation(.easeOut(duration: 0.35)) { visible = false }
                try? await Task.sleep(for: .milliseconds(400))
                guard !Task.isCancelled else { return }
                hasAppliedLaunchIcon = true
                NuvioBranding.applyIcon()
            }
        }
        }
        .onChange(of: scenePhase) { _, phase in
            if phase == .active, hasAppliedLaunchIcon {
                NuvioBranding.applyIcon()
            }
        }
    }
}

enum NuvioSeason {
    static let key = "nuvio.tv.device.seasonalEffects"
    static let defaultEnabled = true

    /// Reads the switch like `@AppStorage(wrappedValue: defaultEnabled)`: on until turned off,
    /// while still honouring `-nuvio.tv.device.seasonalEffects NO`.
    static func isEnabled(in defaults: UserDefaults = .standard) -> Bool {
        guard defaults.object(forKey: key) != nil else { return defaultEnabled }
        return defaults.bool(forKey: key)
    }

    static func isChristmas(_ date: Date, timeZone: TimeZone = .autoupdatingCurrent) -> Bool {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone
        let parts = calendar.dateComponents([.month, .day], from: date)
        return parts.month == 12 || (parts.month == 1 && (parts.day ?? 31) <= 6)
    }

    struct WordmarkHat: Equatable {
        let imageSize: CGSize
        /// The box of the "n" in the image.
        let letter: CGRect
        let center: CGPoint
        let scale: CGFloat

        /// NuvioWordmark, the symbol and the name, shown with Nuvio Branding on. Its "n" is the
        /// animation's "N" glyph at the same size, so the hat sits where the hat layer does.
        static let nuvio = WordmarkHat(
            imageSize: CGSize(width: 1085, height: 344),
            letter: CGRect(x: 380, y: 96, width: 135, height: 124),
            center: CGPoint(x: 438, y: 63),
            scale: 0.758
        )
        /// BrandWordmark, the name alone, shown on the sign-in screen with Nuvio Branding off.
        static let brand = WordmarkHat(
            imageSize: CGSize(width: 278, height: 66),
            letter: CGRect(x: 3, y: 6, width: 51, height: 52),
            center: CGPoint(x: 24.9, y: -7.5),
            scale: 0.2855
        )
    }

    /// The hat's centre and scale on the wordmark drawn to fit `size`, as `scaledToFit` draws it.
    static func wordmarkHatPlacement(_ hat: WordmarkHat = .nuvio, in size: CGSize) -> (center: CGPoint, scale: CGFloat) {
        let image = hat.imageSize
        let fit = min(size.width / image.width, size.height / image.height)
        let left = (size.width - image.width * fit) / 2
        let top = (size.height - image.height * fit) / 2
        return (CGPoint(x: left + hat.center.x * fit, y: top + hat.center.y * fit), hat.scale * fit)
    }

    /// The Nuvio logo wears the hat in the season with the switch on, with or without Nuvio
    /// Branding: the name alone, shown with Branding off, is the logo most people see.
    static func showsHat(enabled: Bool, date: Date) -> Bool {
        enabled && isChristmas(date)
    }

}

private struct ChristmasHatDrawing: View {
    var body: some View {
        Canvas { context, _ in
            var cap = Path()
            cap.move(to: CGPoint(x: 38, y: 112))
            cap.addQuadCurve(to: CGPoint(x: 212, y: 106), control: CGPoint(x: 136, y: -84))
            cap.addQuadCurve(to: CGPoint(x: 157, y: 74), control: CGPoint(x: 183, y: 75))
            cap.addLine(to: CGPoint(x: 177, y: 120))
            cap.closeSubpath()
            context.fill(cap, with: .linearGradient(
                Gradient(colors: [.red, Color(red: 0.65, green: 0.02, blue: 0.08)]),
                startPoint: CGPoint(x: 65, y: 35), endPoint: CGPoint(x: 145, y: 129)))
            context.fill(Path(roundedRect: CGRect(x: 23, y: 98, width: 168, height: 45),
                              cornerRadius: 22), with: .color(.white))
            context.fill(Path(ellipseIn: CGRect(x: 188, y: 86, width: 44, height: 44)), with: .color(.white))
        }
        .frame(width: 234, height: 150)
        .accessibilityHidden(true)
        .allowsHitTesting(false)
    }
}

/// The hat on the "n" of the still NuvioWordmark image, on the sign-in and profile loading
/// screens. Lay it over the image after its frame, so it gets the image's size.
struct SeasonalWordmarkHat: View {
    var hat: NuvioSeason.WordmarkHat = .nuvio
    @AppStorage(NuvioSeason.key, store: .standard) private var enabled = NuvioSeason.defaultEnabled

    var body: some View {
        if NuvioSeason.showsHat(enabled: enabled, date: Date()) {
            GeometryReader { proxy in
                let placement = NuvioSeason.wordmarkHatPlacement(hat, in: proxy.size)
                ChristmasHatDrawing()
                    .scaleEffect(placement.scale)
                    .rotationEffect(.degrees(-13))
                    .position(placement.center)
            }
            .accessibilityHidden(true)
            .allowsHitTesting(false)
        }
    }
}

struct SeasonalHomeSnow: View {
    @AppStorage(NuvioSeason.key, store: .standard) private var enabled = NuvioSeason.defaultEnabled
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.scenePhase) private var phase

    var body: some View {
        if enabled && !reduceMotion && phase == .active {
            TimelineView(.everyMinute) { clock in
                if NuvioSeason.isChristmas(clock.date) {
                    TimelineView(.animation(minimumInterval: 1.0 / 24)) { tick in
                        Canvas { context, size in
                            let time = tick.date.timeIntervalSinceReferenceDate
                            for i in 0..<32 {
                                let seed = Double(i)
                                let progress = (time / (9 + Double(i % 7)) + seed * 0.37)
                                    .truncatingRemainder(dividingBy: 1)
                                let x = (seed + 0.5) * size.width / 32 + 14 * sin(time * 0.5 + seed)
                                let y = progress * size.height - 6
                                let diameter = CGFloat(2 + i % 4)
                                let flake = CGRect(x: x, y: y, width: diameter, height: diameter)
                                context.fill(Path(ellipseIn: flake), with: .color(.white.opacity(0.32 * (1 - progress))))
                            }
                        }
                        .frame(maxHeight: 220)
                        .frame(maxHeight: .infinity, alignment: .top)
                        .ignoresSafeArea()
                    }
                }
            }
        }
    }
}

struct EmberWordmark: View {
    let height: CGFloat
    var body: some View {
        HStack(spacing: height * 0.16) {
            Image("Ember").resizable().frame(width: height, height: height)
                .clipShape(RoundedRectangle(cornerRadius: height * 0.24))
            Text("Lantern").font(.system(size: height * 0.63, weight: .bold, design: .rounded))
                .foregroundStyle(.white)
        }
    }
}
