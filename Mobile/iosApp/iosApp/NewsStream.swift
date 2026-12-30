import Foundation

struct NewsPart {
  let start, total: Int
  let data: Data
  let name: String
  static func decode(_ body: Data) throws -> Self {
    let newline = Data([13,10])
    guard let begin = body.range(of: Data("=ybegin ".utf8)),
      let end = body.range(of: Data("\r\n=yend ".utf8), options: .backwards),
      begin.upperBound < end.lowerBound,
      let line = body.range(of: newline, in: begin.upperBound..<end.lowerBound)
    else { throw NewsError.missing }
    func fields(_ range: Range<Int>) -> [String:String] {
      var values = [String:String]()
      for pair in String(decoding: body[range], as: UTF8.self).split(separator: " ") {
        let pieces = pair.split(separator: "=", maxSplits: 1)
        if pieces.count == 2 { values[String(pieces[0])] = String(pieces[1]) }
        if pieces.first == "name" { break }
      }
      return values
    }
    let header = fields(begin.upperBound..<line.lowerBound)
    let footer = fields(end.upperBound..<body.count)
    let name = String(decoding: body[begin.upperBound..<line.lowerBound], as: UTF8.self)
      .components(separatedBy: " name=").last ?? ""
    guard let total = Int(header["size"] ?? ""), (1...1_099_511_627_776).contains(total),
      let size = Int(footer["size"] ?? ""), size > 0, size <= total else { throw NewsError.missing }
    var pos = line.upperBound, start = 0
    if body[pos...].starts(with: "=ypart ".utf8) {
      guard let next = body.range(of: newline, in: pos..<end.lowerBound) else { throw NewsError.missing }
      let part = fields(pos..<next.lowerBound)
      guard let first = Int(part["begin"] ?? ""), first > 0, first <= total - size + 1,
        Int(part["end"] ?? "") == first - 1 + size else { throw NewsError.missing }
      start = first - 1
      pos = next.upperBound
    } else if total != size { throw NewsError.missing }
    let hex = footer["pcrc32"] ?? (size == total ? footer["crc32"] : nil)
    let crc = UInt32(hex ?? "", radix: 16)
    guard hex == nil || crc != nil, pos < end.lowerBound,
      let decoded = LanternDecode(body.subdata(in: pos..<end.lowerBound), crc ?? 0, crc != nil),
      decoded.count == size else { throw NewsError.missing }
    return NewsPart(start: start, total: total, data: decoded, name: name)
  }
}

// Bound outstanding reads and evict decoded data as the playhead moves.
final class NewsPool {
  private let lock = NSCondition()
  private let queue = OperationQueue()
  private var sockets = [NewsConnection]()
  private var idle = [NewsConnection]()
  private var pending = Set<String>()
  private var cache = [String:Result<NewsPart,Error>]()
  private var order = [String]()
  private var stopped = false
  private let servers: [PhoneNewsServer]
  init(_ servers: [PhoneNewsServer]) {
    self.servers = servers
    queue.maxConcurrentOperationCount = 6
    queue.qualityOfService = .userInitiated
  }
  func cancel() {
    lock.lock()
    stopped = true
    let connections = sockets
    lock.broadcast()
    lock.unlock()
    queue.cancelAllOperations()
    connections.forEach { $0.close() }
  }
  private func load(_ id: String) throws -> NewsPart {
    for attempt in 0..<max(2, servers.count) {
      let server = servers[attempt % servers.count]
      lock.lock()
      if stopped { lock.unlock(); throw CancellationError() }
      let reused = attempt == 0 ? idle.popLast() : nil
      let connection = reused ?? NewsConnection(server: server)
      if reused == nil { sockets.append(connection) }
      lock.unlock()
      do {
        if reused == nil { try connection.login(server: server) }
        let part = try connection.article(id)
        lock.lock()
        idle.append(connection)
        lock.unlock()
        return part
      } catch {
        connection.close()
        lock.lock()
        sockets.removeAll { $0 === connection }
        lock.unlock()
        if attempt == max(2, servers.count) - 1 || (servers.count == 1 && error as? NewsError == .login) { throw error }
      }
    }
    throw NewsError.missing
  }
  func schedule(_ id: String, urgent: Bool = false) {
    lock.lock()
    defer { lock.unlock() }
    guard !stopped, cache[id] == nil, pending.count < 18 || urgent, pending.insert(id).inserted else { return }
    let job = BlockOperation { [weak self] in
      guard let self else { return }
      let result = Result { try self.load(id) }
      self.lock.lock()
      self.pending.remove(id)
      self.cache[id] = result
      self.order.append(id)
      while self.order.count > 24 { self.cache.removeValue(forKey: self.order.removeFirst()) }
      self.lock.broadcast()
      self.lock.unlock()
    }
    job.queuePriority = urgent ? .veryHigh : .normal
    queue.addOperation(job)
  }
  func get(_ id: String) throws -> NewsPart {
    schedule(id, urgent: true)
    lock.lock()
    defer { lock.unlock() }
    while !stopped && pending.contains(id) { lock.wait() }
    guard !stopped, let result = cache[id] else { throw NewsError.missing }
    return try result.get()
  }
}

final class NewsStream: NSObject, LanternByteStream {
  let pool: NewsPool
  let length: Int64
  let volumes: [NewsVolume]
  init(pool: NewsPool, files: [NewsFile]) throws {
    self.pool = pool
    volumes = try NewsVolume.select(files, pool: pool)
    length = Int64(volumes.reduce(0) { $0 + $1.size })
  }
  func cancel() { pool.cancel() }
  deinit { cancel() }
  func read(at position: Int64, into buffer: UnsafeMutableRawPointer, count: Int64) -> Int64 {
    if position == length { return 0 }
    guard position >= 0, position < length, count > 0 else { return -1 }
    var offset = Int(position)
    do {
      for (index, volume) in volumes.enumerated() {
        if offset >= volume.size { offset -= volume.size; continue }
        if volume.size - offset < 6_000_000, index + 1 < volumes.count {
          for id in volumes[index+1].file.segments.prefix(3) { pool.schedule(id) }
        }
        let segments = volume.file.segments
        let first = try volume.resolve(pool)
        let header = first.header
        let point = header + offset
        var lo = 0, hi = segments.count, i = min(hi - 1, point / first.stride)
        while lo < hi {
          let part = try pool.get(segments[i])
          guard part.total == first.total else { throw NewsError.missing }
          let local = point - part.start
          if local < 0 { hi = i }
          else if local >= part.data.count { lo = i + 1 }
          else {
            for id in segments.dropFirst(i + 1).prefix(9) { pool.schedule(id) }
            let n = min(Int(count), part.data.count - local, volume.size - offset)
            part.data.copyBytes(to: buffer.assumingMemoryBound(to: UInt8.self), from: local..<local+n)
            return Int64(n)
          }
          i = (lo + hi) / 2
        }
        break
      }
    } catch { return -1 }
    return -1
  }
}
