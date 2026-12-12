// swift-tools-version:5.9
import PackageDescription

let package = Package(
    name: "HammerSlip",
    platforms: [.macOS(.v13)],
    products: [
        .executable(name: "HammerSlip", targets: ["HammerSlip"]),
    ],
    targets: [
        // Everything that isn't the window: label drawing, label sizes, the Whatnot connection,
        // printing, settings, sales log, diagnostics and updates. Covered by the unit tests.
        .target(name: "HammerSlipCore", path: "Sources/HammerSlipCore"),
        // The app itself (SwiftUI windows).
        .executableTarget(name: "HammerSlip", dependencies: ["HammerSlipCore"],
                          path: "Sources/HammerSlip"),
        .testTarget(name: "HammerSlipCoreTests", dependencies: ["HammerSlipCore"],
                    path: "Tests/HammerSlipCoreTests"),
    ]
)
