import SwiftUI

/// A noninteractive face for the existing landscape PosterCard.
struct LanternLiveHomeArtwork: View {
    let event: LanternSportEvent
    let height: CGFloat

    private var hasTeams: Bool { !event.away.isEmpty && !event.home.isEmpty }
    private var subtitle: String {
        [event.competition, event.stationName ?? ""].filter { !$0.isEmpty }.joined(separator: "  ·  ")
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            ZStack {
                Color(red: 0.945, green: 0.956, blue: 0.975)
                EventStripes().fill(.white.opacity(0.74))
                if hasTeams {
                    HStack(spacing: height * 0.035) {
                        team(event.away, logo: event.awayLogo, home: false)
                        team(event.home, logo: event.homeLogo, home: true)
                    }
                    .overlay {
                        Text("VS")
                            .font(.system(size: height * 0.054, weight: .black).italic())
                            .foregroundStyle(.white)
                            .frame(width: height * 0.145, height: height * 0.145)
                            .background(Color(red: 0.09, green: 0.11, blue: 0.16), in: Circle())
                            .overlay(Circle().stroke(.white, lineWidth: height * 0.009))
                    }
                    .padding(.horizontal, height * 0.044)
                    .padding(.top, height * 0.04)
                    .padding(.bottom, height * 0.138)
                } else {
                    competition
                        .padding(.horizontal, height * 0.08)
                        .padding(.bottom, height * 0.075)
                }
            }
            .frame(maxWidth: .infinity)
            .frame(height: height * 0.7)
            .overlay(alignment: .bottomTrailing) {
                status
                    .padding(.trailing, height * 0.044)
                    .padding(.bottom, height * 0.018)
            }
            VStack(alignment: .leading, spacing: height * 0.011) {
                Text(event.title)
                    .font(.system(size: height * 0.083, weight: .semibold))
                    .foregroundStyle(.white)
                    .minimumScaleFactor(0.78)
                if !subtitle.isEmpty {
                    Text(subtitle)
                        .font(.system(size: height * 0.067, weight: .medium))
                        .foregroundStyle(.white.opacity(0.71))
                }
            }
            .multilineTextAlignment(.leading)
            .lineLimit(1)
            .padding(.horizontal, height * 0.06)
            .frame(maxWidth: .infinity, minHeight: height * 0.3, alignment: .leading)
        }
        .frame(height: height)
        .background(Color(white: 0.16))
        .clipShape(RoundedRectangle(cornerRadius: height * 0.06, style: .continuous))
        .accessibilityElement(children: .combine)
    }

    private func team(_ name: String, logo: URL?, home: Bool) -> some View {
        let tint = home ? Color(red: 0.78, green: 0.32, blue: 0.19)
                        : Color(red: 0.08, green: 0.33, blue: 0.72)
        let panel = RoundedRectangle(cornerRadius: height * 0.039, style: .continuous)
        return VStack(spacing: height * 0.01) {
            Group {
                if let logo {
                    CachedRemoteImage(url: logo, displayLength: height * 0.40) { image in
                        image.resizable().scaledToFit()
                    } placeholder: {
                        monogram(name, tint: tint)
                    }
                } else {
                    monogram(name, tint: tint)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .shadow(color: .black.opacity(0.25), radius: height * 0.008, y: height * 0.007)
            Text(name)
                .font(.system(size: height * 0.063, weight: .bold))
                .foregroundStyle(Color(white: 0.11))
                .lineLimit(1)
                .minimumScaleFactor(0.70)
        }
        .padding(.vertical, height * 0.035)
        .padding(.horizontal, height * 0.07)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(
            LinearGradient(colors: [tint.opacity(0.32), tint.opacity(0.09)],
                           startPoint: home ? .topTrailing : .topLeading, endPoint: .bottom),
            in: panel
        )
        .overlay(panel.strokeBorder(tint.opacity(0.14), lineWidth: 1))
    }

    private func monogram(_ name: String, tint: Color) -> some View {
        let words = name.split(separator: " ")
        let initials = words.count > 1 ? String(words.prefix(3).compactMap(\.first)) : String(name.prefix(3))
        return Text(initials.uppercased())
            .font(.system(size: height * 0.105, weight: .black, design: .rounded))
            .foregroundStyle(.white)
            .frame(width: height * 0.26, height: height * 0.26)
            .background(tint.gradient, in: Circle())
            .overlay(Circle().strokeBorder(.white, lineWidth: height * 0.007))
    }

    private var competition: some View {
        let details = (event.competition + " " + event.title).lowercased()
        let sport: (icon: String, tint: Color)
        switch details {
        case _ where ["nascar", "formula", "racing", "motorsport", "indycar", "motogp", "f1 ", "gt ", "porsche"].contains(where: details.contains):
            sport = ("flag.checkered", .red)
        case _ where details.contains("baseball") || details.contains("mlb"):
            sport = ("baseball.fill", .blue)
        case _ where details.contains("ufc") || details.contains("mma") || details.contains("boxing"):
            sport = ("figure.boxing", .red)
        case _ where details.contains("wwe") || details.contains("wrestling"):
            sport = ("figure.wrestling", .indigo)
        case _ where details.contains("soccer") || details.contains("uefa") || details.contains("fifa"):
            sport = ("soccerball", .green)
        case _ where details.contains("football") || details.contains("nfl"):
            sport = ("football.fill", .brown)
        case _ where details.contains("basketball") || details.contains("nba"):
            sport = ("basketball.fill", .orange)
        case _ where details.contains("golf"):
            sport = ("figure.golf", .green)
        default:
            sport = ("trophy.fill", .indigo)
        }
        return HStack(spacing: height * 0.07) {
            Image(systemName: sport.icon)
                .font(.system(size: height * 0.16, weight: .semibold))
                .foregroundStyle(.white)
                .frame(width: height * 0.33, height: height * 0.33)
                .background(sport.tint.gradient, in: Circle())
            Text(event.competition.isEmpty ? event.title : event.competition)
                .font(.system(size: height * 0.129, weight: .black).italic())
                .multilineTextAlignment(.leading)
                .lineLimit(2)
                .minimumScaleFactor(0.56)
                .foregroundStyle(Color(white: 0.11))
        }
    }

    private var status: some View {
        HStack(spacing: height * 0.018) {
            if event.isLive {
                Circle().frame(width: height * 0.024, height: height * 0.024)
                Text("LIVE")
            } else if event.end <= Date.now {
                Text("Ended")
            } else {
                if !Calendar.current.isDateInToday(event.start) {
                    Text(event.start, format: .dateTime.weekday(.abbreviated))
                }
                Text(event.start, style: .time)
            }
        }
        .font(.system(size: height * 0.055, weight: .bold).monospacedDigit())
        .foregroundStyle(.white)
        .lineLimit(1)
        .padding(.horizontal, height * 0.035)
        .frame(height: height * 0.098)
        .background(event.isLive ? Color(red: 0.81, green: 0.07, blue: 0.14) : Color(white: 0.12), in: Capsule())
    }
}

private struct EventStripes: Shape {
    func path(in rect: CGRect) -> Path {
        var path = Path()
        let step = max(1, rect.height * 0.09)
        for x in stride(from: -rect.height, to: rect.width, by: step) {
            path.move(to: CGPoint(x: x, y: rect.height))
            path.addLine(to: CGPoint(x: x + rect.height, y: 0))
            path.addLine(to: CGPoint(x: x + rect.height + step * 0.3, y: 0))
            path.addLine(to: CGPoint(x: x + step * 0.3, y: rect.height))
            path.closeSubpath()
        }
        return path
    }
}

/// Keep the sports header independent of the last focused movie or series.
struct LanternSportBackdrop: View {
    let event: LanternSportEvent

    var body: some View {
        GeometryReader { bounds in
            let size = bounds.size.height * 0.23
            ZStack(alignment: .topTrailing) {
                Color(white: 0.045)
                RadialGradient(colors: [Color(red: 0.13, green: 0.32, blue: 0.43),
                                        Color(red: 0.045, green: 0.11, blue: 0.18), .clear],
                               center: UnitPoint(x: 0.78, y: 0.16),
                               startRadius: 0, endRadius: bounds.size.width * 0.63)
                HStack(spacing: size * 0.2) {
                    if let away = event.awayLogo, let home = event.homeLogo {
                        crest(away, size: size)
                        Text("VS").font(.system(size: size * 0.21, weight: .black).italic())
                        crest(home, size: size)
                    } else {
                        Image(systemName: "trophy.fill")
                            .font(.system(size: size * 0.85))
                    }
                }
                .foregroundStyle(.white.opacity(0.38))
                .padding(.top, bounds.size.height * 0.05)
                .padding(.trailing, bounds.size.width * 0.055)
            }
        }
    }

    private func crest(_ url: URL, size: CGFloat) -> some View {
        CachedRemoteImage(url: url, displayLength: size) { image in
            image.resizable().scaledToFit()
        } placeholder: {
            Color.clear
        }
        .frame(width: size, height: size)
        .opacity(0.78)
    }
}
