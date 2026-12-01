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
            dependencies: ["BaristaCore", "Sparkle"],
            linkerSettings: [
                // Find Sparkle.framework in Barista.app/Contents/Frameworks.
                .unsafeFlags(["-Xlinker", "-rpath", "-Xlinker", "@executable_path/../Frameworks"]),
            ]
        ),
        // In-app updates: Sparkle's own prebuilt package, pinned by checksum
        // (the same one Sparkle's Package.swift pins). The app bundle embeds
        // Sparkle.framework (see Makefile).
        .binaryTarget(
            name: "Sparkle",
            url: "https://github.com/sparkle-project/Sparkle/releases/download/2.10.1/Sparkle-for-Swift-Package-Manager.zip",
            checksum: "4c2e48a3e50ebcc2c88a58a4c7264a1a99c3c31857ce754357afb9cdb323022a"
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
