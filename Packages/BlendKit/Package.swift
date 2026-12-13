// swift-tools-version: 6.4
import PackageDescription

let package = Package(
    name: "BlendKit",
    platforms: [
        .iOS(.v18),
        .macOS(.v15),
    ],
    products: [
        .library(name: "BlendKit", targets: ["BlendKit"]),
        .executable(name: "blend-render", targets: ["blend-render"]),
    ],
    dependencies: [
        .package(path: "../KraKit"),
    ],
    targets: [
        .target(
            name: "BlendKit",
            dependencies: ["KraKit"],
            swiftSettings: [.enableUpcomingFeature("ApproachableConcurrency")]
        ),
        .executableTarget(
            name: "blend-render",
            dependencies: ["BlendKit", "KraKit"],
            swiftSettings: [.enableUpcomingFeature("ApproachableConcurrency")]
        ),
        .testTarget(
            name: "BlendKitTests",
            dependencies: ["BlendKit", "KraKit"],
            exclude: ["Fixtures"],
            swiftSettings: [.enableUpcomingFeature("ApproachableConcurrency")]
        ),
    ]
)
