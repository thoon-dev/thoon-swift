import CryptoKit
import Foundation

/// Minimal zero-dependency Swift SDK for Thoon (Foundation + CryptoKit).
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

    public init(
        org: String,
        project: String,
        channel: String = "stable",
        currentVersion: String,
        platform: String = ThoonClient.defaultPlatform,
        arch: String = ThoonClient.defaultArch,
        deviceId: String? = nil,
        licenseKey: String? = nil,
        baseUrl: URL = URL(string: "https://api.thoon.dev")!,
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
    public let sha256: String?
    public let url: String
}

public struct ThoonRelease: Codable, Sendable, Equatable {
    public let version: String
    public let notes: String?
    public let assets: [ThoonAsset]
}

public struct ThoonSkew: Sendable, Equatable {
    public let minVersion: String
    public let status: String?
}

public enum ThoonUpdateCheck: Sendable, Equatable {
    case upToDate(skew: ThoonSkew?)
    case available(release: ThoonRelease, asset: ThoonAsset?, skew: ThoonSkew?)
    case manualUpdateRequired(skew: ThoonSkew?)
}

public struct ThoonCrashReport: Codable, Sendable {
    public let errorType: String
    public let message: String
    public let signature: String

    public init(errorType: String, message: String, signature: String) {
        self.errorType = errorType
        self.message = message
        self.signature = signature
    }
}

public struct ThoonChangelogEntry: Codable, Sendable, Equatable {
    public let id: String
    public let version: String
    public let notes: String?
    public let publishedAt: String?
    public let critical: Bool?
}

public struct ThoonChangelogPage: Codable, Sendable, Equatable {
    public let channel: String
    public let releases: [ThoonChangelogEntry]
    public let nextCursor: String?
}

public enum ThoonError: Error, Sendable, Equatable {
    case httpStatus(Int)
    case checksumMismatch(expected: String, actual: String)
    case missingChecksum
    case invalidUrl
}

public final class ThoonClient: Sendable {
    public let options: ThoonOptions
    private let session: URLSession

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

    public init(options: ThoonOptions, session: URLSession = .shared) {
        self.options = options
        self.session = session
    }

    private func feedBase() -> URL {
        if let custom = options.feedBaseUrl {
            return custom.appendingPathComponent("ch").appendingPathComponent(options.channel)
        }
        return options.baseUrl
            .appendingPathComponent("u")
            .appendingPathComponent(options.org)
            .appendingPathComponent(options.project)
            .appendingPathComponent("ch")
            .appendingPathComponent(options.channel)
    }

    private func applyHeaders(_ req: inout URLRequest, includeLicense: Bool) {
        if let deviceId = options.deviceId, !deviceId.isEmpty {
            req.setValue(deviceId, forHTTPHeaderField: "X-Device-Id")
        }
        if includeLicense, let licenseKey = options.licenseKey, !licenseKey.isEmpty {
            req.setValue(licenseKey, forHTTPHeaderField: "X-License-Key")
        }
    }

    private func readSkew(_ res: HTTPURLResponse) -> ThoonSkew? {
        guard let minVersion = res.value(forHTTPHeaderField: "X-Thoon-Min-Version") else {
            return nil
        }
        return ThoonSkew(
            minVersion: minVersion,
            status: res.value(forHTTPHeaderField: "X-Thoon-Skew-Status")
        )
    }

    public func checkUpdate() async throws -> ThoonUpdateCheck {
        var components = URLComponents(
            url: feedBase().appendingPathComponent("generic.json"),
            resolvingAgainstBaseURL: false
        )
        components?.queryItems = [
            URLQueryItem(name: "platform", value: options.platform),
            URLQueryItem(name: "arch", value: options.arch),
            URLQueryItem(name: "currentVersion", value: options.currentVersion),
        ]
        // URLComponents leaves "+" as it is, which a server reads as a space
        let query = components?.percentEncodedQuery
        components?.percentEncodedQuery = query?.replacingOccurrences(of: "+", with: "%2B")
        guard let url = components?.url else { throw ThoonError.invalidUrl }
        var req = URLRequest(url: url)
        applyHeaders(&req, includeLicense: true)
        let (data, response) = try await session.data(for: req)
        let http = response as! HTTPURLResponse
        let skew = readSkew(http)
        switch http.statusCode {
        case 204:
            return .upToDate(skew: skew)
        case 426:
            return .manualUpdateRequired(skew: skew)
        case 200...299:
            let release = try JSONDecoder().decode(ThoonRelease.self, from: data)
            let asset = Self.selectAsset(release.assets, platform: options.platform, arch: options.arch)
            return .available(release: release, asset: asset, skew: skew)
        default:
            throw ThoonError.httpStatus(http.statusCode)
        }
    }

    public func downloadVerified(asset: ThoonAsset) async throws -> Data {
        guard let url = URL(string: asset.url) else { throw ThoonError.invalidUrl }
        guard let expected = asset.sha256, !expected.isEmpty else { throw ThoonError.missingChecksum }
        // Without the device ID and license key, as the file can be on another server
        let (data, response) = try await session.data(for: URLRequest(url: url))
        let http = response as! HTTPURLResponse
        guard (200...299).contains(http.statusCode) else {
            throw ThoonError.httpStatus(http.statusCode)
        }
        let actual = SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
        if actual != expected.lowercased() {
            throw ThoonError.checksumMismatch(expected: expected.lowercased(), actual: actual)
        }
        return data
    }

    public func reportStart() async throws {
        let payload: [String: String] = [
            "version": options.currentVersion,
            "channel": options.channel,
            "platform": options.platform,
            "arch": options.arch,
        ]
        try await postReport(suffix: "boot-ok", payload: payload)
    }

    public func reportCrash(_ report: ThoonCrashReport) async throws {
        let payload: [String: String] = [
            "version": options.currentVersion,
            "channel": options.channel,
            "platform": options.platform,
            "arch": options.arch,
            "errorType": report.errorType,
            "message": report.message,
            "signature": report.signature,
        ]
        try await postReport(suffix: nil, payload: payload)
    }

    public func changelog(since: String? = nil, limit: Int? = nil) async throws -> ThoonChangelogPage {
        var components = URLComponents(
            url: feedBase().appendingPathComponent("changelog.json"),
            resolvingAgainstBaseURL: false
        )
        var items: [URLQueryItem] = []
        if let since { items.append(URLQueryItem(name: "since", value: since)) }
        if let limit { items.append(URLQueryItem(name: "limit", value: String(limit))) }
        if !items.isEmpty { components?.queryItems = items }
        guard let url = components?.url else { throw ThoonError.invalidUrl }
        var req = URLRequest(url: url)
        applyHeaders(&req, includeLicense: true)
        let (data, response) = try await session.data(for: req)
        let http = response as! HTTPURLResponse
        guard http.statusCode == 200 else {
            throw ThoonError.httpStatus(http.statusCode)
        }
        return try JSONDecoder().decode(ThoonChangelogPage.self, from: data)
    }

    private func postReport(suffix: String?, payload: [String: String]) async throws {
        var url = options.baseUrl
            .appendingPathComponent("c")
            .appendingPathComponent(options.project)
        if let suffix { url = url.appendingPathComponent(suffix) }
        var components = URLComponents(url: url, resolvingAgainstBaseURL: false)
        components?.queryItems = [URLQueryItem(name: "org", value: options.org)]
        guard let finalUrl = components?.url else { throw ThoonError.invalidUrl }
        var req = URLRequest(url: finalUrl)
        req.httpMethod = "POST"
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        applyHeaders(&req, includeLicense: false)
        req.httpBody = try JSONEncoder().encode(payload)
        let (_, response) = try await session.data(for: req)
        let http = response as! HTTPURLResponse
        guard (200...299).contains(http.statusCode) else {
            throw ThoonError.httpStatus(http.statusCode)
        }
    }

    public static func selectAsset(
        _ assets: [ThoonAsset],
        platform: String,
        arch: String
    ) -> ThoonAsset? {
        func pick(_ component: String) -> ThoonAsset? {
            let matching = assets.filter {
                $0.kind == "full"
                    && ($0.component ?? "main") == component
                    && ($0.platform == platform || $0.platform == "any")
            }
            return matching.first { $0.arch == arch } ?? matching.first { $0.arch == "universal" }
        }
        return pick("main") ?? pick("cli")
    }
}
