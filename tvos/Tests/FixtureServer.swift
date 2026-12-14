import Foundation
import Network

/// Loopback-only add-on and media; the renderer and player use their production network paths.
@objc public final class FixtureServer: NSObject {
    private let queue = DispatchQueue(label: "lantern.fixture")
    private var listener: NWListener?
    private var base = ""
    private let movie = ["id":"lantern-fixture-film", "type":"movie", "name":"Lantern Fixture Film", "releaseInfo":"2026"]
    @objc public func start(_ ready: @escaping (String?) -> Void) {
        do {
            let parameters = NWParameters.tcp
            parameters.requiredLocalEndpoint = .hostPort(host: "127.0.0.1", port: .any)
            let server = try NWListener(using: parameters)
            listener = server
            server.stateUpdateHandler = { state in
                if case .ready = state, let port = server.port {
                    self.base = "http://127.0.0.1:\(port)"
                    DispatchQueue.main.async { ready(self.base) }
                }
                if case .failed = state { DispatchQueue.main.async { ready(nil) } }
            }
            server.newConnectionHandler = { self.accept($0) }
            server.start(queue: queue)
        } catch { ready(nil) }
    }
    @objc public func stop() { listener?.cancel() }

    private func accept(_ connection: NWConnection) {
        connection.start(queue: queue)
        connection.receive(minimumIncompleteLength: 1, maximumLength: 16384) { data, _, _, _ in
            guard let data, let header = String(data: data, encoding: .utf8),
                  let target = header.split(separator: " ").dropFirst().first else { connection.cancel(); return }
            let path = String(target)
            var status = "200 OK", mime = "application/json", extra = ""
            var json: [String:Any] = [:]
            var media: Data?
            switch path {
            case "/manifest.json":
                json = ["id":"org.lantern.fixture","name":"Lantern Fixture","version":"1.0.0","types":["movie","series"],
                        "resources":["catalog","meta","stream"],"idPrefixes":["lantern-fixture-"],
                        "catalogs":[["type":"movie","id":"fixture","name":"Fixture","extra":[["name":"search"]]]]]
            case let url where url.hasPrefix("/catalog/"):
                json = ["metas":[self.movie]]
            case let url where url.hasPrefix("/meta/series/"):
                json = ["meta":["id":"lantern-fixture-series","type":"series","name":"Lantern Fixture Series",
                        "videos":[["id":"lantern-fixture-series:1:1","title":"First episode","season":1,"episode":1],
                                  ["id":"lantern-fixture-series:2:1","title":"Second season","season":2,"episode":1]]]]
            case let url where url.hasPrefix("/meta/"):
                json = ["meta":self.movie]
            case let url where url.hasPrefix("/stream/"):
                json = ["streams":[["name":"2160p","title":"First source","url":self.base + "/missing.mp4"],
                                   ["name":"1080p","title":"Second source","url":self.base + "/movie.mkv",
                                    "subtitles":[["lang":"eng","url":self.base + "/english.srt"]]]]]
            case "/movie.mkv", "/movie.m3u8", "/movie.ts":
                let url = Bundle(for: Self.self).resourceURL!.appendingPathComponent("Media" + path)
                media = try? Data(contentsOf: url)
                mime = path.hasSuffix("mkv") ? "video/x-matroska" : path.hasSuffix("ts") ? "video/mp2t" : "application/vnd.apple.mpegurl"
            case "/english.srt":
                mime = "application/x-subrip"
                media = Data("1\n00:00:00,200 --> 00:00:37,000\nLantern subtitle fixture\n".utf8)
            default: status = "404 Not Found"
            }
            var body = media ?? (try! JSONSerialization.data(withJSONObject: json))
            if let range = header.components(separatedBy: "\r\n").first(where: { $0.lowercased().hasPrefix("range: bytes=") }),
               let start = Int(range.dropFirst(13).split(separator: "-", omittingEmptySubsequences: false)[0]),
               start >= 0, start < body.count {
                let end = min(Int(range.components(separatedBy:"-").last ?? "") ?? body.count - 1, body.count - 1)
                if end >= start {
                    extra = "Content-Range: bytes \(start)-\(end)/\(body.count)\r\n"
                    body = body.subdata(in: start..<end+1); status = "206 Partial Content"
                }
            }
            let response = "HTTP/1.1 \(status)\r\nContent-Type: \(mime)\r\nAccept-Ranges: bytes\r\n\(extra)Content-Length: \(body.count)\r\nConnection: close\r\n\r\n"
            connection.send(content: Data(response.utf8) + body, completion: .contentProcessed { _ in connection.cancel() })
        }
    }
}
