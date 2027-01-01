import CryptoKit
import Foundation
import ThoonCore
import ThoonSparkle
import ThoonSwiftUI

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
    var mode = "normal"

    func record(_ block: (Recorder) -> Void) {
        lock.lock()
        defer { lock.unlock() }
        block(self)
    }

    func snapshot() -> (paths: [String], feedQuery: String, changelogQuery: String, downloadSentSensitiveHeader: Bool, sawStartRollback: Bool) {
        lock.lock()
        defer { lock.unlock() }
        return (paths, feedQuery, changelogQuery, downloadSentSensitiveHeader, sawStartRollback)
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

@main
struct ThoonSmokeTest {
    static func main() async throws {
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

        // 2. Verify ThoonCore update check, ETag/304, 426, changelog, downloadVerified(to:), and reports.
        let payload = Data("swift-smoke-binary".utf8)
        let digest = SHA256.hash(data: payload).map { String(format: "%02x", $0) }.joined()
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
            recorder.record { $0.paths.append(path) }

            if path.hasSuffix("/generic.json") {
                recorder.record { $0.feedQuery = req.url?.query ?? "" }
                if mode == "426" {
                    return (
                        426,
                        ["X-Thoon-Min-Version": "2.0.0", "X-Thoon-Offered": "0"],
                        Data(manual426JSON.utf8)
                    )
                }
                if req.value(forHTTPHeaderField: "If-None-Match") == "\"rel-1\"" && mode == "etag" {
                    return (
                        304,
                        ["ETag": "\"rel-1\"", "X-Thoon-Offered": "1"],
                        Data()
                    )
                }
                return (
                    200,
                    [
                        "ETag": "\"rel-1\"",
                        "X-Thoon-Min-Version": "1.5.0",
                        "X-Thoon-Skew-Status": "behind",
                        "X-Thoon-Offered": "1",
                    ],
                    Data(feedJSON.utf8)
                )
            }
            if path.hasSuffix("/changelog.json") {
                recorder.record { $0.changelogQuery = req.url?.query ?? "" }
                return (200, ["ETag": "\"cl-1\""], Data(changelogJSON.utf8))
            }
            if path == "/r/a1" {
                let leaked = req.value(forHTTPHeaderField: "X-Device-Id") != nil
                    || req.value(forHTTPHeaderField: "X-License-Key") != nil
                recorder.record { $0.downloadSentSensitiveHeader = leaked }
                return (200, [:], payload)
            }
            if path.hasSuffix("/boot-ok") {
                var bodyData = req.httpBody ?? Data()
                if bodyData.isEmpty, let stream = req.httpBodyStream {
                    stream.open()
                    defer { stream.close() }
                    var buffer = [UInt8](repeating: 0, count: 4096)
                    while stream.hasBytesAvailable {
                        let read = stream.read(&buffer, maxLength: buffer.count)
                        if read <= 0 { break }
                        bodyData.append(buffer, count: read)
                    }
                }
                let text = String(data: bodyData, encoding: .utf8) ?? ""
                if text.contains("rollbackFromVersion") {
                    recorder.record { $0.sawStartRollback = true }
                }
            }
            return (202, [:], Data(#"{"accepted":true}"#.utf8))
        }

        let config = URLSessionConfiguration.ephemeral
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
        try expect(skew?.minVersion == "1.5.0", "expected skew minVersion 1.5.0")
        try expect(skew?.offered == true, "expected offered == true")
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

        // Structured 426
        recorder.setMode("426")
        let manual = try await client.checkUpdate()
        guard case let .manualUpdateRequired(details, _) = manual else {
            throw SmokeError.assertionFailed("expected manualUpdateRequired")
        }
        try expect(details?.minimumVersion == "2.0.0", "expected 426 minimumVersion")
        try expect(details?.latestVersion == "2.5.0", "expected 426 latestVersion")
        try expect(details?.notes == "Reinstall", "expected 426 notes")
        recorder.setMode("normal")

        // Atomic file download
        let tmpDir = FileManager.default.temporaryDirectory.appendingPathComponent("thoon-smoke-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: tmpDir) }
        let destFile = tmpDir.appendingPathComponent("app.zip")
        let writtenURL = try await client.downloadVerified(asset: matched, to: destFile)
        let writtenData = try Data(contentsOf: writtenURL)
        try expect(writtenData == payload, "downloaded file mismatch")

        // Changelog with + encoding, cursor, and Safe URL filtering
        let cl = try await client.changelog(since: "1.0.0+build.7", limit: 10, cursor: "cur_1")
        try expect(cl.nextCursor == "cur_2", "expected changelog nextCursor")
        try expect(cl.releases.count == 2, "expected 2 changelog entries")
        try expect(cl.releases[0].url == "https://thoon.dev/r1", "expected trusted changelog url")
        try expect(cl.releases[1].url == nil, "expected javascript: url dropped")

        // Missing checksum refused before HTTP
        let unhashed = try JSONDecoder().decode(ThoonAsset.self, from: Data(#"""
        {"id":"a1","platform":"darwin","arch":"aarch64","kind":"full","component":"main","fileName":"app.zip","url":"https://api.thoon.dev/r/a1"}
        """#.utf8))
        do {
            _ = try await client.downloadVerified(asset: unhashed)
            throw SmokeError.assertionFailed("expected missing checksum to throw")
        } catch ThoonError.missingChecksum {}

        try await client.reportStart(rollbackFromVersion: "1.9.0", rebootReason: "ota_rollback")
        try await client.reportCrash(ThoonCrashReport(errorType: "fatal", message: "boom"))

        let snap = recorder.snapshot()
        try expect(snap.feedQuery.contains("currentVersion=2.0.0%2B7"), "expected encoded + in feed: \(snap.feedQuery)")
        try expect(snap.changelogQuery.contains("since=1.0.0%2Bbuild.7"), "expected encoded + in changelog: \(snap.changelogQuery)")
        try expect(snap.changelogQuery.contains("cursor=cur_1"), "expected cursor in changelog: \(snap.changelogQuery)")
        try expect(!snap.downloadSentSensitiveHeader, "download must not send sensitive headers")
        try expect(snap.sawStartRollback, "expected rollbackFromVersion in boot-ok payload")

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

        // 4. Verify ThoonSwiftUI observable state wrapper
        let state = await MainActor.run { ThoonUpdaterState(client: client) }
        await state.reportStartIfNeeded()
        await state.checkForUpdates()
        let (status, didStart, assetFound) = await MainActor.run {
            (state.status, state.didReportStart, state.selectedAsset != nil)
        }
        try expect(didStart, "expected didReportStart == true")
        try expect(assetFound, "expected selectedAsset != nil")
        try expect(status == .available(version: "2.1.0", notes: "Faster"), "unexpected SwiftUI state: \(status)")
        try expect(snap.paths.contains("/c/macapp/boot-ok"), "expected boot-ok report")
        try expect(snap.paths.contains("/c/macapp"), "expected crash report")

        print("ThoonSmokeTest: ok (ThoonCore + ThoonSparkle + ThoonSwiftUI)")
    }
}
