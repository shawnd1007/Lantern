import Foundation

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
