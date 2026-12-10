// swift-tools-version:5.9
import PackageDescription

let package = Package(
    name: "ShadowCore",
    platforms: [.iOS(.v17), .macOS(.v14)],
    products: [
        .library(name: "ShadowCore", targets: ["ShadowCore"]),
    ],
    targets: [
        .target(name: "ShadowCore"),
        .testTarget(name: "ShadowCoreTests", dependencies: ["ShadowCore"]),
    ]
)
