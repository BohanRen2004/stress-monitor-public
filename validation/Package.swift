// swift-tools-version:5.9
import PackageDescription

// Runs the app's own StressCore scoring on public research datasets.
// Kept outside the app's package so it never ends up in the iOS build.
let package = Package(
    name: "StressValidation",
    platforms: [.macOS(.v14)],
    dependencies: [
        .package(path: "../Packages/StressCore"),
    ],
    targets: [
        .executableTarget(name: "StressValidation", dependencies: ["StressCore"]),
    ]
)
