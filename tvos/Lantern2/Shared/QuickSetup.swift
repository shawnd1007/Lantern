import Security
import Foundation

// Managed credentials never enter Viewer, which is serialized to preferences.
struct QuickSetup: Codable {
  static let catalog = "https://v3-cinemeta.strem.io/manifest.json"
  static let torrent = "https://lantern-quick-setup.invalid/torrentio/manifest.json"
  static let aio = "https://lantern-quick-setup.invalid/aiostreams/manifest.json"
  static let aliases = [torrent, aio]
  static let hosted = "https://aiostreams.elfhosted.com"
  let key: String
  var libraryPath: String?
  var installed: [String] = []

  func base(_ alias: String) -> String? {
    switch alias {
    case Self.torrent: return "https://torrentio.strem.fun/realdebrid=" + key + "/"
    case Self.aio: return libraryPath.map { Self.hosted + "/stremio/" + $0 + "/" }
    default: return nil
    }
  }
  static func query(_ profile: String) -> Object {
    [
      kSecClass as String: kSecClassGenericPassword,
      kSecAttrService as String: "com.shawndelegal.emberdeck.quicksetup",
      kSecAttrAccount as String: "profile-\(profile)",
    ]
  }
  static func read(_ profile: String) throws -> Self? {
    var request = query(profile)
    request[kSecReturnData as String] = true
    var result: CFTypeRef?
    let status = SecItemCopyMatching(request as CFDictionary, &result)
    if status == errSecItemNotFound { return nil }
    guard status == errSecSuccess, let data = result as? Data else { throw SetupError.storage }
    if data.isEmpty { return nil }
    return try JSONDecoder().decode(Self.self, from: data)
  }
  static func save(_ config: Self?, _ profile: String) throws {
    let request = query(profile)
    let values: Object = [
      kSecValueData as String: try config.map { try JSONEncoder().encode($0) } ?? Data(),
      kSecAttrAccessible as String: kSecAttrAccessibleWhenUnlockedThisDeviceOnly,
    ]
    var status = SecItemUpdate(request as CFDictionary, values as CFDictionary)
    if status == errSecItemNotFound {
      status = SecItemAdd(request.merging(values) { _, new in new } as CFDictionary, nil)
    }
    guard status == errSecSuccess else { throw SetupError.storage }
  }

  enum SetupError: String, Error {
    case invalid = "Enter your personal Real-Debrid API key."
    case rejected = "Real-Debrid rejected the key. Check it and try again."
    case expired = "An active Real-Debrid premium subscription is required."
    case offline = "Real-Debrid is unavailable. Try again later."
    case storage = "Keychain unavailable. No providers were added."
    case consent = "Confirm provider access first."
  }
  struct Result {
    let config: QuickSetup
    let ready: [String]
  }
  typealias Request = (String, String?, Object?) async -> (Int, Object)
  static func validatedKey(_ input: String) throws -> String {
    let key = input.trimmingCharacters(in: .whitespacesAndNewlines)
    guard key.range(of: #"^[a-zA-Z0-9_-]{16,256}$"#, options: .regularExpression) != nil else {
      throw SetupError.invalid
    }
    return key
  }
  static func configure(_ input: String, consent: Bool, previous: Self?, request: Request) async throws -> Result {
    guard consent else { throw SetupError.consent }
    let key = try validatedKey(input)
    let (status, account) = await request("https://api.real-debrid.com/rest/1.0/user", key, nil)
    if status == 401 || status == 403 { throw SetupError.rejected }
    guard status == 200, !account.string("type").isEmpty else { throw SetupError.offline }
    guard account.string("type") == "premium", (Double(account.field("premium")) ?? 1) > 0 else {
      throw SetupError.expired
    }
    var next = Self(key: key, libraryPath: previous?.key == key ? previous?.libraryPath : nil)
    var ready = [String]()
    for alias in aliases {
      try Task.checkCancellation()
      if alias == aio && next.libraryPath == nil {
        let config: Object = [
          "services": [["id": "realdebrid", "enabled": true, "credentials": ["apiKey": key]]],
          "presets": [
            [
              "type": "stremthruStore", "instanceId": "lantern-library", "enabled": true,
              "options": ["name": "Debrid Library", "resources": ["stream", "catalog", "meta"], "timeout": 7000],
            ]
          ],
          "formatter": ["id": "prism"], "sortCriteria": ["global": [["key": "cached", "direction": "desc"]]],
        ]
        let body: Object = ["config": config, "password": UUID().uuidString + UUID().uuidString]
        let (_, response) = await request(hosted + "/api/v1/user", nil, body)
        guard response["success"] as? Bool == true, let data = response["data"] as? Object,
          let id = UUID(uuidString: data.string("uuid"))
        else { continue }
        let password = data.string("encryptedPassword")
        guard (1...4096).contains(password.utf8.count),
          let encoded = password.addingPercentEncoding(withAllowedCharacters: .alphanumerics)
        else { continue }
        next.libraryPath = id.uuidString.lowercased() + "/" + encoded
      }
      try Task.checkCancellation()
      guard let base = next.base(alias) else { continue }
      let (_, manifest) = await request(base + "manifest.json", nil, nil)
      guard valid(manifest, alias) else { continue }
      ready.append(alias)
    }
    return Result(config: next, ready: ready)
  }

  static func valid(_ manifest: Object, _ alias: String) -> Bool {
    let provider = alias == torrent ? "torrentio" : "aiostreams"
    let matches = ["id", "name"].contains { field in
      manifest.string(field).lowercased().filter { $0.isLetter }.contains(provider)
    }
    return matches && !manifest.string("id").isEmpty && !manifest.string("name").isEmpty
      && (manifest["resources"] as? [Any] ?? []).contains {
        ($0 as? String ?? ($0 as? Object)?.string("name")) == "stream"
      }
  }

  func fetch(_ alias: String, path: String) async -> Object {
    guard let base = base(alias) else { return [:] }
    let (status, data) = await Self.send(base + path, nil, nil)
    if path == "manifest.json" {
      guard Self.valid(data, alias) else { return [:] }
      // Never use provider-supplied display text or catalogs containing credentials.
      return [
        "id": alias, "name": alias == Self.torrent ? "Torrentio RD" : "AIOStreams",
        "types": data["types"] ?? ["movie", "series"], "resources": ["stream"],
      ]
    }
    guard path.hasPrefix("stream/") else { return [:] }
    // Pass only local status and sanitized rows. Never forward a server error body.
    guard (200..<300).contains(status), let rows = data["streams"] as? [Object] else {
      return ["status": status]
    }
    return [
      "rawCount": rows.count,
      "streams": rows.compactMap { stream -> Object? in
        var s = stream
        guard let url = s.removeValue(forKey: "url") as? String else { return nil }
        func sensitive(_ text: String) -> Bool {
          let clean = text.removingPercentEncoding ?? text
          return clean.contains(key)
            || (libraryPath?.split(separator: "/").last.map {
              clean.contains(String($0).removingPercentEncoding ?? String($0))
            } ?? false)
        }
        guard let body = try? JSONSerialization.data(withJSONObject: s),
          !sensitive(String(decoding: body, as: UTF8.self))
        else { return nil }
        s["url"] = url
        s["localPlayerOnly"] = sensitive(url)
        return s
      }
    ]
  }

  // No cookies, disk cache, redirects or provider error bodies in the UI.
  private final class NoRedirect: NSObject, URLSessionTaskDelegate {
    func urlSession(
      _ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
      newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void
    ) {
      completionHandler(nil)
    }
  }
  static func send(_ link: String, _ bearer: String?, _ body: Object?) async -> (Int, Object) {
    guard let url = URL(string: link), url.scheme == "https", url.user == nil, url.password == nil,
      url.query == nil, url.fragment == nil, url.port == nil,
      ["api.real-debrid.com", "torrentio.strem.fun", "aiostreams.elfhosted.com",
       "aiometadata.elfhosted.com"].contains(url.host ?? ""),
      bearer == nil || url.host == "api.real-debrid.com"
    else { return (0, [:]) }
    let config = URLSessionConfiguration.ephemeral
    config.urlCache = nil
    config.httpCookieStorage = nil
    config.urlCredentialStorage = nil
    config.timeoutIntervalForResource = 15
    let session = URLSession(configuration: config, delegate: NoRedirect(), delegateQueue: nil)
    defer { session.invalidateAndCancel() }
    var request = URLRequest(url: url)
    request.setValue("application/json", forHTTPHeaderField: "Accept")
    if let bearer { request.setValue("Bearer " + bearer, forHTTPHeaderField: "Authorization") }
    do {
      if let body {
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try JSONSerialization.data(withJSONObject: body)
      }
      let (bytes, response) = try await session.bytes(for: request)
      let status = (response as? HTTPURLResponse)?.statusCode ?? 0
      guard (200..<300).contains(status) else { return (status, [:]) }
      var data = Data()
      for try await b in bytes {
        if data.count >= 2_097_152 { return (0, [:]) }
        data.append(b)
      }
      return (status, try JSONSerialization.jsonObject(with: data) as? Object ?? [:])
    } catch { return (0, [:]) }
  }
}

// The unconfigured AIOMetadata manifest has no resources. Provision a metadata-only
// configuration once per profile. No playback service or personal credential is included.
@MainActor enum QuickMetadata {
    static let host = "https://aiometadata.elfhosted.com"
    static let prefix = host + "/stremio/"
    private static var pending = [String: Task<String?, Never>]()

    static func marker(_ profile: String) -> String { "emberdeck.metadata.installed." + profile }
    static func markInstalled(_ profile: String) {
        UserDefaults.standard.set(true, forKey: marker(profile))
    }

    static func manifest(profile: String, explicit: Bool) async -> String? {
        if !explicit && UserDefaults.standard.bool(forKey: marker(profile)) { return nil }
        if let task = pending[profile] { return await task.value }
        let task = Task<String?, Never> {
            let account = "metadata." + profile
            do {
                let existing = try QuickSetup.read(account)
                let password = existing?.key ?? UUID().uuidString + UUID().uuidString
                let url: String
                if let previouslySaved = existing?.libraryPath, validURL(previouslySaved) {
                    url = previouslySaved
                } else {
                    guard let created = await create(password: password, request: QuickSetup.send) else { return nil }
                    url = created
                    try QuickSetup.save(QuickSetup(key: password, libraryPath: url), account)
                }
                let (code, manifest) = await QuickSetup.send(url, nil, nil)
                guard code == 200, validManifest(manifest) else { return nil }
                return url
            } catch { return nil }
        }
        pending[profile] = task
        defer { pending.removeValue(forKey: profile) }
        return await task.value
    }

    static func validURL(_ value: String) -> Bool {
        let pieces = value.split(separator: "/")
        return pieces.count == 5 && UUID(uuidString: String(pieces[3])) != nil
            && value == prefix + pieces[3] + "/manifest.json"
    }

    static func validManifest(_ manifest: Object) -> Bool {
        guard manifest.string("id") == "aio-metadata" else { return false }
        let resources = (manifest["resources"] as? [Any] ?? []).compactMap { item in
            item as? String ?? (item as? Object)?.string("name")
        }
        return resources.contains("meta") && resources.contains("catalog") && !manifest.rows("catalogs").isEmpty
    }

    static func create(password: String, request: QuickSetup.Request) async -> String? {
        let config: Object = [
            "language": "en-US",
            "providers": ["movie": "tmdb", "series": "tvdb", "anime": "mal", "anime_id_provider": "imdb"],
            "catalogs": ["movie", "series"].map { type -> Object in
                ["id": "tmdb.trending", "source": "tmdb", "type": type, "name": "TMDB Trending",
                 "enabled": true, "showInHome": true]
            },
            "search": ["enabled": false], "apiKeys": Object(),
        ]
        let (code, result) = await request(host + "/api/config/save", nil, ["config": config, "password": password])
        let url = result.string("installUrl")
        guard (200..<300).contains(code), result["success"] as? Bool == true, validURL(url) else { return nil }
        return url
    }
}

// Give a protected source the same opaque identity across retries, without writing
// the address into playback history. A newly signed address gets a fresh identity.
enum PlaybackTokens {
    private static let lock = NSLock()
    private static let labels: NSCache<NSString, NSString> = {
        let cache = NSCache<NSString, NSString>()
        cache.countLimit = 4096
        return cache
    }()

    static func token(profile: String, address: String) -> String {
        lock.lock()
        defer { lock.unlock() }
        let key = (profile + "\n" + address) as NSString
        if let value = labels.object(forKey: key) { return value as String }
        let value = UUID().uuidString
        labels.setObject(value as NSString, forKey: key)
        return value
    }

    static func clear() { labels.removeAllObjects() }
}
