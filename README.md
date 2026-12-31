# Thoon SDK for Swift

Update checks, verified downloads and Crash Guard reports for Swift apps that are published with [Thoon](https://thoon-docs.thoon.workers.dev). Foundation and CryptoKit only. Needs macOS 13 or iOS 16.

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
| [`ThoonCore`](Sources/ThoonCore) | The client, SHA-256 checks and Crash Guard |
| [`ThoonSparkle`](Sources/ThoonSparkle) | Sparkle 2: appcast address and Crash Guard, without importing Sparkle |
| [`ThoonSwiftUI`](Sources/ThoonSwiftUI) | An `ObservableObject` with the state of the updater |

```swift
import Foundation
import ThoonCore

let client = ThoonClient(options: ThoonOptions(
    org: "acme",
    project: "desktop",
    currentVersion: "1.2.0",
    baseUrl: URL(string: "https://thoon-api.thoon.workers.dev")!
))

if case let .available(release, asset?, _) = try await client.checkUpdate() {
    // Throws if the SHA-256 differs
    let data = try await client.downloadVerified(asset: asset)
    print(release.version, data.count)
}
try await client.reportStart()
```

`baseUrl` defaults to `https://api.thoon.dev`, which is not live yet. Until it is, set it to `https://thoon-api.thoon.workers.dev`.

## Test

```bash
swift run ThoonSmokeTest
```

`ThoonSmokeTest` needs no XCTest. With Xcode installed, `swift test` runs the unit tests.

## Other languages

[TypeScript](https://github.com/thoon-dev/thoon-ts) · [Go](https://github.com/thoon-dev/thoon-go) · [Rust](https://github.com/thoon-dev/thoon-rs) · [Python](https://github.com/thoon-dev/thoon-python) · [.NET](https://github.com/thoon-dev/thoon-dotnet) · [Dart and Flutter](https://github.com/thoon-dev/thoon-dart) · [Java and Kotlin](https://github.com/thoon-dev/thoon-java) · [C++](https://github.com/thoon-dev/thoon-cpp)

[Docs](https://thoon-docs.thoon.workers.dev) · [CLI and GitHub Actions](https://github.com/thoon-dev/thoon) · [Examples](https://github.com/thoon-dev/examples)

## License

[MIT](LICENSE)
