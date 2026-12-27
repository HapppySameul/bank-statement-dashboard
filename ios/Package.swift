// swift-tools-version: 6.0

import PackageDescription

let package = Package(
    name: "StatementCore",
    platforms: [.iOS(.v17), .macOS(.v14)],
    products: [.library(name: "StatementCore", targets: ["StatementCore"])],
    targets: [
        .target(name: "StatementCore", path: "StatementCore"),
        .testTarget(name: "StatementCoreTests", dependencies: ["StatementCore"], path: "StatementCoreTests")
    ],
    swiftLanguageModes: [.v5]
)
