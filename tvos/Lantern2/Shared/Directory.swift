import Foundation

// Keep this directory independent of the service tags on individual posters.
// Provider order, media restrictions and icon IDs mirror Fire TV streaming-catalogs.
struct Service {
  let id, name: String
  let icon: Int
  let only: String
  let aliases: [String]
  let builtin: Bool
  static let all: [Service] = [
    Service(id: "nfx", name: "Netflix", icon: 207_360_008, only: "", aliases: [], builtin: true),
    Service(
      id: "hbm", name: "HBO Max", icon: 332_884_837, only: "",
      aliases: ["HBO", "Max Originals", "Max Movies", "Max TV Shows"], builtin: true),
    Service(id: "dnp", name: "Disney+", icon: 313_118_777, only: "", aliases: [], builtin: true),
    Service(
      id: "amp", name: "Prime Video", icon: 322_992_749, only: "", aliases: ["Amazon Prime"],
      builtin: true),
    Service(
      id: "atp", name: "Apple TV+", icon: 357_333_613, only: "", aliases: ["Apple TV"],
      builtin: true),
    Service(
      id: "pmp", name: "Paramount+ / CBS", icon: 242_706_661, only: "",
      aliases: ["Paramount+", "CBS All Access"], builtin: true),
    Service(
      id: "pcp", name: "Peacock", icon: 194_173_870, only: "", aliases: ["Peacock Premium", "pct"],
      builtin: true),
    Service(id: "hlu", name: "Hulu", icon: 116_305_230, only: "", aliases: [], builtin: true),
    Service(
      id: "cru", name: "Crunchyroll", icon: 324_213_205, only: "", aliases: ["fmn"], builtin: true),
    Service(id: "stz", name: "STARZ", icon: 301_254_735, only: "", aliases: [], builtin: true),
    Service(id: "act", name: "Acorn TV", icon: 151_881_328, only: "", aliases: [], builtin: true),
    Service(id: "bbc", name: "BBC iPlayer", icon: 694553, only: "", aliases: [], builtin: true),
    Service(id: "bbo", name: "BritBox", icon: 340_824_362, only: "", aliases: [], builtin: true),
    Service(id: "cpd", name: "Canal+", icon: 176_922_513, only: "", aliases: [], builtin: true),
    Service(
      id: "al4", name: "Channel 4", icon: 306_402_519, only: "", aliases: ["All 4"], builtin: true),
    Service(
      id: "clv", name: "Claro video", icon: 9_899_714, only: "", aliases: ["Clarovideo"],
      builtin: true),
    Service(
      id: "crc", name: "Criterion Channel", icon: 308_609_719, only: "movie", aliases: [],
      builtin: true),
    Service(
      id: "cts", name: "Curiosity Stream", icon: 48_600_036, only: "", aliases: ["CuriosityStream"],
      builtin: true),
    Service(
      id: "dpe", name: "Discovery+", icon: 241_126_382, only: "series", aliases: [], builtin: true),
    Service(id: "gop", name: "Globoplay", icon: 270_278_212, only: "", aliases: [], builtin: true),
    Service(id: "hay", name: "Hayu", icon: 301_318_462, only: "series", aliases: [], builtin: true),
    Service(id: "iqi", name: "iQIYI", icon: 313_528_607, only: "", aliases: [], builtin: true),
    Service(
      id: "itv", name: "ITVX", icon: 302_120_301, only: "", aliases: ["ITV Hub"], builtin: true),
    Service(
      id: "jhs", name: "JioHotstar", icon: 326_071_631, only: "",
      aliases: ["Jio Hotstar", "Hotstar", "hst"], builtin: true),
    Service(
      id: "mgl", name: "MagellanTV", icon: 243_233_518, only: "", aliases: ["Magellan TV"],
      builtin: true),
    Service(id: "mp9", name: "Movistar+", icon: 321_303_679, only: "", aliases: [], builtin: true),
    Service(id: "mbi", name: "MUBI", icon: 164_970_114, only: "movie", aliases: [], builtin: true),
    Service(
      id: "nfk", name: "Netflix Kids", icon: 14_385_750, only: "", aliases: [], builtin: true),
    Service(id: "nlz", name: "NLZIET", icon: 208_142_146, only: "", aliases: [], builtin: true),
    Service(
      id: "vik", name: "Rakuten Viki", icon: 149_297_567, only: "", aliases: ["Viki"], builtin: true
    ),
    Service(
      id: "sha", name: "Shahid VIP", icon: 280_600_874, only: "", aliases: ["Shahid"], builtin: true
    ),
    Service(id: "shd", name: "Shudder", icon: 2_562_359, only: "", aliases: [], builtin: true),
    Service(id: "sgo", name: "Sky Go", icon: 0, only: "", aliases: [], builtin: true),
    Service(
      id: "sst", name: "SkyShowtime", icon: 330_520_548, only: "", aliases: ["Sky Showtime"],
      builtin: true),
    Service(
      id: "sonyliv", name: "SonyLIV", icon: 0, only: "", aliases: ["Sony Liv"], builtin: true),
    Service(id: "vil", name: "Videoland", icon: 302_491_363, only: "", aliases: [], builtin: true),
    Service(
      id: "zee", name: "ZEE5", icon: 331_880_023, only: "", aliases: ["Zee 5"], builtin: true),
    Service(id: "abc", name: "ABC", icon: 5_983_493, only: "", aliases: [], builtin: false),
    Service(id: "amc", name: "AMC+", icon: 0, only: "", aliases: ["AMC Plus"], builtin: false),
    Service(id: "binge", name: "Binge", icon: 0, only: "", aliases: [], builtin: false),
    Service(id: "cbs", name: "CBS", icon: 0, only: "", aliases: [], builtin: false),
    Service(id: "cbssports", name: "CBS Sports", icon: 0, only: "", aliases: [], builtin: false),
    Service(id: "cbcgem", name: "CBC Gem", icon: 0, only: "", aliases: [], builtin: false),
    Service(id: "crave", name: "Crave", icon: 0, only: "", aliases: [], builtin: false),
    Service(
      id: "espn", name: "ESPN+", icon: 0, only: "", aliases: ["ESPN Plus", "ESPN"], builtin: false),
    Service(
      id: "fandango", name: "Fandango at Home", icon: 0, only: "", aliases: ["Vudu"], builtin: false
    ),
    Service(id: "fawesome", name: "Fawesome", icon: 0, only: "", aliases: [], builtin: false),
    Service(id: "fox", name: "FOX", icon: 0, only: "", aliases: [], builtin: false),
    Service(id: "fubo", name: "Fubo", icon: 0, only: "", aliases: ["FuboTV"], builtin: false),
    Service(
      id: "hallmark", name: "Hallmark+", icon: 0, only: "", aliases: ["Hallmark Movies Now"],
      builtin: false),
    Service(id: "kanopy", name: "Kanopy", icon: 0, only: "", aliases: [], builtin: false),
    Service(id: "nbc", name: "NBC", icon: 922526, only: "", aliases: [], builtin: false),
    Service(
      id: "pbs", name: "PBS", icon: 78_090_545, only: "", aliases: ["PBS Passport"], builtin: false),
    Service(id: "pbskids", name: "PBS Kids", icon: 0, only: "", aliases: [], builtin: false),
    Service(id: "plex", name: "Plex", icon: 0, only: "", aliases: [], builtin: false),
    Service(id: "pluto", name: "Pluto TV", icon: 0, only: "", aliases: ["Pluto"], builtin: false),
    Service(
      id: "roku", name: "The Roku Channel", icon: 0, only: "", aliases: ["Roku Channel"],
      builtin: false),
    Service(id: "samsung", name: "Samsung TV Plus", icon: 0, only: "", aliases: [], builtin: false),
    Service(id: "showtime", name: "Showtime", icon: 0, only: "", aliases: [], builtin: false),
    Service(
      id: "sling", name: "Sling TV", icon: 0, only: "", aliases: ["Sling Freestream"],
      builtin: false),
    Service(id: "stan", name: "Stan", icon: 0, only: "", aliases: [], builtin: false),
    Service(id: "tubi", name: "Tubi", icon: 0, only: "", aliases: ["Tubi TV"], builtin: false),
    Service(id: "xumo", name: "Xumo Play", icon: 0, only: "", aliases: ["Xumo"], builtin: false),
    Service(
      id: "youtube", name: "YouTube", icon: 0, only: "", aliases: ["YouTube Movies"], builtin: false
    ),
  ]
}

struct Category {
  let name, key, code: String
  let seriesOnly: Bool
  static let all: [Category] = [
    Category(name: "Action", key: "Action", code: "act", seriesOnly: false),
    Category(name: "Adventure", key: "Adventure", code: "", seriesOnly: false),
    Category(name: "Animation", key: "Animation", code: "ani", seriesOnly: false),
    Category(name: "Biography", key: "Biography", code: "", seriesOnly: false),
    Category(name: "Comedy", key: "Comedy", code: "cmy", seriesOnly: false),
    Category(name: "Crime", key: "Crime", code: "crm", seriesOnly: false),
    Category(name: "Documentaries", key: "Documentary", code: "doc", seriesOnly: false),
    Category(name: "Drama", key: "Drama", code: "drm", seriesOnly: false),
    Category(name: "Family", key: "Family", code: "fml", seriesOnly: false),
    Category(name: "Fantasy", key: "Fantasy", code: "fnt", seriesOnly: false),
    Category(name: "Game Shows", key: "Game-Show", code: "", seriesOnly: true),
    Category(name: "History", key: "History", code: "hst", seriesOnly: false),
    Category(name: "Horror", key: "Horror", code: "hrr", seriesOnly: false),
    Category(name: "Mystery", key: "Mystery", code: "", seriesOnly: false),
    Category(name: "Reality TV", key: "Reality-TV", code: "rly", seriesOnly: true),
    Category(name: "Romance", key: "Romance", code: "rma", seriesOnly: false),
    Category(name: "Sci-Fi", key: "Sci-Fi", code: "scf", seriesOnly: false),
    Category(name: "Sports", key: "Sport", code: "spt", seriesOnly: false),
    Category(name: "Talk Shows", key: "Talk-Show", code: "", seriesOnly: true),
    Category(name: "Thriller", key: "Thriller", code: "trl", seriesOnly: false),
    Category(name: "War", key: "War", code: "war", seriesOnly: false),
    Category(name: "Western", key: "Western", code: "wsn", seriesOnly: false),
  ]
}

struct CatalogRef {
  let addon: Addon
  let definition: Object
  var id: String { definition.string("id") }
  var type: String { definition.string("type") }
  var label: String {
    let title = definition.field("name", "id")
    let kind = type == "series" ? "TV Shows" : "Movies"
    return title.localizedCaseInsensitiveContains(kind) ? title : title + " · " + kind
  }
  var required: Set<String> {
    Set(
      (definition["extraRequired"] as? [String] ?? [])
        + definition.rows("extra").filter { $0["isRequired"] as? Bool == true }.map {
          $0.string("name")
        })
  }
  func supports(_ key: String) -> Bool {
    definition.rows("extra").contains { $0.string("name") == key }
      || (definition["extraSupported"] as? [String] ?? []).contains(key)
  }
  var serviceID: String? {
    let label = " " + definition.string("name").lowercased() + " "
    return Service.all.first { service in
      service.id == id
        || ([service.name] + service.aliases).contains {
          label.contains(" " + $0.lowercased() + " ")
            || addon.name.caseInsensitiveCompare($0) == .orderedSame
        }
    }?.id
  }
  func fetch(skip: Int = 0, search: String = "", genre: String = "") async -> EmberPage? {
    let data = await addon.request("catalog", type, id, search: search, genre: genre, skip: skip)
    guard let rows = data["metas"] as? [Object] else { return nil }
    let items = rows.map { row -> Title in
      var entry = row
      if entry.string("type").isEmpty { entry["type"] = type }
      return Title(entry)
    }.filter { !$0.id.isEmpty && !$0.name.isEmpty }
    return EmberPage(items, supports("skip") && !rows.isEmpty ? skip + rows.count : nil)
  }
}

struct EmberPage {
  let items: [Title]
  let next: Int?
  init(_ items: [Title], _ next: Int? = nil) {
    self.items = items
    self.next = next
  }
}

struct Selection {
  var type = "movie"
  var services = [String]()
  var category: Category?
  var newest = false
  var decade = 0
  var term = ""
  var catalog: CatalogRef?
  static let query = """
    query LanternCatalog($country: Country!, $filter: TitleFilter!, $sort: PopularTitlesSorting!, $offset: Int!) {
      popularTitles(country: $country, filter: $filter, sortBy: $sort, sortRandomSeed: 0, first: 36, offset: $offset) {
        pageInfo { hasNextPage }
        edges {
          node {
            content(country: $country, language: en) {
              title originalReleaseYear originalReleaseDate posterUrl(profile: S718)
              externalIds { imdbId }
              scoring { imdbScore }
            }
          }
        }
      }
    }
    """

  // Only public category codes and the user's catalog filters go to the regional listing service.
  func regional(_ skip: Int) async -> EmberPage? {
    let region = Locale.current.region?.identifier ?? "US"
    let country = region.count == 2 ? region : "US"
    var filter: Object = [
      "objectTypes": [type == "movie" ? "MOVIE" : "SHOW"],
      "monetizationTypes": ["FLATRATE", "FREE", "ADS"],
    ]
    if !services.isEmpty {
      filter["packages"] = services.map { $0 == "hbm" && country == "US" ? "mxx" : $0 }
    }
    if let category, !category.code.isEmpty { filter["genres"] = [category.code] }
    if !term.isEmpty { filter["searchQuery"] = String(term.prefix(120)) }
    let year = Calendar(identifier: .gregorian).component(.year, from: Date())
    filter["releaseYear"] =
      decade > 0 ? ["min": decade, "max": min(decade + 9, year)] : ["max": year]
    let variables: Object = [
      "country": country, "filter": filter, "offset": skip,
      "sort": newest ? "RELEASE_YEAR" : "POPULAR",
    ]
    let request: Object = [
      "query": Self.query, "operationName": "LanternCatalog", "variables": variables,
    ]
    guard let data = try? JSONSerialization.data(withJSONObject: request) else { return nil }
    let json: Object = await withCheckedContinuation { continuation in
      Transport.fetch(
        "https://apis.justwatch.com/graphql", post: String(decoding: data, as: UTF8.self),
        timeout: 6.5
      ) { body, _ in
        let result = body.flatMap { try? JSONSerialization.jsonObject(with: Data($0.utf8)) }
        continuation.resume(returning: result as? Object ?? [:])
      }
    }
    guard json.rows("errors").isEmpty,
      let page = (json["data"] as? Object)?["popularTitles"] as? Object,
      let edges = page["edges"] as? [Object], let info = page["pageInfo"] as? Object
    else { return nil }
    let items = edges.compactMap { edge -> Title? in
      guard let content = (edge["node"] as? Object)?["content"] as? Object,
        let id = (content["externalIds"] as? Object)?.string("imdbId"), id.hasPrefix("tt"),
        id.count > 2,
        id.dropFirst(2).allSatisfy(\.isNumber), !content.field("title").isEmpty
      else { return nil }
      var row: Object = [
        "id": id, "name": content.string("title"), "type": type,
        "releaseInfo": content.field("originalReleaseYear"),
      ]
      let path = content.string("posterUrl").split(separator: "/")
      if path.count > 1, path[0] == "poster", let n = Int(path[1]) {
        row["poster"] = "https://images.justwatch.com/poster/\(n)/s332/img"
      }
      if let score = (content["scoring"] as? Object)?["imdbScore"] as? NSNumber {
        row["imdbRating"] = String(format: "%.1f", score.doubleValue)
      }
      return Title(row)
    }
    return EmberPage(
      items, info["hasNextPage"] as? Bool == true && !edges.isEmpty ? skip + edges.count : nil)
  }

  func fetch(_ skip: Int, refs: [CatalogRef]) async -> EmberPage? {
    if let catalog { return await catalog.fetch(skip: skip) }
    let regionalSupported =
      category?.code.isEmpty != true
      && services.allSatisfy { id in Service.all.contains { $0.id == id && $0.builtin } }
    if regionalSupported {
      let page = await regional(skip)
      if skip > 0 || page?.items.isEmpty == false { return page }
    }
    // Cinemeta provides the finer genres missing from the regional API.
    var sources = refs.filter { ref in
      ref.type == type && ref.required.isSubset(of: category == nil ? [] : ["genre"])
        && (services.isEmpty ? ref.supports("genre") : services.contains(ref.serviceID ?? ""))
    }
    if services.isEmpty {
      sources.append(
        CatalogRef(
          addon: Addon(url: QuickSetup.catalog, manifest: [:]),
          definition: ["type": type, "id": "top", "extraSupported": ["genre", "skip"]]))
    } else {
      for id in services where Service.all.contains(where: { $0.builtin && $0.id == id }) {
        let provider = Addon(
          url: "https://7a82163c306e-stremio-netflix-catalog-addon.baby-beamup.club/manifest.json",
          manifest: [:])
        sources.append(CatalogRef(addon: provider, definition: ["type": type, "id": id]))
      }
    }
    var matches = [Title]()
    var responded = false
    for ref in sources {
      if skip > 0 && !ref.supports("skip") { continue }
      let key = ref.supports("genre") ? category?.key ?? "" : ""
      guard let page = await ref.fetch(skip: skip, genre: key) else { continue }
      responded = true
      let filtered = page.items.filter { item in
        (category == nil || !key.isEmpty || item.genres.contains(category?.key ?? ""))
          && (term.isEmpty || item.name.localizedCaseInsensitiveContains(term))
          && (decade == 0 || (decade..<decade + 10).contains(Int(item.year) ?? 0))
      }
      matches += filtered
      if services.count <= 1 && !matches.isEmpty {
        return EmberPage(newest ? matches.sorted { $0.year > $1.year } : matches, page.next)
      }
    }
    return responded ? EmberPage(newest ? matches.sorted { $0.year > $1.year } : matches) : nil
  }
}
