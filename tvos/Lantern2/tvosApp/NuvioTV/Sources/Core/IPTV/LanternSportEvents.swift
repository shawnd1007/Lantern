import Foundation

struct LanternSportEvent: Identifiable, Equatable, Sendable {
    struct Broadcast: Equatable, Sendable {
        let id: String
        let name: String
    }

    let id: String
    let title: String
    let competition: String
    let away: String
    let home: String
    let awayLogo: URL?
    let homeLogo: URL?
    let start: Date
    let end: Date
    let isLive: Bool
    var broadcasts: [Broadcast]
    var stationName: String? { broadcasts.first?.name }
    var followed: Bool {
        competition == "NFL" && [away, home, title].contains { $0.localizedCaseInsensitiveContains("Jaguars") }
    }

    var summary: String {
        let when = isLive ? "Live now" : start.formatted(date: .abbreviated, time: .shortened)
        let networks = broadcasts.map(\.name).joined(separator: " · ")
        return [competition, when, networks.isEmpty ? "No confirmed English broadcast yet" : networks]
            .joined(separator: "  ·  ")
    }
}

/// The channel grid and player history never consume this catalogue. Only pass
/// stations in the English allowlist, in preferred playback order.
enum LanternEvents {
    typealias Event = LanternSportEvent
    static let window: TimeInterval = 24 * 3600

    private static func words(_ value: String) -> String {
        value.lowercased().split { !$0.isLetter && !$0.isNumber }.joined(separator: " ")
    }

    private static func network(_ value: String) -> String {
        let name = words(value.replacingOccurrences(of: "+", with: " plus ")).replacingOccurrences(of: " ", with: "")
        switch name {
        case "foxsports1": return "fs1"
        case "foxsports2": return "fs2"
        case "nflnetwork": return "nfln"
        case "accnetwork": return "accn"
        case "secnetwork": return "secn"
        default: return name
        }
    }

    // Only actual events are eligible. Programs such as NFL Live, studio
    // analysis, fantasy shows and library replays must not populate Home.
    private static func competition(_ value: String) -> String? {
        let text = " " + value + " "
        let reject = ["highlights", "classic", "replay", "encore", "repeat", "recap", "fantasy",
                      "podcast", "countdown", "postgame", "pregame", "preview", "nfl live",
                      "studio", "analysis", "tonight", "total access", "sportscenter", "good morning", "greatest games", "documentary", "news", "magazine", "nfl films", "best of"]
        if reject.contains(where: text.contains) { return nil }
        if text.contains(" nfl ") { return "NFL" }
        if ["college football", "ncaa football", "ncaaf ", "cfp ", "fbs football", "fcs football"].contains(where: text.contains) &&
            !["division ii ", "division iii ", "division 2 ", "division 3 "].contains(where: text.contains) { return "NCAA Football" }
        if text.contains("baseball all star") || text.contains("mlb all star") { return "Baseball All-Star Games" }
        if text.contains(" mlb ") || text.contains("major league baseball") { return "MLB" }
        if text.contains("4 nations face off") || text.contains("nhl 4 nations") { return "NHL 4 Nations" }
        if text.contains(" ufc ") { return "UFC" }
        if text.contains(" wwe ") || text.contains(" wrestlemania ") { return "WWE" }
        if text.contains(" enascar ") && text.contains("iracing") { return "eNASCAR iRacing Series" }
        if text.contains(" nhra ") { return "NHRA Drag Racing" }
        if text.contains("gt world challenge europe sprint") { return "GT World Challenge Europe Sprint Cup" }
        if text.contains("gt") && text.contains("endurance cup") { return "GT Series Endurance Cup" }
        if text.contains("british gt") { return "British GT Championship" }
        if text.contains("super gt") { return "Super GT series" }
        if text.contains("electric gt") { return "Electric GT Championship" }
        if text.contains("porsche gt3 cup challenge") { return "Porsche GT3 Cup Challenge" }
        if text.contains("formula e ") { return "Formula E" }
        for (index, name) in ["one", "two", "three"].enumerated() {
            if text.contains(" f\(index + 1) ") || text.contains(" formula \(name) ") || text.contains(" formula \(index + 1) ") {
                return "Formula \(index + 1)"
            }
        }
        return nil
    }

    private static func matches(_ team: String, in text: String) -> Bool {
        let name = words(team)
        guard !name.isEmpty else { return false }
        if text.contains(" " + name + " ") { return true }
        let parts = name.split(separator: " ")
        guard parts.count > 1 else { return false }
        let mascot = String(parts.last!)
        return (mascot.count >= 4 && text.contains(" " + mascot + " ")) ||
            text.contains(" " + parts.dropLast().joined(separator: " ") + " ")
    }

    private static func hasMatchup(_ fixture: LanternFixture, in text: String) -> Bool {
        let away = words(fixture.away).split(separator: " ")
        let home = words(fixture.home).split(separator: " ")
        guard let a = away.last, let h = home.last else { return false }
        if away.dropLast() == home.dropLast() && !away.dropLast().isEmpty {
            return text.contains(" " + a + " ") && text.contains(" " + h + " ")
        }
        return matches(fixture.away, in: text) && matches(fixture.home, in: text)
    }

    static func build(fixtures: [LanternFixture], stations: [LanternStation],
                      listings: [String: [IPTVProgramme]], now: Date) -> [Event] {
        let horizon = now.addingTimeInterval(window)
        var events: [Event] = []
        var used = Set<String>()
        let matchesToday = fixtures.filter {
            $0.start < horizon && ($0.live ? $0.start <= now && $0.start > now.addingTimeInterval(-window) : $0.start >= now)
        }
        let networks = stations.map { network($0.name) }
        for fixture in matchesToday where used.insert(fixture.id).inserted {
            let tv = Set(fixture.broadcasts.map(network))
            var broadcasts: [Event.Broadcast] = []
            for (index, station) in stations.enumerated() {
                let carrier = tv.contains(networks[index])
                let rows = listings[station.id] ?? []
                let slot = fixture.live ? now : fixture.start
                let relevant = rows.filter { $0.start <= slot && slot < $0.end }
                // A network alone cannot identify a regional game. Only use
                // unambiguous national feeds when the guide is missing.
                let national = ["espn", "espn2", "espnu", "tnt", "tbs", "fs1", "fs2", "nfln", "accn", "secn"].contains(networks[index])
                var confirmed = carrier && relevant.isEmpty && national
                for row in relevant where row.isRepeat != true {
                    let text = " " + words(row.title + " " + (row.subtitle ?? "")) + " "
                    // The programme's league takes precedence over a team name
                    // in its subtitle. A conflicting sport is never a match.
                    guard let kind = competition(words(row.title)) ?? competition(text), kind == fixture.competition ||
                        (fixture.competition == "MLB" && kind == "Baseball All-Star Games") else { continue }
                    guard abs(row.start.timeIntervalSince(fixture.start)) <= 75 * 60 else { continue }
                    let teams = hasMatchup(fixture, in: text)
                    let generic = ["nfl football", "college football", "ncaa football", "mlb baseball", "major league baseball"]
                        .contains(words(row.title))
                    if teams || (carrier && national && generic && row.subtitle == nil) ||
                        (carrier && ["UFC", "Formula 1"].contains(kind)) {
                        confirmed = true
                    }
                }
                if confirmed { broadcasts.append(.init(id: station.id, name: station.name)) }
            }
            events.append(Event(id: fixture.id, title: fixture.title, competition: fixture.competition,
                                away: fixture.away, home: fixture.home, awayLogo: fixture.awayLogo, homeLogo: fixture.homeLogo,
                                start: fixture.start, end: max(fixture.start.addingTimeInterval(6 * 3600), now),
                                isLive: fixture.live, broadcasts: broadcasts))
        }
        // The other followed competitions are supplied by the TV guide.
        // Require explicit live evidence so overnight reruns cannot appear.
        for station in stations {
            for row in listings[station.id] ?? [] where row.start < horizon && row.end > now && row.isRepeat != true {
                guard row.isLive == true || row.title.localizedCaseInsensitiveContains("live") else { continue }
                let match = row.subtitle ?? row.title
                let full = words(row.title + " " + match)
                guard row.isLive == true || full.split(separator: " ").contains("live"),
                      let kind = competition(full) else { continue }
                if ["NFL", "MLB", "NCAA Football", "NHL 4 Nations"].contains(kind) {
                    let matchup = [" vs ", " at ", " v ", " versus ", " bowl "].contains(where: full.contains)
                    guard matchup else { continue }
                }
                if ["NFL", "NCAA Football", "MLB"].contains(kind),
                   matchesToday.contains(where: { $0.competition == kind && abs($0.start.timeIntervalSince(row.start)) < 3600 }) {
                    continue
                }
                if matchesToday.contains(where: { $0.competition == kind && abs($0.start.timeIntervalSince(row.start)) < 3600 &&
                    (matches($0.home, in: " " + full + " ") && matches($0.away, in: " " + full + " ") ||
                     $0.broadcasts.map(network).contains(network(station.name))) }) { continue }
                let id = "guide-\(kind)-\(Int(row.start.timeIntervalSince1970))-\(words(match))"
                let broadcast = Event.Broadcast(id: station.id, name: station.name)
                if let index = events.firstIndex(where: { $0.id == id }) {
                    if !events[index].broadcasts.contains(broadcast) { events[index].broadcasts.append(broadcast) }
                    continue
                }
                let pair = match.replacingOccurrences(of: " vs. ", with: " vs ").replacingOccurrences(of: " at ", with: " vs ")
                    .components(separatedBy: " vs ")
                events.append(Event(id: id, title: match, competition: kind, away: pair.count == 2 ? pair[0] : "",
                                    home: pair.count == 2 ? pair[1] : "", awayLogo: nil, homeLogo: nil,
                                    start: row.start, end: row.end, isLive: row.start <= now, broadcasts: [broadcast]))
            }
        }
        return events.sorted {
            if $0.isLive != $1.isLive { return $0.isLive }
            if $0.followed != $1.followed { return $0.followed }
            if $0.start != $1.start { return $0.start < $1.start }
            return $0.id < $1.id
        }
    }
}
