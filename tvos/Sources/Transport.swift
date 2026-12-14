import Foundation

/// Native fetch for add-ons without browser CORS, and the single regional catalog POST.
@objc public final class Transport: NSObject, URLSessionDataDelegate, @unchecked Sendable {
    private var bytes = Data()
    private var redirects = 0
    private let limit = 8 * 1024 * 1024
    private var callback: ((String?, String?) -> Void)?
    private var session: URLSession?
    private var allowRedirects = true

    static func allowed(_ url: URL) -> Bool {
        guard url.user == nil, url.password == nil, let host = url.host, !host.isEmpty else { return false }
        return url.scheme == "https" || (url.scheme == "http" && ["localhost", "127.0.0.1", "[::1]"].contains(host))
    }

    @objc public static func fetch(_ string: String, post: String?, timeout: Double, completion: @escaping (String?, String?) -> Void) {
        guard string.utf8.count <= 32768, let url = URL(string: string), Self.allowed(url),
              post == nil || (string == "https://apis.justwatch.com/graphql" && post!.utf8.count < 32000) else {
            completion(nil, "Invalid catalog or add-on URL."); return
        }
        let operation = Transport()
        operation.allowRedirects = post == nil
        operation.callback = completion
        let config = URLSessionConfiguration.ephemeral
        config.httpShouldSetCookies = false
        config.urlCredentialStorage = nil
        config.timeoutIntervalForResource = min(15, max(0.5, timeout))
        let session = URLSession(configuration: config, delegate: operation, delegateQueue: nil)
        operation.session = session
        var request = URLRequest(url: url, timeoutInterval: config.timeoutIntervalForResource)
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        if let post {
            request.httpMethod = "POST"
            request.httpBody = Data(post.utf8)
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        }
        session.dataTask(with: request).resume()
    }

    /// Only user-entered HTTPS PUT destinations receive exports. Never forward backup bodies on redirects.
    @objc public static func upload(_ backup: String, to destination: String, completion: @escaping (Bool) -> Void) {
        guard let url = URL(string: destination), allowed(url), url.scheme == "https",
              backup.utf8.count <= 8 * 1024 * 1024 else { completion(false); return }
        let operation = Transport()
        operation.allowRedirects = false
        operation.callback = { _, error in completion(error == nil) }
        let config = URLSessionConfiguration.ephemeral
        config.timeoutIntervalForResource = 15
        config.httpShouldSetCookies = false
        config.urlCredentialStorage = nil
        let session = URLSession(configuration: config, delegate: operation, delegateQueue: nil)
        operation.session = session
        var request = URLRequest(url: url)
        request.httpMethod = "PUT"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        session.uploadTask(with: request, from: Data(backup.utf8)).resume()
    }

    public func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void) {
        redirects += 1
        let allowed = allowRedirects && redirects <= 5 && request.url.map(Self.allowed) == true &&
            (response.url?.scheme != "https" || request.url?.scheme == "https")
        completionHandler(allowed ? request : nil)
    }

    public func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive response: URLResponse,
                    completionHandler: @escaping (URLSession.ResponseDisposition) -> Void) {
        guard let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode),
              response.expectedContentLength <= limit else { completionHandler(.cancel); return }
        completionHandler(.allow)
    }

    public func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive data: Data) {
        if bytes.count + data.count <= limit { bytes.append(data) } else { dataTask.cancel() }
    }

    public func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        let body = error == nil ? String(data: bytes, encoding: .utf8) : nil
        let done = callback
        callback = nil
        session.finishTasksAndInvalidate()
        self.session = nil
        DispatchQueue.main.async { done?(body, body == nil ? "The add-on or catalog did not return a valid response." : nil) }
    }
}
