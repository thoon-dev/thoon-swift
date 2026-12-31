// swift-tools-version: 5.9
import PackageDescription

let package = Package(
    name: "ThoonSDK",
    platforms: [
        .macOS(.v13),
        .iOS(.v16),
    ],
    products: [
        .library(name: "ThoonCore", targets: ["ThoonCore"]),
        .library(name: "ThoonSparkle", targets: ["ThoonSparkle"]),
        .library(name: "ThoonSwiftUI", targets: ["ThoonSwiftUI"]),
        .executable(name: "ThoonSmokeTest", targets: ["ThoonSmokeTest"]),
    ],
    targets: [
        .target(name: "ThoonCore"),
        .target(name: "ThoonSparkle", dependencies: ["ThoonCore"]),
        .target(name: "ThoonSwiftUI", dependencies: ["ThoonCore"]),
        .executableTarget(
            name: "ThoonSmokeTest",
            dependencies: ["ThoonCore", "ThoonSparkle", "ThoonSwiftUI"]
        ),
        .testTarget(name: "ThoonSDKTests", dependencies: ["ThoonCore"]),
    ]
)
