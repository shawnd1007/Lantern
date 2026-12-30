import Foundation
import Network

// Blocking operations are confined to worker threads. Never wait on the Network callback queue.
final class NewsConnection {
  private let socket: NWConnection
  private let queue = DispatchQueue(label: "Lantern.NNTP")
  private var pending = Data()
  init(_ account: NewsAccount) {
    #if DEBUG && targetEnvironment(simulator)
    if account.user == "mock", account.password == "fake", CommandLine.arguments.contains("-NewsFixture") {
      socket = NWConnection(host: "127.0.0.1", port: 39871, using: .tcp)
      return
    }
    #endif
    socket = NWConnection(host: "news.newshosting.com", port: 563, using: .tls)
  }
  #if os(iOS)
  init(server: PhoneNewsServer) {
    socket = NWConnection(host: NWEndpoint.Host(server.host), port: NWEndpoint.Port(rawValue: server.port)!, using: .tls)
  }
  #endif
  private func authenticate(user: String, password: String) throws {
    socket.start(queue: queue)
    guard [200,201].contains(try response()) else { throw NewsError.server }
    var code = try response("AUTHINFO USER " + user)
    if code == 381 { code = try response("AUTHINFO PASS " + password) }
    guard code == 281 else { throw code == 481 || code == 502 ? NewsError.login : NewsError.server }
  }
  #if os(iOS)
  func login(server: PhoneNewsServer) throws {
    try server.validate()
    try authenticate(user: server.user, password: server.password)
  }
  #endif
  func close() { socket.cancel() }
  deinit { close() }
  func login(_ account: NewsAccount) throws {
    try account.validate()
    try authenticate(user: account.user, password: account.password)
  }
  private func response(_ command: String? = nil) throws -> Int {
    if let command {
      socket.send(content: Data((command + "\r\n").utf8), completion: .contentProcessed { [weak self] error in
        if error != nil { self?.close() }
      })
    }
    let line = try receive(until: Data([13,10]), limit: 4096)
    return Int(String(decoding: line.prefix(3), as: UTF8.self)) ?? -1
  }
  private final class Chunk: @unchecked Sendable {
    var data: Data?
    let ready = DispatchSemaphore(value: 0)
  }
  private func receive(until marker: Data, limit: Int) throws -> Data {
    var scan = 0
    let deadline = DispatchTime.now() + 14
    while pending.count <= limit + 131072 {
      if let r = pending.range(of: marker, in: scan..<pending.count) {
        guard r.lowerBound <= limit else { throw NewsError.server }
        let result = Data(pending[..<r.lowerBound])
        pending = Data(pending[r.upperBound...])
        return result
      }
      scan = max(0, pending.count - marker.count + 1)
      let chunk = Chunk()
      socket.receive(minimumIncompleteLength: 1, maximumLength: 131072) { data, _, _, _ in
        chunk.data = data
        chunk.ready.signal()
      }
      guard chunk.ready.wait(timeout: deadline) == .success, let data = chunk.data, !data.isEmpty
      else { throw NewsError.server }
      pending.append(data)
    }
    throw NewsError.server
  }
  #if os(iOS)
  func article(_ id: String) throws -> NewsPart {
    guard try response("BODY <" + id + ">") == 222 else { throw NewsError.missing }
    return try NewsPart.decode(receive(until: Data([13,10,46,13,10]), limit: 8 * 1024 * 1024))
  }
  #endif
}
