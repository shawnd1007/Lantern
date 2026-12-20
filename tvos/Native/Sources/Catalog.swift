import UIKit

typealias Object = [String: Any]
extension Dictionary where Key == String, Value == Any {
  func string(_ key: String) -> String { self[key] as? String ?? "" }
  func rows(_ key: String) -> [Object] { self[key] as? [Object] ?? [] }
  func field(_ keys: String...) -> String {
    for key in keys {
      let value = (self[key] as? NSNumber)?.stringValue ?? string(key)
      let clean = value.trimmingCharacters(in: .whitespacesAndNewlines)
      if !clean.isEmpty { return clean }
    }
    return ""
  }
  func credit(_ role: String, _ aliases: [String], limit: Int) -> String {
    var names = self[role] as? [String] ?? []
    if names.isEmpty { names = rows(role).map { $0.string("name") } }
    if names.isEmpty && !string(role).isEmpty { names = [string(role)] }
    if names.isEmpty {
      names = rows("links").filter { aliases.contains($0.string("category").lowercased()) }.map {
        $0.string("name")
      }
    }
    return names.filter { !$0.isEmpty }.prefix(limit).joined(separator: ", ")
  }
  var seasonNumber: Int { Int(field("season")) ?? 0 }
  var episodeNumber: Int { Int(field("episode", "number")) ?? 0 }
  var episodeName: String {
    let name = field("title", "name")
    return name.isEmpty ? "Episode \(episodeNumber)" : name
  }
  func number(_ key: String) -> Double { (self[key] as? NSNumber)?.doubleValue ?? 0 }
}

struct Title: Codable {
  let id, name, type: String
  var poster: String?
  var year = ""
  var genres: [String] = []
  var service = ""
  var viewedAt: Date?
  var activity: String?
  var episodeCode: String?
  var resumeId: String?
  var position: Double = 0
  var duration: Double = 0
  // Do not grow the bounded preferences store with provider responses.
  var preview = Object()
  enum CodingKeys: String, CodingKey {
    case viewedAt, activity, episodeCode, id, name, type, poster, year, genres, service, resumeId, position, duration
  }
  var series: Bool { type == "series" }
  var info: String {
    [series ? "Series" : "Movie", year].filter { !$0.isEmpty }.joined(separator: "  ·  ")
  }
  init(_ item: Object) {
    preview = item.filter {
      [
        "description", "overview", "background", "runtime", "imdbRating", "releaseInfo", "year",
        "cast",
        "director", "writer",
      ].contains($0.key)
    }
    id = item.string("id")
    name = item.string("name")
    type = item.string("type")
    poster = item["poster"] as? String
    year = String(item.string("releaseInfo").prefix(4))
    genres = item["genres"] as? [String] ?? []
    service = item.string("service")
    resumeId = item["resumeId"] as? String
    position = item.number("position")
    duration = item.number("duration")
  }
}

struct StreamOptions: Codable {
  static let heights = [0, 2160, 1080, 720, 480], sizes = [0, 5, 15, 40], skips = [10, 15, 30]
  static let labels = ["Auto", "4K", "1080p", "720p", "480p"]
  var preferred = 0, maximum = 0, size = 0, skip = 10, audio = 0, subtitleSize = 1
  var addonOrder = true, hdr = false, hideAV1 = false
  var hidden = "", required = ""
  init(_ legacy: Object = [:]) {
    func option(_ key: String, _ allowed: [Int]) -> Int {
      let n = Int(legacy.field(key)) ?? 0
      return allowed.contains(n) ? n : allowed[0]
    }
    preferred = option("preferredQuality", Self.heights)
    maximum = option("maxQuality", Self.heights)
    size = option("maxFileSizeGB", Self.sizes)
    skip = option("skipStep", Self.skips)
    audio = Languages.index(legacy.string("audioLang")) ?? 0
    let scale = legacy.number("subtitleScale")
    subtitleSize = scale > 1.1 ? 2 : scale > 0 && scale < 0.95 ? 0 : 1
    addonOrder = legacy["useAddonOrder"] as? Bool ?? true
    hdr = legacy["hdrOnly"] as? Bool ?? false
    hideAV1 = legacy["hideAV1"] as? Bool ?? false
    hidden = legacy.string("hideWords")
    required = legacy.string("requireWords")
  }
  static func tags(_ s: Object) -> String {
    let hints = s["behaviorHints"] as? Object
    return
      ([
        s.field("quality"), s.string("name"), s.string("title"), s.string("description"),
        hints?.string("filename") ?? "",
      ]).joined(separator: " ").lowercased()
  }
  static func resolution(_ s: Object) -> Int {
    let text = tags(s)
    for q in [4320, 2160, 1440, 1080, 720, 576, 480, 360] {
      if text.range(of: "(?<![0-9])\(q)(?:p|i|\\b)", options: .regularExpression) != nil {
        return q
      }
    }
    if text.range(of: #"\b(4k|uhd)\b"#, options: .regularExpression) != nil { return 2160 }
    return 0
  }
  func ranked(_ sources: [Object]) -> [Object] {
    func words(_ value: String) -> [String] {
      value.lowercased().split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }
        .filter {
          !$0.isEmpty
        }
    }
    let exclude = words(hidden)
    let include = words(required)
    var matches = [(source: Object, height: Int)]()
    for s in sources {
      let q = Self.resolution(s)
      let t = Self.tags(s)
      if maximum > 0 && q > maximum { continue }
      if hdr
        && t.range(of: #"\b(hdr\w*|dv|dovi|dolby[ .-]?vision)\b"#, options: .regularExpression)
          == nil
      {
        continue
      }
      if hideAV1 && t.contains("av1") { continue }
      if exclude.contains(where: { t.contains($0) }) || !include.allSatisfy({ t.contains($0) }) {
        continue
      }
      if size > 0 {
        let hints = s["behaviorHints"] as? Object
        var gb = (hints?.number("videoSize") ?? 0) / 1_073_741_824
        if gb == 0,
          let range = t.range(of: #"\d+(\.\d+)?(?=\s*gi?b\b)"#, options: .regularExpression)
        {
          gb = Double(t[range]) ?? 0
        }
        if gb > Double(size) { continue }
      }
      matches.append((s, q))
    }
    // Keep ties in provider order. A preference changes the default, a limit removes choices.
    if !addonOrder { matches.sort { $0.height > $1.height } }
    if preferred > 0,
      let best = matches.filter({ $0.height <= preferred && $0.height > 0 }).map(\.height).max(),
      let index = matches.firstIndex(where: { $0.height == best })
    {
      let choice = matches.remove(at: index)
      matches.insert(choice, at: 0)
    }
    return matches.map(\.source)
  }
}

struct Viewer: Codable {
  var catalogView: String?
  var myServices: [String]?, recentSearches: [String]?
  var streamOptions: StreamOptions?
  var options: StreamOptions {
    get { streamOptions ?? StreamOptions() }
    set { streamOptions = newValue }
  }
  var warm = false, alphabetical = false, large = false
  var filters = [0, 0, 0]
  var collection = 1
  var language = 0, mode = 1
  var links = [String]()
  var subtitles = true
  var lists = [[Title](), [Title](), [Title]()]
  var watched: Set<String>?
  var autoplay: Bool?
  var infuseQueue: Bool?
  var external = 0

  init(legacy: Object = [:]) {
    func read(_ key: String) -> Any? {
      try? JSONSerialization.jsonObject(with: Data(legacy.string(key).utf8))
    }
    catalogView = ["Grid", "Rows", "List"].first { $0 == legacy.string("lantern.catalog-view") }
    myServices = read("lantern.my-services") as? [String] ?? []
    recentSearches = read("vortx.web.recent.v1") as? [String] ?? []
    let settings = read("vortx.web.settings.v1") as? Object ?? [:]
    options = StreamOptions(settings)
    warm = settings.string("background") == "warm"
    large = settings.number("textScale") > 1.1
    let lang = settings.string("subtitleLang")
    language = Languages.index(lang) ?? 0
    mode =
      settings.string("subtitlesMode") == "off"
      ? 0 : (settings.string("subtitlesMode") == "always" && !lang.isEmpty ? 2 : 1)
    external =
      ["Built-in", "VLC", "Infuse"].firstIndex(of: legacy.string("lantern.tv.defaultPlayer.v1"))
      ?? 0
    links = (read("vortx.web.addons.v1") as? [String] ?? []).filter {
      Addon.valid($0) && !Addon.isSubtitles($0)
    }
    subtitles = !(settings["disabledAddons"] as? [String] ?? []).contains {
      Addon.isSubtitles($0) || $0 == Addon.subtitleID
    }
    for (i, key) in ["vortx.web.cw.v1", "vortx.web.library.v1", "lantern.playback-history.v1"]
      .enumerated()
    {
      lists[i] = (read(key) as? [Object] ?? []).map(Title.init).filter { !$0.id.isEmpty }
    }
  }
}

final class Library {
  let defaults: UserDefaults
  var profile: Int
  var viewer: Viewer
  var demo = false
  init() {
    #if DEBUG && targetEnvironment(simulator)
      demo = CommandLine.arguments.contains("-SampleLibrary")
    #endif
    defaults = demo ? UserDefaults(suiteName: "LanternNativeUITests")! : .standard
    if demo && CommandLine.arguments.contains("-ResetSample") {
      defaults.removePersistentDomain(forName: "LanternNativeUITests")
    }
    profile = defaults.integer(forKey: "native.profile")
    viewer = Viewer()
    load(profile)
    #if DEBUG && targetEnvironment(simulator)
      if demo && CommandLine.arguments.contains("-FirstRun") { viewer = Viewer() }
      if demo && CommandLine.arguments.contains("-PublicDetails") {
        viewer.links = [QuickSetup.catalog]
        viewer.recentSearches = ["Brooklyn Nine-Nine"]
        viewer.lists = [[], [], []]
        viewer.lists[0] = [
          Title([
            "id": "tt2467372", "type": "series", "name": "Brooklyn Nine-Nine",
            "resumeId": "tt2467372:1:1",
            "position": 40,
          ]),
          Title(["id": "tt0816692", "type": "movie", "name": "Interstellar"]),
        ]
      }
    #endif
  }
  func load(_ index: Int) {
    profile = index
    defaults.set(index, forKey: "native.profile")
    if let data = defaults.data(forKey: "native.viewer.\(index)"),
      let saved = try? JSONDecoder().decode(Viewer.self, from: data)
    {
      viewer = saved
      if saved.streamOptions == nil || saved.myServices == nil {
        let legacy = index == 0 ? defaults.dictionary(forKey: "LanternWebPreferences") ?? [:] : [:]
        let old = Viewer(legacy: legacy)
        if saved.streamOptions == nil { viewer.options = old.options }
        viewer.catalogView = saved.catalogView ?? old.catalogView
        viewer.myServices = saved.myServices ?? old.myServices
        viewer.recentSearches = saved.recentSearches ?? old.recentSearches
      }
    } else {
      viewer = Viewer(
        legacy: index == 0 ? defaults.dictionary(forKey: "LanternWebPreferences") ?? [:] : [:])
      #if DEBUG && targetEnvironment(simulator)
        if demo && index == 0 { viewer.lists = Sample.lists }
      #endif
    }
  }
  @discardableResult func save() -> Bool {
    guard let data = try? JSONEncoder().encode(viewer), data.count <= 320 * 1024 else {
      return false
    }
    defaults.set(data, forKey: "native.viewer.\(profile)")
    return true
  }
}

struct Addon {
  static let subtitleID = "org.stremio.opensubtitlesv3"
  static let subtitleURL = "https://opensubtitles-v3.strem.io/manifest.json"
  static func isSubtitles(_ link: String) -> Bool {
    URL(string: link)?.host?.lowercased() == "opensubtitles-v3.strem.io"
  }
  static func valid(_ link: String) -> Bool {
    guard let u = URL(string: link), link.utf8.count <= 8192 else { return false }
    return u.host != "lantern-quick-setup.invalid" && u.scheme == "https" && u.host != nil
      && u.user == nil
      && u.password == nil
      && u.lastPathComponent == "manifest.json" && u.query == nil && u.fragment == nil
  }
  let url: String, manifest: Object
  var managed: QuickSetup? = nil
  var name: String { manifest.string("name") }
  func supports(_ resource: String, _ type: String) -> Bool {
    guard (manifest["types"] as? [String] ?? []).contains(type) else { return false }
    return (manifest["resources"] as? [Any] ?? []).contains { entry in
      (entry as? String ?? (entry as? Object)?.string("name")) == resource
    }
  }
  static func fetch(_ url: String) async -> Object {
    guard URL(string: url)?.host != "lantern-quick-setup.invalid" else { return [:] }
    return await withCheckedContinuation { resume in
      Transport.fetch(url, post: nil, timeout: 10) { body, _ in
        let json = body.flatMap { try? JSONSerialization.jsonObject(with: Data($0.utf8)) }
        resume.resume(returning: json as? Object ?? [:])
      }
    }
  }
  func request(
    _ resource: String, _ type: String, _ id: String, search: String = "", genre: String = "",
    skip: Int = 0
  ) async -> Object {
    guard ["movie", "series"].contains(type), !id.isEmpty, id != ".", id != "..",
      let key = id.addingPercentEncoding(
        withAllowedCharacters: CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "-_:."))),
      let category = genre.addingPercentEncoding(withAllowedCharacters: .alphanumerics),
      let term = search.addingPercentEncoding(withAllowedCharacters: .alphanumerics)
    else { return [:] }
    var extras = [String]()
    if !term.isEmpty { extras.append("search=\(term)") }
    if !category.isEmpty { extras.append("genre=\(category)") }
    if skip > 0 { extras.append("skip=\(skip)") }
    let path =
      "\(resource)/\(type)/\(key)" + (extras.isEmpty ? "" : "/" + extras.joined(separator: "&"))
      + ".json"
    if let managed {
      guard resource == "stream", extras.isEmpty, !id.contains("/"), !id.contains("\\"),
        !id.contains("%")
      else {
        return [:]
      }
      return await managed.fetch(url, path: path)
    }
    return await Self.fetch(String(url.dropLast("manifest.json".count)) + path)
  }
}

#if DEBUG && targetEnvironment(simulator)
  // Only the simulator test harness reads local reference art and synthetic media.
  enum Sample {
    static let base = "http://127.0.0.1:39869/"
    static func details(_ item: Title) -> Object {
      var videos = [Object]()
      if item.series {
        for season in [0, 6, 7] {
          for i in 1...8 {
            videos.append([
              "season": season, "number": i, "name": "Episode \(i)",
              "id": item.id + ":\(season):\(i)", "overview": "Episode synopsis \(season).\(i)",
              "released": "2025-09-08T00:00:00Z",
            ])
          }
        }
      }
      return [
        "videos": videos, "imdbRating": "8.2", "runtime": "42 min",
        "description": "Sample synopsis for " + item.name,
        "cast": ["Alex Rivera", "Jordan Lee"],
      ]
    }
    static let names = [
      "Young Frankenstein", "Spaceballs", "Wednesday", "Tulsa King", "The Wrecking Crew",
      "The Princess Bride", "The Night Agent", "The Bear", "Dune",
      "Rick and Morty", "Interstellar", "Back to the Future", "Stranger Things",
      "Spider-Man: Across the Spider-Verse", "Inception", "Severance", "The Shawshank Redemption",
      "Jurassic Park",
      "Breaking Bad", "Finding Nemo", "Game of Thrones", "Spirited Away", "The Office",
      "Requiem for a Dream",
      "The Lord of the Rings: The Fellowship of the Ring", "Better Call Saul", "Pulp Fiction",
      "The Dark Knight", "How I Met Your Mother", "Shutter Island", "Saving Private Ryan",
      "Avatar: The Last Airbender", "Star Wars: The Empire Strikes Back", "Toy Story", "Seven",
      "Friends",
      "Avengers: Endgame", "Whiplash", "Peaky Blinders", "Blade Runner", "The Matrix", "Titanic",
    ]
    static let years =
      "1974 1987 2022 2022 2026 1987 2023 2022 2021 2013 2014 1985 2016 2023 2010 2022 1994 1993 2008 2003 2011 2003 2005 2000 2001 2015 1994 2008 2005 2010 1998 2005 1980 1995 1995 1994 2019 2014 2013 1982 1999 1997"
      .components(separatedBy: " ")
    static let titles = names.enumerated().map { i, name in
      Title([
        "id": "demo\(i)", "name": name,
        "type": [2, 3, 6, 7, 9, 12, 15, 18, 20, 22, 25, 28, 31, 35, 38].contains(i)
          ? "series" : "movie",
        "releaseInfo": years[i],
        "genres": [
          ["Comedy", "Science Fiction", "Mystery", "Drama", "Action", "Adventure", "Thriller"][
            i % 7]
        ],
        "service": ["Netflix", "Disney+", "Prime Video", "Apple TV+", "HBO Max", "Hulu"][i % 6],
      ])
    }
    static var lists: [[Title]] {
      let cw = [2, 1, 6, 10].enumerated().map { i, index -> Title in
        var item = titles[index]
        item.position = Double(12 + i * 18)
        item.duration = 100
        return item
      }
      return [cw, titles, Array(titles.suffix(15))]
    }
    static func artwork() async -> [String: UIImage] {
      var images = [String: UIImage]()
      for (n, file) in ["01-Watchlist", "02-Scrolling", "03-Last-row", "13-Home"].enumerated() {
        let url = URL(string: base + "Fire-TV-Review/" + file + ".png")!
        guard let (data, _) = try? await URLSession.shared.data(from: url),
          let sheet = UIImage(data: data)?.cgImage
        else { continue }
        if n == 3 {
          if let image = sheet.cropping(to: CGRect(x: 576, y: 305, width: 1000, height: 474)) {
            images["feature"] = UIImage(cgImage: image)
          }
          continue
        }
        for i in 0..<18 {
          let index = [0, 9, 27][n] + i
          if index >= titles.count { break }
          let rect = CGRect(x: 90 + 196 * (i % 9), y: 335 + 371 * (i / 9), width: 169, height: 246)
          if let image = sheet.cropping(to: rect) {
            images[titles[index].id] = UIImage(cgImage: image)
          }
        }
      }
      return images
    }
  }
#endif
