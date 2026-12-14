// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "Fluff",
    platforms: [.macOS(.v14)],
    products: [
        .library(name: "FluffKit", targets: ["FluffKit"]),
        .executable(name: "fluff", targets: ["fluff"]),
    ],
    targets: [
        .target(
            name: "FluffKit",
            resources: [.copy("Resources/rules")]
        ),
        .executableTarget(
            name: "fluff",
            dependencies: ["FluffKit"]
        ),
        .testTarget(
            name: "FluffKitTests",
            dependencies: ["FluffKit"]
        ),
    ]
)
