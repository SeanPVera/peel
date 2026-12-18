// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "Peel",
    platforms: [
        .macOS(.v13)
    ],
    products: [
        .executable(name: "Peel", targets: ["Peel"]),
        .library(name: "PeelKit", targets: ["PeelKit"]),
        .library(name: "PeelAppBundle", targets: ["PeelAppBundle"])
    ],
    targets: [
        .target(
            name: "PeelKit",
            path: "Sources/PeelKit",
            swiftSettings: [.swiftLanguageMode(.v5)]
        ),
        .executableTarget(
            name: "Peel",
            dependencies: ["PeelKit"],
            path: "Sources/PeelApp",
            swiftSettings: [.swiftLanguageMode(.v5)]
        ),
        .plugin(
            name: "AssembleAppPlugin",
            capability: .buildTool(),
            dependencies: ["Peel"],
            path: "Plugins/AssembleAppPlugin"
        ),
        .target(
            name: "PeelAppBundle",
            path: "Sources/PeelAppBundle",
            swiftSettings: [.swiftLanguageMode(.v5)],
            plugins: ["AssembleAppPlugin"]
        ),
        .testTarget(
            name: "PeelSmokeTests",
            dependencies: ["PeelKit", "PeelAppBundle"],
            path: "Tests/PeelSmokeTests",
            swiftSettings: [.swiftLanguageMode(.v5)]
        )
    ]
)
