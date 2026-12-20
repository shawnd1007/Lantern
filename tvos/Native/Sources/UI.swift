import UIKit

let orange = UIColor(red: 1, green: 0.49, blue: 0.235, alpha: 1)
let muted = UIColor(white: 0.73, alpha: 1)
let panel = UIColor(white: 0.09, alpha: 1)
let light = UIColor(white: 0.98, alpha: 1)

struct Cursor: Equatable {
  var row = 0, col = 0
  init(_ row: Int = 0, _ col: Int = 0) {
    self.row = row
    self.col = col
  }
}

// One responder handles both clickpad presses and touch swipes. The focus model
// stays alive as the content changes, including when a short last row scrolls in.
final class RemoteSurface: UIView {
  override var canBecomeFocused: Bool { true }
  var onKey: (UIPress.PressType, Bool) -> Void = { _, _ in }
  var systemBack = false
  private var held: Timer?
  private var pressed: UIPress.PressType?
  private var started: TimeInterval = 0
  private var lastSwipe: TimeInterval = 0
  private var lastClick: TimeInterval = 0
  override init(frame: CGRect) {
    super.init(frame: frame)
    isAccessibilityElement = true
    accessibilityIdentifier = "LanternRemote"
    accessibilityTraits = .button
    for direction: UISwipeGestureRecognizer.Direction in [.left, .right, .up, .down] {
      let swipe = UISwipeGestureRecognizer(target: self, action: #selector(swiped))
      swipe.direction = direction
      swipe.allowedTouchTypes = [NSNumber(value: UITouch.TouchType.indirect.rawValue)]
      swipe.cancelsTouchesInView = false
      addGestureRecognizer(swipe)
    }
  }
  required init?(coder: NSCoder) { fatalError() }
  @objc private func swiped(_ gesture: UISwipeGestureRecognizer) {
    let now = CACurrentMediaTime()
    guard pressed == nil, now - lastClick > 0.16 else { return }
    lastSwipe = now
    let direction = gesture.direction
    onKey(
      direction == .left
        ? .leftArrow : direction == .right ? .rightArrow : direction == .up ? .upArrow : .downArrow,
      false)
  }
  func cancelPress() {
    held?.invalidate()
    held = nil
    pressed = nil
  }
  override func pressesBegan(_ presses: Set<UIPress>, with event: UIPressesEvent?) {
    for press in presses {
      let key = press.type
      if ![.select, .menu, .playPause, .upArrow, .downArrow, .leftArrow, .rightArrow].contains(key)
        || (key == .menu && systemBack)
      {
        super.pressesBegan([press], with: event)
        continue
      }
      guard key != pressed else { continue }
      cancelPress()
      pressed = key
      started = CACurrentMediaTime()
      if key == .select || key == .menu { continue }
      lastClick = started
      if started - lastSwipe < 0.14 { continue }
      onKey(key, false)
      if key != .playPause {
        let timer = Timer(timeInterval: 0.16, repeats: true) { [weak self] _ in
          guard let self, self.pressed == key else { return }
          self.onKey(key, false)
        }
        timer.fireDate = Date(timeIntervalSinceNow: 0.43)
        RunLoop.main.add(timer, forMode: .common)
        held = timer
      }
    }
  }
  override func pressesEnded(_ presses: Set<UIPress>, with event: UIPressesEvent?) {
    for press in presses {
      guard press.type == pressed else {
        super.pressesEnded([press], with: event)
        continue
      }
      cancelPress()
      lastClick = CACurrentMediaTime()
      if press.type == .select || press.type == .menu {
        onKey(press.type, press.type == .select && lastClick - started >= 0.55)
      }
    }
  }
  override func pressesCancelled(_ presses: Set<UIPress>, with event: UIPressesEvent?) {
    cancelPress()
    super.pressesCancelled(presses, with: event)
  }
  override func accessibilityActivate() -> Bool {
    onKey(.select, false)
    return true
  }
}

extension UIView {
  @discardableResult func box(_ frame: CGRect, _ color: UIColor, _ radius: CGFloat = 0) -> UIView {
    let child = UIView(frame: frame)
    child.backgroundColor = color
    child.layer.cornerRadius = radius
    child.layer.cornerCurve = .continuous
    addSubview(child)
    return child
  }
  @discardableResult func text(
    _ string: String, _ frame: CGRect, _ size: CGFloat,
    _ weight: UIFont.Weight = .medium, _ color: UIColor = light, _ align: NSTextAlignment = .left,
    serif: Bool = false, lines: Int = 1
  ) -> UILabel {
    let label = UILabel(frame: frame)
    let font = UIFont.systemFont(ofSize: size, weight: weight)
    label.font =
      serif
      ? UIFont(
        descriptor: font.fontDescriptor.withDesign(.serif) ?? font.fontDescriptor, size: size)
      : font
    label.textColor = color
    label.textAlignment = align
    label.text = string
    label.numberOfLines = lines
    label.lineBreakMode = .byTruncatingTail
    label.adjustsFontSizeToFitWidth = lines == 1
    label.minimumScaleFactor = 0.78
    addSubview(label)
    return label
  }
  @discardableResult func art(_ image: UIImage?, _ rect: CGRect, _ radius: CGFloat = 0)
    -> UIImageView
  {
    let v = UIImageView(frame: rect)
    v.contentMode = .scaleAspectFill
    v.image = image
    v.layer.cornerRadius = radius
    v.clipsToBounds = true
    addSubview(v)
    return v
  }
  func ring(_ enabled: Bool) {
    guard enabled else { return }
    let border = box(bounds.insetBy(dx: -6, dy: -6), .clear, layer.cornerRadius + 6)
    border.layer.borderColor = UIColor.white.cgColor
    border.layer.borderWidth = 4
  }
  func fade(_ colors: [UIColor], vertical: Bool = false) {
    let layer = CAGradientLayer()
    layer.colors = colors.map(\.cgColor)
    layer.frame = bounds
    layer.startPoint = .zero
    layer.endPoint = vertical ? CGPoint(x: 0, y: 1) : CGPoint(x: 1, y: 0)
    self.layer.addSublayer(layer)
  }
}

extension Browser {
  var background: UIColor {
    library.viewer.warm ? UIColor(red: 0.09, green: 0.068, blue: 0.052, alpha: 1) : .black
  }
  var font: CGFloat { library.viewer.large ? 27 : 23 }
  func button(_ title: String, _ frame: CGRect, _ active: Bool, _ focus: Bool, plain: Bool = false)
  {
    let item = canvas.box(
      frame, active ? orange : (focus ? UIColor(white: 0.22, alpha: 1) : plain ? .clear : panel),
      frame.height / 2)
    item.text(
      title, item.bounds.insetBy(dx: 12, dy: 0), font, .semibold,
      active ? .black : (plain && !focus ? muted : light), .center)
    item.ring(focus)
    if focus { remote.accessibilityLabel = title }
  }
  func header() {
    let brand = canvas.box(CGRect(x: 86, y: 45, width: 41, height: 52), .clear)
    let icon = brand.art(UIImage(systemName: "play.rectangle.fill"), brand.bounds)
    icon.tintColor = orange
    icon.contentMode = .scaleAspectFit
    canvas.text(
      "Lantern", CGRect(x: 143, y: 33, width: 340, height: 72), 54, .bold, light, .left, serif: true
    )
    let widths: [CGFloat] = [115, 148, 128, 264, 126, 125, 137, 139]
    let start = 1834 - widths.reduce(0, +) - 16
    canvas.box(
      CGRect(x: start, y: 32, width: 1834 - start, height: 78), UIColor(white: 0.065, alpha: 0.97),
      39)
    var x = start + 8
    for (i, name) in tabs.enumerated() {
      button(
        name, CGRect(x: x, y: 40, width: widths[i], height: 62), i == page, cursor == Cursor(0, i),
        plain: true)
      x += widths[i]
    }
  }
  func poster(_ item: Title, _ rect: CGRect, _ focused: Bool) {
    let tile = canvas.box(rect, panel, 15)
    let w = rect.width
    let h = rect.height - 82
    let clip = tile.box(tile.bounds, .clear, 15)
    clip.clipsToBounds = true
    let cover = CGRect(x: 0, y: 0, width: w, height: h)
    clip.box(cover, UIColor(white: 0.125, alpha: 1))
    clip.text(
      item.name, cover.insetBy(dx: 12, dy: 10), 23, .bold, muted, .center, serif: true, lines: 4)
    artwork(item, in: clip.art(images[item.id], cover))
    if item.duration > 0 {
      clip.box(CGRect(x: 0, y: h - 6, width: w, height: 6), .darkGray)
      clip.box(
        CGRect(x: 0, y: h - 6, width: w * min(1, max(0, item.position / item.duration)), height: 6),
        orange)
    }
    let label = clip.text(
      item.name, CGRect(x: 10, y: h + 5, width: w - 20, height: 50), library.viewer.large ? 22 : 20,
      .semibold, light, .left, lines: 2)
    label.sizeToFit()
    clip.text(
      item.activity == nil ? (item.preview.field("imdbRating").isEmpty
        ? item.info : item.year + " · IMDb " + item.preview.field("imdbRating")) : item.activityLabel,
      CGRect(x: 10, y: h + label.bounds.height + 7, width: w - 20, height: 22), 18, .regular, muted
    )
    if managing {
      clip.text("−", CGRect(x: w - 45, y: 8, width: 36, height: 36), 28, .bold, .white, .center)
        .backgroundColor = .systemRed
    }
    tile.ring(focused)
    if focused { remote.accessibilityLabel = item.name }
  }
  func artwork(_ item: Title, in target: UIImageView) {
    guard target.image == nil, let link = item.poster, let url = URL(string: link),
      url.scheme == "https", url.user == nil, url.password == nil
    else { return }
    if let image = cache.object(forKey: link as NSString) {
      target.image = image
      return
    }
    // A focus move may rebuild the visible rows during an image request.
    let task =
      posterLoads[link]
      ?? Task<UIImage?, Never> {
        defer { posterLoads[link] = nil }
        guard let (data, _) = try? await URLSession.shared.data(from: url), data.count < 12_000_000,
          let image = UIImage(data: data)?.preparingThumbnail(of: CGSize(width: 700, height: 1050))
        else { return nil }
        cache.setObject(image, forKey: link as NSString)
        return image
      }
    posterLoads[link] = task
    Task { [weak target] in
      let image = await task.value
      target?.image = image
    }
  }
  func grid(_ items: [Title], top: CGFloat = 322, first: Int = 3) {
    if items.isEmpty {
      canvas.text(
        page == 4 ? (library.viewer.lists[library.viewer.collection].isEmpty
          ? ["Start a title to continue watching here.", "Choose Add to Watchlist on any movie or series.", "Playback and external player handoffs appear here."][library.viewer.collection]
          : "No matches for this filter.") : (message.isEmpty ? "No titles here yet" : message),
        CGRect(x: 100, y: 520, width: 1720, height: 80), 40, .semibold, muted, .center)
      return
    }
    let start = offset * 9
    for i in start..<max(start, min(items.count, start + 18)) {
      let row = i / 9
      let col = i % 9
      poster(
        items[i],
        CGRect(
          x: 88 + CGFloat(col) * 196, y: top + CGFloat(row - offset) * 368, width: 174, height: 344),
        cursor == Cursor(first + row, col))
    }
  }
  func drawLibrary(_ items: [Title]) {
    let p = library.viewer
    canvas.text(
      "Your Library", CGRect(x: 86, y: 138, width: 690, height: 75), 53, .bold, light, .left,
      serif: true)
    var x: CGFloat = 835
    for (i, name) in collections.enumerated() {
      let w: CGFloat = [370, 251, 344][i]
      button(
        "\(name)   \(p.lists[i].count)", CGRect(x: x, y: 148, width: w, height: 60),
        p.collection == i,
        cursor == Cursor(1, i))
      x += w + 17
    }
    canvas.box(CGRect(x: 86, y: 226, width: 1748, height: 2), panel)
    for (i, title) in filters.enumerated() {
      let x = 86 + CGFloat(i) * 127
      button(
        title, CGRect(x: x, y: 244, width: 116, height: 50), false, cursor == Cursor(2, i),
        plain: true)
      if i == p.filters[p.collection] {
        canvas.box(CGRect(x: x + 23, y: 296, width: 70, height: 5), orange, 2)
      }
    }
    if let item = currentTitle {
      canvas.text(
        [item.name, item.activityLabel, item.viewedAt.map { DateFormatter.localizedString(from: $0, dateStyle: .medium, timeStyle: .short) } ?? ""].filter { !$0.isEmpty }.joined(separator: "  ·  "), CGRect(x: 490, y: 242, width: 920, height: 55), 29, .bold, light, .center)
    }
    button(
      p.alphabetical ? "Sort: A–Z" : "Sort: Recent",
      CGRect(x: 1480, y: 242, width: 182, height: 53), false,
      cursor == Cursor(2, 3))
    button(
      managing ? "Done" : "Manage", CGRect(x: 1680, y: 242, width: 154, height: 53), managing,
      cursor == Cursor(2, 4))
    grid(items)
  }
}

extension Browser {
  func render() {
    if page == 5 { liveResults?.refresh() }
    let counts = rows
    cursor.row = min(cursor.row, counts.count - 1)
    cursor.col = min(cursor.col, counts[cursor.row] - 1)
    offset = min(offset, max(0, counts.count - first - visibleRows))
    canvas.subviews.forEach { $0.removeFromSuperview() }
    canvas.backgroundColor = playback.active ? .clear : background
    remote.systemBack =
      page == 0 && cursor.row == 0 && detail == nil && sheet == nil && !playback.active
    remote.accessibilityHint = nil
    remote.accessibilityValue = tabs[page]
    remote.accessibilityLabel = tabs[page]
    if playback.active {
      drawPlayer()
    } else if let detail {
      drawDetail(detail)
    } else {
      switch page {
      case 0: drawHome()
      case 4: drawLibrary(items)
      case 6, 7: drawRows()
      default: drawCatalog()
      }
      header()
    }
    if let sheet { drawSheet(sheet) }
  }
  func drawHome() {
    guard let title = feature else {
      canvas.text(
        "Your cinema starts here", CGRect(x: 85, y: 335, width: 1660, height: 120), 78, .bold,
        light, .left,
        serif: true)
      canvas.text(
        "Connect a catalog to browse movies and series.",
        CGRect(x: 90, y: 480, width: 1600, height: 60),
        34, .regular, muted)
      button("Open Add-ons", CGRect(x: 90, y: 590, width: 260, height: 74), true, cursor.row == 1)
      return
    }
    let hero = canvas.box(CGRect(x: 0, y: 0, width: 1920, height: 660), .clear)
    let image = hero.art(images[title.id], CGRect(x: 770, y: 0, width: 1150, height: 660))
    var artworkTitle = title
    let backgroundURL = title.preview.field("background")
    if !backgroundURL.isEmpty { artworkTitle.poster = backgroundURL }
    artwork(artworkTitle, in: image)
    let edge = hero.box(CGRect(x: 760, y: 0, width: 420, height: 660), .clear)
    edge.fade([background, background.withAlphaComponent(0.5), .clear])
    hero.fade([background, .clear, .clear, .clear, background], vertical: true)
    hero.text("F E A T U R E D", CGRect(x: 92, y: 201, width: 570, height: 40), 21, .bold, orange)
    hero.text(
      title.name, CGRect(x: 86, y: 250, width: 1140, height: 137), 105, .bold, light, .left,
      serif: true)
    hero.text(
      ([title.info] + title.genres.prefix(2)).joined(separator: "    ·    "),
      CGRect(x: 92, y: 403, width: 1000, height: 40), 28, .medium, muted)
    var x: CGFloat = 91
    let service =
      homeServiceTask == nil ? featuredService?.name ?? "Streaming Services" : "Loading…"
    for (i, name) in ["View details", "Movies", "TV Shows", "My Services", service, "Watchlist"].enumerated() {
      let w: CGFloat = [244, 158, 188, 221, 287, 204][i]
      button(name, CGRect(x: x, y: 491, width: w, height: 70), i == 0, cursor == Cursor(1, i))
      x += w + 18
    }
    if rails.isEmpty { return }
    let r = max(0, cursor.row - 2)
    let rail = rails[r]
    let col = cursor.row >= 2 ? cursor.col : 0
    let start = max(0, col - 8)
    canvas.text(rail.0, CGRect(x: 88, y: 590, width: 1280, height: 64), 39, .bold)
    canvas.text(
      "\(r+1)  /  \(rails.count)    ↓", CGRect(x: 1500, y: 600, width: 330, height: 44), 22,
      .medium, muted,
      .right)
    for i in start..<min(rail.1.count, start + 9) {
      poster(
        rail.1[i], CGRect(x: 88 + CGFloat(i - start) * 196, y: 673, width: 174, height: 344),
        cursor == Cursor(r + 2, i))
    }
  }
  func drawCatalog() {
    canvas.text(
      heading, CGRect(x: 86, y: 139, width: directory || genreBoard ? 750 : 1420, height: 78),
      54, .bold, light, .left, serif: true)
    let widths: [CGFloat]
    if directory {
      widths = browse.editing ? [155, 175, 170] : [155, 175, 195, 282]
    } else if genreBoard {
      widths = [245, 155, 175]
    } else if browse.expanded {
      widths = [135, 150, 182, 209, 210, 166, 253, 117, 145]
    } else if page == 1 {
      widths = [140, 165, 160, 680, 170]
    } else {
      widths = [650, 276, 130, 160, 160, 208]
    }
    let inline = directory || genreBoard
    var x: CGFloat = inline ? 1834 - widths.reduce(0, +) - CGFloat(widths.count - 1) * 18 : 88
    for (i, name) in controls.enumerated() {
      let active = page == 5 ? i == media + 2 : genreBoard ? i == media + 1 : i == media
      button(
        name, CGRect(x: x, y: inline ? 153 : 237, width: widths[i], height: 60), active,
        cursor == Cursor(1, i))
      x += widths[i] + 18
    }
    if directory {
      drawServices()
      return
    }
    if genreBoard {
      drawGenre()
      return
    }
    if showingRecents {
      let recent = recentQueries
      canvas.text(
        recent.isEmpty ? "Search for a movie or TV show" : "Recent searches",
        CGRect(x: 90, y: 365, width: 1600, height: 60), 35, .bold)
      for (i, name) in recent.enumerated() {
        let frame = CGRect(x: 90 + 880 * (i % 2), y: 455 + 106 * (i / 2), width: 852, height: 78)
        button(name, frame, false, cursor == Cursor(first + i / 2, i % 2))
      }
      return
    }
    let visible = items
    if !visible.isEmpty {
      let more = browse.next != nil || (page == 5 && !browse.searchPages.isEmpty)
      let total = visible.count == 1 && !more ? "1 title" : "\(visible.count)\(more ? "+" : "") titles"
      let count = browse.busy ? "Loading…" : total
      canvas.text(
        count, CGRect(x: 1520, y: 155, width: 310, height: 50), 25, .medium, muted, .right)
      remote.accessibilityHint = count
      switch layout {
      case "Rows":
        let selected = cursor.row < 2 ? 0 : cursor.col
        let title = visible[selected]
        canvas.text(
          title.name, CGRect(x: 88, y: 352, width: 1690, height: 100), 60, .bold, light, .left,
          serif: true)
        canvas.text(title.info, CGRect(x: 92, y: 458, width: 1390, height: 52), 31, .medium, muted)
        canvas.text(
          "\(selected + 1)  /  \(visible.count)   →",
          CGRect(x: 1410, y: 458, width: 412, height: 52), 28, .medium, muted, .right)
        let start = max(0, selected - 6)
        for i in start..<min(start + 7, visible.count) {
          poster(
            visible[i], CGRect(x: 88 + 252 * (i - start), y: 570, width: 230, height: 425),
            cursor == Cursor(2, i))
        }
      case "List":
        for i in offset..<min(offset + 5, visible.count) {
          let title = visible[i]
          let focused = cursor.row == i + 2
          let bar = canvas.box(
            CGRect(x: 88, y: 327 + (i - offset) * 145, width: 1744, height: 128), panel, 15)
          artwork(
            title, in: bar.art(images[title.id], CGRect(x: 12, y: 6, width: 78, height: 116), 9))
          bar.text(title.name, CGRect(x: 122, y: 15, width: 1530, height: 55), 33, .bold)
          let rating = title.preview.field("imdbRating")
          bar.text(
            title.info + (rating.isEmpty ? "" : "   ·   IMDb " + rating),
            CGRect(x: 122, y: 72, width: 1460, height: 40), font, .medium, muted)
          bar.ring(focused)
          if focused { remote.accessibilityLabel = title.name }
        }
      default: grid(visible, first: 2)
      }
    } else {
      var note = browse.note.isEmpty ? message : browse.note
      if page == 5 { note = browse.busy ? "Searching…" : "No matching titles" }
      canvas.text(
        note, CGRect(x: 100, y: 500, width: 1720, height: 80), 36, .medium, muted, .center)
    }
  }
  func drawServices() {
    let choices = services
    for (i, service) in choices.enumerated() where (offset...offset + 2).contains(i / 6) {
      let focus = cursor == Cursor(2 + i / 6, i % 6)
      let card = canvas.box(
        CGRect(
          x: 88 + 295 * (i % 6), y: 260 + 258 * (i / 6 - offset),
          width: 269, height: 234), focus ? UIColor(white: 0.17, alpha: 1) : panel, 23)
      let icon = CGRect(x: 81, y: 29, width: 107, height: 107)
      card.box(icon, .black, 22)
      card.text(String(service.name.prefix(1)), icon, 50, .bold, orange, .center)
      if service.icon > 0 {
        let logo = Title(["poster": "https://images.justwatch.com/icon/\(service.icon)/s100/img"])
        artwork(logo, in: card.art(nil, icon, 22))
      }
      card.text(
        service.name, CGRect(x: 12, y: 146, width: 245, height: 76), font + 2, .semibold, light,
        .center, lines: 2)
      let saved = savedIDs.contains(service.id)
      if saved || browse.editing {
        card.text(
          saved ? "✓" : "+", CGRect(x: 209, y: 10, width: 52, height: 48), 33, .bold,
          saved ? orange : muted, .center)
      }
      card.ring(focus)
      if focus {
        remote.accessibilityLabel = service.name
        remote.accessibilityHint = saved ? "In My Services" : "Hold to save"
      }
    }
    let hint =
      browse.editing
      ? "Select services, then press Back or Done" : "Hold Select to add or remove a service"
    canvas.text(hint, CGRect(x: 90, y: 1018, width: 1300, height: 42), 22, .medium, muted)
    canvas.text(
      "\(choices.count) services   ↓", CGRect(x: 1450, y: 1018, width: 380, height: 42), 22,
      .medium, muted, .right)
  }
  func drawGenre() {
    let i = genreIndex
    let cat = categories[i]
    loadGenre(cat)
    let row = 2 + i * 2
    let provider = browse.genreServices[rowKey(cat)]
    let choices = services
    let selected = choices.dropFirst(5).first { $0.id == provider }
    canvas.text(cat.name, CGRect(x: 90, y: 260, width: 1380, height: 70), 42, .bold)
    button(
      "See more", CGRect(x: 1640, y: 263, width: 192, height: 60), false, cursor == Cursor(row, 0))
    let names =
      ["All services"] + choices.prefix(5).map(\.name) + [selected?.name ?? "More services"]
    var x: CGFloat = 88
    for (j, name) in names.enumerated() {
      let w: CGFloat = [210, 165, 184, 180, 215, 200, 310][j]
      let active =
        j == 0
        ? provider == nil
        : j == 6
          ? provider != nil && !choices.prefix(5).contains { $0.id == provider }
          : choices[j - 1].id == provider
      button(name, CGRect(x: x, y: 358, width: w, height: 61), active, cursor == Cursor(row, j + 1))
      x += w + 19
    }
    let titles = browse.genreRows[genreKey(cat)] ?? []
    if titles.isEmpty {
      button(
        browse.genrePending.contains(genreKey(cat)) ? "Loading…" : "Open catalog",
        CGRect(x: 90, y: 522, width: 300, height: 72),
        false, cursor.row == row + 1)
    } else {
      let start = cursor.row == row + 1 ? max(0, cursor.col - 8) : 0
      for n in start..<min(start + 9, titles.count) {
        poster(
          titles[n], CGRect(x: 88 + (n - start) * 196, y: 474, width: 174, height: 344),
          cursor == Cursor(row + 1, n))
      }
    }
    if i + 1 < categories.count {
      canvas.text(
        categories[i + 1].name + "    ↓", CGRect(x: 90, y: 908, width: 1540, height: 70), 38, .bold,
        muted)
    }
    canvas.text(
      "\(i + 1) / \(categories.count)", CGRect(x: 1560, y: 908, width: 260, height: 70), 26,
      .medium, muted, .right)
  }
  func drawRows() {
    let list = page == 7 ? settings : addonRows
    canvas.text(
      tabs[page], CGRect(x: 90, y: 155, width: 1500, height: 80), 58, .bold, light, .left,
      serif: true)
    let hints = [
      "Preferred quality":
        "Watch prefers this resolution or lower. Other choices remain in Sources.",
      "Quality preset":
        "Best has no limits. Balanced caps at 1080p and 15 GB. Fast caps at 720p and 5 GB.",
      "Max quality": "Hide results above this resolution. Unlabeled results stay visible.",
      "Max file size": "Hide larger files when the provider supplies a size.",
      "Audio language": "Preferred audio for the built-in player when the track is available.",
      "Auto-play next episode": "Start the next episode after completion. Press Back to cancel.",
      "Infuse playlist": "Queue one more episode with Auto-play on. Requires Infuse 8.4.7 or later.",
      "Subtitle size": "Default caption size for the built-in player.",
      "Skip step": "Seconds per press when seeking with the built-in player.",
      "Hide words": "Hide results matching any of these terms.",
      "Require words": "Only show results matching all of these terms.",
    ]
    let selected = cursor.row > 0 ? list[cursor.row - 1].0 : ""
    canvas.text(
      page == 7
        ? hints[selected] ?? ("Preferences for " + settings[0].1)
        : (message.contains("manifest")
          ? message : "Connect your own catalogs and playback sources."),
      CGRect(x: 92, y: 246, width: 1340, height: 50), 27, .regular, muted)
    if page == 7 {
      canvas.text(
        "↓     " + String(max(1, cursor.row)) + " / " + String(list.count),
        CGRect(x: 960, y: 246, width: 860, height: 50), 26, .medium, orange, .right)
    }
    let start = min(max(0, list.count - 7), max(0, cursor.row - 5))
    for i in start..<min(start + 7, list.count) {
      let row = list[i]
      let focus = cursor.row == i + 1
      let bar = canvas.box(
        CGRect(x: 90, y: 316 + (i - start) * 101, width: 1740, height: 84),
        focus ? UIColor(white: 0.19, alpha: 1) : panel, 18)
      bar.text(row.0, CGRect(x: 30, y: 0, width: 1050, height: 84), font + 6, .semibold)
      bar.text(
        row.1 + "    ›", CGRect(x: 1080, y: 0, width: 625, height: 84), font + 4, .medium, orange,
        .right)
      bar.ring(focus)
      if focus { remote.accessibilityLabel = row.0 }
    }
  }
  func drawSheet(_ menu: Sheet) {
    let dim = canvas.box(canvas.bounds, UIColor.black.withAlphaComponent(0.73))
    let columns = menu.columns
    let w: CGFloat = columns == 1 ? 740 : 1450
    let count = min(8, (menu.options.count + columns - 1) / columns)
    let h = CGFloat(count) * 86 + 202
    let base = dim.box(
      CGRect(x: (1920 - w) / 2, y: (1080 - h) / 2, width: w, height: h),
      UIColor(white: 0.095, alpha: 1), 34)
    base.layer.borderColor = UIColor(white: 0.25, alpha: 1).cgColor
    base.layer.borderWidth = 1
    if page == 6 && !menu.title.hasPrefix("Sources") {
      base.text(
        menu.title, CGRect(x: 44, y: 12, width: w - 88, height: 94), 29, .bold, light, .left,
        lines: 2)
    } else {
      base.text(menu.title, CGRect(x: 44, y: 30, width: w - 88, height: 60), 40, .bold)
    }
    let start =
      min(
        max(0, (menu.options.count + columns - 1) / columns - count),
        max(0, menu.index / columns - count / 2)) * columns
    let cw = (w - 72) / CGFloat(columns)
    for i in start..<min(menu.options.count, start + count * columns) {
      let active = i == menu.selected
      let focused = i == menu.index
      let cell = base.box(
        CGRect(
          x: 44 + CGFloat(i % columns) * cw, y: 112 + CGFloat((i - start) / columns) * 86,
          width: cw - 16,
          height: 70),
        focused ? UIColor(white: 0.23, alpha: 1) : UIColor(white: 0.135, alpha: 1), 16)
      cell.text(
        (active ? "✓   " : "") + menu.options[i], cell.bounds.insetBy(dx: 22, dy: 0), font + 2,
        .semibold,
        active ? orange : light, .left, lines: 2)
      cell.ring(focused)
    }
    base.text(
      "Back to cancel", CGRect(x: 46, y: h - 65, width: w - 92, height: 38), 22, .medium, muted)
    if menu.options.count > count * columns {
      base.text(
        "\(menu.index + 1) of \(menu.options.count)", CGRect(x: w - 312, y: h - 65, width: 266, height: 38),
        22, .semibold, muted, .right)
    }
    remote.accessibilityValue = menu.title
    remote.accessibilityLabel = menu.options[menu.index]
  }
}
