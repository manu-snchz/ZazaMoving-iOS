// swift-tools-version:5.9
import PackageDescription

let package = Package(
    name: "ZazaCore",
    platforms: [.iOS(.v17), .macOS(.v14)],
    products: [
        .library(name: "ZazaCore", targets: ["ZazaCore"]),
    ],
    targets: [
        .target(name: "ZazaCore"),
        .testTarget(name: "ZazaCoreTests", dependencies: ["ZazaCore"], resources: [.copy("Fixtures")]),
    ]
)
