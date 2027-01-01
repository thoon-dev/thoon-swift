import CryptoKit
import Foundation

/// Zero-dependency Swift 6 SDK for Thoon (Foundation + CryptoKit).
/// Works with SwiftUI, AppKit, UIKit, Sparkle companion telemetry, and Swift CLIs.
public struct ThoonOptions: Sendable {
    public var org: String
    public var project: String
    public var channel: String
    public var currentVersion: String
    public var platform: String
    public var arch: String
    public var deviceId: String?
    public var licenseKey: String?
    public var baseUrl: URL
    public var feedBaseUrl: URL?

    public static let defaultBaseURL: URL = {
        guard let url = URL(string: "https://api.thoon.dev") else {
            preconditionFailure("Invalid default base URL")
        }
        return url
    }()

    public init(
        org: String,
        project: String,
        channel: String = "stable",
        currentVersion: String,
        platform: String = ThoonClient.defaultPlatform,
        arch: String = ThoonClient.defaultArch,
        deviceId: String? = nil,
        licenseKey: String? = nil,
        baseUrl: URL = ThoonOptions.defaultBaseURL,
        feedBaseUrl: URL? = nil
    ) {
        self.org = org
        self.project = project
        self.channel = channel
        self.currentVersion = currentVersion
        self.platform = platform
        self.arch = arch
        self.deviceId = deviceId
        self.licenseKey = licenseKey
        self.baseUrl = baseUrl
        self.feedBaseUrl = feedBaseUrl
    }
}

public struct ThoonAsset: Codable, Sendable, Equatable {
    public let id: String?
    public let platform: String
    public let arch: String
    public let kind: String
    public let component: String?
    public let fileName: String
    public let sizeBytes: Int?
    public let sha256: String?
    public let url: String
}

public struct ThoonRelease: Codable, Sendable, Equatable {
    public let version: String
    public let releaseId: String?
    public let channel: String?
    public let notes: String?
    public let publishedAt: String?
    public let critical: Bool?
    public let assets: [ThoonAsset]
}

public struct ThoonSkew: Sendable, Equatable {
    public let minVersion: String?
    public let status: String?
    public let offered: Bool?

    public init(minVersion: String?, status: String? = nil, offered: Bool? = nil) {
        self.minVersion = minVersion
        self.status = status
        self.offered = offered
    }
}

public struct ThoonManualUpdateDetails: Sendable, Equatable {
    public let minimumVersion: String?
    public let latestVersion: String?
    public let notes: String?

    public init(minimumVersion: String? = nil, latestVersion: String? = nil, notes: String? = nil) {
        self.minimumVersion = minimumVersion
        self.latestVersion = latestVersion
        self.notes = notes
    }
}

public enum ThoonUpdateCheck: Sendable, Equatable {
    case upToDate(skew: ThoonSkew?, etag: String? = nil)
    case notModified(skew: ThoonSkew?, etag: String?)
    case available(release: ThoonRelease, asset: ThoonAsset?, skew: ThoonSkew?, etag: String? = nil)
    case manualUpdateRequired(details: ThoonManualUpdateDetails?, skew: ThoonSkew?)
}

public struct ThoonCrashReport: Codable, Sendable {
    public let errorType: String
    public let message: String
    public let signature: String?
    public let stack: String?
    public let format: String?

    public init(
        errorType: String,
        message: String,
        signature: String? = nil,
        stack: String? = nil,
        format: String? = nil
    ) {
        self.errorType = errorType
        self.message = message
        self.signature = signature
        self.stack = stack
        self.format = format
    }
}

public struct ThoonChangelogEntry: Codable, Sendable, Equatable {
    public let id: String
    public let version: String
    public let channel: String?
    public let notes: String?
    public let publishedAt: String?
    public let critical: Bool?
    public let url: String?
}

public struct ThoonChangelogPage: Sendable, Equatable {
    public let channel: String
    public let releases: [ThoonChangelogEntry]
    public let nextCursor: String?
    public let etag: String?
    public let notModified: Bool

    public init(
        channel: String,
        releases: [ThoonChangelogEntry],
        nextCursor: String? = nil,
        etag: String? = nil,
        notModified: Bool = false
    ) {
        self.channel = channel
        self.releases = releases
        self.nextCursor = nextCursor
        self.etag = etag
        self.notModified = notModified
    }
}

public struct ThoonFeedURLs: Sendable, Equatable {
    public let base: URL
    public let generic: URL
    public let githubReleases: URL
    public let changelog: URL
    public let appcast: URL
    public let appcastWindows: URL
    public let autoupdater: URL
    public let update4j: URL
    public let releasesWin: URL
    public let releasesOsx: URL
    public let releasesLinux: URL
}

public enum ThoonError: Error, Sendable, Equatable {
    case invalidConfiguration(String)
    case httpStatus(Int, body: String?)
    case invalidResponse
    case checksumMismatch(expected: String, actual: String)
    case missingChecksum
    case invalidUrl
    case untrustedUrl(String)
    case redirectRefused(String)
}

private struct RawChangelogPage: Decodable {
    let channel: String?
    let releases: [ThoonChangelogEntry]?
    let nextCursor: String?
}

private struct Raw426Envelope: Decodable {
    struct ErrorBody: Decodable {
        struct Details: Decodable {
            let minimumVersion: String?
            let latestVersion: String?
            let notes: String?
        }
        let details: Details?
    }
    let error: ErrorBody?
}

private actor ResponseCache {
    private var etags: [String: String] = [:]
    private var telemetryDisabled = false

    func etag(for key: String) -> String? {
        etags[key]
    }

    func setETag(_ value: String?, for key: String) {
        guard let value, !value.isEmpty else { return }
        etags[key] = value
    }

    func isTelemetryDisabled() -> Bool {
        telemetryDisabled
    }

    func disableTelemetry() {
        telemetryDisabled = true
    }
}

private final class SafeRedirectDelegate: NSObject, URLSessionTaskDelegate, @unchecked Sendable {
    private static let maxRedirects = 5
    private static let sensitiveHeaders: Set<String> = [
        "authorization",
        "x-license-key",
        "x-device-id",
        "cookie",
    ]

    private let lock = NSLock()
    private var hopCount = 0
    private var _rejection: ThoonError?

    var rejection: ThoonError? {
        lock.lock()
        defer { lock.unlock() }
        return _rejection
    }

    private func recordRejection(_ error: ThoonError) {
        lock.lock()
        _rejection = error
        lock.unlock()
    }

    private static func origin(of url: URL) -> (scheme: String, host: String, port: Int)? {
        guard let scheme = url.scheme?.lowercased(),
              let host = url.host?.lowercased() else {
            return nil
        }
        let port = url.port ?? (scheme == "https" ? 443 : (scheme == "http" ? 80 : -1))
        return (scheme, host, port)
    }

    func urlSession(
        _ session: URLSession,
        task: URLSessionTask,
        willPerformHTTPRedirection response: HTTPURLResponse,
        newRequest request: URLRequest
    ) async -> URLRequest? {
        let currentHop: Int = {
            lock.lock()
            defer { lock.unlock() }
            hopCount += 1
            return hopCount
        }()

        if currentHop > Self.maxRedirects {
            recordRejection(.redirectRefused("exceeded maximum of \(Self.maxRedirects) redirects"))
            return nil
        }

        guard let nextURL = request.url,
              let dst = Self.origin(of: nextURL) else {
            recordRejection(.redirectRefused("redirect missing valid destination URL"))
            return nil
        }

        guard dst.scheme == "http" || dst.scheme == "https" else {
            recordRejection(.redirectRefused("unsupported redirect scheme: \(dst.scheme)"))
            return nil
        }

        let srcURL = response.url ?? task.currentRequest?.url ?? task.originalRequest?.url
        let src = srcURL.flatMap(Self.origin(of:))

        if let src, src.scheme == "https", dst.scheme != "https" {
            recordRejection(.redirectRefused("refused insecure HTTPS -> HTTP redirect"))
            return nil
        }

        var nextReq = request
        if src == nil || src! != dst {
            for key in Array((nextReq.allHTTPHeaderFields ?? [:]).keys) {
                if Self.sensitiveHeaders.contains(key.lowercased()) {
                    nextReq.setValue(nil, forHTTPHeaderField: key)
                }
            }
        }
        return nextReq
    }
}

public final class ThoonClient: Sendable {
    public let options: ThoonOptions
    private let session: URLSession
    private let cache = ResponseCache()
    private static let loopbackHosts: Set<String> = ["localhost", "127.0.0.1", "::1"]
    private static let pathSegmentAllowed: CharacterSet = {
        var set = CharacterSet.alphanumerics
        set.insert(charactersIn: "-._~")
        return set
    }()

    public static var defaultPlatform: String {
        #if os(macOS)
        return "darwin"
        #elseif os(Linux)
        return "linux"
        #elseif os(Windows)
        return "windows"
        #else
        return "any"
        #endif
    }

    public static var defaultArch: String {
        #if arch(arm64)
        return "aarch64"
        #elseif arch(x86_64)
        return "x86_64"
        #elseif arch(i386)
        return "x86"
        #else
        return "universal"
        #endif
    }

    public static func normalizePlatform(_ value: String) -> String {
        let lower = value.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        switch lower {
        case "macos", "osx", "mac", "darwin":
            return "darwin"
        case "win32", "win64", "win", "windows":
            return "windows"
        case "linux", "ios", "android":
            return lower
        default:
            return lower
        }
    }

    public static func normalizeArch(_ value: String) -> String {
        let lower = value.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        switch lower {
        case "arm64", "arm64e", "aarch64":
            return "aarch64"
        case "amd64", "x64", "x86-64", "x86_64":
            return "x86_64"
        case "ia32", "i386", "i686", "386", "x86":
            return "x86"
        case "arm", "armv7l", "armv7":
            return "armv7"
        case "universal":
            return "universal"
        default:
            return lower
        }
    }

    public static func isTrustedURL(_ url: URL) -> Bool {
        guard let scheme = url.scheme?.lowercased(),
              let host = url.host?.lowercased(),
              !host.isEmpty else {
            return false
        }
        if url.user != nil || url.password != nil {
            return false
        }
        if scheme == "https" {
            return true
        }
        if scheme == "http" && loopbackHosts.contains(host) {
            return true
        }
        return false
    }

    public static func normalizeSHA256(_ raw: String?) throws -> String {
        guard let raw else { throw ThoonError.missingChecksum }
        var cleaned = raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if cleaned.hasPrefix("sha256:") {
            cleaned.removeFirst("sha256:".count)
        }
        guard cleaned.count == 64,
              cleaned.allSatisfy({ ("0"..."9").contains($0) || ("a"..."f").contains($0) }) else {
            throw ThoonError.missingChecksum
        }
        return cleaned
    }

    public static func makeURL(
        base: URL,
        pathSegments: [String],
        queryItems: [URLQueryItem] = []
    ) throws -> URL {
        guard var components = URLComponents(url: base, resolvingAgainstBaseURL: false) else {
            throw ThoonError.invalidUrl
        }
        let encodedSegments = pathSegments.compactMap {
            $0.addingPercentEncoding(withAllowedCharacters: pathSegmentAllowed)
        }
        guard encodedSegments.count == pathSegments.count else {
            throw ThoonError.invalidUrl
        }
        let existingPath = components.percentEncodedPath.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        var allParts: [String] = []
        if !existingPath.isEmpty {
            allParts.append(existingPath)
        }
        allParts.append(contentsOf: encodedSegments)
        components.percentEncodedPath = "/" + allParts.joined(separator: "/")

        if !queryItems.isEmpty {
            components.queryItems = queryItems
            // URLComponents leaves "+" unencoded; servers decode literal "+" as space.
            components.percentEncodedQuery = components.percentEncodedQuery?
                .replacingOccurrences(of: "+", with: "%2B")
        }
        guard let url = components.url else {
            throw ThoonError.invalidUrl
        }
        return url
    }

    public static func urls(for options: ThoonOptions, channel: String? = nil) throws -> ThoonFeedURLs {
        let trimmedChannel = (channel ?? options.channel).trimmingCharacters(in: .whitespacesAndNewlines)
        let resolvedChannel = trimmedChannel.isEmpty ? "stable" : trimmedChannel
        let base: URL
        if let custom = options.feedBaseUrl {
            base = try makeURL(base: custom, pathSegments: ["ch", resolvedChannel])
        } else {
            base = try makeURL(
                base: options.baseUrl,
                pathSegments: ["u", options.org, options.project, "ch", resolvedChannel]
            )
        }
        return ThoonFeedURLs(
            base: base,
            generic: try makeURL(base: base, pathSegments: ["generic.json"]),
            githubReleases: try makeURL(base: base, pathSegments: ["github-releases.json"]),
            changelog: try makeURL(base: base, pathSegments: ["changelog.json"]),
            appcast: try makeURL(base: base, pathSegments: ["appcast.xml"]),
            appcastWindows: try makeURL(base: base, pathSegments: ["appcast-windows.xml"]),
            autoupdater: try makeURL(base: base, pathSegments: ["autoupdater.xml"]),
            update4j: try makeURL(base: base, pathSegments: ["update4j.xml"]),
            releasesWin: try makeURL(base: base, pathSegments: ["releases.win.json"]),
            releasesOsx: try makeURL(base: base, pathSegments: ["releases.osx.json"]),
            releasesLinux: try makeURL(base: base, pathSegments: ["releases.linux.json"])
        )
    }

    public init(options: ThoonOptions, session: URLSession = .shared) throws {
        let org = options.org.trimmingCharacters(in: .whitespacesAndNewlines)
        let project = options.project.trimmingCharacters(in: .whitespacesAndNewlines)
        let version = options.currentVersion.trimmingCharacters(in: .whitespacesAndNewlines)
        let rawChannel = options.channel.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !org.isEmpty, !project.isEmpty else {
            throw ThoonError.invalidConfiguration("org and project are required")
        }
        guard !version.isEmpty else {
            throw ThoonError.invalidConfiguration("currentVersion is required")
        }
        guard Self.isTrustedURL(options.baseUrl) else {
            throw ThoonError.untrustedUrl(options.baseUrl.absoluteString)
        }
        if let feedBase = options.feedBaseUrl, !Self.isTrustedURL(feedBase) {
            throw ThoonError.untrustedUrl(feedBase.absoluteString)
        }

        var normalized = options
        normalized.org = org
        normalized.project = project
        normalized.currentVersion = version
        normalized.channel = rawChannel.isEmpty ? "stable" : rawChannel
        normalized.platform = Self.normalizePlatform(options.platform)
        normalized.arch = Self.normalizeArch(options.arch)
        self.options = normalized
        self.session = session
    }

    public func urls(channel: String? = nil) throws -> ThoonFeedURLs {
        try Self.urls(for: options, channel: channel)
    }

    private func applyHeaders(_ req: inout URLRequest, includeLicense: Bool, etag: String? = nil) {
        if let deviceId = options.deviceId, !deviceId.isEmpty {
            req.setValue(deviceId, forHTTPHeaderField: "X-Device-Id")
        }
        if includeLicense {
            req.setValue(options.currentVersion, forHTTPHeaderField: "X-Thoon-Client-Version")
            if let licenseKey = options.licenseKey, !licenseKey.isEmpty {
                req.setValue(licenseKey, forHTTPHeaderField: "X-License-Key")
            }
        }
        if let etag, !etag.isEmpty {
            req.setValue(etag, forHTTPHeaderField: "If-None-Match")
        }
    }

    private func perform(_ req: URLRequest) async throws -> (Data, HTTPURLResponse) {
        let delegate = SafeRedirectDelegate()
        let (data, response) = try await session.data(for: req, delegate: delegate)
        if let rejection = delegate.rejection {
            throw rejection
        }
        guard let http = response as? HTTPURLResponse else {
            throw ThoonError.invalidResponse
        }
        return (data, http)
    }

    private func readSkew(_ res: HTTPURLResponse) -> ThoonSkew? {
        let minVersion = res.value(forHTTPHeaderField: "X-Thoon-Min-Version")
        let status = res.value(forHTTPHeaderField: "X-Thoon-Skew-Status")
        let rawOffered = res.value(forHTTPHeaderField: "X-Thoon-Offered")
        let offered: Bool?
        switch rawOffered {
        case "1": offered = true
        case "0": offered = false
        default: offered = nil
        }
        if minVersion == nil && status == nil && offered == nil {
            return nil
        }
        return ThoonSkew(minVersion: minVersion, status: status, offered: offered)
    }

    public func checkUpdate(
        channel: String? = nil,
        etag: String? = nil,
        variant: String? = nil,
        component: String? = nil,
        osVersion: String? = nil
    ) async throws -> ThoonUpdateCheck {
        let feed = try urls(channel: channel)
        var items: [URLQueryItem] = [
            URLQueryItem(name: "platform", value: options.platform),
            URLQueryItem(name: "arch", value: options.arch),
            URLQueryItem(name: "currentVersion", value: options.currentVersion),
        ]
        if let variant, !variant.isEmpty { items.append(URLQueryItem(name: "variant", value: variant)) }
        if let component, !component.isEmpty { items.append(URLQueryItem(name: "component", value: component)) }
        if let osVersion, !osVersion.isEmpty { items.append(URLQueryItem(name: "osVersion", value: osVersion)) }

        let url = try Self.makeURL(base: feed.generic, pathSegments: [], queryItems: items)
        let cacheKey = url.absoluteString
        let ifNoneMatch: String?
        if let etag {
            ifNoneMatch = etag
        } else {
            ifNoneMatch = await cache.etag(for: cacheKey)
        }

        var req = URLRequest(url: url, timeoutInterval: 10)
        applyHeaders(&req, includeLicense: true, etag: ifNoneMatch)
        let (data, http) = try await perform(req)
        let skew = readSkew(http)
        let respETag = http.value(forHTTPHeaderField: "ETag")

        switch http.statusCode {
        case 204:
            return .upToDate(skew: skew, etag: respETag)
        case 304:
            return .notModified(skew: skew, etag: respETag ?? ifNoneMatch)
        case 426:
            let envelope = try? JSONDecoder().decode(Raw426Envelope.self, from: data)
            let details = envelope?.error?.details.map {
                ThoonManualUpdateDetails(
                    minimumVersion: $0.minimumVersion,
                    latestVersion: $0.latestVersion,
                    notes: $0.notes
                )
            }
            return .manualUpdateRequired(details: details, skew: skew)
        case 200...299:
            await cache.setETag(respETag, for: cacheKey)
            let decoded = try JSONDecoder().decode(ThoonRelease.self, from: data)
            let safeAssets = decoded.assets.filter {
                guard let assetURL = URL(string: $0.url) else { return false }
                return Self.isTrustedURL(assetURL)
            }
            let release = ThoonRelease(
                version: decoded.version,
                releaseId: decoded.releaseId,
                channel: decoded.channel,
                notes: decoded.notes,
                publishedAt: decoded.publishedAt,
                critical: decoded.critical,
                assets: safeAssets
            )
            let asset = Self.selectAsset(release.assets, platform: options.platform, arch: options.arch)
            return .available(release: release, asset: asset, skew: skew, etag: respETag)
        default:
            let body = String(data: data, encoding: .utf8)
            throw ThoonError.httpStatus(http.statusCode, body: body)
        }
    }

    public func downloadVerified(asset: ThoonAsset) async throws -> Data {
        guard let url = URL(string: asset.url) else { throw ThoonError.invalidUrl }
        guard Self.isTrustedURL(url) else { throw ThoonError.untrustedUrl(asset.url) }
        let expected = try Self.normalizeSHA256(asset.sha256)

        // Never send X-Device-Id, X-License-Key, Authorization, or Cookie to asset URLs.
        let req = URLRequest(url: url, timeoutInterval: 60)
        let (data, http) = try await perform(req)
        guard (200...299).contains(http.statusCode) else {
            throw ThoonError.httpStatus(http.statusCode, body: String(data: data, encoding: .utf8))
        }
        let actual = SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
        if actual != expected {
            throw ThoonError.checksumMismatch(expected: expected, actual: actual)
        }
        return data
    }

    public func downloadVerified(asset: ThoonAsset, to destinationURL: URL) async throws -> URL {
        let data = try await downloadVerified(asset: asset)
        let directory = destinationURL.deletingLastPathComponent()
        let fm = FileManager.default
        try fm.createDirectory(at: directory, withIntermediateDirectories: true)
        let tmpURL = directory.appendingPathComponent(".thoon-\(UUID().uuidString)")
        do {
            try data.write(to: tmpURL, options: .atomic)
            if fm.fileExists(atPath: destinationURL.path) {
                _ = try fm.replaceItemAt(destinationURL, withItemAt: tmpURL)
            } else {
                try fm.moveItem(at: tmpURL, to: destinationURL)
            }
            return destinationURL
        } catch {
            try? fm.removeItem(at: tmpURL)
            throw error
        }
    }

    public func reportStart(
        campaign: String? = nil,
        rollbackFromVersion: String? = nil,
        rebootReason: String? = nil
    ) async throws {
        if await cache.isTelemetryDisabled() { return }
        var payload: [String: String] = [
            "version": options.currentVersion,
            "channel": options.channel,
            "platform": options.platform,
            "arch": options.arch,
        ]
        if let campaign { payload["campaign"] = campaign }
        if let rollbackFromVersion { payload["rollbackFromVersion"] = rollbackFromVersion }
        if let rebootReason { payload["rebootReason"] = rebootReason }
        try await postReport(suffix: "boot-ok", payload: payload)
    }

    public func reportCrash(_ report: ThoonCrashReport) async throws {
        if await cache.isTelemetryDisabled() { return }
        var payload: [String: String] = [
            "version": options.currentVersion,
            "channel": options.channel,
            "platform": options.platform,
            "arch": options.arch,
            "errorType": report.errorType,
            "message": report.message,
        ]
        if let signature = report.signature { payload["signature"] = signature }
        if let stack = report.stack { payload["stack"] = stack }
        if let format = report.format { payload["format"] = format }
        try await postReport(suffix: nil, payload: payload)
    }

    public func changelog(
        since: String? = nil,
        limit: Int? = nil,
        cursor: String? = nil,
        channel: String? = nil,
        etag: String? = nil
    ) async throws -> ThoonChangelogPage {
        let resolvedChannel = (channel ?? options.channel).trimmingCharacters(in: .whitespacesAndNewlines)
        let ch = resolvedChannel.isEmpty ? options.channel : resolvedChannel
        let feed = try urls(channel: ch)
        var items: [URLQueryItem] = []
        if let since { items.append(URLQueryItem(name: "since", value: since)) }
        if let limit { items.append(URLQueryItem(name: "limit", value: String(limit))) }
        if let cursor { items.append(URLQueryItem(name: "cursor", value: cursor)) }

        let url = try Self.makeURL(base: feed.changelog, pathSegments: [], queryItems: items)
        let cacheKey = url.absoluteString
        let ifNoneMatch: String?
        if let etag {
            ifNoneMatch = etag
        } else {
            ifNoneMatch = await cache.etag(for: cacheKey)
        }

        var req = URLRequest(url: url, timeoutInterval: 10)
        applyHeaders(&req, includeLicense: true, etag: ifNoneMatch)
        let (data, http) = try await perform(req)
        let respETag = http.value(forHTTPHeaderField: "ETag")

        if http.statusCode == 304 {
            return ThoonChangelogPage(
                channel: ch,
                releases: [],
                nextCursor: nil,
                etag: respETag ?? ifNoneMatch,
                notModified: true
            )
        }
        guard http.statusCode == 200 else {
            throw ThoonError.httpStatus(http.statusCode, body: String(data: data, encoding: .utf8))
        }

        await cache.setETag(respETag, for: cacheKey)
        let raw = try JSONDecoder().decode(RawChangelogPage.self, from: data)
        let safeReleases = (raw.releases ?? []).map { entry in
            let safeURL: String?
            if let rawURL = entry.url, let parsed = URL(string: rawURL), Self.isTrustedURL(parsed) {
                safeURL = rawURL
            } else {
                safeURL = nil
            }
            return ThoonChangelogEntry(
                id: entry.id,
                version: entry.version,
                channel: entry.channel,
                notes: entry.notes,
                publishedAt: entry.publishedAt,
                critical: entry.critical,
                url: safeURL
            )
        }
        return ThoonChangelogPage(
            channel: raw.channel ?? ch,
            releases: safeReleases,
            nextCursor: raw.nextCursor,
            etag: respETag
        )
    }

    private func postReport(suffix: String?, payload: [String: String]) async throws {
        var segments = ["c", options.project]
        if let suffix { segments.append(suffix) }
        let finalUrl = try Self.makeURL(
            base: options.baseUrl,
            pathSegments: segments,
            queryItems: [URLQueryItem(name: "org", value: options.org)]
        )
        var req = URLRequest(url: finalUrl, timeoutInterval: 5)
        req.httpMethod = "POST"
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        applyHeaders(&req, includeLicense: false)
        req.httpBody = try JSONEncoder().encode(payload)
        let (data, http) = try await perform(req)
        if http.statusCode == 204 {
            await cache.disableTelemetry()
            return
        }
        guard (200...299).contains(http.statusCode) else {
            throw ThoonError.httpStatus(http.statusCode, body: String(data: data, encoding: .utf8))
        }
        if http.statusCode == 202,
           let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
           let accepted = obj["accepted"] as? Bool,
           !accepted,
           let reason = obj["reason"] as? String,
           reason == "zero_telemetry" {
            await cache.disableTelemetry()
        }
    }

    public static func selectAsset(
        _ assets: [ThoonAsset],
        platform: String,
        arch: String
    ) -> ThoonAsset? {
        let targetPlatform = normalizePlatform(platform)
        let targetArch = normalizeArch(arch)
        func pick(_ component: String) -> ThoonAsset? {
            let matching = assets.filter { asset in
                let ap = normalizePlatform(asset.platform)
                return asset.kind == "full"
                    && (asset.component ?? "main") == component
                    && (ap == targetPlatform || ap == "any")
            }
            return matching.first { normalizeArch($0.arch) == targetArch }
                ?? matching.first { normalizeArch($0.arch) == "universal" }
        }
        return pick("main") ?? pick("cli")
    }
}
