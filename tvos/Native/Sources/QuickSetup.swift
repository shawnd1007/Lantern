import Security
import UIKit

// Managed credentials never enter Viewer, which is serialized to preferences.
struct QuickSetup: Codable {
  static let catalog = "https://v3-cinemeta.strem.io/manifest.json"
  static let torrent = "https://lantern-quick-setup.invalid/torrentio/manifest.json"
  static let aio = "https://lantern-quick-setup.invalid/aiostreams/manifest.json"
  static let aliases = [torrent, aio]
  static let hosted = "https://aiostreams.elfhosted.com"
  let key: String
  var libraryPath: String?

  func base(_ alias: String) -> String? {
    switch alias {
    case Self.torrent: return "https://torrentio.strem.fun/realdebrid=" + key + "/"
    case Self.aio: return libraryPath.map { Self.hosted + "/stremio/" + $0 + "/" }
    default: return nil
    }
  }
  static func query(_ profile: Int) -> Object {
    [
      kSecClass as String: kSecClassGenericPassword,
      kSecAttrService as String: "org.lanternplayer.tvos.quicksetup",
      kSecAttrAccount as String: "profile-\(profile)",
    ]
  }
  static func read(_ profile: Int) throws -> Self? {
    var request = query(profile)
    request[kSecReturnData as String] = true
    var result: CFTypeRef?
    let status = SecItemCopyMatching(request as CFDictionary, &result)
    if status == errSecItemNotFound { return nil }
    guard status == errSecSuccess, let data = result as? Data else { throw SetupError.storage }
    if data.isEmpty { return nil }
    return try JSONDecoder().decode(Self.self, from: data)
  }
  static func save(_ config: Self?, _ profile: Int) throws {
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
  static func configure(_ input: String, consent: Bool, previous: Self?, request: Request) async throws -> Result {
    guard consent else { throw SetupError.consent }
    let key = input.trimmingCharacters(in: .whitespacesAndNewlines)
    guard key.range(of: #"^[a-zA-Z0-9_-]{16,256}$"#, options: .regularExpression) != nil else {
      throw SetupError.invalid
    }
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
    let (_, data) = await Self.send(base + path, nil, nil)
    if path == "manifest.json" {
      guard Self.valid(data, alias) else { return [:] }
      // Never use provider-supplied display text or catalogs containing credentials.
      return [
        "id": alias, "name": alias == Self.torrent ? "Torrentio RD" : "AIOStreams",
        "types": data["types"] ?? ["movie", "series"], "resources": ["stream"],
      ]
    }
    guard path.hasPrefix("stream/") else { return [:] }
    return [
      "streams": data.rows("streams").compactMap { stream -> Object? in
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
      ["api.real-debrid.com", "torrentio.strem.fun", "aiostreams.elfhosted.com"].contains(url.host ?? "")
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

extension Browser {
  func offerSetup() {
    #if DEBUG && targetEnvironment(simulator)
      if library.demo && CommandLine.arguments.contains("-CheckSetup") {
        Task {
          let passed = await QuickSetup.exercise()
          menu("Provider checks", [passed ? "Passed" : "Failed"], nil) { _ in }
          render()
        }
        return
      }
    #endif
    guard library.viewer.links.isEmpty, library.viewer.lists.allSatisfy({ $0.isEmpty }),
      !library.defaults.bool(forKey: "native.setupSeen.\(library.profile)")
    else { return }
    library.defaults.set(true, forKey: "native.setupSeen.\(library.profile)")
    menu("Welcome to Lantern", ["Quick Setup with Real-Debrid", "Advanced setup", "Set up later"], nil) { choice in
      if choice == 0 { self.setupPrompt() }
      if choice == 1 { self.openTab(6) }
    }
    render()
  }
  func setupPrompt() {
    guard !installing else { return }
    let prompt = UIAlertController(
      title: "Quick Setup",
      message:
        "Enter your Real-Debrid API key from real-debrid.com/apitoken. Agree to share it with Real-Debrid, Torrentio and ElfHosted AIOStreams for this profile. Lantern saves it in Keychain and adds Cinemeta for title details.",
      preferredStyle: .alert)
    prompt.addTextField {
      $0.placeholder = "Real-Debrid API key"
      $0.isSecureTextEntry = true
      $0.autocorrectionType = .no
      $0.autocapitalizationType = .none
    }
    prompt.addAction(
      UIAlertAction(title: "Cancel", style: .cancel) { [weak prompt] _ in prompt?.textFields?.first?.text = nil })
    prompt.addAction(
      UIAlertAction(title: "Agree and set up", style: .default) { [weak prompt] _ in
        let key = prompt?.textFields?.first?.text ?? ""
        prompt?.textFields?.first?.text = nil
        self.beginSetup(key)
      })
    present(prompt, animated: true)
  }
  func beginSetup(_ key: String) {
    guard !installing else { return }
    let profile = library.profile
    openTab(6)
    installing = true
    menu("Checking providers…", ["Cancel setup"], nil) { _ in self.cancelSetup() }
    render()
    setupTask = Task {
      do {
        try Task.checkCancellation()
        let old = try QuickSetup.read(profile)
        if old == nil { try QuickSetup.save(nil, profile) }
        let result = try await QuickSetup.configure(key, consent: true, previous: old, request: QuickSetup.send)
        guard !Task.isCancelled, profile == library.profile else { return }
        let ready = result.ready
        let t = ready.contains(QuickSetup.torrent) ? "Ready" : "Unavailable"
        let a = ready.contains(QuickSetup.aio) ? "Ready" : "Unavailable"
        if !ready.isEmpty {
          var links = library.viewer.links.filter { !QuickSetup.aliases.contains($0) }
          if !links.contains(where: { URL(string: $0)?.host == "v3-cinemeta.strem.io" }) {
            links.insert(QuickSetup.catalog, at: 0)
          }
          let original = library.viewer.links
          library.viewer.links = links + ready
          do {
            try QuickSetup.save(result.config, profile)
            guard library.save() else {
              try QuickSetup.save(old, profile)
              throw QuickSetup.SetupError.storage
            }
          } catch {
            library.viewer.links = original
            throw error
          }
          reload()
        } else if old == nil || old?.key == result.config.key {
          if result.config.libraryPath != nil { try QuickSetup.save(result.config, profile) }
        }
        setupResult("Torrentio  ·  \(t)\nAIOStreams  ·  \(a)", success: !ready.isEmpty)
      } catch {
        guard !Task.isCancelled else { return }
        setupResult(((error as? QuickSetup.SetupError) ?? .storage).rawValue, success: false)
      }
    }
  }
  func cancelSetup() {
    setupTask?.cancel()
    setupTask = nil
    installing = false
  }
  func setupResult(_ text: String, success: Bool) {
    installing = false
    setupTask = nil
    menu(
      text,
      success
        ? ["Open Lantern", "Retry setup", "Advanced setup"] : ["Retry setup", "Advanced setup", "Set up later"],
      nil
    ) { i in
      if success && i == 0 {
        self.openTab(0)
      } else if i == (success ? 1 : 0) {
        self.setupPrompt()
      } else if !success && i == 2 {
        self.openTab(0)
      } else {
        self.openTab(6)
      }
    }
    render()
  }
}

#if DEBUG && targetEnvironment(simulator)
  extension QuickSetup {
    static func exercise() async -> Bool {
      let key = UUID().uuidString
      let slot = 991
      defer { SecItemDelete(query(slot) as CFDictionary) }
      do {
        var calls = 0
        var created = 0
        var aioAvailable = false
        let fake: Request = { link, token, body in
          calls += 1
          if token == key { return (200, ["type": "premium", "premium": 30]) }
          if body != nil {
            created += 1
            return (
              200, ["success": true, "data": ["uuid": UUID().uuidString, "encryptedPassword": "mock/test"]]
            )
          }
          let name = link.contains("torrentio") ? "Torrentio" : "AIOStreams"
          if name == "AIOStreams" && !aioAvailable { return (503, [:]) }
          return (200, ["id": name, "name": name, "resources": [["name": "stream"]]])
        }
        for (k, consent) in [(key, false), ("bad/key", true)] {
          if (try? await configure(k, consent: consent, previous: nil, request: fake)) != nil { return false }
        }
        guard calls == 0 else { return false }
        for status in [200, 401, 503] {
          let rejected = try? await configure(key, consent: true, previous: nil) { _, _, _ in
            (status, ["type": "free", "premium": 0])
          }
          guard rejected == nil else { return false }
        }
        try save(nil, slot)
        let partial = try await configure(key, consent: true, previous: nil, request: fake)
        guard partial.ready == [torrent], partial.config.libraryPath != nil else { return false }
        try save(partial.config, slot)
        let previous = try read(slot)
        guard previous?.key == key else { return false }
        aioAvailable = true
        let full = try await configure(key, consent: true, previous: previous, request: fake)
        guard full.ready == aliases, created == 1 else { return false }
        var viewer = Viewer()
        viewer.links = full.ready
        let data = try JSONEncoder().encode(viewer)
        return !String(decoding: data, as: UTF8.self).contains(key)
      } catch { return false }
    }
  }
#endif
