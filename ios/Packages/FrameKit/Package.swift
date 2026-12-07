// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "FrameKit",
    platforms: [.iOS(.v17), .macOS(.v14)],
    products: [
        .library(name: "FrameKit", targets: ["FrameKit"]),
    ],
    targets: [
        .target(name: "FrameKit"),
        .testTarget(name: "FrameKitTests", dependencies: ["FrameKit"]),
    ],
    swiftLanguageModes: [.v6]
)
