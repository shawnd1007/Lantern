import XCTest
@testable import NuvioTV

/// YouTube's visionOS client is refused without a visitor ID, so the trailer resolver reads
/// one from Innertube responses (`/youtubei/v1/visitor_id`, or a refused player response).
final class YouTubeTrailerVisitorDataTests: XCTestCase {
    func testNativeConfigurationRejectsEmptyOrMalformedInput() {
        for value in [nil, "", " \n ", "one&two", "one\ntwo"] as [String?] {
            XCTAssertNil(YouTubeTrailerResolver.validatedInnertubeKey(value))
        }
        XCTAssertEqual(YouTubeTrailerResolver.validatedInnertubeKey(" fixture_1-2\n"), "fixture_1-2")
    }

    func testMissingConfigurationMakesNoNativeRequestsForFullTrailerOrPreview() async {
        let session = fixtureSession()
        defer { session.invalidateAndCancel() }
        let resolver = YouTubeTrailerResolver(backendBaseURLProvider: { nil }, session: session)
        let videoID = "offline1234"
        XCTAssertTrue(YouTubeTrailerResolver.isYouTubeVideoId(videoID))
        let full = await resolver.resolve(youtubeVideoId: videoID, title: nil, year: nil)
        let preview = await resolver.resolvePreview(youtubeVideoId: videoID, title: nil, year: nil)
        XCTAssertNil(full)
        XCTAssertNil(preview)
    }

    func testConfiguredBackendStillResolvesFullTrailerAndPreviewWithoutNativeKey() async {
        let session = fixtureSession()
        defer { session.invalidateAndCancel() }
        let resolver = YouTubeTrailerResolver(
            backendBaseURLProvider: { URL(string: "https://trailers.invalid") }, session: session
        )
        let full = await resolver.resolve(youtubeVideoId: "offline1234", title: nil, year: nil)
        let preview = await resolver.resolvePreview(youtubeVideoId: "offline1234", title: nil, year: nil)
        XCTAssertEqual(full?.videoUrl, "https://media.invalid/sample.mp4")
        XCTAssertEqual(preview?.videoUrl, "https://media.invalid/sample.mp4")
    }

    private func fixtureSession() -> URLSession {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [TrailerBackendFixture.self]
        return URLSession(configuration: configuration)
    }

    func testVisitorDataIsReadFromResponseContext() {
        let response: [String: Any] = [
            "responseContext": [
                "visitorData": "CgtVaXRvcklkMTIzKOWs",
                "serviceTrackingParams": []
            ],
            "playabilityStatus": ["status": "LOGIN_REQUIRED"]
        ]
        XCTAssertEqual(YouTubeTrailerResolver.visitorData(in: response), "CgtVaXRvcklkMTIzKOWs")
    }

    func testSurroundingWhitespaceIsTrimmed() {
        let response: [String: Any] = ["responseContext": ["visitorData": "  CgtVaXRvcklk\n"]]
        XCTAssertEqual(YouTubeTrailerResolver.visitorData(in: response), "CgtVaXRvcklk")
    }

    func testMissingOrEmptyVisitorDataGivesNil() {
        XCTAssertNil(YouTubeTrailerResolver.visitorData(in: [:]))
        XCTAssertNil(YouTubeTrailerResolver.visitorData(in: ["responseContext": [:]]))
        XCTAssertNil(YouTubeTrailerResolver.visitorData(in: ["responseContext": ["visitorData": "   "]]))
        XCTAssertNil(YouTubeTrailerResolver.visitorData(in: ["responseContext": ["visitorData": 42]]))
        XCTAssertNil(YouTubeTrailerResolver.visitorData(in: ["visitorData": "CgtVaXRvcklk"]))
    }
}

private final class TrailerBackendFixture: URLProtocol {
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func stopLoading() {}

    override func startLoading() {
        guard let url = request.url, url.host == "trailers.invalid", url.path == "/trailer",
              let response = HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: nil) else {
            XCTFail("Unexpected outbound request without native trailer configuration")
            client?.urlProtocol(self, didFailWithError: URLError(.unsupportedURL))
            return
        }
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: Data(#"{"videoUrl":"https://media.invalid/sample.mp4"}"#.utf8))
        client?.urlProtocolDidFinishLoading(self)
    }
}
