import Combine
import Foundation
import ThoonCore

/// SwiftUI-friendly observable state wrapper around `ThoonClient`.
/// Conforms to `ObservableObject` using `Combine` so it compiles on both
/// Xcode and macOS CommandLineTools without requiring `SwiftUI` at build time.
@MainActor
public final class ThoonUpdaterState: ObservableObject {
    public enum Status: Equatable, Sendable {
        case idle
        case checking
        case upToDate
        case available(version: String, notes: String?)
        case manualUpdateRequired
        case failed(String)
    }

    @Published public private(set) var status: Status = .idle
    @Published public private(set) var availableRelease: ThoonRelease?
    @Published public private(set) var selectedAsset: ThoonAsset?
    @Published public private(set) var skew: ThoonSkew?
    @Published public private(set) var isChecking: Bool = false
    @Published public private(set) var lastCheckedAt: Date?
    @Published public private(set) var didReportStart: Bool = false

    public let client: ThoonClient

    public init(client: ThoonClient) {
        self.client = client
    }

    public func reportStartIfNeeded() async {
        guard !didReportStart else { return }
        do {
            try await client.reportStart()
            didReportStart = true
        } catch {
            // Startup telemetry should never interrupt the app launch.
        }
    }

    public func checkForUpdates() async {
        isChecking = true
        status = .checking
        defer {
            isChecking = false
            lastCheckedAt = Date()
        }

        do {
            let result = try await client.checkUpdate()
            switch result {
            case let .upToDate(skew):
                self.skew = skew
                self.availableRelease = nil
                self.selectedAsset = nil
                self.status = .upToDate
            case let .available(release, asset, skew):
                self.skew = skew
                self.availableRelease = release
                self.selectedAsset = asset
                self.status = .available(version: release.version, notes: release.notes)
            case let .manualUpdateRequired(skew):
                self.skew = skew
                self.availableRelease = nil
                self.selectedAsset = nil
                self.status = .manualUpdateRequired
            }
        } catch {
            self.status = .failed(String(describing: error))
        }
    }
}
