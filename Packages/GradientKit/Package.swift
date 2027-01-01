// swift-tools-version: 6.4
import PackageDescription

let package = Package(
    name: "GradientKit",
    platforms: [
        .iOS(.v18),
        .macOS(.v15),
    ],
    products: [
        .library(name: "GradientKit", targets: ["GradientKit"]),
    ],
    targets: [
        .target(
            name: "GradientKit",
            swiftSettings: [.enableUpcomingFeature("ApproachableConcurrency")]
        ),
    ]
)
