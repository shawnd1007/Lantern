import Foundation

/// Add-ons use native HTTPS so compatible manifests and catalogs work without browser CORS.
@objc public final class Transport: NSObject, URLSessionDataDelegate, @unchecked Sendable {
    private var bytes = Data()
    private var redirects = 0
    private let limit = 8 * 1024 * 1024
    private var completion: ((String?, String?) -> Void)?
    private var catalog = false

    private static func isAddonURL(_ url: URL) -> Bool {
        guard url.user == nil, url.password == nil, let host = url.host?.lowercased(), !host.isEmpty else { return false }
        return url.scheme == "https" || (url.scheme == "http" && ["localhost", "127.0.0.1", "::1", "[::1]"].contains(host))
    }

    @objc public static func fetch(_ address: String, post: String?, timeout: Double, completion: @escaping (String?, String?) -> Void) {
        guard address.utf8.count <= 32768,
              address.rangeOfCharacter(from: CharacterSet.whitespacesAndNewlines.union(.controlCharacters)) == nil,
              let url = URL(string: address), isAddonURL(url),
              post == nil || (address == "https://apis.justwatch.com/graphql" && post!.utf8.count <= 32000)
        else {
            completion(nil, "Use an HTTPS URL or a local add-on URL.")
            return
        }

        let operation = Transport()
        operation.catalog = post != nil
        operation.completion = completion
        let config = URLSessionConfiguration.ephemeral
        config.httpShouldSetCookies = false
        config.urlCredentialStorage = nil
        config.timeoutIntervalForResource = min(15, max(0.5, timeout.isFinite ? timeout : 12))
        let session = URLSession(configuration: config, delegate: operation, delegateQueue: nil)
        var request = URLRequest(url: url, timeoutInterval: config.timeoutIntervalForResource)
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        if let post {
            request.httpMethod = "POST"
            request.httpBody = Data(post.utf8)
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        }
        session.dataTask(with: request).resume()
    }

    public func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void) {
        redirects += 1
        let allowed = !catalog && redirects <= 5 && request.url.map(Self.isAddonURL) == true &&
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
        let message = catalog ? "Streaming catalog request failed." : "The add-on did not return a valid response."
        let done = completion
        completion = nil
        session.finishTasksAndInvalidate()
        DispatchQueue.main.async { done?(body, body == nil ? message : nil) }
    }
}
