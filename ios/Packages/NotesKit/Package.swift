// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "NotesKit",
    platforms: [.iOS(.v18), .macOS(.v15)],
    products: [.library(name: "NotesKit", targets: ["NotesKit"])],
    dependencies: [.package(url: "https://github.com/weichsel/ZIPFoundation.git", exact: "0.9.21")],
    targets: [
        .target(name: "NotesKit", dependencies: [.product(name: "ZIPFoundation", package: "ZIPFoundation")]),
        .testTarget(name: "NotesKitTests", dependencies: ["NotesKit", .product(name: "ZIPFoundation", package: "ZIPFoundation")], resources: [.copy("Fixtures")]),
    ],
    swiftLanguageModes: [.v6]
)
