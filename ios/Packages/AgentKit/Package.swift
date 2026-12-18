// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "AgentKit",
    platforms: [.iOS(.v17), .macOS(.v14)],
    products: [
        .library(name: "AgentKit", targets: ["AgentKit"]),
    ],
    dependencies: [
        .package(path: "../FrameKit"),
    ],
    targets: [
        .target(name: "AgentKit", dependencies: ["FrameKit"], resources: [.copy("PrivacyInfo.xcprivacy")]),
        .testTarget(
            name: "AgentKitTests", dependencies: ["AgentKit", "FrameKit"], resources: [.copy("Fixtures")]),
    ],
    swiftLanguageModes: [.v6]
)
