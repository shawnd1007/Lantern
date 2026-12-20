import UIKit
import CryptoKit

extension Title {
  var activityLabel: String {
    [episodeCode, activity].compactMap { $0 }.joined(separator: " · ")
  }
  var videoKey: String { resumeId ?? id }
}

extension Viewer {
  func finished(_ id: String) -> Bool {
    if watched?.contains(id) == true { return true }
    return lists[2].contains { $0.videoKey == id && $0.activity == nil && $0.duration > 0 && $0.position >= 0.95 * $0.duration }
  }

  mutating func record(_ title: Title, next: Title? = nil) {
    let key = title.videoKey
    if title.activity == "Watched" || finished(key) {
      if watched == nil { watched = [] }
      watched?.insert(key)
    }
    lists[2].removeAll { $0.videoKey == key }
    lists[2].insert(title, at: 0)
    lists[2] = Array(lists[2].prefix(100))
    lists[0].removeAll { $0.id == title.id }
    if title.activity != "Watched" {
      lists[0].insert(title, at: 0)
    } else if let next, !finished(next.videoKey) {
      lists[0].insert(next, at: 0)
    }
  }
}

extension Browser {
  func following(_ current: Object?) -> Object? {
    guard let current, current.seasonNumber > 0,
      let index = episodes.firstIndex(where: { $0.string("id") == current.string("id") })
    else { return nil }
    guard let next = episodes.dropFirst(index + 1).first(where: {
      $0.seasonNumber > 0 && $0.episodeNumber > 0 && $0.string("id") != current.string("id")
    }) else { return nil }
    let day = String(next.field("released", "firstAired").prefix(10))
    if day.count == 10 && day > String(ISO8601DateFormatter().string(from: Date()).prefix(10)) { return nil }
    return next
  }

  func entry(_ chosen: Object?, _ status: String, position: Double = 0, duration: Double = 0) -> Title? {
    guard var item = detail, !item.series || chosen != nil else { return nil }
    item.resumeId = chosen?.string("id") ?? item.id
    item.episodeCode = chosen.map { "S\($0.seasonNumber)E\($0.episodeNumber)" }
    item.position = position
    item.duration = duration
    item.activity = status
    item.viewedAt = status == "Up next" ? nil : Date()
    item.preview = [:]
    return item
  }

  func saveActivity(_ status: String, position: Double = 0, duration: Double = 0) {
    guard let item = entry(episode, status, position: position, duration: duration) else { return }
    let next = following(episode).flatMap { entry($0, "Up next") }
    library.viewer.record(item, next: next)
    if !library.save() { detailsNote = "Storage full. Remove some history to save progress." }
  }

  func checkpoint() {
    let p = playback
    guard p.active, !p.starting, p.position.isFinite, p.duration.isFinite, p.position > 0 else { return }
    p.lastSaved = p.position
    saveActivity("\(Int(p.position) / 60)m \(Int(p.position) % 60)s", position: p.position, duration: p.duration)
  }

  func changeWatched(through: Bool = false) {
    if through, let current = episode, let i = episodes.firstIndex(where: { $0.string("id") == videoID }) {
      for row in episodes.prefix(i + 1) where row.seasonNumber == current.seasonNumber {
        if let title = entry(row, "Watched") { library.viewer.record(title) }
      }
    } else if library.viewer.finished(videoID) {
      let id = videoID
      library.viewer.watched?.remove(id)
      library.viewer.lists[2].removeAll { $0.videoKey == id }
      library.viewer.lists[0].removeAll { $0.videoKey == id || ($0.id == detail?.id && $0.activity == "Up next") }
      detailsNote = "Marked unwatched"
      library.save()
      return
    }
    saveActivity("Watched")
    detailsNote = through ? "Marked watched through this episode" : "Marked watched"
  }

  func playNext(_ next: Object) {
    episode = next
    locateEpisode()
    detailFocus = 0
    findSources()
    queued = true
    render()
  }

  func offerNext(completed: Bool) {
    guard let next = following(episode) else { return }
    let auto = completed && library.viewer.autoplay != false
    let title = episodeLabel(next)
    func show(_ seconds: Int) {
      menu(seconds > 0 ? "Up next in \(seconds)s" : "Continue series",
        ["Play next · " + title, "Stay here"], nil) { [weak self] i in
        if i == 0 { self?.playNext(next) }
      }
      render()
    }
    show(auto ? 6 : 0)
    guard auto else { return }
    advance = Task {
      for remaining in (0...5).reversed() {
        try? await Task.sleep(nanoseconds: 1_000_000_000)
        guard !Task.isCancelled, UIApplication.shared.applicationState == .active else { return }
        if remaining > 0 { show(remaining) }
      }
      advance = nil
      sheet = nil
      playNext(next)
    }
  }

  func suspendPlayback() {
    checkpoint()
    if advance != nil {
      advance?.cancel()
      advance = nil
      sheet = nil
    }
    if handoff == nil { preparing = nil }
  }

  func trailer() {
    let ids = metadata.rows("trailerStreams").map { $0.string("ytId") }
      + metadata.rows("trailers").map { $0.string("source") }
    guard let id = ids.first(where: { $0.range(of: #"^[a-zA-Z0-9_-]{11}$"#, options: .regularExpression) != nil }) else {
      detailsNote = "Trailer unavailable for this title."
      return
    }
    let token = detailID
    Task {
      for prefix in ["youtube://www.youtube.com/watch?v=", "https://www.youtube.com/watch?v="] {
        if let url = URL(string: prefix + id), await UIApplication.shared.open(url) { return }
      }
      guard token == detailID else { return }
      detailsNote = "Couldn’t open the trailer. Check YouTube and try again."
      render()
    }
  }
}

// Media links can contain account credentials. Keep them only for this live handoff.
struct Handoff {
  let token: UUID
  let first: String
  var second: String?
  var next: Object?
  var nextSource: Object?
  let profile: Int
  let video: String
  let player: Int
  var scheme: String { Bundle.main.bundleIdentifier ?? "" }

  func link(position: Double) -> URL? {
    let base = player == 2 ? "infuse://x-callback-url/play" : "vlc-x-callback://x-callback-url/stream"
    var pairs = [("url", first)]
    if player == 2 {
      if position > 0 && position < 1_000_000 { pairs.append(("position", String(Int(position)))) }
      if let second { pairs.append(("url", second)) }
      for action in ["success", "error"] {
        pairs.append(("x-" + action, "\(scheme)://\(action)/\(token.uuidString)"))
      }
    }
    let query = pairs.map { $0.0 + "=" + ($0.1.addingPercentEncoding(withAllowedCharacters: .alphanumerics) ?? "") }
    return URL(string: base + "?" + query.joined(separator: "&"))
  }
}

extension Browser {
  func prepareExternal(_ media: String, playerID: Int) {
    guard preparing == nil else { return }
    let token = UUID()
    preparing = token
    let v = library.viewer
    var pending = Handoff(token: token, first: media, profile: library.profile, video: videoID, player: playerID)
    detailsNote = "Opening " + (playerID == 2 ? "Infuse…" : "VLC…")
    func launch() {
      guard preparing == token, pending.video == videoID, pending.profile == library.profile else { return }
      preparing = nil
      guard let link = pending.link(position: resume), UIApplication.shared.canOpenURL(link) else {
        detailsNote = "External player unavailable. Choose Built-in in Settings."
        render()
        return
      }
      handoff = pending
      if playerID == 2, let title = entry(episode, "Infuse", position: resume) {
        let receipt = ReturnReceipt(token: token, profile: library.profile, title: title,
          first: ReturnReceipt.digest(media), next: pending.next.flatMap { entry($0, "Infuse") },
          second: pending.second.map(ReturnReceipt.digest))
        library.defaults.set(try? JSONEncoder().encode(receipt), forKey: ReturnReceipt.key)
      }
      let start = resume
      UIApplication.shared.open(link, options: [:]) { [weak self] ok in
        guard let self, self.handoff?.token == token else { return }
        if ok {
          self.saveActivity(playerID == 2 ? "Infuse" : "VLC", position: start)
          self.detailsNote = pending.second == nil ? "Opened in external player" : "Next episode queued in Infuse"
        } else {
          self.handoff = nil
          self.library.defaults.removeObject(forKey: ReturnReceipt.key)
          self.detailsNote = "Couldn’t open player. Try another source."
        }
        self.render()
      }
    }
    guard playerID == 2, v.autoplay != false, v.infuseQueue != false, let next = following(episode) else {
      launch()
      return
    }
    // Don't hold up playback if the next episode has slow or unavailable providers.
    Task {
      try? await Task.sleep(nanoseconds: 3_000_000_000)
      launch()
    }
    Task {
      var matches = [Object]()
      for addon in addons where addon.supports("stream", "series") {
        let reply = await addon.request("stream", "series", next.string("id"))
        guard preparing == token else { return }
        matches += reply.rows("streams").filter {
          guard let url = URL(string: $0.string("url")), url.scheme == "https", url.host != nil,
            url.user == nil, url.password == nil, url.absoluteString != media else { return false }
          return (($0["behaviorHints"] as? Object)?["proxyHeaders"] as? Object)?["request"] == nil
        }
        if let source = v.options.ranked(matches).first {
          pending.next = next
          pending.second = source.string("url")
          pending.nextSource = source
          if v.options.addonOrder { break }
        }
      }
      launch()
    }
  }

  func receive(_ url: URL) {
    if handoff == nil {
      restoreReturn(url)
      return
    }
    guard let h = handoff, h.player == 2, url.scheme == h.scheme, url.path == "/" + h.token.uuidString,
      h.profile == library.profile, h.video == videoID, ["success","error"].contains(url.host) else { return }
    handoff = nil
    library.defaults.removeObject(forKey: ReturnReceipt.key)
    guard url.host == "success" else {
      detailsNote = "Infuse reported a playback error. Try another source."
      render()
      return
    }
    let query = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? []
    func field(_ name: String) -> String? { query.first { $0.name == name }?.value }
    let last = field("lastPlayedUrl")
    var previous: Object?
    if let next = h.next, let second = h.second, last == second, let source = h.nextSource {
      // A playlist can also be skipped manually. Do not infer the first episode was watched.
      previous = episode
      episode = next
      locateEpisode()
      sources = [source]
      detailFocus = 0
    } else if h.second != nil && last != h.first {
      detailsNote = "Infuse returned without an episode match. Select the episode to mark it watched."
      render()
      return
    }
    if let seconds = field("position").flatMap(Double.init), seconds > 0, seconds < 1_000_000 {
      saveActivity("\(Int(seconds) / 60)m \(Int(seconds) % 60)s", position: seconds)
      detailsNote = "Saved position from Infuse"
    } else {
      saveActivity("Infuse", position: resume)
      detailsNote = "Infuse returned without a position."
    }
    confirmExternal(previous: previous)
  }

  func returned() {
    guard let h = handoff else { return }
    Task {
      try? await Task.sleep(nanoseconds: 750_000_000)
      guard handoff?.token == h.token, UIApplication.shared.applicationState == .active else { return }
      handoff = nil
      library.defaults.removeObject(forKey: ReturnReceipt.key)
      guard h.video == videoID, h.profile == library.profile else { return }
      detailsNote = "External player didn’t report progress."
      confirmExternal()
    }
  }

  func confirmExternal(previous: Object? = nil) {
    guard let item = detail else { return }
    let next = following(episode)
    let action = previous == nil ? "Mark watched" : "Mark both watched"
    var choices = ["Keep current progress"]
    if let next { choices.append(action + " · Play " + episodeLabel(next)) }
    choices.append(action)
    if let previous { choices.append("Only mark S\(previous.seasonNumber)E\(previous.episodeNumber) watched") }
    menu(episode.map { episodeLabel($0) } ?? item.name, choices, nil) { [weak self] index in
      guard let self, index > 0 else { return }
      if let previous, let first = self.entry(previous, "Watched") {
        let continued = self.library.viewer.lists[0]
        self.library.viewer.record(first)
        if index == choices.count - 1 {
          self.library.viewer.lists[0] = continued
          self.library.save()
          self.detailsNote = "Previous episode marked watched"
          return
        }
      }
      self.saveActivity("Watched")
      self.detailsNote = "Marked watched"
      if index == 1, let next { self.playNext(next) }
    }
    render()
  }
}

// tvOS may reclaim Lantern during long playback. Keep a one-use receipt without stream URLs.
private struct ReturnReceipt: Codable {
  static let key = "infuse.return.v1"
  let token: UUID
  let profile: Int
  let title: Title
  let first: Data
  let next: Title?
  let second: Data?
  static func digest(_ link: String) -> Data { Data(SHA256.hash(data: Data(link.utf8))) }
}

extension Browser {
  func restoreReturn(_ url: URL) {
    guard url.scheme == Bundle.main.bundleIdentifier, url.host == "success",
      let data = library.defaults.data(forKey: ReturnReceipt.key),
      let receipt = try? JSONDecoder().decode(ReturnReceipt.self, from: data),
      receipt.profile == library.profile, url.path == "/" + receipt.token.uuidString,
      let date = receipt.title.viewedAt, Date().timeIntervalSince(date) < 86400,
      let params = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems,
      let last = params.first(where: { $0.name == "lastPlayedUrl" })?.value else { return }
    library.defaults.removeObject(forKey: ReturnReceipt.key)
    let hash = ReturnReceipt.digest(last)
    guard var title = hash == receipt.first ? receipt.title : (hash == receipt.second ? receipt.next : nil) else { return }
    if let value = params.first(where: { $0.name == "position" })?.value,
      let seconds = Int(value), (1..<1_000_000).contains(seconds) {
      title.position = Double(seconds)
      title.activity = "\(seconds / 60)m \(seconds % 60)s"
    }
    title.viewedAt = Date()
    library.viewer.record(title)
    library.save()
    open(title)
    render()
  }
}
