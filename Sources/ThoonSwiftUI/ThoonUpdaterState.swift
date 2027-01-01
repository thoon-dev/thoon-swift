#if canImport(SwiftUI) && canImport(Combine)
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
        case manualUpdateRequired(details: ThoonManualUpdateDetails?)
        case failed(String)
    }

    @Published public private(set) var status: Status = .idle
    @Published public private(set) var availableRelease: ThoonRelease?
    @Published public private(set) var selectedAsset: ThoonAsset?
    @Published public private(set) var skew: ThoonSkew?
    @Published public private(set) var isChecking: Bool = false
    @Published public private(set) var lastCheckedAt: Date?
    @Published public private(set) var didReportStart: Bool = false
    @Published public private(set) var lastError: String?

    public let client: ThoonClient
    private var activeCheckTask: Task<Void, Never>?
    private var activeStartTask: Task<Void, Never>?

    public init(client: ThoonClient) {
        self.client = client
    }

    public func reportStartIfNeeded() async {
        guard !didReportStart else { return }
        if let active = activeStartTask {
            await active.value
            return
        }
        let task = Task { @MainActor [weak self] in
            guard let self else { return }
            defer { self.activeStartTask = nil }
            do {
                try await self.client.reportStart()
                self.didReportStart = true
                self.lastError = nil
            } catch {
                // Startup telemetry must never interrupt app launch, but expose the error.
                self.lastError = String(describing: error)
            }
        }
        activeStartTask = task
        await task.value
    }

    public func checkForUpdates() async {
        if let active = activeCheckTask {
            await active.value
            return
        }
        let task = Task { @MainActor [weak self] in
            guard let self else { return }
            self.isChecking = true
            self.status = .checking
            self.lastError = nil
            defer {
                self.isChecking = false
                self.lastCheckedAt = Date()
                self.activeCheckTask = nil
            }

            do {
                let result = try await self.client.checkUpdate()
                switch result {
                case let .upToDate(skew, _):
                    self.skew = skew
                    self.availableRelease = nil
                    self.selectedAsset = nil
                    self.status = .upToDate
                case let .notModified(skew, _):
                    if let skew { self.skew = skew }
                    if case .checking = self.status {
                        self.status = self.availableRelease.map {
                            .available(version: $0.version, notes: $0.notes)
                        } ?? .upToDate
                    }
                case let .available(release, asset, skew, _):
                    self.skew = skew
                    self.availableRelease = release
                    self.selectedAsset = asset
                    self.status = .available(version: release.version, notes: release.notes)
                case let .manualUpdateRequired(details, skew):
                    self.skew = skew
                    self.availableRelease = nil
                    self.selectedAsset = nil
                    self.status = .manualUpdateRequired(details: details)
                }
            } catch {
                let message = String(describing: error)
                self.lastError = message
                self.status = .failed(message)
            }
        }
        activeCheckTask = task
        await task.value
    }
}
#endif
