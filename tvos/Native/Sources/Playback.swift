import UIKit

enum Languages {
  static let all = [
    ["en", "English", "eng"], ["es", "Spanish", "spa"], ["fr", "French", "fra", "fre"],
    ["de", "German", "deu", "ger"], ["it", "Italian", "ita"], ["pt", "Portuguese", "por"],
    ["ru", "Russian", "rus"], ["ja", "Japanese", "jpn"], ["ko", "Korean", "kor"],
    ["zh", "Chinese", "zho", "chi"], ["hi", "Hindi", "hin"], ["ar", "Arabic", "ara"],
    ["nl", "Dutch", "nld", "dut"], ["da", "Danish", "dan"], ["fi", "Finnish", "fin"],
    ["no", "Norwegian", "nor", "nb", "nob", "nn", "nno"], ["sv", "Swedish", "swe"],
    ["hu", "Hungarian", "hun"], ["pl", "Polish", "pol"], ["cs", "Czech", "ces", "cze"],
    ["el", "Greek", "ell", "gre"], ["he", "Hebrew", "heb", "iw"], ["id", "Indonesian", "ind", "in"],
    ["ro", "Romanian", "ron", "rum"], ["th", "Thai", "tha"], ["tr", "Turkish", "tur"],
    ["uk", "Ukrainian", "ukr"], ["vi", "Vietnamese", "vie"],
  ]
  static func index(_ text: String) -> Int? {
    guard
      let code = text.lowercased().trimmingCharacters(in: .whitespacesAndNewlines)
        .split(whereSeparator: { $0 == "-" || $0 == "_" }).first
    else { return nil }
    return all.firstIndex { $0.contains { $0.lowercased() == code } }
  }
}

final class Playback {
  var active = false, controls = false, manual = false, starting = false
  var position: Double = 0, duration: Double = 0, preview: Double?
  var status = Object()
  var control = 0, size = 1, aspect = 0, sleep = 0
  var timer: Timer?
  var lastTrack = ""
  var lastSaved = 0.0
  var session = UUID()
  var buttons: [String] { ["Timeline", "Audio", "Subtitles", "Size", "Aspect ratio", "Sleep"] }
  var tracks: [Object] { status.rows("tracks") }

  static func best(_ tracks: [Object], viewer: Viewer) -> String {
    guard viewer.mode != 0 else { return "no" }
    var choice = "no"
    var best = Int.max
    for track in tracks where track.string("type") == "sub" {
      let label = track.string("title").lowercased()
      let forced =
        track["forced"] as? Bool == true
        || label.range(of: #"\bforced\b"#, options: .regularExpression) != nil
      let sdh = track["sdh"] as? Bool == true || label.contains("sdh") || label.contains("hearing impaired")
      let code = track.string("lang")
      let language =
        Languages.index(code) ?? label.split(separator: " ").first.flatMap { Languages.index(String($0)) }
      guard language == viewer.language || (language == nil && ["", "und"].contains(code) && forced) else {
        continue
      }
      if viewer.mode == 1 && !forced { continue }
      let score = (language == nil ? 10 : 0) + (forced ? 2 : sdh ? 1 : 0)
      if score < best {
        best = score
        choice = String(Int(track.number("id")))
      }
    }
    return choice
  }
}

extension Browser {
  var videoID: String { episode?.string("id") ?? detail?.id ?? "" }
  var resume: Double {
    let v = library.viewer
    guard let value = v.lists[0].first(where: { $0.videoKey == videoID }) ?? v.lists[2].first(where: { $0.videoKey == videoID }),
      value.activity != "Watched", value.activity != nil || !v.finished(videoID) else { return 0 }
    return value.position
  }
  var seasons: [Int] {
    Set(episodes.map(\.seasonNumber)).sorted { ($0 == 0 ? Int.max : $0) < ($1 == 0 ? Int.max : $1) }
  }
  var seasonEpisodes: [Object] {
    let numbers = seasons
    guard numbers.indices.contains(seasonIndex) else { return [] }
    return episodes.filter { $0.seasonNumber == numbers[seasonIndex] }
  }
  func open(_ item: Title) {
    sourceID += 1
    detailID += 1
    let token = detailID
    detail = item
    metadata = catalog.first { $0.id == item.id && $0.type == item.type }?.preview ?? [:]
    metadata.merge(item.preview) { _, new in new }
    episode = nil
    episodes = []
    sources = []
    seasonIndex = 0
    episodeIndex = 0
    detailFocus = 0
    detailsNote = ""
    queued = false
    loading = true
    if !item.series { findSources() }
    Task {
      let providers = await manifests?.value ?? addons
      guard token == detailID else { return }
      var videos = [Object]()
      #if DEBUG && targetEnvironment(simulator)
        if library.demo && item.id.hasPrefix("demo") {
          metadata = Sample.details(item)
          videos = metadata.rows("videos")
        }
      #endif
      for addon in providers where videos.isEmpty && addon.supports("meta", item.type) {
        let data = await addon.request("meta", item.type, item.id)
        guard token == detailID else { return }
        guard let info = data["meta"] as? Object else { continue }
        for (key, value) in info where !(value is NSNull) && (value as? String) != "" {
          metadata[key] = value
        }
        if !item.series && !metadata.field("description", "overview").isEmpty { break }
        videos = info.rows("videos").filter { !$0.string("id").isEmpty }
        if videos.isEmpty { render() }
      }
      guard item.series else {
        render()
        return
      }
      episodes = videos.sorted {
        ($0.seasonNumber, $0.episodeNumber) < ($1.seasonNumber, $1.episodeNumber)
      }
      loading = false
      let target = item.resumeId ?? library.viewer.lists[0].first(where: { $0.id == item.id })?.resumeId
      if let picked = episodes.first(where: { $0.string("id") == target }) {
        episode = picked
        locateEpisode()
        findSources()
      } else if !episodes.isEmpty {
        detailFocus = -1
      } else {
        detailsNote = "No episodes returned. Select Retry or check your metadata add-ons."
      }
      render()
    }
  }
  func locateEpisode() {
    guard let episode else { return }
    seasonIndex = seasons.firstIndex(of: episode.seasonNumber) ?? 0
    episodeIndex = seasonEpisodes.firstIndex { $0.string("id") == videoID } ?? 0
  }
  func episodeLabel(_ e: Object) -> String {
    "S\(e.seasonNumber)E\(e.episodeNumber)   " + e.episodeName
  }
  func findSources() {
    guard let item = detail else { return }
    sourceID += 1
    let token = sourceID
    let video = videoID
    loading = true
    queued = false
    sources = []
    detailsNote = ""
    Task {
      var found = [Object]()
      #if DEBUG && targetEnvironment(simulator)
        if library.demo && (item.id.hasPrefix("demo") || item.id == "feature") {
          try? await Task.sleep(nanoseconds: 2_500_000_000)
          let file =
            ["forced-flags-only", "forced-labels-only", "no-english-forced"].first {
              CommandLine.arguments.contains("-" + $0)
            } ?? "subtitle-test"
          found = [
            ["url": Sample.base + "tvOS-Subtitle-Tests/" + file + ".mkv", "name": "Subtitle test 4K HDR 20 GB"],
            ["url": Sample.base + "tvOS-Subtitle-Tests/" + file + ".mkv", "name": "Subtitle test 1080p 8 GB"],
            ["url": Sample.base + "tvOS-Subtitle-Tests/" + file + ".mkv", "name": "Subtitle test 720p 3 GB"],
          ]
        }
      #endif
      let providers = await manifests?.value ?? addons
      guard sourceID == token else { return }
      for addon in providers where addon.supports("stream", item.type) {
        let response = await addon.request("stream", item.type, video)
        guard sourceID == token else { return }
        found += response.rows("streams").filter {
          guard let url = URL(string: $0.string("url")) else { return false }
          return url.scheme == "https" && url.host != nil && url.user == nil && url.password == nil
        }
        if queued && library.viewer.options.addonOrder && library.viewer.options.preferred == 0
          && !library.viewer.options.ranked(found).isEmpty
        {
          break
        }
      }
      guard sourceID == token else { return }
      sources = library.viewer.options.ranked(found)
      loading = false
      let shouldPlay = queued
      queued = false
      if sources.isEmpty {
        detailsNote =
          found.isEmpty
          ? "No playable sources found" : "No matches. Check your quality and source filters in Settings."
      } else if shouldPlay {
        startPlayer(0, fallback: true)
      }
      render()
    }
  }
  func detailInput(_ key: UIPress.PressType, _ dx: Int, _ dy: Int) {
    guard let item = detail else { return }
    if key == .menu {
      if detailFocus < 0 && episode != nil {
        locateEpisode()
        detailFocus = 0
        return
      }
      sourceID += 1
      detailID += 1
      queued = false
      detail = nil
      episodes = []
      metadata = [:]
      return
    }
    if detailFocus < 0 {
      if dx != 0 {
        let next = seasonIndex + dx
        if seasons.indices.contains(next) {
          seasonIndex = next
          episodeIndex = 0
        } else if dx < 0 {
          locateEpisode()
          detailFocus = 0
        }
      } else if dy != 0 {
        let next = episodeIndex + dy
        if seasonEpisodes.indices.contains(next) {
          episodeIndex = next
        } else {
          locateEpisode()
          detailFocus = 0
        }
      } else if key == .select {
        episode = seasonEpisodes[episodeIndex]
        detailFocus = 0
        findSources()
      }
      return
    }
    if dx != 0 || dy != 0 { queued = false }
    let last = actions.count - 1
    if dy > 0 && detailFocus < 3 && last >= 3 {
      detailFocus = min(last, detailFocus + 3)
      return
    }
    if dy < 0 && detailFocus >= 3 { detailFocus -= 3; return }
    if !episodes.isEmpty && (dy != 0 || (dx > 0 && detailFocus == last)) {
      queued = false
      locateEpisode()
      detailFocus = -1
      return
    }
    if dx != 0 {
      detailFocus = max(0, min(last, detailFocus + dx))
      return
    }
    guard key == .select else { return }
    guard actions.indices.contains(detailFocus) else { detailFocus = 0; return }
    let choice = actions[detailFocus]
    if choice.contains("Watchlist") {
      toggle(item)
      detailsNote = choice.hasPrefix("Add") ? "Added to Watchlist" : "Removed from Watchlist"
    } else if choice == "Trailer" {
      trailer()
    } else if choice == "Next Episode", let next = following(episode) {
      playNext(next)
    } else if choice.hasPrefix("Mark") {
      if let e = episode, e.episodeNumber > 1 {
        menu(episodeLabel(e), [choice, "Mark watched through this episode", "Cancel"], nil) { i in
          if i < 2 { self.changeWatched(through: i == 1) }
        }
      } else { changeWatched() }
    } else if detailFocus == 2 {
      if sources.isEmpty {
        if !loading && (!item.series || episode != nil) { findSources() }
        return
      }
      menu("Sources", sources.enumerated().map { sourceLabel($0.element, $0.offset) }, nil) {
        self.startPlayer($0)
      }
    } else if item.series && episode == nil {
      if !episodes.isEmpty { detailFocus = -1 } else if !loading { open(item) }
    } else if loading {
      queued = true
    } else if sources.isEmpty {
      findSources()
    } else {
      startPlayer(0, fallback: true)
    }
  }

  var actions: [String] {
    let saved = library.viewer.lists[1].contains { $0.id == detail?.id }
    var labels = ["Watch", saved ? "Remove from Watchlist" : "Add to Watchlist"]
    labels.append(loading ? "Loading sources…" : "Sources (\(sources.count))")
    labels.append("Trailer")
    if detail?.series == false || episode != nil {
      labels.append(library.viewer.finished(videoID) ? "Mark unwatched" : "Mark watched")
    }
    if following(episode) != nil { labels.append("Next Episode") }
    return labels
  }

  func sourceLabel(_ source: Object, _ index: Int) -> String {
    let name = source.field("name").replacingOccurrences(of: "\n", with: "  ")
    let quality = StreamOptions.resolution(source)
    let suffix = quality > 0 && !name.contains(String(quality)) ? "  ·  \(quality)p" : ""
    return (name.isEmpty ? "Source \(index + 1)" : name) + suffix
  }

  func drawDetail(_ item: Title) {
    remote.accessibilityValue = "Details"
    let m = metadata
    var art = item
    let backdrop = m.field("background", "poster")
    if !backdrop.isEmpty { art.poster = backdrop }
    let cover = canvas.art(images[item.id], CGRect(x: 580, y: 0, width: 1340, height: 1080))
    artwork(art, in: cover)
    let wash = canvas.box(cover.frame, .clear)
    wash.fade([
      background, background.withAlphaComponent(0.88), background.withAlphaComponent(item.series ? 0.48 : 0.08),
    ])
    wash.fade([.clear, .clear, background], vertical: true)

    let numbers = seasons
    let count = numbers.filter { $0 > 0 }.count
    var kind = item.series ? "SERIES" : "MOVIE"
    if count > 0 { kind += "    /    \(count) SEASON" + (count == 1 ? "" : "S") }
    canvas.text(kind, CGRect(x: 92, y: 72, width: 910, height: 35), 22, .bold, orange)
    let title = canvas.text(
      item.name, CGRect(x: 88, y: 121, width: 912, height: 150), 64, .bold, light, .left, serif: true, lines: 2)
    title.sizeToFit()
    let y = title.frame.maxY + 14
    let rating = m.field("imdbRating", "rating")
    let year = m.field("releaseInfo", "year")
    let genres = m["genres"] as? [String] ?? m["genre"] as? [String] ?? item.genres
    let facts = [
      rating.isEmpty ? "" : "★ " + rating, year.isEmpty ? item.year : year,
      m.field("runtime"), genres.prefix(3).joined(separator: "  ·  "),
    ]
    canvas.text(
      facts.filter { !$0.isEmpty }.joined(separator: "   ·   "),
      CGRect(x: 92, y: y, width: 906, height: 40), font + 4, .semibold, light)
    let overview = m.field("description", "overview")
    let summary = canvas.text(
      overview, CGRect(x: 92, y: y + 60, width: 893, height: 220),
      font + 4, .regular, light, .left, lines: item.series ? 4 : 6)
    summary.sizeToFit()
    var creditY = summary.frame.maxY + 20
    let credits = [
      ("Cast", m.credit("cast", ["cast", "actor", "actors"], limit: 5)),
      ("Director", m.credit("director", ["director", "directors"], limit: 3)),
      ("Writer", m.credit("writer", ["writer", "writers"], limit: 3)),
    ]
    for (role, names) in credits where !names.isEmpty {
      canvas.text(role, CGRect(x: 92, y: creditY, width: 112, height: 36), font, .semibold, muted)
      canvas.text(names, CGRect(x: 210, y: creditY, width: 770, height: 36), font, .medium)
      creditY += 37
    }

    remote.accessibilityHint = ([item.name, overview] + credits.map { $0.1 }).joined(separator: " ")
    let rows = seasonEpisodes
    if rows.indices.contains(episodeIndex) {
      let e = rows[episodeIndex]
      canvas.box(CGRect(x: 92, y: 649, width: 880, height: 1), UIColor(white: 1, alpha: 0.2))
      canvas.text(episodeLabel(e), CGRect(x: 92, y: 668, width: 894, height: 49), 34, .bold, orange)
      canvas.text(
        e.field("overview", "description"), CGRect(x: 92, y: 724, width: 890, height: 108),
        font + 1, .regular, light, .left, lines: 3
      ).sizeToFit()
      drawEpisodes(numbers, rows)
      if detailFocus < 0 && e.string("id") != videoID {
        canvas.text(
          "Select this episode to see playback options", CGRect(x: 92, y: 872, width: 900, height: 70), font + 4,
          .medium, muted)
        return
      }
    }
    let watch: String
    if item.series && episode == nil {
      watch = loading ? "Loading episodes…" : episodes.isEmpty ? "Retry" : "Choose episode"
    } else if loading {
      watch = queued ? "Starting when ready…" : "Finding sources…"
    } else if sources.isEmpty {
      watch = "Refresh sources"
    } else {
      watch = resume > 0 ? "Resume" : "Watch"
    }
    var labels = actions
    labels[0] = watch
    for (i, label) in labels.enumerated() {
      let x: CGFloat = [92, 358, 718][i % 3]
      let width: CGFloat = [250, 344, 250][i % 3]
      button(label, CGRect(x: x, y: i < 3 ? 845 : 919, width: width, height: 62), i == 0, detailFocus == i)
    }
    let note = detailsNote.isEmpty ? sources.first.map { sourceLabel($0, 0) } ?? "" : detailsNote
    canvas.text(note, CGRect(x: 92, y: 988, width: 910, height: 52), font, .medium, muted)
  }

  func drawEpisodes(_ numbers: [Int], _ rows: [Object]) {
    let x: CGFloat = 1050
    let w: CGFloat = 778
    let season = numbers[seasonIndex]
    let name = season == 0 ? "Specials" : "Season \(season)"
    canvas.text(name, CGRect(x: x, y: 66, width: 400, height: 70), 46, .bold, light, .left, serif: true)
    canvas.text(
      "\(episodeIndex+1)  /  \(rows.count) episodes", CGRect(x: x + 400, y: 78, width: w - 400, height: 50),
      font, .medium, light, .right)
    let firstSeason = max(0, min(seasonIndex - 3, numbers.count - 8))
    for i in firstSeason..<min(firstSeason + 8, numbers.count) {
      button(
        numbers[i] == 0 ? "SP" : "S\(numbers[i])",
        CGRect(x: x + CGFloat(i - firstSeason) * 99, y: 159, width: 84, height: 56), i == seasonIndex, false)
    }
    let start = max(0, min(episodeIndex - 2, rows.count - 6))
    for i in start..<min(rows.count, start + 6) {
      let e = rows[i]
      let active = i == episodeIndex
      let cell = canvas.box(
        CGRect(x: x, y: 245 + CGFloat(i - start) * 120, width: w, height: 104),
        UIColor(white: active ? 0.2 : 0.07, alpha: 0.92), 18)
      cell.text(
        "E\(e.episodeNumber)", CGRect(x: 12, y: 0, width: 92, height: 104), font + 4, .bold,
        active ? orange : muted, .center)
      let date = String(e.field("released", "firstAired").prefix(10))
      let rating = e.field("rating", "imdbRating")
      let facts = [
        date, rating == "0" || rating.isEmpty ? "" : "★ " + rating,
        library.viewer.finished(e.string("id")) ? "✓ Watched" :
          (library.viewer.lists[2].first { $0.videoKey == e.string("id") }?.activity ?? ""),
      ]
      .filter { !$0.isEmpty }.joined(separator: "   ·   ")
      cell.text(
        e.episodeName, CGRect(x: 115, y: facts.isEmpty ? 27 : 11, width: w - 145, height: 49), font + 5, .semibold)
      cell.text(facts, CGRect(x: 115, y: 56, width: w - 145, height: 35), font - 2, .medium, muted)
      cell.ring(active && detailFocus < 0)
      if active && detailFocus < 0 {
        remote.accessibilityValue = "Episodes"
        remote.accessibilityLabel = episodeLabel(e)
      }
    }
    canvas.text(
      detailFocus < 0 ? "←  →   Season          ↑  ↓   Episode          Select for playback options"
                      : "↑   Browse seasons and episodes",
      CGRect(x: x, y: 967, width: w, height: 40), font, .medium, muted)
  }

  func command(_ name: String, _ args: [Any] = []) {
    player.handle(name, args: args) { _ in }
  }
  func startPlayer(_ n: Int, fallback: Bool = false) {
    guard sources.indices.contains(n), !playback.active else { return }
    let stream = sources[n]
    let v = library.viewer
    let headers =
      ((stream["behaviorHints"] as? Object)?["proxyHeaders"] as? Object)?["request"] as? [String: String]
      ?? [:]
    if v.external != 0 {
      if stream["localPlayerOnly"] as? Bool == true && v.external != 2 {
        detailsNote = "Choose Infuse or Built-in for this source."
        return
      }
      guard headers.isEmpty else {
        detailsNote = "This source requires request headers. Choose Built-in in Settings."
        return
      }
      prepareExternal(stream.string("url"), playerID: v.external)
      return
    }
    let p = playback
    p.size = v.options.subtitleSize
    p.active = true
    p.starting = true
    p.controls = false
    p.preview = nil
    p.manual = false
    p.control = 0
    p.status = [:]
    p.lastSaved = 0
    p.position = 0
    p.duration = 0
    p.lastTrack = ""
    p.session = UUID()
    let token = p.session
    player.handle(
      "play",
      args: [
        [
          "url": stream.string("url"), "headers": headers, "start": resume,
          "audioLanguage": Languages.all[v.options.audio].enumerated().filter { $0.offset != 1 }.map { $0.element }
            .joined(separator: ","),
          "subtitleScale": [0.8, 1.0, 1.3][p.size],
        ]
      ]
    ) { [weak self] ok in
      guard let self, self.playback.session == token else { return }
      if (ok as? Bool) != true {
        self.closePlayer()
        if fallback && self.sources.indices.contains(n + 1) {
          self.startPlayer(n + 1, fallback: true)
        } else {
          self.detailsNote = "Playback failed. Try a different source."
        }
        self.render()
        return
      }
      p.starting = false
      self.saveActivity("Started", position: self.resume)
      self.loadSubtitles(token)
      #if DEBUG && targetEnvironment(simulator)
        if self.library.demo && CommandLine.arguments.contains("-no-english-forced") {
          Task {
            try? await Task.sleep(nanoseconds: 4_000_000_000)
            guard self.playback.session == token else { return }
            self.command(
              "subtitles",
              [
                [
                  [
                    "url": Sample.base + "tvOS-Subtitle-Tests/en-forced.srt",
                    "lang": "eng", "title": "English Forced",
                  ]
                ]
              ])
          }
        }
      #endif
      p.timer = Timer.scheduledTimer(withTimeInterval: 0.32, repeats: true) { [weak self] _ in self?.poll() }
      self.poll()
      self.render()
    }
  }
  func loadSubtitles(_ token: UUID) {
    let id = videoID
    let profile = library.viewer
    guard profile.subtitles, let item = detail,
      id.range(of: item.series ? #"^tt[0-9]+:[0-9]+:[0-9]+$"# : #"^tt[0-9]+$"#, options: .regularExpression)
        != nil
    else { return }
    Task {
      let provider = Addon(url: Addon.subtitleURL, manifest: [:])
      let response = await provider.request("subtitles", item.type, id)
      guard playback.session == token else { return }
      let matches = response.rows("subtitles").filter {
        Languages.index($0.string("lang")) == profile.language && $0.string("url").hasPrefix("https://")
      }.prefix(8).map { ["url": $0.string("url"), "title": $0.string("title"), "lang": $0.string("lang")] }
      if !matches.isEmpty { command("subtitles", [matches]) }
    }
  }
  func poll() {
    let p = playback
    guard p.active else { return }
    player.handle("status", args: []) { value in p.status = value as? Object ?? [:] }
    p.position = p.status.number("positionMs") / 1000
    p.duration = p.status.number("durationMs") / 1000
    if p.status.string("state") != "playing" {
      closePlayer(completed: p.status.string("reason") == "eof" && p.status.string("state") != "failed")
      return
    }
    if abs(p.position - p.lastSaved) >= 10 || (p.status["paused"] as? Bool == true && p.lastSaved != p.position) {
      checkpoint()
    }
    if !p.manual {
      let track = Playback.best(p.tracks, viewer: library.viewer)
      if p.lastTrack != track {
        command("track", ["sub", track])
        p.lastTrack = track
      }
    }
    if p.controls { render() }
  }
  func closePlayer(completed: Bool = false) {
    let p = playback
    guard p.active else { return }
    let finished = completed || p.status.string("reason") == "eof"
    let canAdvance = completed && p.sleep == 0
    if finished { saveActivity("Watched", position: 0, duration: p.duration) }
    else { checkpoint() }
    p.session = UUID()
    p.timer?.invalidate()
    p.timer = nil
    p.active = false
    p.sleep = 0
    p.aspect = 0
    sheet = nil
    command("stop")
    if canAdvance { offerNext(completed: true) }
    render()
  }
  func playerInput(_ key: UIPress.PressType, _ dx: Int, _ dy: Int) {
    let p = playback
    if key == .menu {
      if p.preview != nil { p.preview = nil } else if p.controls { p.controls = false } else { closePlayer() }
    } else if key == .playPause || (key == .select && !p.controls) {
      command("pause", [p.status["paused"] as? Bool != true])
      poll()
    } else if dy != 0 {
      p.control = dy < 0 ? 0 : 1
      p.controls = true
      p.preview = nil
    } else if dx != 0 {
      if !p.controls { p.control = 0 }
      p.controls = true
      if p.control == 0 {
        p.preview = min(p.duration, max(0, (p.preview ?? p.position) + Double(dx * library.viewer.options.skip)))
      } else {
        p.control = max(1, min(p.buttons.count - 1, p.control + dx))
      }
    } else if key == .select {
      switch p.control {
      case 0:
        if let preview = p.preview {
          command("seekTo", [preview])
          p.preview = nil
        } else {
          command("pause", [p.status["paused"] as? Bool != true])
        }
      case 1, 2:
        let sub = p.control == 2
        let type = sub ? "sub" : "audio"
        let tracks = p.tracks.filter { $0.string("type") == type }
        let labels = tracks.map { t -> String in
          let name = t.string("title").isEmpty ? t.string("lang") : t.string("title")
          return name.isEmpty ? "Track \(Int(t.number("id")))" : name
        }
        let selected = tracks.firstIndex { $0["selected"] as? Bool == true }
        menu(p.buttons[p.control], (sub ? ["Off"] : []) + labels, sub ? (selected ?? -1) + 1 : selected) {
          i in
          if sub { p.manual = true }
          let id = sub && i == 0 ? "no" : String(Int(tracks[i - (sub ? 1 : 0)].number("id")))
          self.command("track", [type, id])
        }
      case 3:
        menu("Subtitle size", ["Small", "Medium", "Large"], p.size) { i in
          p.size = i
          self.command("subtitleScale", [[0.8, 1.0, 1.3][i]])
        }
      case 4:
        menu("Aspect ratio", ["Fit", "Zoom", "Stretch", "16:9", "4:3"], p.aspect) { i in
          p.aspect = i
          self.command("aspectRatio", [["fit", "zoom", "stretch", "16:9", "4:3"][i]])
        }
      default:
        menu("Sleep", ["Off", "End of video", "15 minutes", "30 minutes", "60 minutes"], p.sleep) { i in
          p.sleep = i
          let options: [Any] = ["off", "end", 15, 30, 60]
          self.command("sleep", [["option": options[i]]])
        }
      }
    }
  }
  func drawPlayer() {
    let p = playback
    remote.accessibilityValue = "Playback"
    remote.accessibilityLabel = p.starting ? "Starting" : "Video"
    if p.starting {
      canvas.text("Starting…", CGRect(x: 100, y: 460, width: 1720, height: 100), 40, .bold, light, .center)
    }
    guard p.controls else { return }
    let bottom = canvas.box(CGRect(x: 0, y: 580, width: 1920, height: 500), .clear)
    bottom.fade([.clear, .black, .black], vertical: true)
    canvas.text(detail?.name ?? "", CGRect(x: 95, y: 718, width: 1400, height: 76), 42, .bold)
    let t = p.preview ?? p.position
    canvas.text(
      String(
        format: "%d:%02d / %d:%02d", Int(t) / 60, Int(t) % 60, Int(p.duration) / 60, Int(p.duration) % 60),
      CGRect(x: 1390, y: 734, width: 435, height: 50), 25, .bold, light, .right)
    let bar = canvas.box(CGRect(x: 96, y: 821, width: 1728, height: 14), .darkGray, 7)
    bar.box(CGRect(x: 0, y: 0, width: 1728 * min(1, t / max(p.duration, 1)), height: 14), orange, 7)
    bar.ring(p.control == 0)
    remote.accessibilityLabel = p.buttons[p.control]
    for i in 1..<p.buttons.count {
      button(
        p.buttons[i], CGRect(x: 96 + (i - 1) * 280, y: 888, width: 255, height: 68), false, p.control == i)
    }
  }
}
