import CryptoKit
import ImageIO
import SwiftUI
import UIKit

/// The entire lineup is curated. The first filter includes ungrouped stations too.
@MainActor
struct LanternChannelGrid: View {
    let channels: [LanternStation]
    let groups: [String]
    let nowPlaying: [String: IPTVProgramme]
    let onPlay: (LanternStation) -> Void
    var isActive: Bool = true

    @Namespace private var channelScope
    @State private var group: String?
    @State private var returnID: String?
    @FocusState private var focusedStation: String?
    @Environment(\.isEnabled) private var enabled

    private var visible: [LanternStation] {
        guard let group else { return channels }
        return channels.filter { $0.group == group }
    }

    var body: some View {
        let stations = visible
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .firstTextBaseline, spacing: 20) {
                Text("Live TV")
                    .font(.system(size: 46, weight: .bold))
                    .accessibilityAddTraits(.isHeader)
                Text("\(stations.count) channels")
                    .font(.system(size: 23, weight: .medium))
                    .foregroundStyle(.white.opacity(0.64))
                    .accessibilityIdentifier("lantern.live.count")
                Spacer()
                TimelineView(.everyMinute) { tick in
                    Text(tick.date, style: .time)
                        .font(.system(size: 25, weight: .medium).monospacedDigit())
                        .foregroundStyle(.white.opacity(0.74))
                }
            }
            .padding(.horizontal, 16)
            .padding(.bottom, 14)
            filters
                .disabled(returnID != nil)
            grid(stations)
        }
        .focusScope(channelScope)
        .foregroundStyle(.white)
        .padding(.horizontal, 44)
        .padding(.top, 44)
        .background(Color(white: 0.115).ignoresSafeArea())
        .ignoresSafeArea(edges: .bottom)
        .onChange(of: groups) { _, values in
            if let group, !values.contains(group) { self.group = nil }
        }
    }

    private var filters: some View {
        ScrollView(.horizontal) {
            HStack(spacing: 14) {
                filter(nil, index: 0)
                ForEach(Array(groups.enumerated()), id: \.element) { index, value in
                    filter(value, index: index + 1)
                }
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 12)
        }
        .scrollIndicators(.hidden)
        .focusSection()
    }

    private func filter(_ value: String?, index: Int) -> some View {
        Button {
            guard group != value else { return }
            returnID = nil
            group = value
        } label: {
            Text(value ?? "All")
                .font(.system(size: 22, weight: .semibold))
                .lineLimit(1)
                .fixedSize()
                .padding(.horizontal, 19)
                .frame(height: 48)
        }
        .buttonStyle(LanternChannelFilterStyle(selected: group == value))
        .focusEffectDisabled()
        .accessibilityIdentifier("lantern.live.group.\(index)")
        .accessibilityAddTraits(group == value ? .isSelected : [])
    }

    private func grid(_ stations: [LanternStation]) -> some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 208), spacing: 20)], spacing: 20) {
                    ForEach(Array(stations.enumerated()), id: \.element.id) { index, station in
                        let programme = nowPlaying[station.id]
                        Button {
                            returnID = station.id
                            onPlay(station)
                        } label: {
                            LanternChannelTile(station: station, programme: programme)
                        }
                        .buttonStyle(LanternChannelButtonStyle())
                        .focusEffectDisabled()
                        .disabled(returnID != nil && returnID != station.id)
                        .focused($focusedStation, equals: station.id)
                        .prefersDefaultFocus(returnID == station.id, in: channelScope)
                        .accessibilityIdentifier("lantern.live.channel.\(index)")
                        .accessibilityLabel([station.name, programme?.title].compactMap { $0 }.joined(separator: ", "))
                        .id(station.id)
                    }
                }
                .padding(.horizontal, 16)
                .padding(.top, 18)
                .padding(.bottom, 96)
                .background(TVTopBarScrollAnchor(isActive: isActive))
            }
            // New filters always start on the first row, even after a long scroll.
            .id(group)
            .accessibilityIdentifier("lantern.live.grid")
            .focusSection()
            .task(id: isActive && enabled ? returnID : nil) {
                // An overlay may nil out focus as it closes. Restore only after
                // playback, never in response to an ordinary lazy grid scroll.
                guard isActive, enabled, let target = returnID else { return }
                guard stations.contains(where: { $0.id == target }) else {
                    returnID = nil
                    return
                }
                proxy.scrollTo(target)
                // The persistent tab is transparent under the player. Allow the
                // focus engine to finish dismissing it before requesting focus.
                try? await Task.sleep(for: .milliseconds(320))
                guard !Task.isCancelled, returnID == target else { return }
                focusedStation = target
                // Allow the requested card to receive focus before unblocking
                // neighbouring buttons, even if the player failed to open.
                try? await Task.sleep(for: .milliseconds(80))
                guard !Task.isCancelled, returnID == target else { return }
                returnID = nil
            }
        }
    }
}

private struct LanternChannelFilterStyle: ButtonStyle {
    let selected: Bool
    @Environment(\.isFocused) private var focused
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .foregroundStyle(focused || selected ? Color.black : Color.white)
            .background(.white.opacity(focused ? 1 : (selected ? 0.78 : 0.10)), in: Capsule())
            .overlay(Capsule().inset(by: -5).stroke(.white.opacity(focused ? 1 : 0), lineWidth: 3))
            .scaleEffect(reduceMotion ? 1 : (configuration.isPressed ? 0.97 : (focused ? 1.045 : 1)))
            .animation(reduceMotion ? nil : .easeOut(duration: 0.12), value: focused)
    }
}

private struct LanternChannelButtonStyle: ButtonStyle {
    @Environment(\.isFocused) private var focused
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func makeBody(configuration: Configuration) -> some View {
        let shape = RoundedRectangle(cornerRadius: 17, style: .continuous)
        configuration.label
            .foregroundStyle(focused ? Color.black : Color.white)
            .background(focused ? Color.white : Color(white: 0.195))
            .clipShape(shape)
            .overlay(shape.strokeBorder(.white.opacity(focused ? 1 : 0.06), lineWidth: focused ? 4 : 1))
            .scaleEffect(reduceMotion ? 1 : (configuration.isPressed ? 0.99 : (focused ? 1.06 : 1)))
            .animation(reduceMotion ? nil : .easeOut(duration: 0.14), value: focused)
    }
}

private struct LanternChannelTile: View {
    let station: LanternStation
    let programme: IPTVProgramme?
    var artHeight: CGFloat = 105
    @State private var logo: LanternStationLogo?

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            ZStack {
                if let logo {
                    Color(uiColor: logo.background)
                    Image(uiImage: logo.image)
                        .resizable()
                        .scaledToFit()
                        .padding(.horizontal, 18)
                        .padding(.vertical, 12)
                } else {
                    let seed = station.name.utf8.reduce(0) { ($0 * 31 + Int($1)) % 360 }
                    Color(hue: Double(seed) / 360, saturation: 0.55, brightness: 0.54)
                    Text(station.name)
                        .font(.system(size: 26, weight: .bold))
                        .lineLimit(2)
                        .minimumScaleFactor(0.7)
                        .multilineTextAlignment(.center)
                        .foregroundStyle(.white)
                        .padding(.horizontal, 10)
                }
            }
            .frame(maxWidth: .infinity)
            .frame(height: artHeight)
            .overlay(alignment: .bottom) {
                if let programme, programme.end > programme.start {
                    TimelineView(.everyMinute) { tick in
                        let elapsed = tick.date.timeIntervalSince(programme.start)
                        let duration = programme.end.timeIntervalSince(programme.start)
                        GeometryReader { bounds in
                            Color.white.opacity(0.30)
                            Color.white.frame(width: bounds.size.width * min(max(elapsed / duration, 0), 1))
                        }
                        .frame(height: 5)
                    }
                }
            }
            VStack(alignment: .leading, spacing: 1) {
                Text(programme?.title ?? station.name)
                    .font(.system(size: 21, weight: .semibold))
                if programme != nil {
                    Text(station.name)
                        .font(.system(size: 19, weight: .medium))
                        .opacity(0.70)
                }
            }
            .lineLimit(1)
            .padding(.horizontal, 13)
            .frame(maxWidth: .infinity, minHeight: 68, alignment: .leading)
        }
        .task(id: station.logo) {
            guard let url = station.logo else { logo = nil; return }
            let loaded = await LanternStationLogoStore.shared.image(for: url)
            if !Task.isCancelled { logo = loaded }
        }
    }
}

/// Compute a contrasting backdrop once per logo, off the UI thread.
/// Solid logos blend into their own edge color. Transparent marks get
/// a lighter field when the lettering is dark, and vice versa.
private final class LanternStationLogo: Sendable {
    let image: UIImage
    let background: UIColor

    init?(_ data: Data) {
        guard data.count <= 4 * 1024 * 1024,
              let source = CGImageSourceCreateWithData(data as CFData, nil) else { return nil }
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: 384,
            kCGImageSourceShouldCacheImmediately: true
        ]
        guard let thumbnail = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else { return nil }
        image = UIImage(cgImage: thumbnail)
        background = Self.backdrop(thumbnail)
    }

    private static func backdrop(_ image: CGImage) -> UIColor {
        let size = 16
        guard let context = CGContext(data: nil, width: size, height: size, bitsPerComponent: 8,
                                      bytesPerRow: size * 4, space: CGColorSpaceCreateDeviceRGB(),
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue),
              let data = context.data else { return .darkGray }
        context.draw(image, in: CGRect(x: 0, y: 0, width: size, height: size))
        let pixels = data.assumingMemoryBound(to: UInt8.self)
        var red = 0.0, green = 0.0, blue = 0.0, alpha = 0.0
        for i in stride(from: 0, to: size * size * 4, by: 4) {
            red += Double(pixels[i])
            green += Double(pixels[i + 1])
            blue += Double(pixels[i + 2])
            alpha += Double(pixels[i + 3])
        }
        if alpha >= 0.98 * 255 * Double(size * size) {
            return UIColor(red: Double(pixels[0]) / 255, green: Double(pixels[1]) / 255,
                           blue: Double(pixels[2]) / 255, alpha: 1)
        }
        guard alpha > 0 else { return .darkGray }
        let lightness = (0.213 * red + 0.715 * green + 0.072 * blue) / alpha
        let base = lightness < 0.50 ? 0.74 : 0.08
        return UIColor(red: base + 0.22 * red / alpha, green: base + 0.22 * green / alpha,
                       blue: base + 0.22 * blue / alpha, alpha: 1)
    }
}

/// No HTTP response cache. Only downsampled image data is written under
/// opaque filenames. Local, bundled assets never need a second disk copy.
private actor LanternStationLogoStore {
    static let shared = LanternStationLogoStore()
    private let memory = NSCache<NSURL, LanternStationLogo>()
    private let directory = URL.cachesDirectory.appending(path: "LanternChannelArt", directoryHint: .isDirectory)
    private let session: URLSession
    private var failed: [URL: Date] = [:]

    init() {
        memory.totalCostLimit = 32 * 1024 * 1024
        let config = URLSessionConfiguration.ephemeral
        config.urlCache = nil
        config.httpShouldSetCookies = false
        config.httpMaximumConnectionsPerHost = 4
        config.timeoutIntervalForResource = 12
        session = URLSession(configuration: config)
    }

    func image(for url: URL) async -> LanternStationLogo? {
        if let existing = memory.object(forKey: url as NSURL) { return existing }
        guard !Task.isCancelled, (failed[url] ?? .distantPast).timeIntervalSinceNow < -300 else { return nil }
        let logo: LanternStationLogo?
        if url.isFileURL {
            logo = (try? Data(contentsOf: url, options: .mappedIfSafe)).flatMap(LanternStationLogo.init)
        } else {
            guard ["https", "http"].contains(url.scheme?.lowercased()) else { return nil }
            let digest = SHA256.hash(data: Data(url.absoluteString.utf8)).map { String(format: "%02x", $0) }.joined()
            let path = directory.appending(path: digest)
            if let data = try? Data(contentsOf: path), let cached = LanternStationLogo(data) {
                logo = cached
            } else {
                logo = await download(url)
                if let data = logo?.image.pngData() {
                    try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
                    try? data.write(to: path, options: .atomic)
                }
            }
        }
        if let logo, let image = logo.image.cgImage {
            memory.setObject(logo, forKey: url as NSURL, cost: image.bytesPerRow * image.height)
        } else if !Task.isCancelled {
            failed[url] = Date()
        }
        return logo
    }

    private func download(_ url: URL) async -> LanternStationLogo? {
        guard let (file, response) = try? await session.download(from: url) else { return nil }
        defer { try? FileManager.default.removeItem(at: file) }
        guard let http = response as? HTTPURLResponse, (200...299).contains(http.statusCode),
              let data = try? Data(contentsOf: file, options: .mappedIfSafe) else { return nil }
        return LanternStationLogo(data)
    }
}
