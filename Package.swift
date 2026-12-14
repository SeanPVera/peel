// swift-tools-version: 5.9
import PackageDescription

let package = Package(
    name: "Peel",
    platforms: [.macOS(.v13)],
    products: [.executable(name: "smoke-test", targets: ["SmokeTest"])],
    targets: [
        .target(name: "PeelCore"),
        .executableTarget(name: "PeelDesktop", dependencies: ["PeelCore"]),
        .plugin(name: "PackageApp", capability: .buildTool(), dependencies: ["PeelDesktop"]),
        .executableTarget(name: "SmokeTest", plugins: ["PackageApp"]),
        .testTarget(name: "PeelCoreTests", dependencies: ["PeelCore"])
    ]
)
