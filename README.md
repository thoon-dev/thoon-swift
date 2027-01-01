# Thoon SDK for Swift

Update checks, verified downloads, changelogs, and Crash Guard reports for macOS, iOS, and CLI apps distributed with [Thoon](https://thoon.dev). Zero external runtime dependencies (Foundation and CryptoKit only). Requires Swift 6 and macOS 13+ or iOS 16+.

> [!WARNING]
> Experimental, before v1. The API can still change. There is no tagged version yet.

```swift
// Package.swift
dependencies: [
    .package(url: "https://github.com/thoon-dev/thoon-swift", branch: "main"),
],
targets: [
    .target(name: "MyApp", dependencies: [
        .product(name: "ThoonCore", package: "thoon-swift"),
    ]),
]
```

| Product | For |
| --- | --- |
| [`ThoonCore`](Sources/ThoonCore) | `Sendable` client, ETag/304, structured 426, changelog, SHA-256 verification, and Crash Guard |
| [`ThoonSparkle`](Sources/ThoonSparkle) | `@MainActor` Sparkle 2 bridge: appcast URL and Crash Guard without importing Sparkle |
| [`ThoonSwiftUI`](Sources/ThoonSwiftUI) | `@MainActor` `ObservableObject` state wrapper exposing `status` and `lastError` |

```swift
import Foundation
import ThoonCore

let client = try ThoonClient(options: ThoonOptions(
    org: "acme",
    project: "desktop",
    currentVersion: "1.2.0"
))

switch try await client.checkUpdate() {
case let .available(release, asset?, _, _):
    let fileURL = try await client.downloadVerified(asset: asset, to: destinationURL)
    print(release.version, fileURL.path)
case let .available(release, nil, _, _):
    print("Update \(release.version) available, no matching asset for this platform/arch")
case let .manualUpdateRequired(details, _):
    print("Manual update required:", details?.minimumVersion ?? "")
case .notModified, .upToDate:
    break
}

try await client.reportStart()
```

## Test

```bash
swift test
```

On macOS Command Line Tools without XCTest, run the built-in smoke test target:

```bash
swift run ThoonSmokeTest
```

## Other languages

[TypeScript](https://github.com/thoon-dev/thoon-ts) · [Go](https://github.com/thoon-dev/thoon-go) · [Rust](https://github.com/thoon-dev/thoon-rs) · [Python](https://github.com/thoon-dev/thoon-python) · [.NET](https://github.com/thoon-dev/thoon-dotnet) · [Dart and Flutter](https://github.com/thoon-dev/thoon-dart) · [Java and Kotlin](https://github.com/thoon-dev/thoon-java) · [C++](https://github.com/thoon-dev/thoon-cpp)

[Thoon](https://thoon.dev) · [Docs](https://docs.thoon.dev) · [CLI and GitHub Actions](https://github.com/thoon-dev/thoon) · [Examples](https://github.com/thoon-dev/examples)

## License

[MIT](LICENSE)
