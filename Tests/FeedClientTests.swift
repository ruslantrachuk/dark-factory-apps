import XCTest

/// Answers every request with the status code and body set on the class.
final class StubProtocol: URLProtocol {
    nonisolated(unsafe) static var status = 200
    nonisolated(unsafe) static var body = Data()
    nonisolated(unsafe) static var lastAuthorization: String?

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func startLoading() {
        Self.lastAuthorization = request.value(forHTTPHeaderField: "Authorization")
        let response = HTTPURLResponse(url: request.url!, statusCode: Self.status, httpVersion: nil, headerFields: nil)!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: Self.body)
        client?.urlProtocolDidFinishLoading(self)
    }
    override func stopLoading() {}
}

final class FeedClientTests: XCTestCase {
    private func client(token: String? = nil) -> FeedClient {
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [StubProtocol.self]
        return FeedClient(url: URL(string: "http://100.64.0.1:8765/status.json")!, token: token,
                          session: URLSession(configuration: config))
    }

    func testTokenGoesAsBearer() async {
        StubProtocol.status = 200
        StubProtocol.body = Data(#"{"version":1,"generated_at":"2026-10-26T19:45:00Z","quota":null,"projects":[]}"#.utf8)
        _ = await client(token: "abc").fetch()
        XCTAssertEqual(StubProtocol.lastAuthorization, "Bearer abc")
        _ = await client().fetch()
        XCTAssertNil(StubProtocol.lastAuthorization)
    }

    func testTokenNeverGoesOverPlainHttpToThePublicInternet() async {
        let client = FeedClient(url: URL(string: "http://feed.example.com/status.json")!, token: "abc")
        guard case let .failure(e) = await client.fetch() else { return XCTFail() }
        XCTAssertEqual(e as? FeedError, .insecureToken)
        XCTAssertEqual((e as? FeedError)?.errorDescription, "Feed token needs https")
    }

    func testTokenTravelsSafely() {
        for ok in ["https://feed.example.com/s", "http://127.0.0.1:8799/s", "http://localhost/s", "http://10.0.0.5/s",
                   "http://172.20.1.1/s", "http://192.168.1.10/s", "http://169.254.0.9/s", "http://mac.local/s",
                   "http://100.64.0.1:8765/s", "http://100.127.255.1/s", "http://[::1]:8799/s"] {
            XCTAssertTrue(tokenTravelsSafely(to: URL(string: ok)!), ok)
        }
        for bad in ["http://feed.example.com/s", "http://h.ts.net/s", "http://8.8.8.8/s", "http://172.32.0.1/s",
                    "http://100.128.0.1/s", "http://100.63.0.1/s", "http://10.0.0.5.evil.com/s", "ftp://10.0.0.5/s"] {
            XCTAssertFalse(tokenTravelsSafely(to: URL(string: bad)!), bad)
        }
    }

    func testUnauthorized() async {
        StubProtocol.status = 401
        StubProtocol.body = Data()
        guard case let .failure(e) = await client(token: "wrong").fetch() else { return XCTFail() }
        XCTAssertEqual(e as? FeedError, .unauthorized(hadToken: true))
        XCTAssertEqual((e as? FeedError)?.errorDescription, "Feed token rejected")
        guard case let .failure(e2) = await client().fetch() else { return XCTFail() }
        XCTAssertEqual(e2 as? FeedError, .unauthorized(hadToken: false))
    }

    func testOK() async throws {
        StubProtocol.status = 200
        StubProtocol.body = Data(#"{"version":1,"generated_at":"2026-10-26T19:45:00Z","quota":null,"projects":[]}"#.utf8)
        let feed = try await client().fetch().get()
        XCTAssertEqual(feed.version, 1)
    }

    func testNotWrittenYet() async {
        StubProtocol.status = 503
        StubProtocol.body = Data()
        guard case let .failure(e) = await client().fetch() else { return XCTFail() }
        XCTAssertEqual(e as? FeedError, .notWrittenYet)
    }

    func testOtherStatus() async {
        StubProtocol.status = 404
        guard case let .failure(e) = await client().fetch() else { return XCTFail() }
        XCTAssertEqual(e as? FeedError, .http(404))
    }

    func testUndecodable() async {
        StubProtocol.status = 200
        StubProtocol.body = Data("<html>".utf8)
        guard case let .failure(e) = await client().fetch() else { return XCTFail() }
        XCTAssertEqual(e as? FeedError, .undecodable)
    }
}
