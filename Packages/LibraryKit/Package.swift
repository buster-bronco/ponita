// swift-tools-version: 6.4
import PackageDescription

let package = Package(
    name: "LibraryKit",
    platforms: [
        .iOS(.v18),
        .macOS(.v15),
    ],
    products: [
        .library(name: "LibraryKit", targets: ["LibraryKit"]),
    ],
    targets: [
        .target(
            name: "LibraryKit",
            swiftSettings: [.enableUpcomingFeature("ApproachableConcurrency")]
        ),
        .testTarget(
            name: "LibraryKitTests",
            dependencies: ["LibraryKit"],
            swiftSettings: [.enableUpcomingFeature("ApproachableConcurrency")]
        ),
    ]
)
