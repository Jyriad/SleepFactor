// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "SleepFactorKit",
    platforms: [.iOS(.v18), .macOS(.v14)],
    products: [
        .library(name: "SleepFactorKit", targets: ["SleepFactorKit"])
    ],
    targets: [
        .target(name: "SleepFactorKit"),
        .testTarget(
            name: "SleepFactorKitTests",
            dependencies: ["SleepFactorKit"],
            resources: [.copy("Fixtures")]
        ),
    ]
)
