// swift-tools-version: 5.9
import PackageDescription

// Everything that works without a screen: the PS5 link, GarlicSaves, and the saves themselves.
let package = Package(
    name: "GarlicCore",
    platforms: [.iOS(.v17), .macOS(.v14)],
    products: [.library(name: "GarlicCore", targets: ["GarlicCore"])],
    targets: [
        // The zlib that comes with the system, for ZIP files.
        .systemLibrary(name: "CZlib"),
        .target(name: "GarlicCore", dependencies: ["CZlib"]),
        .testTarget(name: "GarlicCoreTests", dependencies: ["GarlicCore"]),
    ]
)
