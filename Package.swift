// swift-tools-version: 6.2
import PackageDescription

/// Engine and mesh code is always optimised so perft, search and SDF meshing stay fast in debug test runs.
let optimised: [SwiftSetting] = [.unsafeFlags(["-O"], .when(configuration: .debug))]

let package = Package(
    name: "Gambora",
    platforms: [.macOS(.v15)],
    products: [
        .library(name: "GamboraCore", targets: ["GamboraCore"]),
        .library(name: "GamboraAI", targets: ["GamboraAI"]),
        .library(name: "GamboraNet", targets: ["GamboraNet"]),
        .library(name: "GamboraReplay", targets: ["GamboraReplay"]),
        .library(name: "GamboraRenderer", targets: ["GamboraRenderer"]),
        .library(name: "GamboraAudio", targets: ["GamboraAudio"]),
        .library(name: "GamboraUI", targets: ["GamboraUI"]),
        .executable(name: "GamboraApp", targets: ["GamboraApp"]),
        .executable(name: "GamboraRenderTool", targets: ["GamboraRenderTool"])
    ],
    dependencies: [
        .package(url: "https://github.com/ml-explore/mlx-swift", .upToNextMinor(from: "0.33.0"))
    ],
    targets: [
        .target(name: "GamboraCore", swiftSettings: optimised),
        .target(name: "GamboraAI", dependencies: ["GamboraCore", .product(name: "MLX", package: "mlx-swift")], swiftSettings: optimised),
        .target(name: "GamboraNet", dependencies: ["GamboraCore"]),
        .target(name: "GamboraReplay", dependencies: ["GamboraCore", "GamboraAI"], resources: [.copy("Classics")]),
        .target(name: "GamboraRenderer", dependencies: ["GamboraCore"], swiftSettings: optimised),
        .target(name: "GamboraAudio", swiftSettings: optimised),
        .target(name: "GamboraUI", dependencies: ["GamboraCore", "GamboraAI", "GamboraNet", "GamboraReplay", "GamboraRenderer", "GamboraAudio"]),
        .executableTarget(name: "GamboraApp", dependencies: ["GamboraUI"]),
        // Developer tool: renders verification PNGs, the app icon and the bundled sample games. Never shipped in the app.
        .executableTarget(name: "GamboraRenderTool", dependencies: ["GamboraCore", "GamboraAI", "GamboraReplay", "GamboraRenderer", "GamboraUI"]),
        .testTarget(name: "GamboraTests", dependencies: ["GamboraCore", "GamboraAI", "GamboraNet", "GamboraReplay", "GamboraRenderer", "GamboraAudio", "GamboraUI"])
    ],
    swiftLanguageModes: [.v5]
)
