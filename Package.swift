// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "Halo",
    platforms: [.macOS(.v15)],
    products: [
        .executable(name: "HaloApp", targets: ["HaloApp"]),
        .executable(name: "halo", targets: ["halo"]),
        .executable(name: "Bench", targets: ["Bench"]),
    ],
    dependencies: [
        .package(url: "https://github.com/SwiftGraphs/Grape", exact: "1.1.0"),
        .package(url: "https://github.com/gonzalezreal/textual", exact: "0.5.0"),
        .package(url: "https://github.com/swhitty/FlyingFox", exact: "0.28.0"),
        .package(url: "https://github.com/groue/GRDB.swift", exact: "7.12.1"),
        .package(url: "https://github.com/sindresorhus/KeyboardShortcuts", exact: "3.1.0"),
        .package(url: "https://github.com/sparkle-project/Sparkle", exact: "2.11.0"),
    ],
    targets: [
        .target(name: "HaloKit"),
        .target(
            name: "HaloClaudeCode",
            dependencies: ["HaloKit", .product(name: "FlyingFox", package: "FlyingFox")]
        ),
        .target(
            name: "HaloSystem",
            dependencies: ["HaloKit", .product(name: "GRDB", package: "GRDB.swift")]
        ),
        .target(name: "HaloRuntime", dependencies: ["HaloKit"]),
        .target(name: "HaloFixtures", dependencies: ["HaloKit"]),
        .target(
            name: "HaloUI",
            dependencies: [
                "HaloKit",
                .product(name: "ForceSimulation", package: "Grape"),
                .product(name: "Textual", package: "textual"),
                .product(name: "KeyboardShortcuts", package: "KeyboardShortcuts"),
            ]
        ),
        .executableTarget(
            name: "HaloApp",
            dependencies: [
                "HaloKit", "HaloClaudeCode", "HaloSystem", "HaloRuntime", "HaloFixtures", "HaloUI",
                .product(name: "Sparkle", package: "Sparkle"),
            ]
        ),
        .executableTarget(
            name: "halo",
            dependencies: ["HaloKit"],
            // HaloCommandTests import halo with @testable, also in release test builds.
            swiftSettings: [.unsafeFlags(["-enable-testing"], .when(configuration: .release))]
        ),
        .testTarget(name: "HaloKitTests", dependencies: ["HaloKit"]),
        .testTarget(name: "ProviderTests", dependencies: ["HaloKit", "HaloFixtures", "HaloClaudeCode"]),
        .testTarget(name: "HaloUITests", dependencies: ["HaloKit", "HaloUI", "HaloFixtures"]),
        .testTarget(name: "HaloRuntimeTests", dependencies: ["HaloKit", "HaloRuntime", "HaloSystem", "HaloFixtures"]),
        .testTarget(name: "HaloSystemTests", dependencies: ["HaloKit", "HaloSystem"]),
        .testTarget(name: "HaloCommandTests", dependencies: ["halo", "HaloKit", "HaloSystem", "HaloFixtures"]),
        .executableTarget(name: "Bench", dependencies: ["HaloKit", "HaloFixtures"], path: "Tests/Bench"),
    ]
)
