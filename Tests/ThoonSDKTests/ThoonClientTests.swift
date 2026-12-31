import CryptoKit
import Foundation
import XCTest
@testable import ThoonCore

final class MockURLProtocol: URLProtocol {
    static var handler: ((URLRequest) -> (Int, [String: String], Data))?

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        guard let handler = Self.handler else { return }
        let (status, headers, data) = handler(request)
        let response = HTTPURLResponse(
            url: request.url!,
            statusCode: status,
            httpVersion: "HTTP/1.1",
            headerFields: headers
        )!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: data)
        client?.urlProtocolDidFinishLoading(self)
    }

    override func stopLoading() {}
}

final class ThoonClientTests: XCTestCase {
    func testUpdateDownloadAndReports() async throws {
        let payload = Data("swift-binary".utf8)
        let sha = SHA256.hash(data: payload).map { String(format: "%02x", $0) }.joined()
        let feed = """
        {"version":"1.4.0","notes":"Faster","assets":[{"id":"a1","platform":"darwin","arch":"aarch64","kind":"full","component":"main","fileName":"app.zip","sha256":"\(sha)","url":"https://api.thoon.dev/r/a1"}]}
        """
        MockURLProtocol.handler = { req in
            let path = req.url?.path ?? ""
            if path.hasSuffix("/generic.json") {
                return (
                    200,
                    ["X-Thoon-Min-Version": "1.2.0", "X-Thoon-Skew-Status": "behind"],
                    Data(feed.utf8)
                )
            }
            if path == "/r/a1" {
                return (200, [:], payload)
            }
            return (202, [:], Data(#"{"accepted":true}"#.utf8))
        }

        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [MockURLProtocol.self]
        let session = URLSession(configuration: config)
        let client = ThoonClient(
            options: ThoonOptions(
                org: "acme",
                project: "mac",
                channel: "stable",
                currentVersion: "1.3.0",
                platform: "darwin",
                arch: "aarch64",
                deviceId: "dev-1"
            ),
            session: session
        )

        let check = try await client.checkUpdate()
        guard case let .available(release, asset, skew) = check else {
            return XCTFail("Expected available update")
        }
        XCTAssertEqual(release.version, "1.4.0")
        XCTAssertEqual(skew?.minVersion, "1.2.0")
        let downloaded = try await client.downloadVerified(asset: try XCTUnwrap(asset))
        XCTAssertEqual(downloaded, payload)
        try await client.reportStart()
        try await client.reportCrash(ThoonCrashReport(errorType: "fatal", message: "boom", signature: "sig"))
    }
}
