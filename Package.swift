// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "RexLights",
    platforms: [.macOS(.v14)],
    products: [
        .executable(name: "RexLights", targets: ["RexLights"]),
    ],
    targets: [
        .target(name: "RexLightsCore"),
        .executableTarget(name: "RexLights", dependencies: ["RexLightsCore"]),
        .testTarget(name: "RexLightsTests", dependencies: ["RexLights", "RexLightsCore"]),
        .testTarget(name: "RexLightsCoreTests", dependencies: ["RexLightsCore"]),
    ]
)
