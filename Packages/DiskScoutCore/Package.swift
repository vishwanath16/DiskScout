// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "DiskScoutCore",
    platforms: [.macOS(.v14)],
    products: [
        .library(name: "DiskScoutCore", targets: ["DiskScoutCore"]),
        .executable(name: "diskscout-cli", targets: ["diskscout-cli"]),
    ],
    targets: [
        // The engine. Foundation + system frameworks only — no SwiftUI/AppKit,
        // so everything here is testable from `swift test`.
        .target(
            name: "DiskScoutCore",
            linkerSettings: [.linkedFramework("DiskArbitration")]
        ),
        // Terminal front-end for scanning/benchmarking the engine.
        .executableTarget(
            name: "diskscout-cli",
            dependencies: ["DiskScoutCore"]
        ),
        .testTarget(
            name: "DiskScoutCoreTests",
            dependencies: ["DiskScoutCore"]
        ),
    ]
)
