// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "Sim",
    platforms: [.macOS(.v14)],
    products: [
        .executable(name: "simphone", targets: ["simphone"]),
        .library(name: "SimRig", targets: ["SimRig"]),
    ],
    dependencies: [
        .package(path: "../Packages/FrameKit"),
        .package(path: "../Packages/AgentKit"),
    ],
    targets: [
        .target(name: "SimRig", dependencies: ["FrameKit", "AgentKit"]),
        .executableTarget(name: "simphone", dependencies: ["SimRig", "FrameKit", "AgentKit"]),
        .testTarget(name: "SimRigTests", dependencies: ["SimRig", "AgentKit"]),
    ],
    swiftLanguageModes: [.v6]
)
