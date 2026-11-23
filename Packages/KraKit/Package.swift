// swift-tools-version: 6.4
import PackageDescription

let package = Package(
    name: "KraKit",
    platforms: [
        .iOS(.v18),
        .macOS(.v15),
    ],
    products: [
        .library(name: "KraKit", targets: ["KraKit"]),
    ],
    dependencies: [
        .package(url: "https://github.com/weichsel/ZIPFoundation", from: "0.9.19"),
    ],
    targets: [
        .target(
            name: "KraKit",
            dependencies: ["ZIPFoundation"],
            swiftSettings: [.enableUpcomingFeature("ApproachableConcurrency")]
        ),
        .testTarget(
            name: "KraKitTests",
            dependencies: ["KraKit", "ZIPFoundation"],
            swiftSettings: [.enableUpcomingFeature("ApproachableConcurrency")]
        ),
    ]
)
