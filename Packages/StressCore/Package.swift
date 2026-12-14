// swift-tools-version:5.9
import PackageDescription

// Pure-Swift scoring logic with no HealthKit dependency, so it can be unit
// tested with `swift test` on any machine (macOS or Linux).
let package = Package(
    name: "StressCore",
    platforms: [.iOS(.v17), .watchOS(.v10), .macOS(.v14)],
    products: [
        .library(name: "StressCore", targets: ["StressCore"]),
    ],
    targets: [
        .target(name: "StressCore"),
        .testTarget(name: "StressCoreTests", dependencies: ["StressCore"]),
    ]
)
