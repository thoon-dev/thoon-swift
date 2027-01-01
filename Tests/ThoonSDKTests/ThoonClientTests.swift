import CryptoKit
import Foundation
import XCTest
@testable import ThoonCore

final class MockURLProtocol: URLProtocol, @unchecked Sendable {
    private static let lock = NSLock()
    nonisolated(unsafe) private static var _handler: (@Sendable (URLRequest) -> (Int, [String: String], Data))?

    static var handler: (@Sendable (URLRequest) -> (Int, [String: String], Data))? {
        get {
            lock.lock()
            defer { lock.unlock() }
            return _handler
        }
        set {
            lock.lock()
            _handler = newValue
            lock.unlock()
        }
    }

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        guard let handler = Self.handler else { return }
        let (status, headers, data) = handler(request)
        guard let url = request.url,
              let response = HTTPURLResponse(
                  url: url,
                  statusCode: status,
                  httpVersion: "HTTP/1.1",
                  headerFields: headers
              ) else {
            client?.urlProtocol(self, didFailWithError: URLError(.badServerResponse))
            return
        }
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: data)
        client?.urlProtocolDidFinishLoading(self)
    }

    override func stopLoading() {}
}

final class ThoonClientTests: XCTestCase {
    func testUpdateETag426ChangelogDownloadAndReports() async throws {
        let payload = Data("swift-binary".utf8)
        let sha = SHA256.hash(data: payload).map { String(format: "%02x", $0) }.joined()
        let feed = """
        {"version":"1.4.0","notes":"Faster","assets":[{"id":"a1","platform":"macos","arch":"arm64","kind":"full","component":"main","fileName":"app.zip","sha256":"sha256:\(sha)","url":"https://api.thoon.dev/r/a1"}]}
        """
        let changelogJSON = """
        {"channel":"stable","releases":[{"id":"r1","version":"1.4.0","url":"https://thoon.dev/r1"},{"id":"r2","version":"1.3.0","url":"javascript:alert(1)"}],"nextCursor":"cur_2"}
        """
        MockURLProtocol.handler = { req in
            let path = req.url?.path ?? ""
            if path.hasSuffix("/generic.json") {
                if req.value(forHTTPHeaderField: "If-None-Match") == "\"v1\"" {
                    return (304, ["ETag": "\"v1\"", "X-Thoon-Offered": "1"], Data())
                }
                return (
                    200,
                    [
                        "ETag": "\"v1\"",
                        "X-Thoon-Min-Version": "1.2.0",
                        "X-Thoon-Skew-Status": "behind",
                        "X-Thoon-Offered": "1",
                    ],
                    Data(feed.utf8)
                )
            }
            if path.hasSuffix("/changelog.json") {
                return (200, [:], Data(changelogJSON.utf8))
            }
            if path == "/r/a1" {
                return (200, [:], payload)
            }
            return (202, [:], Data(#"{"accepted":true}"#.utf8))
        }

        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [MockURLProtocol.self]
        let session = URLSession(configuration: config)
        let client = try ThoonClient(
            options: ThoonOptions(
                org: "acme",
                project: "mac",
                channel: "stable",
                currentVersion: "1.3.0",
                platform: "macos",
                arch: "arm64",
                deviceId: "dev-1"
            ),
            session: session
        )

        let check = try await client.checkUpdate()
        guard case let .available(release, asset, skew, etag) = check else {
            return XCTFail("Expected available update")
        }
        XCTAssertEqual(release.version, "1.4.0")
        XCTAssertEqual(etag, "\"v1\"")
        XCTAssertEqual(skew?.minVersion, "1.2.0")
        XCTAssertEqual(skew?.offered, true)

        let notModified = try await client.checkUpdate()
        guard case .notModified = notModified else {
            return XCTFail("Expected 304 notModified")
        }

        let downloaded = try await client.downloadVerified(asset: try XCTUnwrap(asset))
        XCTAssertEqual(downloaded, payload)

        let cl = try await client.changelog(since: "1.0.0+1", limit: 5, cursor: "c1")
        XCTAssertEqual(cl.nextCursor, "cur_2")
        XCTAssertEqual(cl.releases.first?.url, "https://thoon.dev/r1")
        XCTAssertNil(cl.releases.last?.url)

        try await client.reportStart(rollbackFromVersion: "1.2.0", rebootReason: "ota_rollback")
        try await client.reportCrash(ThoonCrashReport(errorType: "fatal", message: "boom"))
    }
}
