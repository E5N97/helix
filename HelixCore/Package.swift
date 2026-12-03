// swift-tools-version: 6.0
//
// Helix Core: Helix's own logic that doesn't need the screen or the LiveContainer engine, so it can be
// tested on its own (`swift test`, on a Mac, in seconds). The app links it as a package.
//
import PackageDescription

let package = Package(
    name: "HelixCore",
    platforms: [.iOS(.v17), .macOS(.v14)],
    products: [.library(name: "HelixCore", targets: ["HelixCore"])],
    targets: [
        .target(name: "HelixCore"),
        .testTarget(name: "HelixCoreTests", dependencies: ["HelixCore"]),
    ]
)
