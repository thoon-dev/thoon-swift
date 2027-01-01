#if os(macOS)
import Foundation
import ThoonCore

/// Protocol describing the subset of a Sparkle 2 `SPUUpdater` / `SPUStandardUpdaterController`
/// needed to feed Thoon channel URLs without importing Sparkle.
@MainActor
public protocol ThoonSparkleFeedDriver: AnyObject {
    func setFeedURL(_ url: URL?)
    func checkForUpdatesInBackground()
}

/// Companion bridge connecting Sparkle 2 apps to Thoon `appcast.xml` feeds and Crash Guard.
/// Zero Sparkle import required.
public final class ThoonSparkleBridge: Sendable {
    public let client: ThoonClient

    public init(client: ThoonClient) {
        self.client = client
    }

    /// Returns the Sparkle `appcast.xml` feed URL for a channel (defaults to `client.options.channel`).
    public func appcastURL(channel: String? = nil) throws -> URL {
        try client.urls(channel: channel).appcast
    }

    /// Static helper to build a Sparkle `appcast.xml` URL for a given org, project, and channel.
    public static func appcastURL(
        org: String,
        project: String,
        channel: String = "stable",
        baseURL: URL = ThoonOptions.defaultBaseURL,
        feedBaseURL: URL? = nil
    ) throws -> URL {
        let options = ThoonOptions(
            org: org,
            project: project,
            channel: channel,
            currentVersion: "0.0.0",
            baseUrl: baseURL,
            feedBaseUrl: feedBaseURL
        )
        return try ThoonClient.urls(for: options, channel: channel).appcast
    }

    /// Points a Sparkle updater driver at the resolved `appcast.xml` URL for `channel`.
    @MainActor
    @discardableResult
    public func configure(driver: ThoonSparkleFeedDriver, channel: String? = nil) throws -> URL {
        let url = try appcastURL(channel: channel)
        driver.setFeedURL(url)
        return url
    }

    /// Reports a successful launch to Crash Guard after Sparkle has booted the app.
    public func reportStart() async throws {
        try await client.reportStart()
    }

    /// Reports an updater or runtime error to Crash Guard tagged for Sparkle.
    public func reportSparkleError(
        errorType: String = "sparkle_error",
        message: String,
        signature: String? = nil
    ) async throws {
        let report = ThoonCrashReport(
            errorType: errorType,
            message: message,
            signature: signature ?? "sparkle:\(errorType)"
        )
        try await client.reportCrash(report)
    }

    /// Convenience helper that configures the feed URL and triggers a background update check.
    @MainActor
    @discardableResult
    public func checkForUpdates(driver: ThoonSparkleFeedDriver, channel: String? = nil) throws -> URL {
        let url = try configure(driver: driver, channel: channel)
        driver.checkForUpdatesInBackground()
        return url
    }
}
#endif
