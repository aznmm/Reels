// swift-tools-version: 6.2
import PackageDescription

let package = Package(
    name: "ReelCore",
    platforms: [.tvOS(.v26), .iOS(.v26), .macOS(.v15)],
    products: [.library(name: "ReelCore", targets: ["ReelCore"])],
    targets: [
        .target(name: "ReelCore"),
        .testTarget(name: "ReelCoreTests", dependencies: ["ReelCore"], resources: [.copy("Fixtures")]),
    ]
)
