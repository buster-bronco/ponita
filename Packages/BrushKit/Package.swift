// swift-tools-version: 6.4
import PackageDescription

let package = Package(
    name: "BrushKit",
    platforms: [
        .iOS(.v18),
        .macOS(.v15),
    ],
    products: [
        .library(name: "BrushKit", targets: ["BrushKit"]),
    ],
    targets: [
        .target(
            name: "BrushKit",
            swiftSettings: [
                .enableUpcomingFeature("ApproachableConcurrency"),
                // per-sample loops run on every pencil reading
                .unsafeFlags(["-O"], .when(configuration: .debug)),
            ]
        ),
        .testTarget(
            name: "BrushKitTests",
            dependencies: ["BrushKit"],
            swiftSettings: [.enableUpcomingFeature("ApproachableConcurrency")]
        ),
    ]
)
