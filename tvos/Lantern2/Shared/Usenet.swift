import Foundation
import Security

enum NewsError: String, Error {
  case login = "Newshosting rejected the username or password."
  case server = "Cannot reach Newshosting. Check the connection or connection limit."
  case key = "DrunkenSlug rejected the API key."
  case quota = "DrunkenSlug limit reached. Try again later."
  case redirect = "DrunkenSlug sent an unexpected redirect. Download stopped."
  case download = "DrunkenSlug could not supply this NZB. Try another source."
  case malformed = "Could not read the NZB from DrunkenSlug. Try another source."
  case index = "DrunkenSlug is unavailable. Try again later."
  case invalid = "Check your Newshosting login and DrunkenSlug API key."
  case missing = "Missing or damaged Usenet articles. Try another source."
  case unsupported = "No supported video in this release. Try another source."
  case storage = "Could not save this profile. Your previous setup is unchanged."
}

struct NewsAccount: Codable {
  static let alias = "https://lantern-quick-setup.invalid/usenet/manifest.json"
  var user = "", password = "", apiKey = ""
  static func query(_ profile: String) -> Object {
    var q = QuickSetup.query(profile)
    q[kSecAttrService as String] = "com.shawndelegal.emberdeck.usenet"
    return q
  }
  static func read(_ profile: String) throws -> Self? {
    var q = query(profile)
    q[kSecReturnData as String] = true
    var result: CFTypeRef?
    let status = SecItemCopyMatching(q as CFDictionary, &result)
    if status == errSecItemNotFound { return nil }
    guard status == errSecSuccess, let data = result as? Data else { throw NewsError.storage }
    return try JSONDecoder().decode(Self.self, from: data)
  }
  static func save(_ account: Self?, _ profile: String) throws {
    let q = query(profile)
    guard let account else {
      let status = SecItemDelete(q as CFDictionary)
      guard status == errSecSuccess || status == errSecItemNotFound else { throw NewsError.storage }
      return
    }
    let values: Object = [
      kSecValueData as String: try JSONEncoder().encode(account),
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

  func responseData(_ params: [String: String]) async throws -> Data {
    var parts = URLComponents(string: "https://drunkenslug.com/api")!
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
    let grab = params["t"] == "get"
    let bytes: URLSession.AsyncBytes
    let response: URLResponse
    do { (bytes, response) = try await session.bytes(from: url) }
    catch { throw grab ? NewsError.download : NewsError.index }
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
    } catch { throw grab ? NewsError.download : NewsError.index }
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

  static func search(_ video: String, profile: String?) async -> ([Object], String) {
    guard let profile, let p = parameters(video) else { return ([], "") }
    do {
      guard let account = try read(profile) else { return ([], "Reconnect Newshosting in Quick Setup.") }
      return (try await account.request(p).results, "")
    } catch { return ([], (error as? NewsError ?? .index).rawValue) }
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
    guard valid, xml.root == (nzb ? "nzb" : "rss") else {
      throw nzb ? NewsError.malformed : NewsError.index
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
    case "item": title = ""; guid = ""; size = 0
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
