// swift-tools-version: 6.2
import PackageDescription

let package = Package(
    name: "ReelPlayer",
    platforms: [.tvOS(.v26), .iOS(.v26), .macOS(.v15)],
    products: [.library(name: "ReelPlayerKit", targets: ["ReelPlayerKit"])],
    dependencies: [
        .package(path: "../ReelCore"),
        .package(url: "https://github.com/superuser404notfound/AetherEngine", exact: "7.59.0"),
    ],
    targets: [
        .target(name: "ReelPlayerKit", dependencies: [
            .product(name: "ReelCore", package: "ReelCore"),
            .product(name: "AetherEngine", package: "AetherEngine"),
        ]),
    ]
)
