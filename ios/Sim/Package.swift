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
        .target(name: "SimRig", dependencies: ["FrameKit"]),
        .executableTarget(name: "simphone", dependencies: ["SimRig", "FrameKit"]),
        // AgentKit only for the tests: the rig must parse every line that `ActionPlanner` writes.
        .testTarget(name: "SimRigTests", dependencies: ["SimRig", "AgentKit"]),
    ],
    swiftLanguageModes: [.v6]
)
