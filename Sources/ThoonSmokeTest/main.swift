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
        // 1. Verify ThoonCore update check, SHA-256 download verification, and Crash Guard reports.
        let payload = Data("swift-smoke-binary".utf8)
        let digest = SHA256.hash(data: payload).map { String(format: "%02x", $0) }.joined()
        let feedJSON = """
        {"version":"2.1.0","notes":"Faster","assets":[{"id":"a1","platform":"darwin","arch":"aarch64","kind":"full","component":"main","fileName":"app.zip","sha256":"\(digest)","url":"https://api.thoon.dev/r/a1"}]}
        """

        var recordedPaths: [String] = []
        var feedQuery = ""
        var downloadSentDevice = false
        MockURLProtocol.handler = { req in
            let path = req.url?.path ?? ""
            recordedPaths.append(path)
            if path.hasSuffix("/generic.json") {
                feedQuery = req.url?.query ?? ""
                return (
                    200,
                    ["X-Thoon-Min-Version": "1.5.0", "X-Thoon-Skew-Status": "behind"],
                    Data(feedJSON.utf8)
                )
            }
            if path == "/r/a1" {
                downloadSentDevice = req.value(forHTTPHeaderField: "X-Device-Id") != nil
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
                project: "macapp",
                channel: "stable",
                currentVersion: "2.0.0+7",
                platform: "darwin",
                arch: "aarch64",
                deviceId: "dev-1"
            ),
            session: session
        )

        let check = try await client.checkUpdate()
        guard case let .available(release, asset, skew) = check else {
            throw SmokeError.assertionFailed("expected available update")
        }
        try expect(release.version == "2.1.0", "expected release version 2.1.0")
        try expect(skew?.minVersion == "1.5.0", "expected skew minVersion 1.5.0")
        guard let matched = asset else {
            throw SmokeError.assertionFailed("expected matching asset")
        }
        let downloaded = try await client.downloadVerified(asset: matched)
        try expect(downloaded == payload, "downloaded payload mismatch")
        try expect(feedQuery.contains("currentVersion=2.0.0%2B7"), "expected an encoded +: \(feedQuery)")
        try expect(!downloadSentDevice, "a download must not send the device ID")

        let unhashed = try JSONDecoder().decode(ThoonAsset.self, from: Data(#"""
        {"id":"a1","platform":"darwin","arch":"aarch64","kind":"full","component":"main","fileName":"app.zip","url":"https://api.thoon.dev/r/a1"}
        """#.utf8))
        do {
            _ = try await client.downloadVerified(asset: unhashed)
            throw SmokeError.assertionFailed("expected a file without a checksum to be refused")
        } catch ThoonError.missingChecksum {}
        try await client.reportStart()
        try await client.reportCrash(
            ThoonCrashReport(errorType: "fatal", message: "boom", signature: "swift:main")
        )

        // 2. Verify ThoonSparkle bridge & appcast.xml URLs.
        let bridge = ThoonSparkleBridge(client: client)
        let driver = MockSparkleDriver()
        let appcast = bridge.checkForUpdates(driver: driver, channel: "beta")
        try expect(
            appcast.absoluteString == "https://api.thoon.dev/u/acme/macapp/ch/beta/appcast.xml",
            "unexpected appcast url: \(appcast.absoluteString)"
        )
        try expect(driver.feedURL == appcast, "driver feedURL not set")
        try expect(driver.didCheckInBackground, "driver did not trigger background check")

        let customAppcast = ThoonSparkleBridge.appcastURL(
            org: "acme",
            project: "macapp",
            channel: "nightly",
            feedBaseURL: URL(string: "https://cdn.example.com")!
        )
        try expect(
            customAppcast.absoluteString == "https://cdn.example.com/ch/nightly/appcast.xml",
            "unexpected custom appcast url: \(customAppcast.absoluteString)"
        )
        try await bridge.reportSparkleError(message: "signature invalid")

        // 3. Verify ThoonSwiftUI observable state wrapper.
        let state = await MainActor.run { ThoonUpdaterState(client: client) }
        await state.reportStartIfNeeded()
        await state.checkForUpdates()
        let (status, didStart, assetFound) = await MainActor.run {
            (state.status, state.didReportStart, state.selectedAsset != nil)
        }
        try expect(didStart, "expected didReportStart == true")
        try expect(assetFound, "expected selectedAsset != nil")
        try expect(status == .available(version: "2.1.0", notes: "Faster"), "unexpected SwiftUI state: \(status)")
        try expect(recordedPaths.contains("/c/macapp/boot-ok"), "expected boot-ok report")
        try expect(recordedPaths.contains("/c/macapp"), "expected crash report")

        print("ThoonSmokeTest: ok (ThoonCore + ThoonSparkle + ThoonSwiftUI)")
    }
}
