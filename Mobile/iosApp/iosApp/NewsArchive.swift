import Foundation

// A stored RAR member is already video data. Skip the volume headers without
// extracting to disk. Compressed/encrypted members require a different reader.
private struct RarHeader {
  let offset, size: Int
  let before, after: Bool
  let name: String
  static func read(_ data: Data) throws -> Self {
    let bytes = [UInt8](data.prefix(262144))
    var i = 7
    func fixed(_ count: Int) throws -> Int {
      guard i >= 0, i + count <= bytes.count else { throw NewsError.unsupported }
      var value = 0
      for n in 0..<count { value |= Int(bytes[i+n]) << (8*n) }
      i += count
      return value
    }
    func vint() throws -> Int {
      var value = 0
      for shift in stride(from: 0, through: 42, by: 7) {
        let b = try fixed(1)
        value |= (b & 127) << shift
        if b < 128 { return value }
      }
      throw NewsError.unsupported
    }
    guard bytes.starts(with: [82,97,114,33,26,7]), bytes.count > 12 else { throw NewsError.unsupported }
    let five = bytes[6] == 1
    if five { i += 1 }
    for _ in 0..<16 {
      let offset, size, length: Int
      let before, after: Bool
      if five {
        i += 4
        let header = try vint()
        offset = i + header
        let type = try vint(), flags = try vint()
        let extra = flags & 1 != 0 ? try vint() : 0
        size = flags & 2 != 0 ? try vint() : 0
        guard offset > i, offset <= bytes.count else { throw NewsError.unsupported }
        if type == 1 || type == 3 { i = offset + size; continue }
        guard type == 2 else { throw NewsError.unsupported }
        let fileFlags = try vint()
        _ = try vint()
        _ = try vint()
        if fileFlags & 2 != 0 { i += 4 }
        if fileFlags & 4 != 0 { i += 4 }
        guard try vint() & 0x0380 == 0 else { throw NewsError.unsupported }
        _ = try vint()
        length = try vint()
        before = flags & 8 != 0
        after = flags & 16 != 0
        let nameStart = i
        i = offset - extra
        guard i >= nameStart + length else { throw NewsError.unsupported }
        while i < offset {
          let n = try vint()
          let next = i + n
          guard n > 0, next <= offset, try vint() != 1 else { throw NewsError.unsupported }
          i = next
        }
        i = nameStart
      } else {
        let start = i
        i += 2
        let type = try fixed(1), flags = try fixed(2)
        offset = start + (try fixed(2))
        guard offset >= i, offset <= bytes.count else { throw NewsError.unsupported }
        if type == 0x73 { i = offset; continue }
        guard type == 0x74, flags & 4 == 0 else { throw NewsError.unsupported }
        let low = try fixed(4)
        i += 14
        guard try fixed(1) == 0x30 else { throw NewsError.unsupported }
        length = try fixed(2)
        i += 4
        let high = flags & 0x100 != 0 ? try fixed(4) : 0
        guard high < 256 else { throw NewsError.unsupported }
        if flags & 0x100 != 0 { i += 4 }
        size = low + (high << 32)
        before = flags & 1 != 0
        after = flags & 2 != 0
      }
      guard i + length <= offset else { throw NewsError.unsupported }
      let name = String(decoding: bytes[i..<i+length].prefix { $0 != 0 }, as: UTF8.self)
      if size == 0 || (!before && !after && size < bytes.count - offset && !NewsVolume.movie(name)) {
        i = offset + size
        continue
      }
      guard size > 0, size <= 1_099_511_627_776 else { throw NewsError.unsupported }
      return Self(offset: offset, size: size, before: before, after: after, name: name)
    }
    throw NewsError.unsupported
  }
}

final class NewsVolume {
  let file: NewsFile
  let size: Int
  private let member: String?
  private let lock = NSLock()
  private var layout: (header: Int, total: Int, stride: Int)?
  init(_ file: NewsFile, _ size: Int, member: String? = nil) {
    self.file = file
    self.size = size
    self.member = member
  }
  func resolve(_ pool: NewsPool) throws -> (header: Int, total: Int, stride: Int) {
    lock.lock()
    defer { lock.unlock() }
    if let layout { return layout }
    let first = try pool.get(file.segments[0])
    guard first.start == 0, first.data.count > 0 else { throw NewsError.missing }
    var header = 0
    if let member {
      let h = try RarHeader.read(first.data)
      guard h.name == member, h.size == size else { throw NewsError.unsupported }
      header = h.offset
    }
    guard header + size <= first.total else { throw NewsError.missing }
    layout = (header, first.total, first.data.count)
    return (header, first.total, first.data.count)
  }
  static func movie(_ name: String) -> Bool {
    name.range(of: #"\.(mkv|mp4|m4v|avi|ts|m2ts|webm|mov)(?:\b|$)"#, options: [.regularExpression,.caseInsensitive]) != nil
  }
  static func select(_ files: [NewsFile], pool: NewsPool) throws -> [NewsVolume] {
    let candidates = files.filter {
      $0.subject.range(of: #"(?i)\.(par2|nfo|sfv|srt|jpg|png)\b|\bsample\b"#, options: .regularExpression) == nil
    }
    func index(_ s: String) -> Int? {
      let key = s.lowercased()
      if let r = key.range(of: #"(\.part[0-9]+\.rar|\.rar|\.r[0-9]{2,3})\b"#, options: .regularExpression) {
        let ext = key[r]
        if ext == ".rar" { return 0 }
        guard let number = Int(ext.filter(\.isNumber)), number < 10000 else { return nil }
        return number + (ext.hasPrefix(".part") ? 0 : 1)
      }
      return nil
    }
    let sorted = candidates.sorted { $0.bytes > $1.bytes }
    guard let biggest = sorted.first else { throw NewsError.unsupported }
    let numbered = candidates.compactMap { f in index(f.subject).map { ($0,f) } }.sorted { $0.0 < $1.0 }
    let archive = numbered.reduce(0) { $0 + $1.1.bytes } >= biggest.bytes
    let chosen = archive ? numbered.map { $0.1 } : [biggest]
    guard chosen.count <= 4096 else { throw NewsError.unsupported }
    if archive {
      for i in 1..<numbered.count where numbered[i].0 != numbered[i-1].0 + 1 { throw NewsError.missing }
    }
    for i in Set([0, min(1, chosen.count-1), chosen.count-1]) { pool.schedule(chosen[i].segments[0]) }
    let first = try pool.get(chosen[0].segments[0])
    let signature = first.data.prefix(4)
    if signature != Data("Rar!".utf8) {
      guard chosen.count == 1, movie(first.name) || movie(biggest.subject)
        || signature == Data([0x1a,0x45,0xdf,0xa3]) || first.data.dropFirst(4).starts(with: "ftyp".utf8)
      else { throw NewsError.unsupported }
      return [NewsVolume(biggest, first.total)]
    }
    let h = try RarHeader.read(first.data)
    guard !h.before, h.after == (chosen.count > 1), movie(h.name) else { throw NewsError.unsupported }
    var result = [NewsVolume(chosen[0], h.size, member: h.name)]
    // Standard split sets use a uniform middle payload. Validate every volume on first use.
    var middle = 0
    for i in 1..<chosen.count {
      let last = i == chosen.count - 1
      if i == 1 || last {
        let header = try RarHeader.read(pool.get(chosen[i].segments[0]).data)
        guard header.before, header.after == !last, h.name == header.name else { throw NewsError.missing }
        middle = header.size
      }
      result.append(NewsVolume(chosen[i], middle, member: h.name))
    }
    return result
  }
}
