import Foundation

struct LanternFixture: Sendable, Equatable, Codable {
    let id: String
    let competition: String
    let title: String
    let away: String
    let home: String
    let awayLogo: URL?
    let homeLogo: URL?
    let start: Date
    let live: Bool
    let broadcasts: [String]
}

enum LanternScores {
    private typealias Object = [String: Any]

    static func fetch(now: Date) async -> [LanternFixture] {
        // ESPN football and baseball scoreboards expect single Eastern calendar days.
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "America/New_York")!
        let day = DateFormatter()
        day.locale = Locale(identifier: "en_US_POSIX")
        day.timeZone = calendar.timeZone
        day.dateFormat = "yyyyMMdd"
        let dates = (-1...1).compactMap { calendar.date(byAdding: .day, value: $0, to: now) }.map(day.string)
        guard let first = dates.first, let last = dates.last else { return [] }
        var queries: [(String, String)] = [
            ("Formula 1", "racing/f1/scoreboard?dates=\(first)-\(last)&limit=10"),
            ("UFC", "mma/ufc/scoreboard?dates=\(first)-\(last)&limit=10")
        ]
        for date in dates {
            queries.append(("NFL", "football/nfl/scoreboard?dates=\(date)&limit=32"))
            queries.append(("MLB", "baseball/mlb/scoreboard?dates=\(date)&limit=50"))
            // Division I includes FBS and FCS. Interdivision games may appear in both.
            for group in [80, 81] {
                queries.append(("NCAA Football", "football/college-football/scoreboard?dates=\(date)&groups=\(group)&limit=120"))
            }
        }

        let config = URLSessionConfiguration.ephemeral
        config.urlCache = nil
        config.httpCookieStorage = nil
        config.urlCredentialStorage = nil
        config.httpMaximumConnectionsPerHost = 4
        config.timeoutIntervalForRequest = 6
        config.timeoutIntervalForResource = 12
        let session = URLSession(configuration: config)
        defer { session.invalidateAndCancel() }
        return await withTaskGroup(of: [LanternFixture].self) { group in
            for (league, query) in queries {
                group.addTask {
                    guard !Task.isCancelled,
                          let url = URL(string: "https://site.api.espn.com/apis/site/v2/sports/" + query) else { return [] }
                    var request = URLRequest(url: url)
                    request.setValue("NuvioTV", forHTTPHeaderField: "User-Agent")
                    guard let (file, response) = try? await session.download(for: request) else { return [] }
                    defer { try? FileManager.default.removeItem(at: file) }
                    guard !Task.isCancelled, (response as? HTTPURLResponse)?.statusCode == 200,
                          let size = try? file.resourceValues(forKeys: [.fileSizeKey]).fileSize,
                          size <= 4 * 1024 * 1024, let data = try? Data(contentsOf: file, options: .mappedIfSafe) else { return [] }
                    return parse(data, competition: league, now: now)
                }
            }
            var found: [String: LanternFixture] = [:]
            for await batch in group {
                for item in batch where found[item.id] == nil || item.live {
                    found[item.id] = item
                }
            }
            return found.values.sorted {
                if $0.live != $1.live { return $0.live }
                return $0.start == $1.start ? $0.id < $1.id : $0.start < $1.start
            }
        }
    }

    static func parse(_ data: Data, competition: String, now: Date) -> [LanternFixture] {
        guard let json = try? JSONSerialization.jsonObject(with: data) as? Object,
              let events = json["events"] as? [Object] else { return [] }
        let iso = ISO8601DateFormatter()
        let minute = DateFormatter()
        minute.locale = Locale(identifier: "en_US_POSIX")
        minute.dateFormat = "yyyy-MM-dd'T'HH:mmXXXXX"
        let horizon = now.addingTimeInterval(86400)
        var result: [LanternFixture] = []
        var seen = Set<String>()
        let race = competition == "Formula 1"
        let fight = competition == "UFC"
        for event in events {
            guard let id = text(event["id"]), let eventName = text(event["name"]),
                  let parts = event["competitions"] as? [Object], !parts.isEmpty else { continue }
            // A UFC card is one event. Its headline bout can still be scheduled while prelims are live.
            // Race weekends have independent sessions whose statuses supersede the overall event.
            let selections = race ? parts : [fight ? parts.last! : parts[0]]
            for part in selections {
                let timing = fight ? event : part
                guard let rawDate = text(timing["date"]) ?? text(event["date"]),
                      let start = iso.date(from: rawDate) ?? minute.date(from: rawDate),
                      let status = (timing["status"] ?? event["status"]) as? Object,
                      let kind = status["type"] as? Object, let state = text(kind["state"]),
                      kind["completed"] as? Bool != true, part["timeValid"] as? Bool != false else { continue }
                let flag = (text(kind["name"]) ?? "").uppercased()
                guard !["CANCEL", "POSTPON", "SUSPEND", "ABANDON", "DELAY", "FINAL", "TBD"].contains(where: flag.contains) else { continue }
                let live = state == "in"
                guard live ? (start <= now && start > now.addingTimeInterval(-86400))
                           : (state == "pre" && start >= now && start < horizon) else { continue }
                let sides = part["competitors"] as? [Object] ?? []
                let home = side(sides.first { text($0["homeAway"]) == "home" } ?? sides.first)
                let away = side(sides.first { text($0["homeAway"]) == "away" } ?? sides.dropFirst().first)
                let type = part["type"] as? Object
                let abbreviation = text(type?["abbreviation"])
                var title = eventName
                var key = competition + ":" + id
                if race {
                    guard let session = abbreviation, let sessionID = text(part["id"]),
                          eventName.localizedCaseInsensitiveContains("Grand Prix") else { continue }
                    key += ":" + sessionID
                    title += " · " + session
                } else {
                    guard !home.name.isEmpty, !away.name.isEmpty, home.name != away.name else { continue }
                    if competition == "NCAA Football",
                       let notes = part["notes"] as? [Object],
                       let bowl = notes.first(where: { text($0["type"]) == "event" })?["headline"] as? String,
                       !bowl.isEmpty {
                        title = bowl + " · " + eventName
                    } else if competition == "MLB", abbreviation == "ALLSTAR" {
                        title = "MLB All-Star Game · " + eventName
                    }
                }
                guard seen.insert(key).inserted else { continue }
                var networks: [String] = []
                for segment in fight ? parts : [part] {
                    let local = (segment["broadcasts"] as? [Object] ?? []).flatMap { $0["names"] as? [String] ?? [] }
                    let geo = (segment["geoBroadcasts"] as? [Object] ?? []).compactMap { text(($0["media"] as? Object)?["shortName"]) }
                    for name in local + geo {
                        let upper = name.uppercased()
                        guard !upper.isEmpty, !upper.contains("RADIO"), upper != "ERADM",
                              !networks.contains(where: { $0.uppercased() == upper }) else { continue }
                        networks.append(name)
                    }
                }
                result.append(LanternFixture(id: key, competition: competition, title: title,
                    away: race ? "" : away.name, home: race ? "" : home.name,
                    awayLogo: race ? nil : away.logo, homeLogo: race ? nil : home.logo,
                    start: start, live: live, broadcasts: networks))
            }
        }
        return result
    }

    private static func text(_ value: Any?) -> String? {
        guard let s = (value as? String)?.trimmingCharacters(in: .whitespacesAndNewlines),
              !s.isEmpty, !["TBD", "TBA", "TO BE DETERMINED"].contains(s.uppercased()) else { return nil }
        return s
    }

    private static func side(_ competitor: Object?) -> (name: String, logo: URL?) {
        guard let side = (competitor?["team"] ?? competitor?["athlete"]) as? Object,
              let name = text(side["displayName"]) ?? text(side["fullName"]) ?? text(side["name"]) else { return ("", nil) }
        let logos = side["logos"] as? [Object]
        let headshot = side["headshot"] as? Object
        guard let raw = text(side["logo"]) ?? text(logos?.first?["href"]) ?? text(headshot?["href"]),
              let url = URL(string: raw), url.scheme == "https", url.host != nil,
              url.user == nil, url.password == nil else { return (name, nil) }
        return (name, url)
    }
}
