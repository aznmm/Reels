// swift-tools-version: 6.2
import PackageDescription

let package = Package(
    name: "ReelPlayer",
    platforms: [.tvOS(.v26), .macOS(.v15)],
    products: [.library(name: "ReelPlayerKit", targets: ["ReelPlayerKit"])],
    dependencies: [.package(path: "../ReelCore")],
    targets: [
        .target(name: "ReelPlayerKit", dependencies: [.product(name: "ReelCore", package: "ReelCore")]),
    ]
)
