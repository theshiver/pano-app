// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "PanoCore",
    platforms: [.macOS("15.4")],
    products: [.library(name: "PanoCore", targets: ["PanoCore"])],
    dependencies: [
        .package(path: "../PanoStore"),
        .package(path: "../PanoTransforms"),
    ],
    targets: [
        .target(name: "PanoCore", dependencies: ["PanoStore", "PanoTransforms"]),
        .testTarget(name: "PanoCoreTests", dependencies: ["PanoCore", "PanoTransforms"]),
    ],
    swiftLanguageModes: [.v6]
)
