import Foundation
import Network

/// A stable loopback origin keeps Web Storage, ES modules, and Web Crypto working across launches.
@objc public final class LocalSite: NSObject {
    static let origin = "http://127.0.0.1:39482"
    private let queue = DispatchQueue(label: "org.lanternplayer.tvos.assets")
    private var listener: NWListener?
    private let web = Bundle.main.resourceURL!.appendingPathComponent("Fire/web")

    @objc public func start(_ completion: @escaping (URL?, String?) -> Void) {
        do {
            let params = NWParameters.tcp
            params.requiredLocalEndpoint = .hostPort(host: "127.0.0.1", port: 39482)
            let server = try NWListener(using: params)
            listener = server
            server.newConnectionHandler = { [weak self] connection in self?.accept(connection) }
            server.stateUpdateHandler = { state in
                switch state {
                case .ready: DispatchQueue.main.async { completion(URL(string: Self.origin + "/"), nil) }
                case .failed: DispatchQueue.main.async { completion(nil, "The local Lantern interface could not start.") }
                default: break
                }
            }
            server.start(queue: queue)
        } catch { completion(nil, "The local Lantern interface could not start.") }
    }

    private func accept(_ connection: NWConnection) {
        connection.start(queue: queue)
        queue.asyncAfter(deadline: .now() + 10) { connection.cancel() }
        func read(_ prefix: Data) {
            connection.receive(minimumIncompleteLength: 1, maximumLength: 8192) { data, _, done, error in
                let bytes = prefix + (data ?? Data())
                guard bytes.count <= 16384, error == nil else { connection.cancel(); return }
                guard let header = String(data: bytes, encoding: .utf8), header.contains("\r\n\r\n") else {
                    if done { connection.cancel() } else { read(bytes) }
                    return
                }
                let fields = header.components(separatedBy: "\r\n")
                let parts = fields[0].split(separator: " ")
                guard parts.count == 3, parts[0] == "GET", fields.contains(where: {
                    $0.lowercased() == "host: 127.0.0.1:39482"
                }) else { connection.cancel(); return }
                let path = String(parts[1]).components(separatedBy: "?")[0]
                let result = self.asset(path)
                let body = result?.0 ?? Data()
                let status = result == nil ? "404 Not Found" : "200 OK"
                let csp = "default-src 'self'; script-src 'self'; style-src 'self' 'unsafe-inline'; img-src 'self' https: data: blob:; connect-src 'self' https:; media-src https: blob:; worker-src 'self' blob:; object-src 'none'; frame-src 'none'; base-uri 'none'; form-action 'self'; frame-ancestors 'none'"
                let head = "HTTP/1.1 \(status)\r\nContent-Type: \(result?.1 ?? "text/plain")\r\nContent-Length: \(body.count)\r\nContent-Security-Policy: \(csp)\r\nCache-Control: no-store\r\nX-Content-Type-Options: nosniff\r\nConnection: close\r\n\r\n"
                connection.send(content: Data(head.utf8) + body, completion: .contentProcessed { _ in connection.cancel() })
            }
        }
        read(Data())
    }

    private func asset(_ path: String) -> (Data, String)? {
        if path == "/" {
            guard var html = try? String(contentsOf: web.appendingPathComponent("index.html"), encoding: .utf8) else { return nil }
            html = html.replacingOccurrences(of: "<script type=\"module\"", with: "<script src=\"/catalog.js\"></script><script src=\"/bridge.js\"></script><script type=\"module\"")
            html = html.replacingOccurrences(of: "</head>", with: "<link rel=\"stylesheet\" href=\"/apple-tv.css\"></head>")
            return (Data(html.utf8), "text/html; charset=utf-8")
        }
        guard path == "/apple-tv.css" || path == "/bridge.js" || path == "/catalog.js" || path == "/favicon.svg" ||
                path.range(of: #"^/assets/[A-Za-z0-9_-]+\.(js|css)$"#, options: .regularExpression) != nil else { return nil }
        let native = path == "/bridge.js" || path == "/apple-tv.css"
        let file = (native ? Bundle.main.resourceURL! : web).appendingPathComponent(String(path.dropFirst()))
        guard let data = try? Data(contentsOf: file) else { return nil }
        let types = ["js": "text/javascript", "css": "text/css", "svg": "image/svg+xml"]
        return (data, types[file.pathExtension] ?? "application/octet-stream")
    }
}
