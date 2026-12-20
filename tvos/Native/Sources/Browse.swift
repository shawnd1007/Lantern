import UIKit

struct Sheet {
  let title: String
  let options: [String]
  let selected: Int?
  var index: Int
  var columns = 1
  var preferredColumn: Int?
  let choose: (Int) -> Void
}

final class Browser: UIViewController {
  let tabs = [
    "Home", "Discover", "Genres", "Streaming Services", "Library", "Search", "Add-ons", "Settings",
  ]
  let collections = ["Continue Watching", "Watchlist", "Playback History"]
  let filters = ["All", "Movies", "Series"]
  let remote = RemoteSurface(frame: .zero)
  let canvas = UIView(frame: CGRect(x: 0, y: 0, width: 1920, height: 1080))
  let movie = UIView()
  let library = Library()
  let cache = NSCache<NSString, UIImage>()
  var images = [String: UIImage]()
  var page = 0, cursor = Cursor(), offset = 0
  var managing = false
  var sheet: Sheet?
  var catalog = [Title](), results = [Title]()
  var addons = [Addon]()
  var browse = Browsing()
  var featuredService: Service?
  var homeServices = [(String, [Title])]()
  var homeServiceTask: Task<Void, Never>?
  var catalogRails = [(String, [Title])]()
  weak var liveResults: LiveResults?
  var query = "", media = 0
  var recentQueries: [String] { Array((library.viewer.recentSearches ?? []).prefix(10)) }
  var showingRecents: Bool { page == 5 && query.isEmpty }
  var message = "", installing = false
  var posterLoads = [String: Task<UIImage?, Never>]()
  var generation = 0, searchID = 0
  var setupTask: Task<Void, Never>?
  var manifests: Task<[Addon], Never>?
  var metadata = Object()
  var detailID = 0, seasonIndex = 0, episodeIndex = 0
  var detail: Title?
  var detailFocus = 0, episode: Object?, episodes = [Object]()
  var sources = [Object](), sourceID = 0, loading = false, queued = false
  var detailsNote = ""
  var advance: Task<Void, Never>?
  var handoff: Handoff?
  var preparing: UUID?
  let playback = Playback()
  lazy var player = Player(parent: movie) { [weak self] in self?.closePlayer() }
  override func viewDidLoad() {
    super.viewDidLoad()
    view.backgroundColor = .black
    view.addSubview(movie)
    view.addSubview(remote)
    remote.addSubview(canvas)
    remote.onKey = { [weak self] key, held in self?.input(key, held) }
    cache.countLimit = 100
    reload()
    offerSetup()
  }
  override func viewDidLayoutSubviews() {
    super.viewDidLayoutSubviews()
    movie.frame = view.bounds
    remote.frame = view.bounds
    canvas.transform = CGAffineTransform(
      scaleX: view.bounds.width / 1920, y: view.bounds.height / 1080)
    canvas.center = CGPoint(x: view.bounds.midX, y: view.bounds.midY)
  }
  override var preferredFocusEnvironments: [UIFocusEnvironment] { [remote] }
  var items: [Title] {
    let v = library.viewer
    switch page {
    case 0: return v.lists[0] + v.lists[1] + catalog
    case 1:
      if browse.selection.catalog != nil { return browse.titles }
      return catalog.filter { media == 0 || $0.series == (media == 2) }
    case 2, 3: return browse.titles
    case 4:
      let filter = v.filters[v.collection]
      let rows = v.lists[v.collection].filter { filter == 0 || $0.series == (filter == 2) }
      return v.alphabetical
        ? rows.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending } : rows
    case 5: return results.filter { media == 0 || $0.series == (media == 2) }
    default: return []
    }
  }
  var first: Int { page == 4 ? 3 : 2 }
  var index: Int { (cursor.row - first) * columns + cursor.col }
  var currentTitle: Title? {
    if page == 0 {
      guard cursor.row >= 1 else { return nil }
      if cursor.row == 1 { return feature }
      let rail = rails[cursor.row - 2].1
      return rail.indices.contains(cursor.col) ? rail[cursor.col] : nil
    }
    if genreBoard {
      guard cursor.row >= 3 && cursor.row % 2 == 1 else { return nil }
      let titles = browse.genreRows[genreKey(categories[genreIndex])] ?? []
      return titles.indices.contains(cursor.col) ? titles[cursor.col] : nil
    }
    return items.indices.contains(index) ? items[index] : nil
  }
  var feature: Title? {
    #if DEBUG && targetEnvironment(simulator)
      if offlineSample && library.profile == 0 {
        return Title([
          "id": "feature", "name": "Proxies", "type": "movie", "releaseInfo": "2026",
          "genres": ["Thriller"],
        ])
      }
    #endif
    return catalog.first ?? library.viewer.lists[0].first ?? library.viewer.lists[1].first
  }
  var rails: [(String, [Title])] {
    let lists = library.viewer.lists
    var rows = [(collections[0], lists[0]), (collections[1], lists[1])]
    rows += homeServices
    if catalogRails.isEmpty {
      rows.append(("Discover", catalog))
    } else {
      let seeds = lists[0] + lists[1] + lists[2]
      let known = Set(seeds.map(\.id))
      let tags = Set(seeds.prefix(12).flatMap(\.genres))
      let picks = catalog.filter { !known.contains($0.id) && !tags.isDisjoint(with: $0.genres) }
      if !picks.isEmpty { rows.append(("Top Picks", Array(picks.prefix(24)))) }
      rows += catalogRails
    }
    rows.append((collections[2], lists[2]))
    return rows.filter { !$0.1.isEmpty }
  }
  struct Setting {
    let name: String, choices: [String], selected: Int
    let apply: (inout Viewer, Int) -> Void
    init(
      _ name: String, _ choices: [String], _ selected: Int,
      _ apply: @escaping (inout Viewer, Int) -> Void
    ) {
      self.name = name
      self.choices = choices
      self.selected = selected
      self.apply = apply
    }
  }
  var preferences: [Setting] {
    let v = library.viewer
    let o = v.options
    let languages = Languages.all.map { $0[1] }
    let levels = StreamOptions.heights
    let sizes = StreamOptions.sizes
    let steps = StreamOptions.skips
    let presets = [(0, 0, 0), (1080, 1080, 15), (720, 720, 5)]
    let preset = presets.firstIndex { $0 == (o.preferred, o.maximum, o.size) }
    return [
      Setting("Profile", ["Main", "Guest"], library.profile) { _, _ in },
      Setting("Background", ["OLED Black", "Warm"], v.warm ? 1 : 0) { $0.warm = $1 == 1 },
      Setting("App text size", ["Standard", "Larger"], v.large ? 1 : 0) { $0.large = $1 == 1 },
      Setting("Default player", ["Built-in", "VLC", "Infuse"], v.external) { $0.external = $1 },
      Setting("Subtitle language", languages, v.language) { $0.language = $1 },
      Setting("Subtitles", ["Off", "Forced only", "Always"], v.mode) { $0.mode = $1 },
      Setting("Preferred quality", StreamOptions.labels, levels.firstIndex(of: o.preferred) ?? 0) {
        $0.options.preferred = levels[$1]
      },
      Setting("Quality preset", ["Best", "Balanced", "Fast"], preset ?? -1) { viewer, i in
        let p = presets[i]
        viewer.options.preferred = p.0
        viewer.options.maximum = p.1
        viewer.options.size = p.2
        viewer.options.addonOrder = false
      },
      Setting(
        "Max quality", ["Unlimited", "4K", "1080p", "720p", "480p"],
        levels.firstIndex(of: o.maximum) ?? 0
      ) {
        $0.options.maximum = levels[$1]
      },
      Setting(
        "Max file size", ["Unlimited", "5 GB", "15 GB", "40 GB"], sizes.firstIndex(of: o.size) ?? 0
      ) {
        $0.options.size = sizes[$1]
      },
      Setting("Source order", ["Highest resolution", "Add-on order"], o.addonOrder ? 1 : 0) {
        $0.options.addonOrder = $1 == 1
      },
      Setting("HDR sources only", ["Off", "On"], o.hdr ? 1 : 0) { $0.options.hdr = $1 == 1 },
      Setting("Hide AV1 sources", ["Off", "On"], o.hideAV1 ? 1 : 0) {
        $0.options.hideAV1 = $1 == 1
      },
      Setting("Audio language", languages, o.audio) { $0.options.audio = $1 },
      Setting("Subtitle size", ["Small", "Medium", "Large"], o.subtitleSize) {
        $0.options.subtitleSize = $1
      },
      Setting("Auto-play next episode", ["Off", "On"], v.autoplay == false ? 0 : 1) { $0.autoplay = $1 == 1 },
      Setting("Infuse playlist", ["Off", "On · Infuse 8.4.7+"], v.infuseQueue == false ? 0 : 1) { $0.infuseQueue = $1 == 1 },
      Setting("Skip step", steps.map { "\($0) seconds" }, steps.firstIndex(of: o.skip) ?? 0) {
        $0.options.skip = steps[$1]
      },
    ]
  }
  var settings: [(String, String)] {
    let o = library.viewer.options
    return preferences.map { ($0.name, $0.selected < 0 ? "Custom" : $0.choices[$0.selected]) }
      + [
        ("Hide words", o.hidden.isEmpty ? "None" : o.hidden),
        ("Require words", o.required.isEmpty ? "None" : o.required),
      ]
  }
  var addonRows: [(String, String)] {
    [
      ("Quick Setup", "Real-Debrid"), ("Install from link", installing ? "Checking…" : "Enter URL"),
      ("Recheck add-ons", "Refresh"),
      ("OpenSubtitles v3", library.viewer.subtitles ? "Default  ·  On" : "Off"),
    ]
      + library.viewer.links.map { link in
        (
          addons.first { $0.url == link }?.name ?? URL(string: link)?.host ?? "Add-on",
          addons.contains { $0.url == link } ? "Connected" : "Unavailable"
        )
      }
  }
  var rows: [Int] {
    if page == 0 { return [8, feature == nil ? 1 : 6] + rails.map { $0.1.count } }
    if page == 6 || page == 7 {
      return [8] + Array(repeating: 1, count: page == 6 ? addonRows.count : settings.count)
    }
    if genreBoard {
      return [8, controls.count]
        + categories.flatMap { category -> [Int] in
          [8, max(1, browse.genreRows[genreKey(category)]?.count ?? 0)]
        }
    }
    if showingRecents {
      return [tabs.count, controls.count] + stride(from: 0, to: recentQueries.count, by: 2).map {
        min(2, recentQueries.count - $0)
      }
    }
    let count = directory ? services.count : items.count
    return (page == 4 ? [8, 3, 5] : [8, controls.count])
      + stride(from: 0, to: count, by: columns).map { min(columns, count - $0) }
  }
  func reload() {
    generation += 1
    searchID += 1
    let token = generation
    addons = []
    catalog = []
    results = []
    query = ""
    browse = Browsing()
    homeServiceTask?.cancel()
    homeServiceTask = nil
    homeServices = []
    featuredService = nil
    catalogRails = []
    media = 0
    message = library.viewer.links.isEmpty ? "Connect a catalog in Add-ons" : "Loading catalogs…"
    #if DEBUG && targetEnvironment(simulator)
      if offlineSample && library.profile == 0 {
        catalog = Sample.titles
        message = ""
        Task {
          images = await Sample.artwork()
          render()
        }
      }
    #endif
    render()
    let links = library.viewer.links
    let account =
      links.contains(where: QuickSetup.aliases.contains)
      ? try? QuickSetup.read(library.profile) : nil
    // A saved title can be opened before the first catalog finishes.
    let pending = Task {
      var found = [Addon]()
      for link in links {
        let managed = QuickSetup.aliases.contains(link)
        let manifest =
          managed
          ? await account?.fetch(link, path: "manifest.json") ?? [:] : await Addon.fetch(link)
        guard token == generation else { return [Addon]() }
        guard !manifest.string("id").isEmpty, manifest.string("id") != Addon.subtitleID else {
          continue
        }
        found.append(Addon(url: link, manifest: manifest, managed: managed ? account : nil))
      }
      return found
    }
    manifests = pending
    Task {
      let found = await pending.value
      guard token == generation else { return }
      addons = found
      render()
      var seen = Set(catalog.map(\.id))
      // Load independent rails progressively. Discover can select every eligible catalog.
      for ref in refs.filter({ $0.required.isEmpty }).prefix(12) {
        let response = await ref.fetch()
        guard token == generation else { return }
        guard let titles = response?.items, !titles.isEmpty else { continue }
        let row = Array(titles.prefix(100))
        catalogRails.append((ref.label, row))
        catalog += row.filter { seen.insert($0.id).inserted }
        render()
      }
      if !links.isEmpty { message = catalog.isEmpty ? "No catalog titles available" : "" }
      render()
    }
  }
  func openTab(_ i: Int) {
    let reopeningSearch = page == 5 && i == 5
    page = i
    cursor = Cursor(0, i)
    offset = 0
    managing = false
    if !reopeningSearch {
      media = 0
      searchID += 1
      browse = Browsing()
      if i == 5 && !query.isEmpty { search(query, live: true) }
    }
    if i == 5 { showSearch() }
    message =
      catalog.isEmpty
      ? (library.viewer.links.isEmpty ? "Connect a catalog in Add-ons" : "Loading catalogs…") : ""
  }
  func input(_ key: UIPress.PressType, _ hold: Bool) {
    guard presentedViewController == nil else { return }
    defer { render() }
    let dx = key == .leftArrow ? -1 : key == .rightArrow ? 1 : 0
    let dy = key == .upArrow ? -1 : key == .downArrow ? 1 : 0
    if preparing != nil {
      preparing = nil
      detailsNote = "Opening canceled"
      if key == .menu { return }
    }
    if advance != nil {
      advance?.cancel()
      advance = nil
    }
    if var menu = sheet {
      if key == .menu {
        if setupTask != nil { cancelSetup() }
        sheet = nil
        return
      }
      if key == .playPause && playback.active {
        command("pause", [playback.status["paused"] as? Bool != true])
        poll()
        return
      }
      if key == .select {
        sheet = nil
        menu.choose(menu.index)
        return
      }
      let row = menu.index / menu.columns
      if dx != 0 {
        let i = menu.index + dx
        if menu.options.indices.contains(i), i / menu.columns == row {
          menu.index = i
          menu.preferredColumn = nil
        }
      } else if dy != 0 {
        // Moving through a short final row should not lose the user's column.
        let start = (row + dy) * menu.columns
        if menu.options.indices.contains(start) {
          let column = menu.preferredColumn ?? menu.index % menu.columns
          menu.preferredColumn = column
          menu.index = min(start + column, menu.options.count - 1)
        }
      }
      sheet = menu
      return
    }
    if playback.active {
      playerInput(key, dx, dy)
      return
    }
    if let detail {
      if hold && key == .select && !queued {
        similarTitles(detail, genres: metadata["genres"] as? [String] ?? detail.genres)
        return
      }
      detailInput(key, dx, dy)
      return
    }
    if key == .menu {
      if managing {
        managing = false
      } else if browse.editing {
        finishServiceEdits()
      } else if browse.expanded {
        backToDirectory()
      } else if cursor.row != 0 {
        cursor = Cursor(0, page)
        offset = 0
      } else {
        openTab(0)
      }
      return
    }
    if key == .select {
      select(hold)
      return
    }
    let counts = rows
    if dx != 0 {
      let next = cursor.col + dx
      if next >= 0 && next < counts[cursor.row] { cursor.col = next }
      if layout == "Rows" && cursor.row >= 2 && dx > 0 && next >= counts[cursor.row] - 4
        && browse.next != nil
      {
        loadSelection(more: true)
      }
    } else if dy != 0 {
      let next = cursor.row + dy
      guard counts.indices.contains(next) else {
        if dy > 0 && browse.next != nil { loadSelection(more: true) }
        if dy > 0 && page == 5 && !browse.searchPages.isEmpty { searchMore() }
        if page == 4 && dy > 0 {
          cursor = Cursor(1, 0)
          offset = 0
        }
        return
      }
      let p = library.viewer
      var col = min(cursor.col, counts[next] - 1)
      if next == 0 {
        col = page
      } else if page == 4 && next == 1 {
        col = p.collection
      } else if page == 4 && next == 2 {
        col = p.filters[p.collection]
      } else if page == 5 && next == 1 && cursor.row > 1 && media != 0 {
        col = media + 2
      } else if next == 1 {
        col = [1, 3].contains(page) ? media : 0
      } else if cursor.row < first || page == 0 || genreBoard {
        col = 0
      }
      cursor = Cursor(next, col)
      offset = max(0, min(next - first, max(offset, next - first - visibleRows + 1)))
      if dy > 0 && next >= counts.count - 2 && layout != "Rows" {
        if browse.next != nil { loadSelection(more: true) }
        if page == 5 && !browse.searchPages.isEmpty { searchMore() }
      }
    }
  }
  func select(_ held: Bool) {
    let row = cursor.row
    let col = cursor.col
    if row == 0 {
      openTab(col)
      return
    }
    if page == 7 {
      editSetting(row - 1)
      return
    }
    if page == 6 {
      editAddon(row - 1)
      return
    }
    if page == 0 && feature == nil && row == 1 && col == 0 {
      openTab(6)
      return
    }
    if page == 4 && row < 3 {
      if row == 1 {
        library.viewer.collection = col
        managing = false
      } else if col < 3 {
        library.viewer.filters[library.viewer.collection] = col
      } else if col == 3 {
        library.viewer.alphabetical.toggle()
      } else {
        managing.toggle()
      }
      offset = 0
      library.save()
      return
    }
    if page == 0 && row == 1 && col == 5 {
      library.viewer.collection = 1
      library.viewer.filters[1] = 0
      openTab(4)
      cursor = Cursor(1, 1)
      return
    }
    if page == 0 && row == 1 && col == 4 {
      let choices = Service.all.filter(\.builtin)
      menu(
        "Streaming Services", choices.map(\.name),
        choices.firstIndex { $0.id == featuredService?.id }, columns: 3
      ) {
        self.chooseHomeService(choices[$0])
      }
      return
    }
    if page == 0 && row == 1 && col > 0 {
      openTab(3)
      browse.homeShortcut = col
      if col == 3 {
        showSaved()
      } else {
        setKind(col - 1)
        browse.expanded = true
        cursor = Cursor(1, media)
        loadSelection()
      }
      return
    }
    if directory && row >= 2 {
      pickService(index, held: held)
      return
    }
    if genreBoard && row >= 2 && currentTitle == nil {
      genreAction()
      return
    }
    if row == 1 && page != 0 {
      browseControl(col)
      return
    }
    if showingRecents {
      let recent = (row - first) * 2 + col
      guard recentQueries.indices.contains(recent) else { return }
      search(recentQueries[recent])
      cursor = Cursor(1, 0)
      offset = 0
      return
    }
    guard let title = currentTitle else { return }
    if page == 5 && !held { rememberQuery() }
    if held || managing { titleMenu(title) } else { open(title) }
  }
  func titleMenu(_ item: Title) {
    let saved = library.viewer.lists[1].contains { $0.id == item.id }
    var options = ["Open", saved ? "Remove from Watchlist" : "Add to Watchlist"]
    var list = page == 4 ? library.viewer.collection : 1
    if page == 0 && cursor.row >= 2 {
      list = collections.firstIndex(of: rails[cursor.row - 2].0) ?? 1
    }
    if list != 1 { options.append("Remove from " + collections[list]) }
    if !item.genres.isEmpty { options.append("More Like This") }
    options.append("Cancel")
    menu(item.name, options, nil) { i in
      if i == 0 {
        self.open(item)
        return
      }
      guard i < options.count - 1 else { return }
      if options[i] == "More Like This" {
        self.similarTitles(item, genres: item.genres)
        return
      }
      if i == 1 {
        self.toggle(item)
      } else {
        self.library.viewer.lists[list].removeAll {
          $0.id == item.id && $0.resumeId == item.resumeId
        }
      }
      self.library.save()
    }
  }
  func toggle(_ item: Title) {
    if library.viewer.lists[1].contains(where: { $0.id == item.id }) {
      library.viewer.lists[1].removeAll { $0.id == item.id }
    } else {
      var saved = item
      saved.resumeId = nil
      saved.activity = nil
      saved.episodeCode = nil
      saved.viewedAt = nil
      saved.position = 0
      saved.duration = 0
      library.viewer.lists[1].insert(saved, at: 0)
    }
    library.save()
  }
  func menu(
    _ name: String, _ choices: [String], _ selected: Int?, columns: Int = 1,
    _ action: @escaping (Int) -> Void
  ) {
    guard !choices.isEmpty else { return }
    let validSelection = selected.flatMap { choices.indices.contains($0) ? $0 : nil }
    sheet = Sheet(
      title: name, options: choices, selected: validSelection, index: validSelection ?? 0, columns: columns,
      choose: action)
  }
  func editor(_ title: String, _ initial: String, _ submit: @escaping (String) -> Void) {
    let alert = UIAlertController(title: title, message: nil, preferredStyle: .alert)
    alert.addTextField {
      $0.text = initial
      $0.autocorrectionType = .no
      $0.autocapitalizationType = .none
    }
    alert.addAction(UIAlertAction(title: "Cancel", style: .cancel))
    alert.addAction(
      UIAlertAction(title: "Done", style: .default) { [weak alert] _ in
        submit(
          alert?.textFields?.first?.text?.trimmingCharacters(in: .whitespacesAndNewlines) ?? "")
        self.render()
      })
    present(alert, animated: true)
  }
  func editSetting(_ i: Int) {
    let all = preferences
    guard all.indices.contains(i) else {
      let hide = i == all.count
      let o = library.viewer.options
      editor(settings[i].0 + " (comma separated)", hide ? o.hidden : o.required) { value in
        if hide {
          self.library.viewer.options.hidden = String(value.prefix(256))
        } else {
          self.library.viewer.options.required = String(value.prefix(256))
        }
        self.library.save()
      }
      return
    }
    let setting = all[i]
    menu(
      setting.name, setting.choices, setting.selected < 0 ? nil : setting.selected,
      columns: setting.choices.count > 8 ? 4 : 1
    ) { n in
      if i == 0 {
        self.library.load(n)
        self.reload()
      } else {
        setting.apply(&self.library.viewer, n)
      }
      self.library.save()
    }
  }
  func editAddon(_ index: Int) {
    if index == 0 {
      setupPrompt()
      return
    }
    let i = index - 1
    if i == 0 && !installing {
      editor("Install add-on", "") { link in
        guard Addon.valid(link) else {
          self.message = "Use an HTTPS link ending in /manifest.json"
          return
        }
        self.installing = true
        let token = self.generation
        Task {
          let data = await Addon.fetch(link)
          self.installing = false
          guard token == self.generation else { return }
          if data.string("id").isEmpty {
            self.message = "Could not load this manifest"
            self.render()
            return
          }
          if Addon.isSubtitles(link) || data.string("id") == Addon.subtitleID {
            self.library.viewer.subtitles = true
          } else if !self.library.viewer.links.contains(link) {
            self.library.viewer.links.append(link)
          }
          self.library.save()
          self.reload()
        }
      }
    } else if i == 1 {
      reload()
    } else if i == 2 {
      library.viewer.subtitles.toggle()
      library.save()
    } else if i >= 3 {
      menu(addonRows[index].0, ["Cancel", "Remove add-on"], nil) { n in
        if n == 1 {
          let link = self.library.viewer.links.remove(at: i - 3)
          if QuickSetup.aliases.contains(link)
            && !self.library.viewer.links.contains(where: QuickSetup.aliases.contains)
          {
            try? QuickSetup.save(nil, self.library.profile)
          }
          self.library.save()
          self.reload()
        }
      }
    }
  }
}

extension Browser {
  func showSearch() {
    guard presentedViewController == nil else { return }
    let grid = LiveResults()
    grid.browser = self
    liveResults = grid
    let search = UISearchController(searchResultsController: grid)
    search.searchBar.placeholder = "Search movies and series"
    search.searchBar.text = query
    grid.searchBar = search.searchBar
    search.searchResultsUpdater = grid
    search.obscuresBackgroundDuringPresentation = false
    let container = UISearchContainerViewController(searchController: search)
    container.view.backgroundColor = background
    container.modalPresentationStyle = .fullScreen
    // Match the instant presentation on Back. The default dismissal animation
    // otherwise swallows the next directional press on the Search tab.
    let back = UILongPressGestureRecognizer(target: grid, action: #selector(LiveResults.closeSearch(_:)))
    back.allowedPressTypes = [NSNumber(value: UIPress.PressType.menu.rawValue)]
    back.allowedTouchTypes = []
    back.minimumPressDuration = 0
    search.view.addGestureRecognizer(back)
    present(container, animated: false) {
      search.isActive = true
      search.searchBar.becomeFirstResponder()
      grid.updateSearchResults(for: search)
      #if DEBUG && targetEnvironment(simulator)
      if self.library.demo && CommandLine.arguments.contains("-CheckSpeech") {
        Task {
          let before = self.query
          grid.simulatedSpeech = true
          search.searchBar.text = "How I"
          grid.updateSearchResults(for: search)
          try? await Task.sleep(nanoseconds: 1_500_000_000)
          let held = self.query == before
          search.searchBar.text = "How I met"
          grid.updateSearchResults(for: search)
          try? await Task.sleep(nanoseconds: 350_000_000)
          grid.simulatedSpeech = false
          search.searchBar.text = "How I Met Your Mother"
          grid.updateSearchResults(for: search)
          try? await Task.sleep(nanoseconds: 850_000_000)
          let noPartial = self.query == before
          try? await Task.sleep(nanoseconds: 700_000_000)
          let final = self.query == "How I Met Your Mother"
          self.dismiss(animated: false) {
            self.menu("Speech checks", [held && noPartial && final ? "Passed" : "Failed"], nil) { _ in }
            self.render()
          }
        }
      }
      #endif
    }
  }
}

final class LiveResults: UICollectionViewController, UISearchResultsUpdating {
  weak var browser: Browser?
  weak var searchBar: UISearchBar?
  private(set) var browsingResults = false
  private var displayed = [Title]()
  private var last: String?
  private let status = UILabel()

  init() {
    let layout = UICollectionViewFlowLayout()
    layout.itemSize = CGSize(width: 192, height: 336)
    layout.minimumInteritemSpacing = 24
    layout.minimumLineSpacing = 36
    layout.sectionInset = UIEdgeInsets(top: 30, left: 76, bottom: 60, right: 76)
    super.init(collectionViewLayout: layout)
  }
  required init?(coder: NSCoder) { fatalError() }

  override func viewDidLoad() {
    super.viewDidLoad()
    collectionView.backgroundColor = .clear
    collectionView.register(UICollectionViewCell.self, forCellWithReuseIdentifier: "result")
    status.textAlignment = .center
    status.textColor = .lightGray
    collectionView.backgroundView = status
    refresh()
  }
  private var pendingInput: Task<Void, Never>?
  private var editingPhrase = false
  private let initialDictationHint = (UITextInputContext.current()?.isDictationInputExpected ?? false)

  #if DEBUG && targetEnvironment(simulator)
  var simulatedSpeech = false
  #endif

  private func hasProvisionalInput(_ bar: UISearchBar) -> Bool {
    #if DEBUG && targetEnvironment(simulator)
    if simulatedSpeech { return true }
    #endif
    let dictating = !initialDictationHint && (UITextInputContext.current()?.isDictationInputExpected ?? false)
    return dictating || Self.composing(bar) || (bar.text ?? "").contains("\u{FFFC}")
  }

  // UISearchBar.searchTextField is unavailable on tvOS. Check public text input
  // state, including the field when UIKit hosts it inside the search bar.
  private static func composing(_ view: UIView) -> Bool {
    if let input = view as? UITextInput, input.markedTextRange != nil { return true }
    if view.isFirstResponder, view.textInputMode?.primaryLanguage == "dictation" { return true }
    return view.subviews.contains { composing($0) }
  }

  @objc func closeSearch(_ gesture: UILongPressGestureRecognizer) {
    guard gesture.state == .began, let browser, browser.liveResults === self else { return }
    browser.dismiss(animated: false)
  }

  override func viewWillDisappear(_ animated: Bool) {
    let hadPendingEdit = pendingInput != nil
    pendingInput?.cancel()
    pendingInput = nil
    editingPhrase = false
    // Back can arrive before the typing delay expires. Keep the last complete
    // edit, but never submit an unfinished dictation or marked text.
    if hadPendingEdit, let browser, browser.liveResults === self, browser.page == 5,
      let bar = searchBar, !hasProvisionalInput(bar) {
      commit((bar.text ?? "").trimmingCharacters(in: .whitespacesAndNewlines), in: browser)
    }
    super.viewWillDisappear(animated)
  }

  func updateSearchResults(for searchController: UISearchController) {
    guard let browser, browser.page == 5, browser.liveResults === self else { return }
    let bar = searchController.searchBar
    let text = bar.text ?? ""
    let term = text.trimmingCharacters(in: .whitespacesAndNewlines)
    let composing = hasProvisionalInput(bar)
    if pendingInput == nil && !composing && term == (last ?? browser.query) {
      last = term
      return
    }
    pendingInput?.cancel()
    browser.searchID += 1
    browser.browse.searchPages = []
    browser.browse.busy = false
    // A dictation hypothesis may replace an entire phrase. Some tvOS input
    // sources deliver it without a marked range, so also coalesce revisions.
    let previous = last ?? browser.query
    let singleEdit = (term.hasPrefix(previous) && term.count == previous.count + 1)
      || (previous.hasPrefix(term) && previous.count == term.count + 1)
    editingPhrase = editingPhrase || composing || (UITextInputContext.current()?.isDictationInputExpected ?? false)
      || (!singleEdit && !term.isEmpty)
    let delay: UInt64 = editingPhrase ? 1_100_000_000 : 260_000_000
    pendingInput = Task { [weak self, weak searchController] in
      try? await Task.sleep(nanoseconds: delay)
      while !Task.isCancelled {
        guard let self, let searchController, searchController.isActive,
          let owner = self.browser, owner.liveResults === self, owner.page == 5 else { return }
        let current = searchController.searchBar
        let value = current.text ?? ""
        if self.hasProvisionalInput(current) ||
          UIApplication.shared.applicationState != .active {
          try? await Task.sleep(nanoseconds: 100_000_000)
          continue
        }
        if value != text {
          self.updateSearchResults(for: searchController)
          return
        }
        self.pendingInput = nil
        self.editingPhrase = false
        self.commit(term, in: owner)
        return
      }
    }
  }

  private func commit(_ term: String, in browser: Browser) {
    last = term
    browser.search(term, live: true)
    browser.offset = 0
    browser.cursor = Cursor(0, 5)
    browser.render()
    // tvOS reserves the space above the results for its search field and
    // keyboard. Scrolling to zero collapses both, even while typing.
    if isViewLoaded {
      let top = -collectionView.adjustedContentInset.top
      if collectionView.contentOffset.y > top {
        collectionView.setContentOffset(CGPoint(x: 0, y: top), animated: false)
      }
    }
  }
  func refresh() {
    guard pendingInput == nil, isViewLoaded, let browser else { return }
    let titles = browser.query.isEmpty ? browser.catalog : browser.items
    status.text = titles.isEmpty ? (browser.browse.busy ? "Searching…" : browser.query.isEmpty ? "Type or dictate a title" : "No matching titles") : nil
    guard displayed.map({ $0.id }) != titles.map({ $0.id }) else { return }
    // Later pages extend the grid without replacing the focused poster.
    let count = displayed.count
    if count > 0 && titles.count > count && zip(displayed, titles).allSatisfy({ $0.id == $1.id }) {
      let paths = (count..<titles.count).map { IndexPath(item: $0, section: 0) }
      displayed = titles
      UIView.performWithoutAnimation { collectionView.insertItems(at: paths) }
    } else {
      displayed = titles
      collectionView.reloadData()
    }
  }
  override func collectionView(_ collectionView: UICollectionView, numberOfItemsInSection section: Int) -> Int {
    displayed.count
  }
  override func collectionView(_ collectionView: UICollectionView, cellForItemAt indexPath: IndexPath) -> UICollectionViewCell {
    let cell = collectionView.dequeueReusableCell(withReuseIdentifier: "result", for: indexPath)
    cell.contentView.subviews.forEach { $0.removeFromSuperview() }
    let item = displayed[indexPath.item]
    cell.accessibilityLabel = item.name
    let cover = cell.contentView.art(browser?.images[item.id], CGRect(x: 0, y: 0, width: 192, height: 264))
    cover.backgroundColor = .darkGray
    cover.clipsToBounds = true
    cover.layer.cornerRadius = 12
    browser?.artwork(item, in: cover)
    cell.contentView.text(item.name, CGRect(x: 4, y: 266, width: 184, height: 68), 24, .semibold, .white, .center, lines: 2)
    cell.layer.cornerRadius = 12
    cell.layer.borderColor = UIColor.systemOrange.cgColor
    cell.layer.borderWidth = cell.isFocused ? 5 : 0
    return cell
  }
  override func collectionView(_ collectionView: UICollectionView, didUpdateFocusIn context: UICollectionViewFocusUpdateContext, with coordinator: UIFocusAnimationCoordinator) {
    (context.previouslyFocusedView as? UICollectionViewCell)?.layer.borderWidth = 0
    browsingResults = context.nextFocusedIndexPath != nil
    if let next = context.nextFocusedIndexPath {
      collectionView.cellForItem(at: next)?.layer.borderWidth = 5
      if next.item >= displayed.count - 8, let browser, !browser.browse.searchPages.isEmpty {
        browser.searchMore()
      }
    }
  }
  override func collectionView(_ collectionView: UICollectionView, didSelectItemAt indexPath: IndexPath) {
    guard pendingInput == nil, let browser, displayed.indices.contains(indexPath.item) else { return }
    let item = displayed[indexPath.item]
    browser.rememberQuery()
    // The full-screen results and the Search tab have different column counts.
    if let i = browser.items.firstIndex(where: { $0.id == item.id }) {
      let row = i / browser.columns
      browser.cursor = Cursor(browser.first + row, i % browser.columns)
      browser.offset = max(0, row - browser.visibleRows + 1)
    }
    browser.liveResults = nil
    browser.dismiss(animated: false) {
      browser.open(item)
      browser.render()
    }
  }
}
