import Foundation
import Security

enum NewsError: String, Error {
  case login = "Newshosting rejected the username or password."
  case server = "Cannot reach Newshosting. Check the connection or connection limit."
  case key = "The indexer rejected the API key."
  case quota = "Indexer request limit reached. Try again later."
  case redirect = "The indexer sent an unexpected redirect. Download stopped."
  case download = "The indexer could not supply this NZB. Try another source."
  case malformed = "Could not read the NZB from the indexer. Try another source."
  case index = "The indexer is unavailable. Try again later."
  case invalid = "Check your Newshosting login and DrunkenSlug API key."
  case missing = "Missing or damaged Usenet articles. Try another source."
  case unsupported = "No supported video in this release. Try another source."
  case endpoint = "Enter a name, HTTPS API endpoint without query parameters, and a separate key."
  case duplicate = "Each indexer endpoint can be saved only once."
  case format = "The indexer returned an unsupported response."
  case timeout = "The indexer timed out. Try again later."
  case storage = "Could not access this profile’s saved Usenet settings."
}

struct NewsAccount: Codable {
  static let alias = "https://lantern-quick-setup.invalid/usenet/manifest.json"
  var user = "", password = "", apiKey = ""
  static func query(_ profile: String) -> Object {
    var q = QuickSetup.query(profile)
    q[kSecAttrService as String] = "com.shawndelegal.emberdeck.usenet"
    return q
  }
  // A nil preset is the only configuration compiled from the repository.
  static let familyPreset: NewsAccount? = nil
  private static let lock = NSRecursiveLock()

  private static func stored(_ profile: String) throws -> Data? {
    var q = query(profile)
    q[kSecReturnData as String] = true
    var result: CFTypeRef?
    let status = SecItemCopyMatching(q as CFDictionary, &result)
    if status == errSecItemNotFound { return nil }
    guard status == errSecSuccess, let data = result as? Data else { throw NewsError.storage }
    return data
  }

  static func indexers(_ profile: String) throws -> [NewsIndexer] {
    guard !profile.isEmpty else { throw NewsError.storage }
    lock.lock()
    defer { lock.unlock() }
    let account: NewsAccount
    if let data = try stored(profile) {
      // An empty list is an explicit disconnect, including across relaunches.
      if let entries = try? JSONDecoder().decode([NewsIndexer].self, from: data) { return entries }
      guard let legacy = try? JSONDecoder().decode(Self.self, from: data) else { throw NewsError.storage }
      account = legacy
    } else if let bundle = familyPreset, profile == ProfileSettings.activeProfileScope {
      account = bundle
    } else { return [] }
    try account.validate()
    try UsenetSettings.savePreset(user: account.user, password: account.password, profile: profile, replacing: false)
    let entries = [NewsIndexer(apiKey: account.apiKey)]
    try saveIndexers(entries, profile: profile)
    return entries
  }

  static func isEnabled(_ profile: String) throws -> Bool {
    try indexers(profile).contains(where: \.enabled)
  }

  static func save(_ account: Self?, _ profile: String) throws {
    lock.lock()
    defer { lock.unlock() }
    guard let account else {
      try saveIndexers([], profile: profile)
      try UsenetSettings.removePreset(profile: profile)
      return
    }
    try account.validate()
    var entries = try indexers(profile)
    try UsenetSettings.savePreset(user: account.user, password: account.password, profile: profile, replacing: true)
    if let i = entries.firstIndex(where: { $0.endpoint == NewsIndexer.defaultEndpoint }) {
      entries[i].apiKey = account.apiKey
      entries[i].enabled = true
      entries[i].lastSuccess = Date()
    } else { entries.append(NewsIndexer(apiKey: account.apiKey, lastSuccess: Date())) }
    try saveIndexers(entries, profile: profile)
  }

  static func saveIndexers(_ entries: [NewsIndexer], profile: String) throws {
    lock.lock()
    defer { lock.unlock() }
    guard !profile.isEmpty, Set(entries.map(\.id)).count == entries.count,
          Set(entries.map(\.endpoint)).count == entries.count else { throw NewsError.duplicate }
    for entry in entries { try entry.validate() }
    let q = query(profile)
    let values: Object = [
      kSecValueData as String: try JSONEncoder().encode(entries),
      kSecAttrAccessible as String: kSecAttrAccessibleWhenUnlockedThisDeviceOnly,
    ]
    var status = SecItemUpdate(q as CFDictionary, values as CFDictionary)
    if status == errSecItemNotFound {
      status = SecItemAdd(q.merging(values) { _, value in value } as CFDictionary, nil)
    }
    guard status == errSecSuccess else { throw NewsError.storage }
  }
  func validate() throws {
    guard [user, password, apiKey].allSatisfy({
      (1...480).contains($0.utf8.count) && $0.rangeOfCharacter(from: .controlCharacters) == nil
    }), apiKey.range(of: #"^[A-Za-z0-9_-]{8,128}$"#, options: .regularExpression) != nil
    else { throw NewsError.invalid }
  }
  func check() async throws {
    try validate()
    try await Task.detached {
      let connection = NewsConnection(self)
      defer { connection.close() }
      try connection.login(self)
    }.value
    try Task.checkCancellation()
    // caps is public and cannot confirm that the key works.
    _ = try await request(["t": "search", "limit": "1", "q": "LanternConnectionCheck"])
  }

  // DrunkenSlug's API returns a 302 for an NZB grab. Only one hop from
  // the original download request is allowed. Search requests never redirect.
  static func allowsGrabRedirect(from origin: URL, to target: URL) -> Bool {
    guard origin.scheme == target.scheme, origin.host == target.host,
      origin.port == target.port, target.user == nil, target.password == nil,
      target.fragment == nil, origin.path == "/api",
      URLComponents(url: origin, resolvingAgainstBaseURL: false)?.queryItems?.contains(
        where: { $0.name == "t" && $0.value == "get" }) == true else { return false }
    #if DEBUG && targetEnvironment(simulator)
    if origin.host == "127.0.0.1", origin.scheme == "http", origin.port == 39870,
      CommandLine.arguments.contains("-NewsFixture") { return true }
    #endif
    return origin.scheme == "https" && origin.host == "drunkenslug.com" && origin.port == nil
  }

  private final class GrabRedirect: NSObject, URLSessionTaskDelegate {
    private let origin: URL
    init(_ origin: URL) { self.origin = origin }
    func urlSession(_ session: URLSession, task: URLSessionTask,
      willPerformHTTPRedirection response: HTTPURLResponse, newRequest request: URLRequest,
      completionHandler: @escaping (URLRequest?) -> Void) {
      guard response.url == origin, request.httpMethod == "GET", response.statusCode == 302,
        let target = request.url, target != origin,
        NewsAccount.allowsGrabRedirect(from: origin, to: target)
      else { completionHandler(nil); return }
      completionHandler(request)
    }
  }

  func request(_ params: [String: String]) async throws -> NewsXML {
    let data = try await responseData(params)
    return try NewsXML.parse(data, nzb: params["t"] == "get")
  }

  func responseData(_ params: [String: String], endpoint: String = NewsIndexer.defaultEndpoint) async throws -> Data {
    guard var parts = URLComponents(string: endpoint) else { throw NewsError.endpoint }
    #if DEBUG && targetEnvironment(simulator)
    if apiKey == "testfixture" && CommandLine.arguments.contains("-NewsFixture") {
      parts = URLComponents(string: "http://127.0.0.1:39870/api")!
    }
    #endif
    parts.queryItems = (params.merging(["apikey": apiKey]) { _, new in new }).map {
      URLQueryItem(name: $0.key, value: $0.value)
    }
    guard let url = parts.url else { throw NewsError.index }
    let config = URLSessionConfiguration.ephemeral
    config.urlCache = nil
    config.httpCookieStorage = nil
    config.urlCredentialStorage = nil
    config.timeoutIntervalForResource = params["t"] == "get" ? 40 : 10
    let session = URLSession(configuration: config, delegate: GrabRedirect(url), delegateQueue: nil)
    defer { session.invalidateAndCancel() }
    #if os(tvOS)
    let lifetime = try UsenetNetworkLifetime { session.invalidateAndCancel() }
    defer { withExtendedLifetime(lifetime) {} }
    #endif
    let grab = params["t"] == "get"
    let bytes: URLSession.AsyncBytes
    let response: URLResponse
    do { (bytes, response) = try await session.bytes(from: url) }
    catch {
      if Task.isCancelled { throw CancellationError() }
      if (error as? URLError)?.code == .timedOut { throw NewsError.timeout }
      throw grab ? NewsError.download : NewsError.index
    }
    let status = (response as? HTTPURLResponse)?.statusCode
    if status == 429 { throw NewsError.quota }
    if status == 401 || status == 403 { throw NewsError.key }
    if let status, (300..<400).contains(status) { throw NewsError.redirect }
    guard status == 200 else { throw grab ? NewsError.download : NewsError.index }
    var data = Data()
    let limit = params["t"] == "get" ? 48 * 1024 * 1024 : 2 * 1024 * 1024
    do {
      for try await b in bytes {
        if data.count >= limit { throw grab ? NewsError.download : NewsError.index }
        data.append(b)
      }
    } catch {
      if Task.isCancelled { throw CancellationError() }
      if (error as? URLError)?.code == .timedOut { throw NewsError.timeout }
      throw grab ? NewsError.download : NewsError.index
    }
    return data
  }

  static func parameters(_ video: String) -> [String: String]? {
    guard video.range(of: #"^tt[0-9]{5,12}(:[0-9]{1,4}:[0-9]{1,5})?$"#, options: .regularExpression) != nil
    else { return nil }
    let id = video.dropFirst(2).split(separator: ":").map(String.init)
    var p = ["t": "movie", "imdbid": id[0], "limit": "30", "extended": "1"]
    if id.count == 3 {
      p["t"] = "tvsearch"
      p["season"] = id[1]
      p["ep"] = id[2]
    }
    return p
  }

  static func discover(_ video: String, profile: String?) async -> NewsDiscovery {
    guard let profile, !profile.isEmpty else { return .skip("Select a profile to search Usenet.") }
    #if os(tvOS)
    guard UsenetSettings.isEnabled(store: ProfileSettings.store(for: profile == "default" ? nil : profile)) else {
      return .skip("Usenet is turned off for this profile.")
    }
    #endif
    guard let p = parameters(video) else { return .skip("Usenet needs an IMDb ID for this title.") }
    let enabled: [NewsIndexer]
    do { enabled = try indexers(profile).filter(\.enabled) }
    catch { return .failure(.storage) }
    guard !enabled.isEmpty else { return .skip("Enable an indexer in Settings → Integrations → Usenet.") }
    let store = ProfileSettings.store(for: profile == "default" ? nil : profile)
    guard !UsenetSettings.configuredServers(store: store).isEmpty else {
      return .skip("Enable a server in Settings → Integrations → Usenet.")
    }
    return await withTaskGroup(of: (Int, NewsDiscovery).self) { group in
      for (i, entry) in enabled.enumerated() {
        group.addTask {
          do {
            try Task.checkCancellation()
            let xml = try await entry.search(p)
            return (i, NewsDiscovery.parsed(xml, indexer: entry))
          } catch { return (i, .failure(error as? NewsError ?? .index)) }
        }
      }
      var values = [(Int, NewsDiscovery)]()
      for await value in group { values.append(value) }
      return NewsDiscovery.combine(values.sorted { $0.0 < $1.0 }.map(\.1))
    }
  }

  static func download(_ reference: String, profile: String) async throws -> Data {
    let parts = reference.split(separator: ".", maxSplits: 1, omittingEmptySubsequences: false)
    guard let id = parts.last, String(id).range(of: #"^[A-Za-z0-9_-]{1,128}$"#, options: .regularExpression) != nil,
          let entry = try indexers(profile).first(where: {
            $0.enabled && (parts.count == 2 ? $0.id.uuidString == parts[0] : $0.endpoint == NewsIndexer.defaultEndpoint)
          }) else { throw NewsError.invalid }
    try entry.validate()
    return try await NewsAccount(apiKey: entry.apiKey).responseData(["t":"get", "id":String(id)], endpoint: entry.endpoint)
  }
}

struct NewsIndexer: Codable, Identifiable, Equatable, Sendable {
  static let defaultEndpoint = "https://drunkenslug.com/api"
  var id = UUID()
  var name = "DrunkenSlug"
  var endpoint = Self.defaultEndpoint
  var apiKey = ""
  var enabled = true
  var lastSuccess: Date? = nil

  func validate() throws {
    guard !name.isEmpty, !name.contains("://"), !name.contains(apiKey),
          let url = URLComponents(string: endpoint), url.scheme == "https",
          url.host?.isEmpty == false, url.url != nil, url.user == nil, url.password == nil,
          url.query == nil, url.fragment == nil, !endpoint.contains(apiKey),
          (1...480).contains(apiKey.utf8.count), apiKey.rangeOfCharacter(from: .whitespacesAndNewlines.union(.controlCharacters)) == nil
    else { throw NewsError.endpoint }
  }

  func search(_ parameters: [String: String]) async throws -> NewsXML {
    try validate()
    let data = try await NewsAccount(apiKey: apiKey).responseData(parameters, endpoint: endpoint)
    return try NewsXML.parse(data, nzb: false)
  }

  func check() async throws -> String {
    let xml = try await search(["t":"search","q":"LanternConnectionCheck","limit":"1"])
    guard xml.rawCount == 0 || !xml.results.isEmpty else { throw NewsError.format }
    let quota = xml.remaining.map { " · \($0) API calls remaining" } ?? ""
    return (xml.rawCount == 0 ? "Authenticated search succeeded · no matches" : "Authenticated search succeeded") + quota
  }
}

struct NewsDiscovery: @unchecked Sendable {
  enum State: Sendable, Equatable { case success, empty, error, skipped }
  let rows: [Object]
  let rawCount: Int
  let diagnostic: String?
  let state: State

  static func skip(_ message: String) -> Self {
    Self(rows: [], rawCount: 0, diagnostic: message, state: .skipped)
  }
  static func failure(_ error: NewsError) -> Self {
    Self(rows: [], rawCount: 0, diagnostic: error.rawValue, state: .error)
  }
  static func parsed(_ xml: NewsXML, indexer: NewsIndexer) -> Self {
    let rows: [Object] = xml.results.compactMap { row in
      guard let release = row["release"] as? NewsRelease,
            let title = row["title"] as? String, !title.contains(indexer.apiKey),
            !title.contains("://"), !release.id.contains(indexer.apiKey) else { return nil }
      var routed = row
      routed["release"] = NewsRelease(id: indexer.id.uuidString + "." + release.id)
      return routed
    }
    let invalid = xml.rawCount > 0 && rows.isEmpty
    return Self(rows: rows, rawCount: xml.rawCount, diagnostic: invalid ? NewsError.format.rawValue : nil,
                state: invalid ? .error : (rows.isEmpty ? .empty : .success))
  }
  static func combine(_ results: [Self]) -> Self {
    let rows = results.flatMap(\.rows)
    let messages = results.compactMap(\.diagnostic)
    return Self(rows: rows, rawCount: results.reduce(0) { $0 + $1.rawCount },
                diagnostic: messages.isEmpty ? nil : messages.joined(separator: " · "),
                state: !rows.isEmpty ? .success : (messages.isEmpty ? .empty : .error))
  }
}
// Only carry an opaque release ID into the source list. Never retain the RSS download URL.
struct NewsRelease { let id: String }
struct NewsFile {
  let subject: String
  var segments = [String]()
  var bytes = 0
}

final class NewsXML: NSObject, XMLParserDelegate {
  private(set) var rawCount = 0
  private(set) var remaining: Int?
  private var channelSeen = false
  private var root = "", text = "", title = "", guid = "", size = 0, count = 0
  private var error: NewsError?
  private var file: NewsFile?
  private var segment = 0
  private(set) var results = [Object]()
  private(set) var files = [NewsFile]()
  static func parse(_ data: Data, nzb: Bool) throws -> NewsXML {
    guard data.range(of: Data("<!ENTITY".utf8)) == nil else { throw NewsError.index }
    let xml = NewsXML()
    let parser = XMLParser(data: data)
    parser.shouldResolveExternalEntities = false
    parser.delegate = xml
    let valid = parser.parse()
    if let error = xml.error { throw error }
    guard valid, xml.root == (nzb ? "nzb" : "rss"), nzb || xml.channelSeen else {
      throw nzb ? NewsError.malformed : NewsError.format
    }
    return xml
  }
  func parser(_ parser: XMLParser, didStartElement name: String, namespaceURI: String?,
    qualifiedName: String?, attributes a: [String: String]) {
    if root.isEmpty { root = name }
    text = ""
    switch name {
    case "error":
      let code = a["code"] ?? ""
      error = ["429","500","501"].contains(code) || a["description"]?.lowercased().contains("limit") == true
        ? .quota : ["100","101","102","403"].contains(code) ? .key : .index
    case "channel": channelSeen = true
    case "newznab:apilimits", "apilimits":
      if let left = Int(a["apiremaining"] ?? ""), left >= 0 { remaining = left }
    case "item": rawCount += 1; title = ""; guid = ""; size = 0
    case "enclosure":
      size = Int(a["length"] ?? "") ?? size
      if let url = URLComponents(string: a["url"] ?? ""),
        let id = url.queryItems?.first(where: { $0.name == "id" })?.value { guid = id }
    case "newznab:attr", "attr":
      if a["name"] == "size" { size = Int(a["value"] ?? "") ?? size }
      if a["name"] == "guid" { guid = a["value"] ?? guid }
    case "file": file = NewsFile(subject: String((a["subject"] ?? "").prefix(1024)))
    case "segment":
      count += 1
      segment = Int(a["number"] ?? "") ?? 0
      guard count <= 300000, (1...300000).contains(segment),
        let bytes = Int(a["bytes"] ?? ""), (1...16_777_216).contains(bytes) else {
        parser.abortParsing(); return
      }
      file?.bytes += bytes
    default: break
    }
  }
  func parser(_ parser: XMLParser, foundCharacters string: String) {
    if text.utf8.count < 4096 { text += string.prefix(4096) }
  }
  func parser(_ parser: XMLParser, foundCDATA data: Data) {
    self.parser(parser, foundCharacters: String(decoding: data.prefix(4096), as: UTF8.self))
  }
  func parser(_ parser: XMLParser, didEndElement name: String, namespaceURI: String?, qualifiedName: String?) {
    let value = text.trimmingCharacters(in: .whitespacesAndNewlines)
    switch name {
    case "title": title = String(value.prefix(220))
    case "guid": guid = URL(string: value)?.lastPathComponent ?? value
    case "item":
      guard results.count < 30, !title.isEmpty, guid.range(of: #"^[A-Za-z0-9_-]{1,128}$"#,
        options: .regularExpression) != nil else { return }
      let label = size > 0 ? String(format: "  ·  %.1f GB", Double(size) / 1073741824) : ""
      results.append(["name": "Usenet" + label + "  ·  " + title, "title": title,
        "behaviorHints": ["videoSize": size], "release": NewsRelease(id: guid)])
    case "segment":
      guard value.utf8.count <= 450, !value.isEmpty,
        value.utf8.allSatisfy({ (33...126).contains($0) && $0 != 60 && $0 != 62 }),
        file != nil, segment == (file?.segments.count ?? 0) + 1 else {
        file = nil; return
      }
      file?.segments.append(value)
    case "file":
      if let file, !file.segments.isEmpty { files.append(file) }
      file = nil
    default: break
    }
  }
}
