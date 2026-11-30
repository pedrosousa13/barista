// swift-tools-version: 5.9
import PackageDescription

let package = Package(
    name: "Barista",
    platforms: [.macOS(.v13)],
    products: [
        .executable(name: "barista", targets: ["Barista"]),
        .library(name: "BaristaCore", targets: ["BaristaCore"]),
    ],
    targets: [
        // Pure engine: power assertions, process scanning, turn detection,
        // rules, and the power-decision function. No SwiftUI, fully testable.
        .target(name: "BaristaCore"),
        // The menu bar app. Thin SwiftUI layer over BaristaCore.
        .executableTarget(
            name: "Barista",
            dependencies: ["BaristaCore"]
        ),
        .testTarget(
            name: "BaristaCoreTests",
            dependencies: ["BaristaCore"]
        ),
        .testTarget(
            name: "BaristaTests",
            dependencies: ["Barista", "BaristaCore"]
        ),
    ]
)
