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
        .package(url: "https://github.com/tadija/AEXML", from: "4.7.4"),
    ],
    targets: [
        // liblzf 3.6, vendored as released
        .target(name: "CLZF", cSettings: [.unsafeFlags(["-Wno-shorten-64-to-32", "-Wno-expansion-to-defined"])]),
        .target(
            name: "KraKit",
            dependencies: ["CLZF", "ZIPFoundation", "AEXML"],
            swiftSettings: [.enableUpcomingFeature("ApproachableConcurrency")]
        ),
        .testTarget(
            name: "KraKitTests",
            dependencies: ["KraKit", "ZIPFoundation", "AEXML"],
            swiftSettings: [.enableUpcomingFeature("ApproachableConcurrency")]
        ),
    ]
)
