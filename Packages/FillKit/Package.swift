// swift-tools-version: 6.4
import PackageDescription

let package = Package(
    name: "FillKit",
    platforms: [
        .iOS(.v18),
        .macOS(.v15),
    ],
    products: [
        .library(name: "FillKit", targets: ["FillKit"]),
    ],
    targets: [
        .target(
            name: "FillKit",
            swiftSettings: [
                .enableUpcomingFeature("ApproachableConcurrency"),
                // pixel loops run a hundred times slower unoptimized, so fills lag in debug builds
                .unsafeFlags(["-O"], .when(configuration: .debug)),
            ]
        ),
        .testTarget(
            name: "FillKitTests",
            dependencies: ["FillKit"],
            swiftSettings: [.enableUpcomingFeature("ApproachableConcurrency")]
        ),
    ]
)
