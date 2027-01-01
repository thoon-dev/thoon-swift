#if canImport(CryptoKit)
import CryptoKit
#endif
import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif
@testable import ThoonCore
#if os(macOS)
import ThoonSparkle
#endif
#if canImport(SwiftUI) && canImport(Combine)
import ThoonSwiftUI
#endif

enum SmokeError: Error, CustomStringConvertible {
    case assertionFailed(String)
    var description: String {
        switch self {
        case let .assertionFailed(msg): return msg
        }
    }
}

func expect(_ condition: @autoclosure () -> Bool, _ message: String) throws {
    if !condition() {
        throw SmokeError.assertionFailed(message)
    }
}

func readBody(_ req: URLRequest) -> Data {
    if let body = req.httpBody, !body.isEmpty {
        return body
    }
    guard let stream = req.httpBodyStream else { return Data() }
    stream.open()
    defer { stream.close() }
    var bodyData = Data()
    var buffer = [UInt8](repeating: 0, count: 4096)
    while stream.hasBytesAvailable {
        let read = stream.read(&buffer, maxLength: buffer.count)
        if read <= 0 { break }
        bodyData.append(buffer, count: read)
    }
    return bodyData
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

final class Recorder: @unchecked Sendable {
    private let lock = NSLock()
    var paths: [String] = []
    var feedQuery = ""
    var changelogQuery = ""
    var downloadSentSensitiveHeader = false
    var sawStartRollback = false
    var lastCrashBody = ""
    var requestCount = 0
    var mode = "normal"

    func record(_ block: (Recorder) -> Void) {
        lock.lock()
        defer { lock.unlock() }
        block(self)
    }

    func snapshot() -> (paths: [String], feedQuery: String, changelogQuery: String, downloadSentSensitiveHeader: Bool, sawStartRollback: Bool, lastCrashBody: String, requestCount: Int) {
        lock.lock()
        defer { lock.unlock() }
        return (paths, feedQuery, changelogQuery, downloadSentSensitiveHeader, sawStartRollback, lastCrashBody, requestCount)
    }

    func setMode(_ newMode: String) {
        lock.lock()
        mode = newMode
        lock.unlock()
    }

    func getMode() -> String {
        lock.lock()
        defer { lock.unlock() }
        return mode
    }
}

#if os(macOS)
@MainActor
final class MockSparkleDriver: ThoonSparkleFeedDriver {
    var feedURL: URL?
    var didCheckInBackground = false

    func setFeedURL(_ url: URL?) {
        feedURL = url
    }

    func checkForUpdatesInBackground() {
        didCheckInBackground = true
    }
}
#endif

@main
struct ThoonSmokeTest {
    static func main() async throws {
        // 0. Pure-Swift FIPS 180-4 SHA-256 NIST vectors
        try expect(
            PureSHA256.hashHex(Data()) == "e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855",
            "PureSHA256 empty vector"
        )
        try expect(
            PureSHA256.hashHex(Data("abc".utf8)) == "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad",
            "PureSHA256 abc vector"
        )
        try expect(
            PureSHA256.hashHex(Data("abcdbcdecdefdefgefghfghighijhijkijkljklmklmnlmnomnopnopq".utf8))
                == "248d6a61d20638b8e5c026930c3e6039a33ce45964ff2167f6ecedd419db06c1",
            "PureSHA256 448-bit vector"
        )

        // 1. Verify validation & normalization
        do {
            _ = try ThoonClient(options: ThoonOptions(org: "  ", project: "mac", currentVersion: "1.0.0"))
            throw SmokeError.assertionFailed("expected blank org to throw")
        } catch ThoonError.invalidConfiguration {}

        do {
            _ = try ThoonClient(
                options: ThoonOptions(
                    org: "acme",
                    project: "mac",
                    currentVersion: "1.0.0",
                    baseUrl: URL(string: "http://insecure.example.com")!
                )
            )
            throw SmokeError.assertionFailed("expected non-loopback http baseUrl to throw")
        } catch ThoonError.untrustedUrl {}

        try expect(ThoonClient.normalizePlatform("macos") == "darwin", "normalizePlatform macos")
        try expect(ThoonClient.normalizeArch("arm64e") == "aarch64", "normalizeArch arm64e")
        try expect(ThoonClient.normalizeArch("x64") == "x86_64", "normalizeArch x64")

        // 2. Verify ThoonCore update check, ETag/304, 426, 429, 204, changelog, downloadVerified(to:), redirects, PII scrubbing, and reports.
        let payload = Data("swift-smoke-binary".utf8)
        let digest = ThoonClient.sha256Hex(payload)
        let feedJSON = """
        {"version":"2.1.0","releaseId":"rel_1","channel":"stable","notes":"Faster","critical":true,"assets":[{"id":"a1","platform":"macos","arch":"arm64","kind":"full","component":"main","fileName":"app.zip","sha256":"sha256:\(digest)","url":"https://api.thoon.dev/r/a1"}]}
        """
        let changelogJSON = """
        {"channel":"stable","releases":[{"id":"r1","version":"2.1.0","notes":"Faster","url":"https://thoon.dev/r1"},{"id":"r2","version":"2.0.0","url":"javascript:alert(1)"}],"nextCursor":"cur_2"}
        """
        let manual426JSON = """
        {"error":{"code":"MANUAL_UPDATE_REQUIRED","message":"Upgrade","details":{"minimumVersion":"2.0.0","latestVersion":"2.5.0","notes":"Reinstall"}}}
        """

        let recorder = Recorder()
        MockURLProtocol.handler = { req in
            let path = req.url?.path ?? ""
            let mode = recorder.getMode()
            recorder.record {
                $0.paths.append(path)
                $0.requestCount += 1
            }

            if path.hasSuffix("/generic.json") {
                recorder.record { $0.feedQuery = req.url?.query ?? "" }
                if mode == "204" {
                    return (204, ["X-Thoon-Min-Version": "1.5.0, 1.5.0", "X-Thoon-Offered": "0, 0"], Data())
                }
                if mode == "426" {
                    return (
                        426,
                        ["X-Thoon-Min-Version": "2.0.0, 2.0.0", "X-Thoon-Offered": "0, 0"],
                        Data(manual426JSON.utf8)
                    )
                }
                if mode == "429" {
                    return (429, ["Retry-After": "17"], Data("slow down".utf8))
                }
                if mode == "downgrade" {
                    return (302, ["Location": "http://127.0.0.1/downgrade"], Data())
                }
                if mode == "userinfo" {
                    return (302, ["Location": "https://u:p@cdn.example.com/a"], Data())
                }
                if mode == "6hops" {
                    return (302, ["Location": "/hop/1"], Data())
                }
                if req.value(forHTTPHeaderField: "If-None-Match") == "\"rel-1\"" && mode == "etag" {
                    return (
                        304,
                        ["ETag": "\"rel-1\"", "X-Thoon-Offered": "1, 1"],
                        Data()
                    )
                }
                return (
                    200,
                    [
                        "ETag": "\"rel-1\"",
                        "X-Thoon-Min-Version": "1.5.0, 1.5.0",
                        "X-Thoon-Skew-Status": "behind, behind",
                        "X-Thoon-Offered": "1, 1",
                    ],
                    Data(feedJSON.utf8)
                )
            }
            if path.hasPrefix("/hop/") {
                let n = Int(path.replacingOccurrences(of: "/hop/", with: "")) ?? 0
                if n < 6 {
                    return (302, ["Location": "/hop/\(n + 1)"], Data())
                }
                return (204, [:], Data())
            }
            if path.hasSuffix("/changelog.json") {
                recorder.record { $0.changelogQuery = req.url?.query ?? "" }
                if req.value(forHTTPHeaderField: "If-None-Match") == "\"cl-1\"" {
                    return (304, ["ETag": "\"cl-1\""], Data())
                }
                return (200, ["ETag": "\"cl-1\""], Data(changelogJSON.utf8))
            }
            if path == "/r/a1" {
                let leaked = req.value(forHTTPHeaderField: "X-Device-Id") != nil
                    || req.value(forHTTPHeaderField: "X-License-Key") != nil
                recorder.record { $0.downloadSentSensitiveHeader = leaked }
                return (200, [:], payload)
            }
            if path.hasSuffix("/boot-ok") {
                let text = String(data: readBody(req), encoding: .utf8) ?? ""
                if text.contains("rollbackFromVersion") {
                    recorder.record { $0.sawStartRollback = true }
                }
            } else if path.hasPrefix("/c/") {
                let text = String(data: readBody(req), encoding: .utf8) ?? ""
                recorder.record { $0.lastCrashBody = text }
            }
            return (202, [:], Data(#"{"accepted":true}"#.utf8))
        }

        let config = URLSessionConfiguration.ephemeral
        config.httpCookieStorage = nil
        config.urlCache = nil
        config.httpShouldSetCookies = false
        config.protocolClasses = [MockURLProtocol.self]
        let session = URLSession(configuration: config)
        let client = try ThoonClient(
            options: ThoonOptions(
                org: "  acme  ",
                project: "  macapp  ",
                channel: "   ",
                currentVersion: "2.0.0+7",
                platform: "macos",
                arch: "arm64",
                deviceId: "dev-1",
                licenseKey: "lic-secret"
            ),
            session: session
        )
        try expect(client.options.org == "acme", "expected trimmed org")
        try expect(client.options.channel == "stable", "expected default stable channel")
        try expect(client.options.platform == "darwin", "expected normalized platform")
        try expect(client.options.arch == "aarch64", "expected normalized arch")

        let check = try await client.checkUpdate()
        guard case let .available(release, asset, skew, etag) = check else {
            throw SmokeError.assertionFailed("expected available update")
        }
        try expect(release.version == "2.1.0", "expected release version 2.1.0")
        try expect(etag == "\"rel-1\"", "expected ETag")
        try expect(skew?.minVersion == "1.5.0", "expected comma-folded skew minVersion 1.5.0")
        try expect(skew?.status == "behind", "expected comma-folded skew status behind")
        try expect(skew?.offered == true, "expected comma-folded offered == true")
        guard let matched = asset else {
            throw SmokeError.assertionFailed("expected matching asset (alias-normalized)")
        }

        // ETag / 304
        recorder.setMode("etag")
        let notModified = try await client.checkUpdate()
        guard case let .notModified(_, nmEtag) = notModified else {
            throw SmokeError.assertionFailed("expected notModified")
        }
        try expect(nmEtag == "\"rel-1\"", "expected 304 ETag")

        // 204 UpToDate
        recorder.setMode("204")
        let upToDate = try await client.checkUpdate()
        guard case let .upToDate(uSkew, _) = upToDate else {
            throw SmokeError.assertionFailed("expected upToDate")
        }
        try expect(uSkew?.offered == false, "expected offered == false on 204")

        // Structured 426
        recorder.setMode("426")
        let manual = try await client.checkUpdate()
        guard case let .manualUpdateRequired(details, _) = manual else {
            throw SmokeError.assertionFailed("expected manualUpdateRequired")
        }
        try expect(details?.minimumVersion == "2.0.0", "expected 426 minimumVersion")
        try expect(details?.latestVersion == "2.5.0", "expected 426 latestVersion")
        try expect(details?.notes == "Reinstall", "expected 426 notes")

        // 429 Retry-After
        recorder.setMode("429")
        do {
            _ = try await client.checkUpdate()
            throw SmokeError.assertionFailed("expected 429 error")
        } catch let ThoonError.httpStatus(code, _, retryAfter) {
            try expect(code == 429, "expected 429 status")
            try expect(retryAfter == 17, "expected retryAfter == 17")
        }

        // Redirect security checks
        for mode in ["downgrade", "userinfo", "6hops"] {
            recorder.setMode(mode)
            do {
                _ = try await client.checkUpdate()
                throw SmokeError.assertionFailed("expected redirectRefused for mode \(mode)")
            } catch ThoonError.redirectRefused {}
        }
        recorder.setMode("normal")

        // Atomic file download
        let tmpDir = FileManager.default.temporaryDirectory.appendingPathComponent("thoon-smoke-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: tmpDir) }
        let destFile = tmpDir.appendingPathComponent("app.zip")
        let writtenURL = try await client.downloadVerified(asset: matched, to: destFile)
        let writtenData = try Data(contentsOf: writtenURL)
        try expect(writtenData == payload, "downloaded file mismatch")

        // Changelog with + encoding, cursor, Safe URL filtering, and 304
        let cl = try await client.changelog(since: "1.0.0+build.7", limit: 10, cursor: "cur_1")
        try expect(cl.nextCursor == "cur_2", "expected changelog nextCursor")
        try expect(cl.releases.count == 2, "expected 2 changelog entries")
        try expect(cl.releases[0].url == "https://thoon.dev/r1", "expected trusted changelog url")
        try expect(cl.releases[1].url == nil, "expected javascript: url dropped")
        let cl304 = try await client.changelog(since: "1.0.0+build.7", limit: 10, cursor: "cur_1")
        try expect(cl304.notModified, "expected changelog 304 notModified")

        // Missing checksum refused before HTTP
        let unhashed = try JSONDecoder().decode(ThoonAsset.self, from: Data(#"""
        {"id":"a1","platform":"darwin","arch":"aarch64","kind":"full","component":"main","fileName":"app.zip","url":"https://api.thoon.dev/r/a1"}
        """#.utf8))
        do {
            _ = try await client.downloadVerified(asset: unhashed)
            throw SmokeError.assertionFailed("expected missing checksum to throw")
        } catch ThoonError.missingChecksum {}

        try await client.reportStart(rollbackFromVersion: "1.9.0", rebootReason: "ota_rollback")
        try await client.reportCrash(ThoonCrashReport(
            errorType: "fatal",
            message: "boom for alice@example.com with Bearer tok123 at /Users/alice/app.swift"
        ))

        let snap = recorder.snapshot()
        try expect(snap.feedQuery.contains("currentVersion=2.0.0%2B7"), "expected encoded + in feed: \(snap.feedQuery)")
        try expect(snap.changelogQuery.contains("since=1.0.0%2Bbuild.7"), "expected encoded + in changelog: \(snap.changelogQuery)")
        try expect(snap.changelogQuery.contains("cursor=cur_1"), "expected cursor in changelog: \(snap.changelogQuery)")
        try expect(!snap.downloadSentSensitiveHeader, "download must not send sensitive headers")
        try expect(snap.sawStartRollback, "expected rollbackFromVersion in boot-ok payload")
        try expect(!snap.lastCrashBody.contains("alice@example.com"), "expected email scrubbed")
        try expect(!snap.lastCrashBody.contains("tok123"), "expected bearer token scrubbed")
        try expect(!snap.lastCrashBody.contains("/Users/alice/"), "expected home path scrubbed")

        #if os(macOS)
        // 3. Verify ThoonSparkle bridge & shared URL builder
        let bridge = ThoonSparkleBridge(client: client)
        let appcast = try await MainActor.run {
            let driver = MockSparkleDriver()
            let url = try bridge.checkForUpdates(driver: driver, channel: "beta")
            try expect(driver.feedURL == url, "driver feedURL not set")
            try expect(driver.didCheckInBackground, "driver did not trigger background check")
            return url
        }
        try expect(
            appcast.absoluteString == "https://api.thoon.dev/u/acme/macapp/ch/beta/appcast.xml",
            "unexpected appcast url: \(appcast.absoluteString)"
        )
        let escapedAppcast = try ThoonSparkleBridge.appcastURL(
            org: "a/b",
            project: "macapp",
            channel: "nightly",
            feedBaseURL: nil
        )
        try expect(
            escapedAppcast.absoluteString.contains("/u/a%2Fb/macapp/ch/nightly/appcast.xml"),
            "expected encoded slash in path segment: \(escapedAppcast.absoluteString)"
        )
        try await bridge.reportSparkleError(message: "signature invalid")
        #endif

        #if canImport(SwiftUI) && canImport(Combine)
        // 4. Verify ThoonSwiftUI observable state wrapper + re-entrancy guard
        let state = await MainActor.run { ThoonUpdaterState(client: client) }
        async let s1: Void = state.reportStartIfNeeded()
        async let s2: Void = state.reportStartIfNeeded()
        _ = await (s1, s2)
        async let c1: Void = state.checkForUpdates()
        async let c2: Void = state.checkForUpdates()
        _ = await (c1, c2)
        let (status, didStart, assetFound) = await MainActor.run {
            (state.status, state.didReportStart, state.selectedAsset != nil)
        }
        try expect(didStart, "expected didReportStart == true")
        try expect(assetFound, "expected selectedAsset != nil")
        try expect(status == .available(version: "2.1.0", notes: "Faster"), "unexpected SwiftUI state: \(status)")
        #endif

        let finalSnap = recorder.snapshot()
        try expect(finalSnap.paths.contains("/c/macapp/boot-ok"), "expected boot-ok report")
        try expect(finalSnap.paths.contains("/c/macapp"), "expected crash report")

        print("ThoonSmokeTest: ok (ThoonCore + ThoonSparkle + ThoonSwiftUI)")
    }
}
