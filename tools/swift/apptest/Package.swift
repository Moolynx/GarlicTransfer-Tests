// swift-tools-version: 5.9
import PackageDescription
let package = Package(name: "AppTest", dependencies: [.package(name: "GarlicCore", path: "../core"), .package(path: "../deps/swift-crypto")], targets: [
    .systemLibrary(name: "SQLite3"),
    .testTarget(name: "AppTests", dependencies: ["SQLite3", .product(name: "GarlicCore", package: "GarlicCore"), .product(name: "Crypto", package: "swift-crypto")])])
