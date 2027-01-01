#if canImport(CryptoKit)
import CryptoKit
#endif
import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif
import XCTest
@testable import ThoonCore
#if os(macOS)
import ThoonSparkle
#endif
#if canImport(SwiftUI) && canImport(Combine)
import ThoonSwiftUI
#endif

private func readRequestBody(_ req: URLRequest) -> Data {
    if let body = req.httpBody, !body.isEmpty {
        return body
    }
    guard let stream = req.httpBodyStream else { return Data() }
    stream.open()
    defer { stream.close() }
    var out = Data()
    var buffer = [UInt8](repeating: 0, count: 4096)
    while stream.hasBytesAvailable {
        let count = stream.read(&buffer, maxLength: buffer.count)
        if count <= 0 { break }
        out.append(buffer, count: count)
    }
    return out
}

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

final class TestRecorder: @unchecked Sendable {
    private let lock = NSLock()
    var requests: [(method: String, url: String, headers: [String: String], body: String)] = []

    func add(_ req: URLRequest) {
        let method = req.httpMethod ?? "GET"
        let url = req.url?.absoluteString ?? ""
        let headers = req.allHTTPHeaderFields ?? [:]
        let body = String(decoding: readRequestBody(req), as: UTF8.self)
        lock.lock()
        requests.append((method, url, headers, body))
        lock.unlock()
    }

    func snapshot() -> [(method: String, url: String, headers: [String: String], body: String)] {
        lock.lock()
        defer { lock.unlock() }
        return requests
    }
}

final class ThoonClientTests: XCTestCase {
    private func makeSession() -> URLSession {
        let config = URLSessionConfiguration.ephemeral
        config.httpCookieStorage = nil
        config.urlCache = nil
        config.httpShouldSetCookies = false
        config.protocolClasses = [MockURLProtocol.self]
        return URLSession(configuration: config)
    }

    private func makeClient(
        baseUrl: URL = ThoonOptions.defaultBaseURL,
        deviceId: String? = "dev-1",
        licenseKey: String? = "lic-secret"
    ) throws -> ThoonClient {
        try ThoonClient(
            options: ThoonOptions(
                org: "acme",
                project: "mac",
                channel: "stable",
                currentVersion: "1.3.0",
                platform: "macos",
                arch: "arm64",
                deviceId: deviceId,
                licenseKey: licenseKey,
                baseUrl: baseUrl
            ),
            session: makeSession()
        )
    }

    func testPureSHA256NISTVectors() {
        XCTAssertEqual(
            PureSHA256.hashHex(Data()),
            "e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855"
        )
        XCTAssertEqual(
            PureSHA256.hashHex(Data("abc".utf8)),
            "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad"
        )
        XCTAssertEqual(
            PureSHA256.hashHex(Data("abcdbcdecdefdefgefghfghighijhijkijkljklmklmnlmnomnopnopq".utf8)),
            "248d6a61d20638b8e5c026930c3e6039a33ce45964ff2167f6ecedd419db06c1"
        )
    }

    func testUpdateETag426ChangelogDownloadAndReports() async throws {
        let payload = Data("swift-binary".utf8)
        let sha = ThoonClient.sha256Hex(payload)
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
                if req.value(forHTTPHeaderField: "If-None-Match") == "\"cl-1\"" {
                    return (304, ["ETag": "\"cl-1\""], Data())
                }
                return (200, ["ETag": "\"cl-1\""], Data(changelogJSON.utf8))
            }
            if path == "/r/a1" {
                return (200, [:], payload)
            }
            return (202, [:], Data(#"{"accepted":true}"#.utf8))
        }

        let client = try makeClient()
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
        XCTAssertFalse(cl.notModified)

        let cl304 = try await client.changelog(since: "1.0.0+1", limit: 5, cursor: "c1")
        XCTAssertTrue(cl304.notModified)
        XCTAssertEqual(cl304.etag, "\"cl-1\"")

        try await client.reportStart(rollbackFromVersion: "1.2.0", rebootReason: "ota_rollback")
        try await client.reportCrash(ThoonCrashReport(errorType: "fatal", message: "boom"))
    }

    func test204UpToDateAnd426AndMalformed426() async throws {
        let client = try makeClient()

        MockURLProtocol.handler = { _ in
            (204, ["X-Thoon-Min-Version": "1.0.0, 1.0.0", "X-Thoon-Offered": "0, 0"], Data())
        }
        let upToDate = try await client.checkUpdate()
        guard case let .upToDate(skew, _) = upToDate else {
            return XCTFail("Expected upToDate")
        }
        XCTAssertEqual(skew?.minVersion, "1.0.0")
        XCTAssertEqual(skew?.offered, false)

        MockURLProtocol.handler = { _ in
            let body = #"{"error":{"details":{"minimumVersion":"2.0.0","latestVersion":"2.3.0","notes":"Reinstall"}}}"#
            return (426, ["X-Thoon-Min-Version": "2.0.0, 2.0.0", "X-Thoon-Offered": "1, 1"], Data(body.utf8))
        }
        let manual = try await client.checkUpdate()
        guard case let .manualUpdateRequired(details, mSkew) = manual else {
            return XCTFail("Expected manualUpdateRequired")
        }
        XCTAssertEqual(details?.minimumVersion, "2.0.0")
        XCTAssertEqual(details?.latestVersion, "2.3.0")
        XCTAssertEqual(details?.notes, "Reinstall")
        XCTAssertEqual(mSkew?.minVersion, "2.0.0")
        XCTAssertEqual(mSkew?.offered, true)

        MockURLProtocol.handler = { _ in
            (426, [:], Data("not-json".utf8))
        }
        let malformed = try await client.checkUpdate()
        guard case let .manualUpdateRequired(mDetails, _) = malformed else {
            return XCTFail("Expected manualUpdateRequired on malformed 426")
        }
        XCTAssertNil(mDetails)
    }

    func test429RetryAfterAnd5xx() async throws {
        let client = try makeClient()

        MockURLProtocol.handler = { _ in
            (429, ["Retry-After": "42"], Data("rate limited".utf8))
        }
        do {
            _ = try await client.checkUpdate()
            XCTFail("Expected 429 error")
        } catch let ThoonError.httpStatus(code, body, retryAfter) {
            XCTAssertEqual(code, 429)
            XCTAssertEqual(body, "rate limited")
            XCTAssertEqual(retryAfter, 42)
        }

        // HTTP-date Retry-After
        let futureDate = Date().addingTimeInterval(120)
        let fmt = DateFormatter()
        fmt.locale = Locale(identifier: "en_US_POSIX")
        fmt.timeZone = TimeZone(secondsFromGMT: 0)
        fmt.dateFormat = "EEE, dd MMM yyyy HH:mm:ss 'GMT'"
        let parsed = ThoonClient.parseRetryAfter(fmt.string(from: futureDate), now: Date())
        XCTAssertNotNil(parsed)
        XCTAssertGreaterThan(parsed ?? 0, 100)

        MockURLProtocol.handler = { _ in
            (503, [:], Data("unavailable".utf8))
        }
        do {
            _ = try await client.checkUpdate()
            XCTFail("Expected 503 error")
        } catch let ThoonError.httpStatus(code, _, _) {
            XCTAssertEqual(code, 503)
        }
    }

    func testRedirectSecurity() async throws {
        let recorder = TestRecorder()
        let client = try makeClient()

        // Cross-origin 2-hop (A -> B -> B2) strips sensitive headers permanently
        MockURLProtocol.handler = { req in
            recorder.add(req)
            let host = req.url?.host ?? ""
            if host == "api.thoon.dev" {
                return (302, ["Location": "https://cdn.example.com/hop1"], Data())
            }
            if req.url?.path == "/hop1" {
                return (302, ["Location": "https://cdn.example.com/hop2"], Data())
            }
            return (204, [:], Data())
        }
        let res = try await client.checkUpdate()
        guard case .upToDate = res else { return XCTFail("Expected 204 after redirect") }
        let reqs = recorder.snapshot()
        XCTAssertEqual(reqs.count, 3)
        XCTAssertEqual(reqs[0].headers["X-License-Key"], "lic-secret")
        XCTAssertNil(reqs[1].headers["X-License-Key"])
        XCTAssertNil(reqs[1].headers["X-Device-Id"])
        XCTAssertNil(reqs[2].headers["X-License-Key"])
        XCTAssertNil(reqs[2].headers["X-Device-Id"])

        // 5 redirects succeed, 6th throws
        MockURLProtocol.handler = { req in
            let path = req.url?.path ?? ""
            if path.hasSuffix("/generic.json") {
                return (302, ["Location": "/hop/1"], Data())
            }
            if path == "/hop/1" { return (302, ["Location": "/hop/2"], Data()) }
            if path == "/hop/2" { return (302, ["Location": "/hop/3"], Data()) }
            if path == "/hop/3" { return (302, ["Location": "/hop/4"], Data()) }
            if path == "/hop/4" { return (302, ["Location": "/hop/5"], Data()) }
            return (204, [:], Data())
        }
        _ = try await client.checkUpdate()

        MockURLProtocol.handler = { req in
            let path = req.url?.path ?? ""
            if path.hasSuffix("/generic.json") {
                return (302, ["Location": "/hop/1"], Data())
            }
            if path == "/hop/1" { return (302, ["Location": "/hop/2"], Data()) }
            if path == "/hop/2" { return (302, ["Location": "/hop/3"], Data()) }
            if path == "/hop/3" { return (302, ["Location": "/hop/4"], Data()) }
            if path == "/hop/4" { return (302, ["Location": "/hop/5"], Data()) }
            if path == "/hop/5" { return (302, ["Location": "/hop/6"], Data()) }
            return (204, [:], Data())
        }
        do {
            _ = try await client.checkUpdate()
            XCTFail("Expected 6th redirect refused")
        } catch ThoonError.redirectRefused {}

        // HTTPS -> HTTP downgrade refused
        MockURLProtocol.handler = { _ in
            (302, ["Location": "http://127.0.0.1/downgrade"], Data())
        }
        do {
            _ = try await client.checkUpdate()
            XCTFail("Expected HTTPS->HTTP downgrade refused")
        } catch ThoonError.redirectRefused {}

        // Non-HTTP(S) scheme refused
        MockURLProtocol.handler = { _ in
            (302, ["Location": "file:///etc/passwd"], Data())
        }
        do {
            _ = try await client.checkUpdate()
            XCTFail("Expected non-HTTP(S) redirect refused")
        } catch ThoonError.redirectRefused {}

        // Userinfo redirect refused
        MockURLProtocol.handler = { _ in
            (302, ["Location": "https://user:pass@cdn.example.com/a"], Data())
        }
        do {
            _ = try await client.checkUpdate()
            XCTFail("Expected userinfo redirect refused")
        } catch ThoonError.redirectRefused {}

        // Loopback HTTP -> remote HTTP refused
        let loopbackClient = try makeClient(baseUrl: URL(string: "http://127.0.0.1:8080")!)
        MockURLProtocol.handler = { _ in
            (302, ["Location": "http://evil.example/steal"], Data())
        }
        do {
            _ = try await loopbackClient.checkUpdate()
            XCTFail("Expected loopback->remote HTTP redirect refused")
        } catch ThoonError.redirectRefused {}
    }

    func testPostRedirectMethods() async throws {
        let client = try makeClient()

        // 302 switches POST -> GET and drops body
        let rec302 = TestRecorder()
        MockURLProtocol.handler = { req in
            rec302.add(req)
            if req.url?.path.hasSuffix("/boot-ok") == true {
                return (302, ["Location": "https://api.thoon.dev/final"], Data())
            }
            return (202, [:], Data(#"{"accepted":true}"#.utf8))
        }
        try await client.reportStart()
        let snap302 = rec302.snapshot()
        XCTAssertEqual(snap302.count, 2)
        XCTAssertEqual(snap302[0].method, "POST")
        XCTAssertEqual(snap302[1].method, "GET")
        XCTAssertTrue(snap302[1].body.isEmpty)

        // 307 preserves POST and body
        let rec307 = TestRecorder()
        MockURLProtocol.handler = { req in
            rec307.add(req)
            if req.url?.path.hasSuffix("/boot-ok") == true {
                return (307, ["Location": "https://api.thoon.dev/final307"], Data())
            }
            return (202, [:], Data(#"{"accepted":true}"#.utf8))
        }
        try await client.reportStart()
        let snap307 = rec307.snapshot()
        XCTAssertEqual(snap307.count, 2)
        XCTAssertEqual(snap307[0].method, "POST")
        XCTAssertEqual(snap307[1].method, "POST")
        XCTAssertTrue(snap307[1].body.contains("1.3.0"))
    }

    func testZeroTelemetry202And204AutoDisable() async throws {
        let rec202 = TestRecorder()
        let client202 = try makeClient()
        MockURLProtocol.handler = { req in
            rec202.add(req)
            return (202, [:], Data(#"{"accepted":false,"reason":"zero_telemetry"}"#.utf8))
        }
        try await client202.reportStart()
        try await client202.reportCrash(ThoonCrashReport(errorType: "e", message: "m"))
        XCTAssertEqual(rec202.snapshot().count, 1)

        let rec204 = TestRecorder()
        let client204 = try makeClient()
        MockURLProtocol.handler = { req in
            rec204.add(req)
            return (204, [:], Data())
        }
        try await client204.reportCrash(ThoonCrashReport(errorType: "e", message: "m"))
        try await client204.reportStart()
        XCTAssertEqual(rec204.snapshot().count, 1)
    }

    func testDownloadChecksumMismatchAndTempCleanup() async throws {
        let client = try makeClient()
        MockURLProtocol.handler = { _ in
            (200, [:], Data("corrupted-bytes".utf8))
        }
        let wrongSha = String(repeating: "a", count: 64)
        let asset = ThoonAsset(
            id: "a1",
            platform: "darwin",
            arch: "aarch64",
            kind: "full",
            component: "main",
            fileName: "app.zip",
            sizeBytes: nil,
            sha256: wrongSha,
            url: "https://api.thoon.dev/r/a1"
        )
        let tmpDir = FileManager.default.temporaryDirectory.appendingPathComponent("thoon-test-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: tmpDir) }
        let dest = tmpDir.appendingPathComponent("app.zip")
        do {
            _ = try await client.downloadVerified(asset: asset, to: dest)
            XCTFail("Expected checksumMismatch")
        } catch ThoonError.checksumMismatch {}
        XCTAssertFalse(FileManager.default.fileExists(atPath: dest.path))
    }

    func testSelectAssetFallbacks() {
        let cliUniversal = ThoonAsset(
            id: "cli",
            platform: "any",
            arch: "universal",
            kind: "full",
            component: "cli",
            fileName: "cli.tar.gz",
            sizeBytes: nil,
            sha256: nil,
            url: "https://api.thoon.dev/cli"
        )
        let mainUniversal = ThoonAsset(
            id: "u",
            platform: "darwin",
            arch: "universal",
            kind: "full",
            component: "main",
            fileName: "app-u.zip",
            sizeBytes: nil,
            sha256: nil,
            url: "https://api.thoon.dev/u"
        )
        let mainExact = ThoonAsset(
            id: "arm",
            platform: "macos",
            arch: "arm64",
            kind: "full",
            component: "main",
            fileName: "app-arm.zip",
            sizeBytes: nil,
            sha256: nil,
            url: "https://api.thoon.dev/arm"
        )
        XCTAssertEqual(ThoonClient.selectAsset([cliUniversal, mainUniversal, mainExact], platform: "darwin", arch: "aarch64")?.id, "arm")
        XCTAssertEqual(ThoonClient.selectAsset([cliUniversal, mainUniversal], platform: "darwin", arch: "x86_64")?.id, "u")
        XCTAssertEqual(ThoonClient.selectAsset([cliUniversal], platform: "linux", arch: "x86_64")?.id, "cli")
    }

    func testCrashPIIScrubbing() async throws {
        let rec = TestRecorder()
        let client = try makeClient()
        MockURLProtocol.handler = { req in
            rec.add(req)
            return (202, [:], Data(#"{"accepted":true}"#.utf8))
        }
        try await client.reportCrash(ThoonCrashReport(
            errorType: "Crash",
            message: "Failed for alice@example.com with Bearer secret_tok_123 at /Users/alice/app/main.swift",
            stack: "at /home/bob/src/app.swift\nat C:\\Users\\carol\\app.cs"
        ))
        let body = try XCTUnwrap(rec.snapshot().first?.body)
        XCTAssertFalse(body.contains("alice@example.com"))
        XCTAssertFalse(body.contains("secret_tok_123"))
        XCTAssertFalse(body.contains("/Users/alice/"))
        XCTAssertFalse(body.contains("/home/bob/"))
        XCTAssertFalse(body.contains("carol"))
        XCTAssertTrue(body.contains("[REDACTED]"))
        XCTAssertTrue(body.contains("[REDACTED_EMAIL]"))
    }
}
