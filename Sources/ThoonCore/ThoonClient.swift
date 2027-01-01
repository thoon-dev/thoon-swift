#if canImport(CryptoKit)
import CryptoKit
#endif
import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

/// Zero-dependency Swift 6 SDK for Thoon (Foundation + CryptoKit on Apple, pure-Swift SHA-256 on Linux).
/// Works with SwiftUI, AppKit, UIKit, Sparkle companion telemetry, and Swift CLIs/servers.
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
    public var requestTimeout: TimeInterval
    public var downloadTimeout: TimeInterval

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
        feedBaseUrl: URL? = nil,
        requestTimeout: TimeInterval = 10,
        downloadTimeout: TimeInterval = 300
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
        self.requestTimeout = requestTimeout
        self.downloadTimeout = downloadTimeout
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
    case httpStatus(Int, body: String?, retryAfterSeconds: TimeInterval? = nil)
    case invalidResponse
    case payloadTooLarge(maxBytes: Int)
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

/// Pure-Swift FIPS 180-4 SHA-256 implementation (zero external dependencies; used on Linux and tested everywhere).
internal enum PureSHA256 {
    private static let k: [UInt32] = [
        0x428a2f98, 0x71374491, 0xb5c0fbcf, 0xe9b5dba5, 0x3956c25b, 0x59f111f1, 0x923f82a4, 0xab1c5ed5,
        0xd807aa98, 0x12835b01, 0x243185be, 0x550c7dc3, 0x72be5d74, 0x80deb1fe, 0x9bdc06a7, 0xc19bf174,
        0xe49b69c1, 0xefbe4786, 0x0fc19dc6, 0x240ca1cc, 0x2de92c6f, 0x4a7484aa, 0x5cb0a9dc, 0x76f988da,
        0x983e5152, 0xa831c66d, 0xb00327c8, 0xbf597fc7, 0xc6e00bf3, 0xd5a79147, 0x06ca6351, 0x14292967,
        0x27b70a85, 0x2e1b2138, 0x4d2c6dfc, 0x53380d13, 0x650a7354, 0x766a0abb, 0x81c2c92e, 0x92722c85,
        0xa2bfe8a1, 0xa81a664b, 0xc24b8b70, 0xc76c51a3, 0xd192e819, 0xd6990624, 0xf40e3585, 0x106aa070,
        0x19a4c116, 0x1e376c08, 0x2748774c, 0x34b0bcb5, 0x391c0cb3, 0x4ed8aa4a, 0x5b9cca4f, 0x682e6ff3,
        0x748f82ee, 0x78a5636f, 0x84c87814, 0x8cc70208, 0x90befffa, 0xa4506ceb, 0xbef9a3f7, 0xc67178f2,
    ]

    private static let hexDigits: [UInt8] = Array("0123456789abcdef".utf8)

    @inline(__always)
    private static func rotr(_ x: UInt32, _ n: UInt32) -> UInt32 {
        (x &>> n) | (x &<< (32 - n))
    }

    static func hashHex(_ data: Data) -> String {
        var bytes = [UInt8](data)
        let bitLen = UInt64(bytes.count) &* 8
        bytes.append(0x80)
        while (bytes.count % 64) != 56 {
            bytes.append(0x00)
        }
        for shift in stride(from: 56, through: 0, by: -8) {
            bytes.append(UInt8(truncatingIfNeeded: bitLen &>> shift))
        }

        var h0: UInt32 = 0x6a09e667
        var h1: UInt32 = 0xbb67ae85
        var h2: UInt32 = 0x3c6ef372
        var h3: UInt32 = 0xa54ff53a
        var h4: UInt32 = 0x510e527f
        var h5: UInt32 = 0x9b05688c
        var h6: UInt32 = 0x1f83d9ab
        var h7: UInt32 = 0x5be0cd19

        var w = [UInt32](repeating: 0, count: 64)
        for chunkStart in stride(from: 0, to: bytes.count, by: 64) {
            for i in 0..<16 {
                let j = chunkStart + i * 4
                w[i] = (UInt32(bytes[j]) << 24)
                    | (UInt32(bytes[j + 1]) << 16)
                    | (UInt32(bytes[j + 2]) << 8)
                    | UInt32(bytes[j + 3])
            }
            for i in 16..<64 {
                let s0 = rotr(w[i - 15], 7) ^ rotr(w[i - 15], 18) ^ (w[i - 15] &>> 3)
                let s1 = rotr(w[i - 2], 17) ^ rotr(w[i - 2], 19) ^ (w[i - 2] &>> 10)
                w[i] = w[i - 16] &+ s0 &+ w[i - 7] &+ s1
            }

            var a = h0, b = h1, c = h2, d = h3
            var e = h4, f = h5, g = h6, h = h7

            for i in 0..<64 {
                let s1 = rotr(e, 6) ^ rotr(e, 11) ^ rotr(e, 25)
                let ch = (e & f) ^ (~e & g)
                let temp1 = h &+ s1 &+ ch &+ k[i] &+ w[i]
                let s0 = rotr(a, 2) ^ rotr(a, 13) ^ rotr(a, 22)
                let maj = (a & b) ^ (a & c) ^ (b & c)
                let temp2 = s0 &+ maj

                h = g
                g = f
                f = e
                e = d &+ temp1
                d = c
                c = b
                b = a
                a = temp1 &+ temp2
            }

            h0 = h0 &+ a
            h1 = h1 &+ b
            h2 = h2 &+ c
            h3 = h3 &+ d
            h4 = h4 &+ e
            h5 = h5 &+ f
            h6 = h6 &+ g
            h7 = h7 &+ h
        }

        var out = [UInt8]()
        out.reserveCapacity(64)
        for word in [h0, h1, h2, h3, h4, h5, h6, h7] {
            for shift in stride(from: 28, through: 0, by: -4) {
                let nibble = Int((word &>> shift) & 0x0f)
                out.append(hexDigits[nibble])
            }
        }
        return String(decoding: out, as: UTF8.self)
    }
}

private actor ResponseCache {
    private static let maxEntries = 64
    private var etags: [String: String] = [:]
    private var order: [String] = []
    private var telemetryDisabled = false

    func etag(for key: String) -> String? {
        etags[key]
    }

    func setETag(_ value: String?, for key: String) {
        guard let raw = value?.trimmingCharacters(in: .whitespacesAndNewlines), !raw.isEmpty else {
            return
        }
        if etags[key] == nil {
            if order.count >= Self.maxEntries, let oldest = order.first {
                order.removeFirst()
                etags.removeValue(forKey: oldest)
            }
            order.append(key)
        }
        etags[key] = raw
    }

    func isTelemetryDisabled() -> Bool {
        telemetryDisabled
    }

    func disableTelemetry() {
        telemetryDisabled = true
    }
}

private final class NoRedirectDelegate: NSObject, URLSessionTaskDelegate, @unchecked Sendable {
    #if canImport(FoundationNetworking)
    func urlSession(
        _ session: URLSession,
        task: URLSessionTask,
        willPerformHTTPRedirection response: HTTPURLResponse,
        newRequest request: URLRequest,
        completionHandler: @escaping (URLRequest?) -> Void
    ) {
        completionHandler(nil)
    }
    #else
    func urlSession(
        _ session: URLSession,
        task: URLSessionTask,
        willPerformHTTPRedirection response: HTTPURLResponse,
        newRequest request: URLRequest
    ) async -> URLRequest? {
        nil
    }
    #endif
}

public final class ThoonClient: Sendable {
    public let options: ThoonOptions
    private let session: URLSession
    private let ownsSession: Bool
    private let cache = ResponseCache()
    private static let maxRedirects = 5
    private static let maxJSONBytes = 1_048_576
    private static let maxErrorBodyBytes = 4_096
    private static let loopbackHosts: Set<String> = ["localhost", "127.0.0.1", "::1"]
    private static let sensitiveHeaders: Set<String> = [
        "authorization",
        "x-license-key",
        "x-device-id",
        "cookie",
    ]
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

    internal static func sha256Hex(_ data: Data) -> String {
        #if canImport(CryptoKit)
        let digest = SHA256.hash(data: data)
        let digits: [UInt8] = Array("0123456789abcdef".utf8)
        var out = [UInt8]()
        out.reserveCapacity(64)
        for byte in digest {
            out.append(digits[Int(byte >> 4)])
            out.append(digits[Int(byte & 0x0f)])
        }
        return String(decoding: out, as: UTF8.self)
        #else
        return PureSHA256.hashHex(data)
        #endif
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

    private static func makeDefaultSession(requestTimeout: TimeInterval, downloadTimeout: TimeInterval) -> URLSession {
        let config = URLSessionConfiguration.ephemeral
        config.httpCookieStorage = nil
        config.urlCache = nil
        config.httpShouldSetCookies = false
        config.timeoutIntervalForRequest = max(requestTimeout, 1)
        config.timeoutIntervalForResource = max(downloadTimeout, max(requestTimeout, 1))
        return URLSession(configuration: config, delegate: NoRedirectDelegate(), delegateQueue: nil)
    }

    public init(options: ThoonOptions, session: URLSession? = nil) throws {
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
        if let session {
            self.session = session
            self.ownsSession = false
        } else {
            self.session = Self.makeDefaultSession(
                requestTimeout: normalized.requestTimeout,
                downloadTimeout: normalized.downloadTimeout
            )
            self.ownsSession = true
        }
    }

    deinit {
        if ownsSession {
            session.finishTasksAndInvalidate()
        }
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
        if let trimmed = etag?.trimmingCharacters(in: .whitespacesAndNewlines), !trimmed.isEmpty {
            req.setValue(trimmed, forHTTPHeaderField: "If-None-Match")
        }
    }

    private static func origin(of url: URL) -> (scheme: String, host: String, port: Int)? {
        guard let scheme = url.scheme?.lowercased(),
              let host = url.host?.lowercased(),
              !host.isEmpty else {
            return nil
        }
        let port = url.port ?? (scheme == "https" ? 443 : (scheme == "http" ? 80 : -1))
        return (scheme, host, port)
    }

    private static func headerValue(_ response: HTTPURLResponse, name: String) -> String? {
        #if canImport(FoundationNetworking)
        let target = name.lowercased()
        for (key, value) in response.allHeaderFields {
            if let keyStr = key as? String, keyStr.lowercased() == target {
                if let strVal = value as? String { return strVal }
                return String(describing: value)
            }
        }
        return nil
        #else
        return response.value(forHTTPHeaderField: name)
        #endif
    }

    internal static func firstTokenHeader(_ response: HTTPURLResponse, name: String) -> String? {
        guard let raw = headerValue(response, name: name) else { return nil }
        for part in raw.split(separator: ",") {
            let trimmed = part.trimmingCharacters(in: .whitespacesAndNewlines)
            if !trimmed.isEmpty {
                return trimmed
            }
        }
        return nil
    }

    internal static func parseRetryAfter(_ raw: String?, now: Date = Date()) -> TimeInterval? {
        guard let raw = raw?.trimmingCharacters(in: .whitespacesAndNewlines), !raw.isEmpty else {
            return nil
        }
        let first = raw.split(separator: ",").first.map {
            $0.trimmingCharacters(in: .whitespacesAndNewlines)
        } ?? raw
        if let seconds = Double(first), seconds.isFinite {
            return max(0, seconds)
        }
        let formats = [
            "EEE, dd MMM yyyy HH:mm:ss zzz",
            "EEEE, dd-MMM-yy HH:mm:ss zzz",
            "EEE MMM d HH:mm:ss yyyy",
        ]
        for fmt in formats {
            let formatter = DateFormatter()
            formatter.locale = Locale(identifier: "en_US_POSIX")
            formatter.timeZone = TimeZone(secondsFromGMT: 0)
            formatter.dateFormat = fmt
            if let date = formatter.date(from: raw) {
                return max(0, date.timeIntervalSince(now))
            }
        }
        return nil
    }

    private func sendOnce(_ req: URLRequest) async throws -> (Data, HTTPURLResponse) {
        #if canImport(FoundationNetworking)
        let (data, response): (Data, URLResponse) = try await withCheckedThrowingContinuation { continuation in
            let task = session.dataTask(with: req) { data, response, error in
                if let error {
                    continuation.resume(throwing: error)
                    return
                }
                guard let response else {
                    continuation.resume(throwing: ThoonError.invalidResponse)
                    return
                }
                continuation.resume(returning: (data ?? Data(), response))
            }
            task.resume()
        }
        #else
        let delegate = NoRedirectDelegate()
        let (data, response) = try await session.data(for: req, delegate: delegate)
        #endif
        guard let http = response as? HTTPURLResponse else {
            throw ThoonError.invalidResponse
        }
        return (data, http)
    }

    private func perform(_ initialReq: URLRequest) async throws -> (Data, HTTPURLResponse) {
        guard let initialURL = initialReq.url else {
            throw ThoonError.invalidUrl
        }
        let initialOrigin = Self.origin(of: initialURL)
        var currentReq = initialReq
        var stayedSameOrigin = true

        for hop in 0...Self.maxRedirects {
            let (data, http) = try await sendOnce(currentReq)
            let code = http.statusCode
            let isRedirect = code == 301 || code == 302 || code == 303 || code == 307 || code == 308
            guard isRedirect else {
                return (data, http)
            }

            if hop >= Self.maxRedirects {
                throw ThoonError.redirectRefused("exceeded maximum of \(Self.maxRedirects) redirects")
            }

            guard let location = Self.headerValue(http, name: "Location")?.trimmingCharacters(in: .whitespacesAndNewlines),
                  !location.isEmpty,
                  let baseURL = currentReq.url,
                  let nextURL = URL(string: location, relativeTo: baseURL)?.absoluteURL,
                  let dst = Self.origin(of: nextURL) else {
                throw ThoonError.redirectRefused("redirect missing valid destination URL")
            }

            guard dst.scheme == "http" || dst.scheme == "https" else {
                throw ThoonError.redirectRefused("unsupported redirect scheme: \(dst.scheme)")
            }

            let src = Self.origin(of: baseURL)
            if let src, src.scheme == "https", dst.scheme != "https" {
                throw ThoonError.redirectRefused("refused insecure HTTPS -> HTTP redirect")
            }

            guard Self.isTrustedURL(nextURL) else {
                throw ThoonError.redirectRefused("refused untrusted redirect URL: \(nextURL.absoluteString)")
            }

            if initialOrigin == nil || initialOrigin! != dst {
                stayedSameOrigin = false
            }

            var nextReq = URLRequest(url: nextURL, timeoutInterval: currentReq.timeoutInterval)
            let currentMethod = (currentReq.httpMethod ?? "GET").uppercased()
            let shouldSwitchToGet = (code == 303 && currentMethod != "GET" && currentMethod != "HEAD")
                || ((code == 301 || code == 302) && currentMethod == "POST")

            if shouldSwitchToGet {
                nextReq.httpMethod = "GET"
                nextReq.httpBody = nil
            } else {
                nextReq.httpMethod = currentMethod
                nextReq.httpBody = currentReq.httpBody
            }

            for (key, value) in currentReq.allHTTPHeaderFields ?? [:] {
                let lower = key.lowercased()
                if !stayedSameOrigin && Self.sensitiveHeaders.contains(lower) {
                    continue
                }
                if shouldSwitchToGet && (lower == "content-type" || lower == "content-length") {
                    continue
                }
                nextReq.setValue(value, forHTTPHeaderField: key)
            }

            currentReq = nextReq
        }

        throw ThoonError.redirectRefused("exceeded maximum of \(Self.maxRedirects) redirects")
    }

    private func boundedErrorBody(_ data: Data) -> String? {
        guard !data.isEmpty else { return nil }
        let slice = data.count > Self.maxErrorBodyBytes ? data.prefix(Self.maxErrorBodyBytes) : data
        return String(decoding: slice, as: UTF8.self)
    }

    private func httpError(statusCode: Int, data: Data, response: HTTPURLResponse) -> ThoonError {
        let retryAfter = statusCode == 429 || statusCode == 503
            ? Self.parseRetryAfter(Self.headerValue(response, name: "Retry-After"))
            : nil
        return .httpStatus(statusCode, body: boundedErrorBody(data), retryAfterSeconds: retryAfter)
    }

    private func readSkew(_ res: HTTPURLResponse) -> ThoonSkew? {
        let minVersion = Self.firstTokenHeader(res, name: "X-Thoon-Min-Version")
        let status = Self.firstTokenHeader(res, name: "X-Thoon-Skew-Status")
        let rawOffered = Self.firstTokenHeader(res, name: "X-Thoon-Offered")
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

    internal static func scrubPII(_ text: String, maxBytes: Int) -> String {
        var result = text
        let patterns: [(String, String)] = [
            (#"(?i)Bearer\s+[A-Za-z0-9._~+/=-]+"#, "Bearer [REDACTED]"),
            (#"/Users/[^/\s:]+/"#, "/Users/[REDACTED]/"),
            (#"/home/[^/\s:]+/"#, "/home/[REDACTED]/"),
            (#"[A-Za-z]:\\Users\\[^\\\s:]+\\"#, #"C:\Users\[REDACTED]\"#),
            (#"[A-Za-z0-9._%+-]+@[A-Za-z0-9.-]+\.[A-Za-z]{2,}"#, "[REDACTED_EMAIL]"),
        ]
        for (pattern, replacement) in patterns {
            if let regex = try? NSRegularExpression(pattern: pattern, options: []) {
                let range = NSRange(result.startIndex..<result.endIndex, in: result)
                result = regex.stringByReplacingMatches(in: result, options: [], range: range, withTemplate: replacement)
            }
        }
        if result.utf8.count > maxBytes {
            var end = result.startIndex
            var total = 0
            for ch in result {
                let len = ch.utf8.count
                if total + len > maxBytes { break }
                total += len
                end = result.index(after: end)
            }
            result = String(result[..<end])
        }
        return result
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
            let trimmed = etag.trimmingCharacters(in: .whitespacesAndNewlines)
            ifNoneMatch = trimmed.isEmpty ? nil : trimmed
        } else {
            ifNoneMatch = await cache.etag(for: cacheKey)
        }

        var req = URLRequest(url: url, timeoutInterval: options.requestTimeout)
        applyHeaders(&req, includeLicense: true, etag: ifNoneMatch)
        let (data, http) = try await perform(req)
        let skew = readSkew(http)
        let respETag = Self.headerValue(http, name: "ETag")?.trimmingCharacters(in: .whitespacesAndNewlines)

        switch http.statusCode {
        case 204:
            return .upToDate(skew: skew, etag: respETag)
        case 304:
            let resolvedETag = (respETag?.isEmpty == false ? respETag : nil) ?? ifNoneMatch
            if let resolvedETag, etag == nil {
                await cache.setETag(resolvedETag, for: cacheKey)
            }
            return .notModified(skew: skew, etag: resolvedETag)
        case 426:
            if data.count > Self.maxJSONBytes {
                throw ThoonError.payloadTooLarge(maxBytes: Self.maxJSONBytes)
            }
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
            if data.count > Self.maxJSONBytes {
                throw ThoonError.payloadTooLarge(maxBytes: Self.maxJSONBytes)
            }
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
            throw httpError(statusCode: http.statusCode, data: data, response: http)
        }
    }

    public func downloadVerified(asset: ThoonAsset) async throws -> Data {
        guard let url = URL(string: asset.url) else { throw ThoonError.invalidUrl }
        guard Self.isTrustedURL(url) else { throw ThoonError.untrustedUrl(asset.url) }
        let expected = try Self.normalizeSHA256(asset.sha256)

        // Never send X-Device-Id, X-License-Key, Authorization, or Cookie to asset URLs.
        let req = URLRequest(url: url, timeoutInterval: options.downloadTimeout)
        let (data, http) = try await perform(req)
        guard (200...299).contains(http.statusCode) else {
            throw httpError(statusCode: http.statusCode, data: data, response: http)
        }
        let actual = Self.sha256Hex(data)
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
                #if canImport(FoundationNetworking)
                try fm.removeItem(at: destinationURL)
                try fm.moveItem(at: tmpURL, to: destinationURL)
                #else
                _ = try fm.replaceItemAt(destinationURL, withItemAt: tmpURL)
                #endif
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
            "errorType": Self.scrubPII(report.errorType, maxBytes: 256),
            "message": Self.scrubPII(report.message, maxBytes: 2_048),
        ]
        if let signature = report.signature {
            payload["signature"] = Self.scrubPII(signature, maxBytes: 256)
        }
        if let stack = report.stack {
            payload["stack"] = Self.scrubPII(stack, maxBytes: 16_384)
        }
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
            let trimmed = etag.trimmingCharacters(in: .whitespacesAndNewlines)
            ifNoneMatch = trimmed.isEmpty ? nil : trimmed
        } else {
            ifNoneMatch = await cache.etag(for: cacheKey)
        }

        var req = URLRequest(url: url, timeoutInterval: options.requestTimeout)
        applyHeaders(&req, includeLicense: true, etag: ifNoneMatch)
        let (data, http) = try await perform(req)
        let respETag = Self.headerValue(http, name: "ETag")?.trimmingCharacters(in: .whitespacesAndNewlines)

        if http.statusCode == 304 {
            return ThoonChangelogPage(
                channel: ch,
                releases: [],
                nextCursor: nil,
                etag: (respETag?.isEmpty == false ? respETag : nil) ?? ifNoneMatch,
                notModified: true
            )
        }
        guard http.statusCode == 200 else {
            throw httpError(statusCode: http.statusCode, data: data, response: http)
        }
        if data.count > Self.maxJSONBytes {
            throw ThoonError.payloadTooLarge(maxBytes: Self.maxJSONBytes)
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
        var req = URLRequest(url: finalUrl, timeoutInterval: min(options.requestTimeout, 5))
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
            throw httpError(statusCode: http.statusCode, data: data, response: http)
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
